"""图片处理:EXIF 摆正、纸张裁边矫正、质检、缩略图、题目裁切、坐标网格、二维码识别。"""
import io
import logging

import cv2
import numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageOps

log = logging.getLogger(__name__)

MAX_SIDE = 2000


def load_upright(data: bytes) -> Image.Image:
    img = Image.open(io.BytesIO(data))
    img = ImageOps.exif_transpose(img)
    return img.convert("RGB")


def to_jpeg(img: Image.Image, quality: int = 86) -> bytes:
    buf = io.BytesIO()
    img.save(buf, "JPEG", quality=quality, optimize=True)
    return buf.getvalue()


def _order_quad(pts: np.ndarray) -> np.ndarray:
    pts = pts.reshape(4, 2).astype("float32")
    s = pts.sum(axis=1)
    d = np.diff(pts, axis=1).ravel()
    return np.array([pts[np.argmin(s)], pts[np.argmin(d)], pts[np.argmax(s)], pts[np.argmax(d)]], dtype="float32")


def auto_crop_document(img: Image.Image) -> Image.Image:
    """找出画面中最大的四边形纸张并做透视矫正;找不到可靠纸张时原样返回。"""
    arr = np.array(img)
    h, w = arr.shape[:2]
    scale = 1000 / max(h, w)
    small = cv2.resize(arr, (int(w * scale), int(h * scale)))
    gray = cv2.cvtColor(small, cv2.COLOR_RGB2GRAY)
    gray = cv2.GaussianBlur(gray, (5, 5), 0)
    edges = cv2.Canny(gray, 50, 150)
    edges = cv2.dilate(edges, np.ones((3, 3), np.uint8), iterations=2)
    contours, _ = cv2.findContours(edges, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    area_total = small.shape[0] * small.shape[1]
    for c in sorted(contours, key=cv2.contourArea, reverse=True)[:5]:
        area = cv2.contourArea(c)
        if area < area_total * 0.35:
            break
        approx = cv2.approxPolyDP(c, 0.02 * cv2.arcLength(c, True), True)
        if len(approx) != 4 or not cv2.isContourConvex(approx):
            continue
        if area > area_total * 0.97:  # 本来就是整幅纸,不需要裁
            return img
        quad = _order_quad(approx) / scale
        tl, tr, br, bl = quad
        wid = int(max(np.linalg.norm(br - bl), np.linalg.norm(tr - tl)))
        hei = int(max(np.linalg.norm(tr - br), np.linalg.norm(tl - bl)))
        if wid < 300 or hei < 300:
            continue
        dst = np.array([[0, 0], [wid - 1, 0], [wid - 1, hei - 1], [0, hei - 1]], dtype="float32")
        m = cv2.getPerspectiveTransform(quad, dst)
        warped = cv2.warpPerspective(arr, m, (wid, hei))
        return Image.fromarray(warped)
    return img


def limit_size(img: Image.Image, max_side: int = MAX_SIDE) -> Image.Image:
    if max(img.size) <= max_side:
        return img
    img = img.copy()
    img.thumbnail((max_side, max_side), Image.LANCZOS)
    return img


def quality_check(img: Image.Image) -> tuple[bool, str]:
    """F1 质检:模糊 / 过暗。返回 (是否合格, 问题说明)。"""
    g = np.array(img.convert("L").resize((800, int(800 * img.height / img.width))))
    sharp = cv2.Laplacian(g, cv2.CV_64F).var()
    bright = float(g.mean())
    if bright < 55:
        return False, "照片太暗了,开灯或换个亮一点的地方再拍"
    if sharp < 25:
        return False, "这一页有点模糊,字看不清,请把纸放平、拿稳后重拍"
    return True, ""


def thumbnail(img: Image.Image, w: int = 360) -> bytes:
    t = img.copy()
    t.thumbnail((w, int(w * 1.6)), Image.LANCZOS)
    return to_jpeg(t, 80)


def crop_rect(img: Image.Image, x: float, y: float, w: float, h: float, pad: float = 0.01) -> bytes:
    W, H = img.size
    left = max(0, int((x - pad) * W))
    top = max(0, int((y - pad) * H))
    right = min(W, int((x + w + pad) * W))
    bottom = min(H, int((y + h + pad) * H))
    if right - left < 10 or bottom - top < 10:
        return b""
    return to_jpeg(img.crop((left, top, right, bottom)), 85)


PAGE_SRC_SIDE = 3200  # 原图先缩到这个尺寸再裁边矫正;批改用的页图再缩到 MAX_SIDE


def page_hires(data: bytes, crop: bool = True) -> Image.Image:
    """和批改用的页图一样摆正、裁边矫正,只是不再缩到 2000。题图从这里截,坐标(百分比)和页图完全一致。
    crop=False:不裁边(拍错题的照片整张都要,孩子自己框题)。"""
    img = limit_size(load_upright(data), PAGE_SRC_SIDE)
    return auto_crop_document(img) if crop else img


def hires_of(kind: str, data: bytes) -> Image.Image:
    """按这条记录当初做页图的方式取高清原图:拍错题(kind=mistake)的照片没裁边。"""
    return page_hires(data, crop=kind != "mistake")


def figure_jpeg(page: Image.Image, x: float, y: float, w: float, h: float, pad: float = 0.005) -> bytes:
    """从高清整页上截出题目里的图(百分比坐标),原样保存(高质量 JPEG);框太小返回空。
    不做增强、不放大、不重画:试过“扫描件”式增强和生图模型重画,源图本来就小,处理后反而发糊、发乱,
    重画还会改掉题目内容。清不清楚靠从高清原图上截,端上用高质量缩放显示。"""
    W, H = page.size
    box = (max(0, int((x - pad) * W)), max(0, int((y - pad) * H)), min(W, int((x + w + pad) * W)), min(H, int((y + h + pad) * H)))
    if box[2] - box[0] < 10 or box[3] - box[1] < 10:
        return b""
    return to_jpeg(page.crop(box), 95)


def trim_white(img: Image.Image, pad: int = 16) -> Image.Image:
    """去掉四周多余的白边(生图模型会把图放在固定尺寸的画布中间)。"""
    bbox = ImageOps.invert(img.convert("L")).point(lambda v: 255 if v > 18 else 0).getbbox()
    if not bbox:
        return img
    return img.crop((max(0, bbox[0] - pad), max(0, bbox[1] - pad), min(img.width, bbox[2] + pad), min(img.height, bbox[3] + pad)))


_FONT = None


def _font(size: int):
    global _FONT
    for path in ("/System/Library/Fonts/Supplemental/Arial.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"):
        try:
            return ImageFont.truetype(path, size)
        except OSError:
            continue
    return ImageFont.load_default()


def with_grid(img: Image.Image, max_side: int = 1600) -> bytes:
    """给模型看的图:叠加 0~100 的淡色坐标网格,显著提升题框定位精度。"""
    im = limit_size(img, max_side).copy()
    W, H = im.size
    overlay = Image.new("RGBA", im.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(overlay)
    f = _font(max(12, W // 80))
    for i in range(0, 101, 5):
        x = int(W * i / 100)
        y = int(H * i / 100)
        strong = i % 10 == 0
        col = (255, 0, 140, 110 if strong else 45)
        d.line([(x, 0), (x, H)], fill=col, width=1)
        d.line([(0, y), (W, y)], fill=col, width=1)
        if strong and 0 < i < 100:
            d.text((x + 2, 2), str(i), fill=(255, 0, 140, 230), font=f)
            d.text((2, y + 1), str(i), fill=(255, 0, 140, 230), font=f)
    out = Image.alpha_composite(im.convert("RGBA"), overlay).convert("RGB")
    return to_jpeg(out, 85)


def for_model(img: Image.Image, max_side: int = 1600) -> bytes:
    return to_jpeg(limit_size(img, max_side), 85)
