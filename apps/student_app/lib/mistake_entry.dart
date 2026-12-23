import 'dart:io';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import 'camera.dart';
import 'detail.dart';
import 'main.dart';
import 'store.dart';
import 'theme.dart';

/// 错题集里“拍错题”:拍一张(或从相册选)→ 在照片上框出错题 → AI 把题目整理好,显示在照片右边 → 看过没问题再录入错题集。
/// 一张照片上有好几道错题,可以一道一道接着框。
Future<void> openMistakeEntry(BuildContext context) async {
  final path = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const CameraPage(single: true)));
  if (path == null || !context.mounted) return;
  await Navigator.push(context, MaterialPageRoute(builder: (_) => MistakeEntryPage(path: path)));
}

class MistakeEntryPage extends StatefulWidget {
  final String path;
  const MistakeEntryPage({super.key, required this.path});
  @override
  State<MistakeEntryPage> createState() => _MistakeEntryPageState();
}

class _MistakeEntryPageState extends State<MistakeEntryPage> {
  late String path = widget.path;
  String clientId = const Uuid().v4();
  Map? photo; // 传上去的照片(id、imageUrl、width、height)
  String? upError;
  Rect? box; // 正在框的题,0~1,相对照片
  Map? draft; // AI 整理好、还没录入的题
  Rect? draftBox; // 整理 draft 时用的框
  String? subject; // 预览里选的学科
  bool busy = false, adding = false;
  String? recogError;
  final saved = <Rect>[]; // 已经录入的题在照片上的位置

  // 拖框:0 画新框,1 挪动整个框,2~5 拖四个角(左上、右上、右下、左下)
  int _mode = 0;
  Offset _start = Offset.zero;
  Rect? _orig;

  bool get stale => draft != null && box != draftBox; // 识别以后框又改过

  @override
  void initState() {
    super.initState();
    _upload();
  }

  Future<void> _upload() async {
    setState(() { upError = null; photo = null; });
    try {
      final r = await Store.I.uploadMistakePhoto(path, clientId);
      if (mounted) setState(() => photo = r);
    } on ApiError catch (e) {
      if (mounted) setState(() => upError = e.message);
    }
  }

  /// 整理好的题还没录入,离开前问一下
  Future<bool> _confirmLeave(String title) async {
    if (draft == null && !busy) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(busy ? 'AI 正在整理框出来的这道题,现在离开就不录了。' : '右边整理好的题还没点“录入错题集”,离开就不录了。'),
        actions: [
          TextButton(key: const Key('leaveCancel'), onPressed: () => Navigator.pop(ctx, false), child: const Text('接着录入')),
          FilledButton(key: const Key('leaveConfirm'), style: FilledButton.styleFrom(backgroundColor: C.bad), onPressed: () => Navigator.pop(ctx, true), child: const Text('不录了')),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _retake() async {
    if (!await _confirmLeave('换一张照片?') || !mounted) return;
    final p = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const CameraPage(single: true)));
    if (p == null || !mounted) return;
    setState(() {
      path = p;
      clientId = const Uuid().v4();
      box = draftBox = null;
      draft = null;
      recogError = null;
      saved.clear();
    });
    _upload();
  }

  Future<void> _recognize() async {
    final b = box, ph = photo;
    if (b == null || ph == null || busy) return;
    setState(() { busy = true; recogError = null; });
    try {
      final q = await Store.I.recognizeMistake(ph['id'] as int, [b.left, b.top, b.width, b.height]);
      if (!mounted) return;
      setState(() {
        draft = q;
        draftBox = b;
        subject = '${q['subject']}';
        busy = false;
      });
    } on ApiError catch (e) {
      if (mounted) setState(() { recogError = e.message; busy = false; });
    }
  }

