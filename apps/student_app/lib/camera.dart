import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import 'main.dart';
import 'store.dart';
import 'theme.dart';

class _Page {
  String path;
  String? problem; // F1 质检问题
  bool checking = true;
  int ver = 0; // 每次换照片(重拍、旋转)加一,后台处理完只认最新的那次
  _Page(this.path);
}

/// 端侧质检:模糊 / 过暗。返回问题说明,合格返回空串。
String checkQuality(String path) {
  try {
    final src = img.decodeJpg(File(path).readAsBytesSync());
    return src == null ? '' : _quality(src);
  } catch (_) {
    return '';
  }
}

String _quality(img.Image src) {
  try {
    final g = img.grayscale(img.copyResize(src, width: 480));
    final w = g.width, h = g.height;
    double sum = 0, lapSum = 0, lapSq = 0;
    int n = 0;
    num lum(int x, int y) => g.getPixel(x, y).r;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        sum += lum(x, y);
      }
    }
    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        final l = lum(x - 1, y) + lum(x + 1, y) + lum(x, y - 1) + lum(x, y + 1) - 4 * lum(x, y);
        lapSum += l;
        lapSq += l * l;
        n++;
      }
    }
    final mean = sum / (w * h);
    final variance = lapSq / n - math.pow(lapSum / n, 2);
    if (mean < 50) return '这一页太暗了,开灯或换个亮一点的地方再拍';
    if (variance < 18) return '这一页有点模糊,字看不清,请把纸放平、拿稳后重拍';
    return '';
  } catch (_) {
    return '';
  }
}

/// 拍完一张后在后台做:框选模式先裁掉框外,再质检。大照片只解码一次。
/// args = [path, 是否框选, 宽比例, 高比例];返回 [最终路径, 问题说明(合格为空)]
List<String> _process(List args) {
  final String path = args[0];
  try {
    final src = img.decodeJpg(File(path).readAsBytesSync());
    if (src == null) return [path, ''];
    if (args[1] != true) return [path, _quality(src)];
    final b = img.bakeOrientation(src);
    final w = (b.width * (args[2] as double)).round().clamp(1, b.width), h = (b.height * (args[3] as double)).round().clamp(1, b.height);
    final out = img.copyCrop(b, x: (b.width - w) ~/ 2, y: (b.height - h) ~/ 2, width: w, height: h);
    final np = path.replaceFirst(RegExp(r'\.jpg$'), '_c.jpg');
    File(np).writeAsBytesSync(img.encodeJpg(out, quality: 92));
    return [np, _quality(out)];
  } catch (_) {
    return [path, ''];
  }
}

String _rotate90(String path) {
  final src = img.decodeJpg(File(path).readAsBytesSync());
  if (src == null) return path;
  final out = img.copyRotate(img.bakeOrientation(src), angle: 90);
  final np = path.replaceFirst(RegExp(r'\.jpg$'), '_r${DateTime.now().millisecondsSinceEpoch}.jpg');
  File(np).writeAsBytesSync(img.encodeJpg(out, quality: 90));
  return np;
}

/// 连拍相机(作业与练习卷回传共用)。提交成功 pop(true)。
/// single = 拍错题:只拍一张、整个画面都要,拍好(或从相册选好)直接 pop(照片路径),接着去框题。
class CameraPage extends StatefulWidget {
  final Map? paper; // 不为空 = 练习卷回传
  final Map? redo; // 不为空 = 重拍“没看清”的那一页(只拍一张,顶替它)
  final Map? essay; // 不为空 = 拍作文({id, title};列了提纲的那篇,新的一篇是空 Map)
  final bool single;
  const CameraPage({super.key, this.paper, this.redo, this.essay, this.single = false});
  @override
  State<CameraPage> createState() => _CameraPageState();
}