  Future<void> _add() async {
    final d = draft;
    if (d == null || adding || stale) return;
    setState(() => adding = true);
    try {
      final r = await Store.I.post('/api/mistake-photos/questions/${d['id']}/add', {'subject': subject ?? ''});
      if (!mounted) return;
      final dup = r['duplicate'] == true;
      toast(context, dup ? '错题集里已经有这道题了,没有重复录入' : '已录入错题集');
      setState(() {
        if (!dup) saved.add(draftBox!);
        box = draftBox = null;
        draft = null;
        adding = false;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => adding = false);
      toast(context, e.message);
    }
  }

  // ---------------- 在照片上拖框 ----------------
  void _panStart(Offset p, Size s) {
    final n = Offset((p.dx / s.width).clamp(0.0, 1.0), (p.dy / s.height).clamp(0.0, 1.0));
    _start = n;
    _orig = box;
    _mode = 0;
    final b = box;
    if (b != null) {
      final corners = [b.topLeft, b.topRight, b.bottomRight, b.bottomLeft];
      for (var i = 0; i < 4; i++) {
        if ((Offset(corners[i].dx * s.width, corners[i].dy * s.height) - p).distance < 36) {
          _mode = 2 + i;
          return;
        }
      }
      if (b.contains(n)) {
        _mode = 1;
        return;
      }
    }
    setState(() => box = Rect.fromPoints(n, n));
  }

  void _panUpdate(Offset p, Size s) {
    final n = Offset((p.dx / s.width).clamp(0.0, 1.0), (p.dy / s.height).clamp(0.0, 1.0));
    final o = _orig;
    setState(() {
      if (_mode == 0 || o == null) {
        box = Rect.fromPoints(_start, n);
      } else if (_mode == 1) {
        final d = n - _start;
        box = o.shift(Offset(d.dx.clamp(-o.left, 1 - o.right), d.dy.clamp(-o.top, 1 - o.bottom)));
      } else {
        // 拖一个角:对角不动
        box = Rect.fromPoints([o.bottomRight, o.bottomLeft, o.topLeft, o.topRight][_mode - 2], n);
      }
    });
  }

  void _panEnd() {
    final b = box;
    // 框得太小(多半是手指点了一下):不算,回到原来的框
    if (b != null && (b.width < 0.03 || b.height < 0.02)) setState(() => box = _orig);
  }

  Widget _mark(Rect r, Size s, {bool done = false}) => Positioned(
        left: r.left * s.width,
        top: r.top * s.height,
        width: r.width * s.width,
        height: r.height * s.height,
        child: IgnorePointer(
          child: Container(decoration: BoxDecoration(border: Border.all(color: done ? C.ok : C.accent, width: 3), borderRadius: BorderRadius.circular(4))),
        ),
      );

  /// “已录入”贴在框的上沿外面,不压住题目;框贴着照片顶上时放到框里
  Widget _doneTag(Rect r, Size s) {
    final top = r.top * s.height;
    return Positioned(
      left: r.left * s.width,
      top: top >= 22 ? top - 22 : top + 3,
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(color: C.ok, borderRadius: BorderRadius.circular(4)),
          child: const Text('✓ 已录入', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
        ),
      ),
    );
  }

  Widget _handle(Offset c, Size s) => Positioned(
        left: c.dx * s.width - 11,
        top: c.dy * s.height - 11,
        child: IgnorePointer(
          child: Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, border: Border.all(color: C.accent, width: 3)),
          ),
        ),
      );

  Widget _canvas() {
    final ph = photo;
    if (ph == null) {
      return Stack(fit: StackFit.expand, children: [
        Image.file(File(path), fit: BoxFit.contain),
        ColoredBox(
          color: Colors.black45,
          child: Center(
            child: upError == null
                ? const Column(mainAxisSize: MainAxisSize.min, children: [
                    CircularProgressIndicator(color: Colors.white),
                    SizedBox(height: 12),
                    Text('正在上传照片…', style: TextStyle(color: Colors.white, fontSize: 16)),
                  ])
                : Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(upError!, style: const TextStyle(color: Colors.white, fontSize: 16)),
                    const SizedBox(height: 12),
                    FilledButton(onPressed: _upload, child: const Text('重新上传')),
                  ]),
          ),
        ),
      ]);
    }
    final w = (ph['width'] as num).toDouble(), h = (ph['height'] as num).toDouble();
    return LayoutBuilder(builder: (_, c) {
      final k = math.min(c.maxWidth / w, c.maxHeight / h);
      final s = Size(w * k, h * k);
      final b = box;
      return Center(
        child: SizedBox.fromSize(
          size: s,
          child: GestureDetector(
            key: const Key('entryCanvas'),
            behavior: HitTestBehavior.opaque,
            onPanStart: busy ? null : (d) => _panStart(d.localPosition, s),
            onPanUpdate: busy ? null : (d) => _panUpdate(d.localPosition, s),
            onPanEnd: busy ? null : (_) => _panEnd(),
            child: Stack(children: [
              Positioned.fill(
                child: CachedNetworkImage(
                  imageUrl: Store.I.url(ph['imageUrl']),
                  fit: BoxFit.fill,
                  filterQuality: FilterQuality.medium,
                  placeholder: (_, _) => const ColoredBox(color: Colors.black26, child: Center(child: CircularProgressIndicator(color: Colors.white))),
                ),
              ),
              // 框外压暗,一眼看出框住了哪些
              if (b != null) Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _Dim(b)))),
              for (final r in saved) ...[_mark(r, s, done: true), _doneTag(r, s)],
              if (b != null) ...[
                _mark(b, s),
                for (final p in [b.topLeft, b.topRight, b.bottomRight, b.bottomLeft]) _handle(p, s),
              ],
            ]),
          ),
        ),
      );
    });
  }

  // ---------------- 右边:步骤说明 / 识别中 / AI 整理好的题目 ----------------
  Widget _section(String title, Widget child) => Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        decoration: BoxDecoration(color: C.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: C.line, width: 1.5)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: C.ink2)),
          const SizedBox(height: 8),
          child,
        ]),
      );

  Widget _step(int n, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: C.accentSoft, shape: BoxShape.circle),
            child: Text('$n', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: C.accentInk)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 16, height: 1.5, color: C.ink))),
        ]),
      );

  List<Widget> _panel(bool tablet) {
    final where = tablet ? '左边' : '上面';
    final out = <Widget>[];
    if (saved.isNotEmpty) {
      out.add(Container(
        padding: const EdgeInsets.all(12),
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(color: C.okSoft, borderRadius: BorderRadius.circular(14)),
        child: Text('这张照片已录入 ${saved.length} 道错题。还有错题就接着框;都录完了点右上角“完成”。', style: const TextStyle(fontSize: 15, color: C.okInk, height: 1.5)),
      ));
    }
    final d = draft;
    if (busy) {
      out.add(_section(
        'AI 识别中',
        const Row(children: [
          SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
          SizedBox(width: 12),
          Expanded(child: Text('AI 正在整理框出来的这道题,大约半分钟…', style: TextStyle(fontSize: 16, color: C.ink2))),
        ]),
      ));
    } else if (d != null) {
      final fig = Store.I.url(d['figureUrl']);
      if (stale) {
        out.add(Container(
          padding: const EdgeInsets.all(12),
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(color: C.doubtSoft, borderRadius: BorderRadius.circular(14)),
          child: Row(children: [
            const Expanded(child: Text('框改过了,点“重新识别”按新的框整理', style: TextStyle(fontSize: 15, color: C.doubtInk))),
            FilledButton(key: const Key('entryReRecognize'), onPressed: box == null ? null : _recognize, child: const Text('重新识别')),
          ]),
        ));
      }
      out.addAll([
        const Text('AI 整理好的题目 · 看看对不对', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          const Text('学科', style: TextStyle(fontSize: 13, color: C.ink2, fontWeight: FontWeight.w700)),
          for (final x in subjects) Pill(x, selected: subject == x, onTap: () => setState(() => subject = x)),
        ]),
        const SizedBox(height: 12),
        _section('整理后的题目', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          StemText('${d['stem']}', key: const Key('entryStem')),
          if (fig.isNotEmpty) ...[const SizedBox(height: 10), QuestionFigure(fig)],
        ])),
        const SizedBox(height: 12),
        if (d['answerCorrect'] == true)
          Container(
            key: const Key('entryAnswerCorrect'),
            padding: const EdgeInsets.all(12),
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(color: C.okSoft, borderRadius: BorderRadius.circular(14)),
            child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.check_circle_rounded, color: C.ok),
              SizedBox(width: 8),
              Expanded(child: Text('AI 看你写的答案是对的。是不是框错题了?要是老师判了错、或者想再练练,也可以录入。', style: TextStyle(fontSize: 15, color: C.okInk, height: 1.5))),
            ]),
          ),
        Analysis(d),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(
            child: FilledButton.icon(
              key: const Key('entryAdd'),
              onPressed: adding || stale ? null : _add,
              icon: adding ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)) : const Icon(Icons.playlist_add_rounded),
              label: const Text('录入错题集'),
            ),
          ),
          const SizedBox(width: 10),
          OutlinedButton(onPressed: adding || box == null ? null : _recognize, child: const Text('重新识别')),
        ]),
        const SizedBox(height: 8),
        Text(
          stale ? '框改过了,先点“重新识别”按新的框整理,再录入' : '整理得不对:把框调整一下再点“重新识别”',
          style: TextStyle(fontSize: 13, color: stale ? C.doubtInk : C.ink3, fontWeight: stale ? FontWeight.w700 : FontWeight.w400),
        ),
      ]);
    } else if (box != null) {
      out.add(_section(
        '框好了吗?',
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('框不准可以拖框的四个角调整,按住框中间可以挪动;重新拖一下可以画新框。', style: const TextStyle(fontSize: 15, color: C.ink2, height: 1.5)),
          const SizedBox(height: 12),
          FilledButton.icon(key: const Key('entryRecognize'), onPressed: photo == null ? null : _recognize, icon: const Icon(Icons.auto_awesome_rounded), label: const Text('AI 识别这道题')),
        ]),
      ));
    } else {
      out.add(_section(
        '怎么录入错题',
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _step(1, '在$where照片上用手指拖一下,框住做错的那道题:题目、图和你写的答案都框进去'),
          _step(2, '点“AI 识别这道题”,AI 会把题目整理好,显示在这里'),
          _step(3, '看看整理得对不对,没问题就点“录入错题集”。一张照片上有好几道错题,可以接着框'),
        ]),
      ));
    }
    if (recogError != null && !busy) {
      out.add(Container(
        padding: const EdgeInsets.all(12),
        margin: const EdgeInsets.only(top: 12),
        decoration: BoxDecoration(color: C.badSoft, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          Expanded(child: Text(recogError!, style: const TextStyle(fontSize: 15, color: C.badInk))),
          if (box != null) TextButton(onPressed: _recognize, child: const Text('再试一次')),
        ]),
      ));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final tablet = isTablet(context);
    final canvas = ColoredBox(color: const Color(0xff2a2f35), child: Padding(padding: const EdgeInsets.all(12), child: _canvas()));
    final panel = ListView(padding: const EdgeInsets.all(18), children: _panel(tablet));
    return PopScope(
      canPop: draft == null && !busy,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmLeave('退出拍错题?') && context.mounted) Navigator.pop(context);
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('拍错题'),
          actions: [
            TextButton.icon(key: const Key('entryRetake'), onPressed: busy ? null : _retake, icon: const Icon(Icons.photo_camera_rounded), label: const Text('换一张')),
            const SizedBox(width: 4),
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton(key: const Key('entryDone'), onPressed: () => Navigator.maybePop(context), child: const Text('完成')),
            ),
          ],
        ),
        body: tablet
            ? Row(children: [
                Expanded(child: canvas),
                Container(width: 440, decoration: const BoxDecoration(color: C.bg, border: Border(left: BorderSide(color: C.line))), child: panel),
              ])
            : Column(children: [Expanded(flex: 5, child: canvas), Expanded(flex: 4, child: panel)]),
      ),
    );
  }
}

/// 框外压暗
class _Dim extends CustomPainter {
  final Rect box;
  _Dim(this.box);
  @override
  void paint(Canvas canvas, Size size) {
    final hole = Rect.fromLTWH(box.left * size.width, box.top * size.height, box.width * size.width, box.height * size.height);
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(hole);
    canvas.drawPath(path, Paint()..color = const Color(0x66000000));
  }

  @override
  bool shouldRepaint(_Dim old) => old.box != box;
}