class _CameraPageState extends State<CameraPage> with WidgetsBindingObserver {
  CameraController? cam;
  String? camError;
  final pages = <_Page>[];
  int? peek; // 正在查看的那一页(查看页:只看照片,旋转、重拍这一页、删除)
  int? retake; // 重拍第几页:回到相机,下一张拍好换掉它
  PageController? _pc; // 查看页左右滑动看其他页
  bool flash = false, shooting = false, submitting = false;
  bool _flashOn = false, _shutterDown = false; // 按快门时取景画面闪一下白光 / 快门按下的缩放
  double zoom = 1, zoomMin = 1, zoomMax = 1;
  late bool frameMode = !widget.single && Store.I.camMode == 'frame'; // 框选:只留框里的;整屏:整张照片都要(拍错题总是整屏)
  double frameW = 1, frameH = 1; // 取景框占画面的比例

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 拍照页横竖都能用:竖着的纸竖着拿平板拍,画面才铺得满
    if (deviceIsTablet()) SystemChrome.setPreferredOrientations(const []);
    _init();
  }

  Future<void> _init() async {
    try {
      final list = await availableCameras();
      if (list.isEmpty) throw CameraException('none', '没有找到相机');
      final back = list.firstWhere((c) => c.lensDirection == CameraLensDirection.back, orElse: () => list.first);
      final c = CameraController(back, ResolutionPreset.max, enableAudio: false, imageFormatGroup: ImageFormatGroup.jpeg);
      await c.initialize();
      try {
        await c.setFocusMode(FocusMode.auto);
      } catch (_) {}
      try {
        zoomMin = await c.getMinZoomLevel();
        zoomMax = math.min(await c.getMaxZoomLevel(), 4.0);
        zoom = Store.I.camZoom.clamp(zoomMin, zoomMax).toDouble();
        if (zoom != 1) await c.setZoomLevel(zoom);
      } catch (_) {}
      if (!mounted) {
        await c.dispose();
        return;
      }
      setState(() { cam = c; camError = null; });
    } on CameraException catch (e) {
      if (mounted) setState(() => camError = e.code.contains('Denied') ? '没有相机权限。请在系统设置里允许“清错本”使用相机,或者从相册选照片。' : '相机打不开,可以从相册选照片。');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) {
      cam?.dispose();
      cam = null;
    } else if (state == AppLifecycleState.resumed && cam == null) {
      _init();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    cam?.dispose();
    _pc?.dispose();
    applyAppOrientation();
    super.dispose();
  }

  Future<void> _add(String path) async {
    final p = _Page(path);
    setState(() => pages.add(p));
    final problem = await compute(checkQuality, path);
    if (!mounted) return;
    setState(() { p.checking = false; p.problem = problem.isEmpty ? null : problem; });
  }

  Future<void> _shoot() async {
    final c = cam;
    if (c == null || shooting) return;
    // 一按下就有反馈:轻震、画面闪白,快门中间转圈
    HapticFeedback.lightImpact();
    setState(() {
      shooting = true;
      _flashOn = true;
    });
    Future.delayed(const Duration(milliseconds: 90), () {
      if (mounted) setState(() => _flashOn = false);
    });
    final XFile shot;
    try {
      shot = await c.takePicture();
    } on CameraException {
      if (mounted) {
        setState(() => shooting = false);
        toast(context, '没拍成功,再试一次');
      }
      return;
    }
    if (!mounted) return;
    if (widget.single) {
      setState(() => shooting = false);
      Navigator.pop(context, shot.path);
      return;
    }
    // 照片一拿到就放进缩略图,快门马上能按下一张;裁剪和质检在后台做,缩略图上转圈
    // 重拍某一页时只要一张:再按快门就换掉刚拍的
    final replace = retake ?? (widget.redo != null && pages.isNotEmpty ? 0 : null);
    final _Page p;
    if (replace != null) {
      // 重拍:替换当前回看的页
      p = pages[replace];
      setState(() {
        p.path = shot.path;
        p.checking = true;
        p.problem = null;
        retake = null;
        shooting = false;
      });
    } else {
      p = _Page(shot.path);
      setState(() {
        pages.add(p);
        shooting = false;
      });
    }
    final ver = ++p.ver;
    // 框外留一点边,纸边贴着框也不会被切掉
    final r = await compute(_process, [shot.path, frameMode, math.min(1.0, frameW * 1.04), math.min(1.0, frameH * 1.04)]);
    if (!mounted || p.ver != ver) return;
    setState(() {
      p.path = r[0];
      p.checking = false;
      p.problem = r[1].isEmpty ? null : r[1];
    });
  }

  Future<void> _gallery() async {
    if (widget.single) {
      final f = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 92, maxWidth: 3200, maxHeight: 3200);
      if (f == null || !mounted) return;
      final dst = '${(await getTemporaryDirectory()).path}/pick_${DateTime.now().microsecondsSinceEpoch}.jpg';
      await File(f.path).copy(dst);
      if (mounted) Navigator.pop(context, dst);
      return;
    }
    var files = await ImagePicker().pickMultiImage(imageQuality: 92, maxWidth: 3200, maxHeight: 3200);
    if (files.isEmpty) return;
    if (widget.redo != null) {
      files = files.take(1).toList();
      if (mounted) setState(() => pages.clear());
    }
    final dir = await getTemporaryDirectory();
    // 正在重拍某一页:从相册选的第一张换掉那一页
    final r = retake;
    if (r != null && r < pages.length) {
      final dst = '${dir.path}/pick_${DateTime.now().microsecondsSinceEpoch}.jpg';
      await File(files.first.path).copy(dst);
      if (!mounted) return;
      final p = pages[r];
      final ver = ++p.ver;
      setState(() {
        p.path = dst;
        p.checking = true;
        p.problem = null;
        retake = null;
      });
      final problem = await compute(checkQuality, dst);
      if (mounted && p.ver == ver) setState(() { p.checking = false; p.problem = problem.isEmpty ? null : problem; });
      return;
    }
    for (final f in files) {
      // 统一转成 jpg 存到临时目录
      final dst = '${dir.path}/pick_${DateTime.now().microsecondsSinceEpoch}.jpg';
      await File(f.path).copy(dst);
      await _add(dst);
    }
  }

  Future<void> _setZoom(double v) async {
    v = (v.clamp(zoomMin, zoomMax) * 10).round() / 10;
    if (v == zoom) return;
    try {
      await cam?.setZoomLevel(v);
      setState(() => zoom = v);
      Store.I.savePrefs({'camZoom': v}); // 存到服务端,下次打开还是这个远近
    } catch (_) {}
  }

  /// 取景画面 + A4 竖版参考框。朝向按界面实际横竖来定,不等传感器事件(平放着拍时它不触发)。
  Widget _preview(BuildContext context) {
    final c = cam!;
    return ValueListenableBuilder<CameraValue>(
      valueListenable: c,
      builder: (context, v, _) {
        final land = MediaQuery.of(context).orientation == Orientation.landscape;
        var o = v.deviceOrientation;
        final oLand = o == DeviceOrientation.landscapeLeft || o == DeviceOrientation.landscapeRight;
        if (oLand != land) o = land ? DeviceOrientation.landscapeLeft : DeviceOrientation.portraitUp;
        const turns = {DeviceOrientation.portraitUp: 0, DeviceOrientation.landscapeRight: 1, DeviceOrientation.portraitDown: 2, DeviceOrientation.landscapeLeft: 3};
        return AspectRatio(
          aspectRatio: land ? v.aspectRatio : 1 / v.aspectRatio,
          child: Stack(fit: StackFit.expand, children: [
            RotatedBox(quarterTurns: turns[o]!, child: c.buildPreview()),
            if (frameMode)
              IgnorePointer(
                child: LayoutBuilder(builder: (_, box) {
                  // A4 竖版框,四周留 14 的边
                  final mw = box.maxWidth - 28, mh = box.maxHeight - 28;
                  final fw = math.min(mw, mh * 210 / 297), fh = fw * 297 / 210;
                  frameW = fw / box.maxWidth;
                  frameH = fh / box.maxHeight;
                  // 框外压暗,一眼看出哪些会被留下
                  return ClipRect(
                    child: Center(
                      child: Container(
                        width: fw,
                        height: fh,
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.white, width: 2),
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: const [BoxShadow(color: Color(0x8c000000), spreadRadius: 4000)],
                        ),
                      ),
                    ),
                  );
                }),
              ),
          ]),
        );
      },
    );
  }

  Future<void> _toggleFlash() async {
    try {
      await cam?.setFlashMode(flash ? FlashMode.off : FlashMode.torch);
      setState(() => flash = !flash);
    } catch (_) {}
  }

  void _openPeek(int i) {
    _pc?.dispose();
    _pc = PageController(initialPage: i);
    setState(() => peek = i);
  }

  void _closePeek() => setState(() => peek = null);

  /// 重拍这一页:回到相机,上面提示正在重拍第几页,拍好换掉原来那张(页码顺序不变)
  void _retakeFrom(int i) => setState(() {
        peek = null;
        retake = i;
      });

  /// 删一页(二次确认)。在查看页删:留在查看页看前后的一页;在缩略图上删:留在拍照页
  Future<void> _deletePage(int i, {bool inViewer = true}) async {
    if (!await confirmDelete(context, '删掉第 ${i + 1} 页?', '这张照片还没提交,删掉后要重新拍。') || !mounted) return;
    setState(() {
      pages.removeAt(i);
      if (retake != null) retake = null;
    });
    if (!inViewer) return;
    if (pages.isEmpty) return _closePeek();
    _openPeek(i.clamp(0, pages.length - 1));
  }

  /// 查看已拍的一页:只看照片(可放大、左右滑动看其他页),能做的只有旋转、重拍这一页、删除;要继续拍就返回
  Widget _viewer() {
    final i = peek!;
    final n = pages.length;
    final pg = pages[i];
    final status = pg.checking ? '正在检查这一页…' : pg.problem ?? '这一页拍得很清楚';
    Widget tool(IconData icon, String label, VoidCallback onTap, {Color color = Colors.white, Key? key}) => InkWell(
          key: key,
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            width: 108,
            height: 68,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(icon, color: color, size: 28), const SizedBox(height: 4), Text(label, style: TextStyle(color: color, fontSize: 14))]),
          ),
        );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _closePeek();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 16, 4),
              child: Row(children: [
                TextButton.icon(
                  key: const Key('peekBack'),
                  onPressed: _closePeek,
                  style: TextButton.styleFrom(foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
                  icon: const Icon(Icons.arrow_back_rounded),
                  label: const Text('返回拍照', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
                Expanded(child: Text('第 ${i + 1} / $n 页', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700))),
                const SizedBox(width: 130),
              ]),
            ),
            Expanded(
              child: PageView.builder(
                controller: _pc,
                itemCount: n,
                onPageChanged: (j) => setState(() => peek = j),
                itemBuilder: (_, j) => InteractiveViewer(
                  maxScale: 4,
                  child: Center(child: Padding(padding: const EdgeInsets.all(12), child: Image.file(File(pages[j].path), key: ValueKey(pages[j].path), fit: BoxFit.contain))),
                ),
              ),
            ),
            Container(
              margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(color: pg.problem != null ? const Color(0xe6c8483c) : const Color(0xff1f2428), borderRadius: BorderRadius.circular(18)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(pg.problem != null ? Icons.error_outline_rounded : (pg.checking ? Icons.hourglass_top_rounded : Icons.check_circle_rounded), color: pg.problem != null ? Colors.white : (pg.checking ? Colors.white70 : C.ok), size: 20),
                const SizedBox(width: 8),
                Flexible(child: Text(status + (n > 1 ? ' · 左右滑动看其他页' : ''), style: const TextStyle(color: Colors.white, fontSize: 15))),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                tool(Icons.rotate_90_degrees_cw_rounded, '旋转', () => _rotate(i), key: const Key('peekRotate')),
                if (cam != null) tool(Icons.photo_camera_rounded, '重拍这一页', () => _retakeFrom(i), key: const Key('peekRetake')),
                tool(Icons.delete_rounded, '删除这一页', () => _deletePage(i), color: const Color(0xffff9d93), key: const Key('peekDelete')),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _rotate(int i) async {
    final p = pages[i];
    if (p.checking) return; // 还在处理刚拍的这张
    final ver = ++p.ver;
    setState(() => p.checking = true);
    final np = await compute(_rotate90, p.path);
    if (mounted && p.ver == ver) setState(() { p.path = np; p.checking = false; });
  }

  Future<void> _submit() async {
    if (pages.isEmpty || submitting) return;
    if (pages.any((p) => p.checking)) return toast(context, '正在检查照片,稍等一下');
    final bad = pages.indexWhere((p) => p.problem != null);
    if (bad >= 0) {
      return _openPeek(bad); // 打开那一页,写明哪里不行,可以重拍这一页或删掉
    }
    if (!await _confirmSubmit() || !mounted || submitting) return;
    setState(() => submitting = true);
    try {
      if (widget.essay != null) {
        await Store.I.submitShots([for (final p in pages) p.path], kind: 'essay', paperId: '${widget.essay!['id'] ?? ''}');
      } else {
        await Store.I.submitShots([for (final p in pages) p.path], kind: widget.paper == null ? 'homework' : 'paper', paperId: widget.paper?['id'] ?? '', redo: widget.redo);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() => submitting = false);
        toast(context, '提交没成功,再试一次');
      }
    }
  }

  /// 提交批改前的二次确认:把拍好的几页摆出来,让孩子再看一眼有没有漏页、拍糊。
  Future<bool> _confirmSubmit() async {
    final n = pages.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(widget.redo != null ? '用这张换掉没看清的那页?' : widget.essay != null ? '提交 $n 页作文去批改?' : '提交 $n 页去批改?'),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.redo != null ? '提交后会用这张重新批改。' : '提交后就开始批改。先看看每一页都拍全、拍清楚了吗?', style: const TextStyle(fontSize: 16, height: 1.5)),
            const SizedBox(height: 14),
            SizedBox(
              height: 96,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: n,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, i) => Stack(children: [
                  ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.file(File(pages[i].path), width: 72, height: 96, fit: BoxFit.cover, cacheWidth: 216)),
                  Positioned(
                    left: 4,
                    top: 4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
                      child: Text('${i + 1}', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ]),
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(key: const Key('submitCancel'), onPressed: () => Navigator.pop(ctx, false), child: const Text('再看看')),
          FilledButton(key: const Key('submitConfirm'), onPressed: () => Navigator.pop(ctx, true), child: const Text('提交批改')),
        ],
      ),
    );
    return ok == true;
  }

  Future<bool> _confirmClose() async {
    if (pages.isEmpty) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('不提交了吗?'),
        content: Text('已经拍了 ${pages.length} 页,退出后这些照片不会保存。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('继续拍')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: C.bad), onPressed: () => Navigator.pop(ctx, true), child: const Text('退出')),
        ],
      ),
    );
    return ok == true;
  }

  @override
  Widget build(BuildContext context) {
    final tablet = isTablet(context);
    final wide = MediaQuery.of(context).orientation == Orientation.landscape;
    if (peek != null && peek! < pages.length) return _viewer();
    final hint = widget.single
        ? '把错题所在的那一页拍下来,整个画面都会留下;拍好后在照片上框出错题'
        : retake != null
        ? '重拍第 ${retake! + 1} 页:对准这一页,拿稳了再按快门'
        : widget.redo != null
            ? (pages.isNotEmpty ? '拍好了点“提交批改”;不满意就再拍一张,会换掉这张' : '重拍这一页:开灯、把纸放平,拿稳了再按快门')
        : pages.isNotEmpty
            ? (widget.essay != null ? '作文还有下一页就接着拍(第 ${pages.length + 1} 页),都拍完再点“提交批改”' : '继续拍下一页,拍完点“提交批改”')
            : widget.essay != null
                ? '作文有几页就拍几页,按顺序一页一页拍,拍完再点“提交批改”' + (frameMode ? ' · 整页放进框里' : '')
            : widget.paper == null
                ? (frameMode ? '把整页纸放进框里,框外的不会留下' : '整个画面都会拍下来,把整页纸拍进去') + ' · 竖着拿能离得更近'
                : (frameMode ? '把练习卷整页放进框里' : '把练习卷整页拍进画面') + ' · 竖着拿能离得更近';

    final view = Stack(fit: StackFit.expand, children: [
      Container(color: Colors.black),
      if (cam != null)
        Center(child: _preview(context))
      else
        Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: camError == null
                ? const CircularProgressIndicator(color: Colors.white)
                : Column(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.no_photography_rounded, color: Colors.white70, size: 48),
                    const SizedBox(height: 12),
                    Text(camError!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 16)),
                    const SizedBox(height: 16),
                    FilledButton.icon(onPressed: _gallery, icon: const Icon(Icons.photo_library_rounded), label: const Text('从相册选')),
                  ]),
          ),
        ),
      IgnorePointer(
        child: AnimatedOpacity(
          opacity: _flashOn ? 0.8 : 0,
          duration: Duration(milliseconds: _flashOn ? 30 : 280),
          child: const ColoredBox(color: Colors.white),
        ),
      ),
      Positioned(
        left: 12,
        top: 12,
        right: 12,
        child: Row(children: [
          _roundBtn(Icons.close_rounded, () async {
            if (await _confirmClose() && mounted) Navigator.pop(context);
          }, key: const Key('camClose')),
          const SizedBox(width: 10),
          if (widget.paper != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: const Color(0xcc088457), borderRadius: BorderRadius.circular(18)),
              child: Text('回传 ${widget.paper!['id']} · ${widget.paper!['title']}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
            ),
          if (widget.redo != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: const Color(0xccc8483c), borderRadius: BorderRadius.circular(18)),
              child: const Text('重拍没看清的那一页', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
            ),
          if (widget.single)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: const Color(0xccc8483c), borderRadius: BorderRadius.circular(18)),
              child: const Text('拍错题', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
            ),
          if (widget.essay != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: const Color(0xcc6b4fbb), borderRadius: BorderRadius.circular(18)),
              child: Text('拍作文${'${widget.essay!['title'] ?? ''}'.isEmpty ? '' : ' · ${widget.essay!['title']}'}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
            ),
          const Spacer(),
          _roundBtn(Icons.photo_library_rounded, _gallery, key: const Key('camGallery')),
          const SizedBox(width: 10),
          if (cam != null) _roundBtn(flash ? Icons.flash_on_rounded : Icons.flash_off_rounded, _toggleFlash, on: flash),
        ]),
      ),
      // 正在重拍某一页:醒目提示,可以取消
      if (retake != null)
        Positioned(
          left: 0,
          right: 0,
          top: 70,
          child: Center(
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
              decoration: BoxDecoration(color: const Color(0xe6c8483c), borderRadius: BorderRadius.circular(22)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text('重拍第 ${retake! + 1} 页:拍好会换掉原来那张', style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
                const SizedBox(width: 8),
                TextButton(key: const Key('retakeCancel'), onPressed: () => setState(() => retake = null), style: TextButton.styleFrom(foregroundColor: Colors.white, backgroundColor: const Color(0x33ffffff)), child: const Text('取消')),
              ]),
            ),
          ),
        ),
      if (cam == null)
      Positioned(
        left: 16,
        right: 16,
        bottom: 16,
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(color: const Color(0xb3111214), borderRadius: BorderRadius.circular(18)),
            child: Text(hint, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w500)),
          ),
        ),
      ),
    ]);

    final thumbs = [
      for (var i = 0; i < pages.length; i++)
        TweenAnimationBuilder<double>(
          key: ObjectKey(pages[i]), // 新拍的一页弹进来
          tween: Tween(begin: 0.3, end: 1),
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutBack,
          builder: (_, v, child) => Transform.scale(scale: v, child: child),
          child: GestureDetector(
          key: Key('thumb$i'),
          onTap: () => _openPeek(i),
          onLongPress: () => _deletePage(i, inViewer: false),
          child: Container(
            width: 44,
            height: 58,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: pages[i].problem != null ? C.bad : (peek == i ? C.sun : Colors.white54), width: pages[i].problem != null || peek == i ? 3 : 1),
            ),
            child: Stack(fit: StackFit.expand, children: [
              Image.file(File(pages[i].path), key: ValueKey(pages[i].path), fit: BoxFit.cover, cacheWidth: 120, gaplessPlayback: true),
              if (pages[i].checking)
                const ColoredBox(
                  color: Colors.black38,
                  child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))),
                ),
              Align(
                alignment: Alignment.bottomRight,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  color: pages[i].problem != null ? C.bad : const Color(0xcc111214),
                  child: Text(pages[i].problem != null ? '!' : '${i + 1}', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                ),
              ),
              // 右上角删除(删之前会再问一次)
              Positioned(
                right: 0,
                top: 0,
                child: GestureDetector(
                  key: Key('thumbDel$i'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _deletePage(i, inViewer: false),
                  child: Container(
                    width: 22,
                    height: 22,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(color: Color(0xcc111214), borderRadius: BorderRadius.only(bottomLeft: Radius.circular(8))),
                    child: const Icon(Icons.close_rounded, color: Colors.white, size: 15),
                  ),
                ),
              ),
            ]),
          ),
        ),
        ),
    ];

    final Widget submitBtn = widget.single ? const SizedBox.shrink() : FilledButton(
      key: const Key('camSubmit'),
      onPressed: pages.isEmpty || submitting ? null : _submit,
      style: FilledButton.styleFrom(disabledBackgroundColor: const Color(0xff3a4046), disabledForegroundColor: Colors.white54),
      child: submitting ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5)) : Text(pages.isEmpty ? '提交批改' : '提交批改 · ${pages.length} 页', maxLines: 1),
    );

    // 快门:按下缩一下;正在拍时中间的白圆缩小、外圈转起来
    final shutter = GestureDetector(
      key: const Key('shutter'),
      onTapDown: cam == null ? null : (_) => setState(() => _shutterDown = true),
      onTapUp: (_) => setState(() => _shutterDown = false),
      onTapCancel: () => setState(() => _shutterDown = false),
      onTap: cam == null ? null : _shoot,
      child: AnimatedScale(
        scale: _shutterDown ? 0.86 : 1,
        duration: const Duration(milliseconds: 90),
        child: SizedBox(
          width: 76,
          height: 76,
          child: Stack(alignment: Alignment.center, children: [
            Container(decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 4))),
            AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: shooting ? 40 : 58,
              height: shooting ? 40 : 58,
              decoration: BoxDecoration(color: shooting ? Colors.white70 : Colors.white, shape: BoxShape.circle),
            ),
            if (shooting) const SizedBox(width: 76, height: 76, child: CircularProgressIndicator(color: C.sun, strokeWidth: 4)),
          ]),
        ),
      ),
    );

    final live = cam != null;
    Widget seg(bool isFrame, String label, IconData icon) => Expanded(
          child: InkWell(
            onTap: () {
              if (frameMode == isFrame) return;
              setState(() => frameMode = isFrame);
              Store.I.savePrefs({'camMode': isFrame ? 'frame' : 'full'});
            },
            child: Container(
              height: 44,
              color: frameMode == isFrame ? C.bg : Colors.transparent,
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(icon, size: 20, color: frameMode == isFrame ? C.ink : Colors.white),
                const SizedBox(width: 4),
                Text(label, style: TextStyle(color: frameMode == isFrame ? C.ink : Colors.white, fontWeight: FontWeight.w700, fontSize: 15)),
              ]),
            ),
          ),
        );
    final Widget modeToggle = widget.single ? const SizedBox.shrink() : Material(
      key: const Key('camMode'),
      color: const Color(0xff2a2f35),
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: Row(children: [seg(true, '框选', Icons.crop_portrait_rounded), seg(false, '整屏', Icons.fullscreen_rounded)]),
    );
    final zoomCtl = Container(
      key: const Key('camZoom'),
      height: 44,
      decoration: BoxDecoration(color: const Color(0xff2a2f35), borderRadius: BorderRadius.circular(22)),
      child: Row(children: [
        IconButton(onPressed: zoom > zoomMin ? () => _setZoom(zoom - 0.1) : null, icon: const Icon(Icons.remove_rounded), color: Colors.white, disabledColor: Colors.white30, tooltip: '拉远'),
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _setZoom(1),
            child: Text('远近 ${zoom.toStringAsFixed(1)}×', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700)),
          ),
        ),
        IconButton(onPressed: zoom < zoomMax ? () => _setZoom(zoom + 0.1) : null, icon: const Icon(Icons.add_rounded), color: Colors.white, disabledColor: Colors.white30, tooltip: '拉近'),
      ]),
    );
    final hintText = Text(hint, style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.4));

    final body = tablet && !wide
        ? Column(children: [
            Expanded(child: view),
            Container(
              color: const Color(0xff111214),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (live) ...[
                  Row(children: [Expanded(child: hintText), const SizedBox(width: 12), SizedBox(width: 190, child: modeToggle), const SizedBox(width: 10), if (zoomMax > zoomMin) SizedBox(width: 190, child: zoomCtl)]),
                  const SizedBox(height: 12),
                ],
                Row(children: [
                Expanded(
                  child: thumbs.isEmpty
                      ? const Text('还没拍', style: TextStyle(color: Colors.white70, fontSize: 13))
                      : SizedBox(height: 62, child: ListView(scrollDirection: Axis.horizontal, children: [for (final t in thumbs) Padding(padding: const EdgeInsets.only(right: 8), child: t)])),
                ),
                const SizedBox(width: 16),
                shutter,
                const SizedBox(width: 16),
                Expanded(child: Align(alignment: Alignment.centerRight, child: SizedBox(width: 220, child: submitBtn))),
              ]),
              ]),
            ),
          ])
        : tablet
        ? Row(children: [
            Expanded(child: view),
            Container(
              width: 220,
              color: const Color(0xff111214),
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (live) ...[hintText, const SizedBox(height: 12), modeToggle, const SizedBox(height: 10), if (zoomMax > zoomMin) zoomCtl, const SizedBox(height: 12)],
                Expanded(child: SingleChildScrollView(child: Wrap(spacing: 10, runSpacing: 10, children: thumbs))),
                const SizedBox(height: 10),
                Text(pages.isEmpty ? '还没拍' : '已拍 ${pages.length} 页 · 点缩略图可以查看', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, fontSize: 13)),
                const SizedBox(height: 10),
                Center(child: shutter),
                const SizedBox(height: 16),
                SizedBox(width: double.infinity, child: submitBtn),
              ]),
            ),
          ])
        : Column(children: [
            Expanded(child: view),
            Container(
              color: const Color(0xff111214),
              padding: const EdgeInsets.all(12),
              child: Column(children: [
                if (live) ...[
                  hintText,
                  const SizedBox(height: 8),
                  Row(children: [Expanded(child: modeToggle), const SizedBox(width: 8), if (zoomMax > zoomMin) Expanded(child: zoomCtl)]),
                  const SizedBox(height: 8),
                ],
                if (thumbs.isNotEmpty) SizedBox(height: 62, child: ListView(scrollDirection: Axis.horizontal, children: [for (final t in thumbs) Padding(padding: const EdgeInsets.only(right: 8), child: t)])),
                const SizedBox(height: 10),
                shutter,
                const SizedBox(height: 10),
                SizedBox(width: double.infinity, child: submitBtn),
              ]),
            ),
          ]);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmClose() && context.mounted) Navigator.pop(context);
      },
      child: Scaffold(backgroundColor: Colors.black, body: SafeArea(child: body)),
    );
  }

  Widget _roundBtn(IconData icon, VoidCallback onTap, {bool on = false, Key? key}) => Material(
        key: key,
        color: on ? C.bg : const Color(0x99111214),
        shape: const CircleBorder(),
        child: InkWell(customBorder: const CircleBorder(), onTap: onTap, child: SizedBox(width: 48, height: 48, child: Icon(icon, color: on ? C.ink : Colors.white))),
      );
}
