import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import 'main.dart';
import 'store.dart';
import 'theme.dart';

/// 错因 / 解析 / 答案模块(批改结果与错题详情共用)
class Analysis extends StatelessWidget {
  final Map q;
  const Analysis(this.q, {super.key});

  Widget _box(String label, String text, Color bg, Color fg, {IconData? icon}) => Expanded(
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(14)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [if (icon != null) Icon(icon, size: 16, color: fg), if (icon != null) const SizedBox(width: 4), Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: fg))]),
            const SizedBox(height: 4),
            Text(text.isEmpty ? '—' : text, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: fg, height: 1.4)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final steps = (q['steps'] as List?) ?? [];
    final pending = q['explainPending'] == true;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _box('你写的', '${q['mine'] ?? ''}', C.badSoft, C.badInk, icon: Icons.close_rounded),
          const SizedBox(width: 10),
          _box('正确的', '${q['right'] ?? ''}', C.okSoft, C.okInk, icon: Icons.check_rounded),
        ]),
      ),
      const SizedBox(height: 12),
      if (pending)
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: C.fill, borderRadius: BorderRadius.circular(14)),
          child: const Row(children: [
            SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5)),
            SizedBox(width: 10),
            Expanded(child: Text('正在写这道题的讲解,马上就好…', style: TextStyle(color: C.ink2))),
          ]),
        )
      else ...[
        if ('${q['cause'] ?? ''}'.isNotEmpty)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: C.causeBg, borderRadius: BorderRadius.circular(14)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.lightbulb_rounded, color: C.doubt, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('错在哪 · ${q['causeType'] ?? ''}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: C.doubtInk)),
                  const SizedBox(height: 2),
                  Text('${q['cause']}', style: const TextStyle(fontSize: 16, color: C.ink, height: 1.5)),
                ]),
              ),
            ]),
          ),
        if (steps.isNotEmpty) ...[
          const SizedBox(height: 14),
          const Text('一步一步来', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: C.ink2)),
          const SizedBox(height: 6),
          for (var i = 0; i < steps.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  width: 24,
                  height: 24,
                  margin: const EdgeInsets.only(top: 1),
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(color: C.accentSoft, shape: BoxShape.circle),
                  child: Text('${i + 1}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: C.accentInk)),
                ),
                const SizedBox(width: 10),
                Expanded(child: Text('${steps[i]}', style: const TextStyle(fontSize: 16, height: 1.5))),
              ]),
            ),
        ],
        if ('${q['answer'] ?? ''}'.isNotEmpty) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(border: Border.all(color: C.ok, width: 1.5), borderRadius: BorderRadius.circular(14)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('标准答案  ', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: C.okInk)),
              Expanded(child: Text('${q['answer']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: C.okInk))),
            ]),
          ),
        ],
      ],
    ]);
  }
}

/// 原图 + 题框(同一变换层)。
class SheetCanvas extends StatelessWidget {
  final Map hw;
  final int? selected;
  final ValueChanged<int>? onTapQuestion;
  final bool showOk;
  const SheetCanvas({super.key, required this.hw, this.selected, this.onTapQuestion, this.showOk = true});

  @override
  Widget build(BuildContext context) {
    final w = (hw['width'] as num).toDouble(), h = (hw['height'] as num).toDouble();
    final qs = hw['questions'] as List;
    final u = w / 1000; // 角标与线宽随图片宽度缩放
    // 口算这类一页几十道题:题号角标会把题目和孩子写的答案盖住。改成在题框右边画个小图标(对勾/叉/问号),
    // 选中的题用加粗的框和底色标出来,题号看右边
    final dense = qs.length > 20;
    return SizedBox(
      width: w,
      height: h,
      child: Stack(children: [
        // 放大看时用高质量缩放,字不发虚
        Positioned.fill(child: CachedNetworkImage(imageUrl: Store.I.url(hw['imageUrl']), fit: BoxFit.fill, filterQuality: FilterQuality.medium, placeholder: (_, __) => Container(color: Colors.white))),
        for (final q in qs)
          if (showOk || q['status'] != 'ok' || q['id'] == selected)
            Positioned(
              left: q['rect']['x'] * w,
              top: q['rect']['y'] * h,
              width: q['rect']['w'] * w,
              height: q['rect']['h'] * h,
              child: GestureDetector(
                onTap: onTapQuestion == null ? null : () => onTapQuestion!(q['id']),
                child: Stack(clipBehavior: Clip.none, children: [
                  Positioned.fill(
                    child: Container(
                      decoration: BoxDecoration(
                        color: q['id'] == selected ? statusColor(q['status']).withValues(alpha: 0.14) : (q['status'] == 'bad' ? const Color(0x12c8483c) : Colors.transparent),
                        border: Border.all(color: statusColor(q['status']), width: (q['id'] == selected ? 7 : (q['status'] == 'bad' ? 5 : 3)) * u),
                        borderRadius: BorderRadius.circular(10 * u),
                      ),
                    ),
                  ),
                  if (dense)
                    Positioned(
                      // 右边放得下就放在题框外面,不挡孩子写的答案
                      left: (q['rect']['x'] + q['rect']['w']) * w + 40 * u < w ? q['rect']['w'] * w + 4 * u : q['rect']['w'] * w - 34 * u,
                      top: (q['rect']['h'] * h - 30 * u) / 2,
                      child: Container(
                        padding: EdgeInsets.all(2 * u),
                        decoration: BoxDecoration(color: statusColor(q['status']), shape: BoxShape.circle),
                        child: Icon(_statusIcon(q['status']), color: Colors.white, size: 26 * u),
                      ),
                    )
                  else
                  Positioned(
                    right: -8 * u,
                    top: -14 * u,
                    child: Container(
                      padding: EdgeInsets.symmetric(horizontal: 12 * u, vertical: 3 * u),
                      decoration: BoxDecoration(color: statusColor(q['status']), borderRadius: BorderRadius.circular(18 * u)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(_statusIcon(q['status']), color: Colors.white, size: 26 * u),
                        Text(' ${q['label']}', style: TextStyle(color: Colors.white, fontSize: 22 * u, fontWeight: FontWeight.w700)),
                      ]),
                    ),
                  ),
                ]),
              ),
            ),
      ]),
    );
  }
}

IconData _statusIcon(String s) => switch (s) { 'ok' => Icons.check_rounded, 'bad' => Icons.close_rounded, 'doubt' => Icons.question_mark_rounded, _ => Icons.remove_rounded };

class DetailPage extends StatefulWidget {
  final List<int> ids;
  final int index;
  /// ids 是同一份作业(同一次连拍)的几页:翻页时显示“第 1 / 2 页”
  final bool onePaper;
  const DetailPage({super.key, required this.ids, required this.index, this.onePaper = false});
  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> with SingleTickerProviderStateMixin {
  final s = Store.I;
  late int idx = widget.index;
  Map? hw;
  String? error;
  int? sel;
  final tc = TransformationController();
  late final AnimationController ac = AnimationController(vsync: this, duration: const Duration(milliseconds: 350));
  Animation<Matrix4>? anim;
  Size? viewport;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    ac.addListener(() {
      if (anim != null) tc.value = anim!.value;
    });
    _load();
  }

  @override
  void dispose() {
    ac.dispose();
    tc.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    final bad = qs.where((q) => q['mistakeId'] != null).length;
    if (!await confirmDelete(context, '删掉这一页作业?', bad > 0 ? '这一页的批改结果和它带来的 $bad 道错题会一起删掉,删了就找不回来了。' : '这一页的批改结果会一起删掉,删了就找不回来了。')) return;
    try {
      await s.delete('/api/homeworks/${hw!['id']}');
      if (mounted) Navigator.pop(context);
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  List get qs => (hw?['questions'] as List?) ?? [];
  Map? get cur => qs.cast<Map?>().firstWhere((q) => q!['id'] == sel, orElse: () => null);

  Future<void> _load({bool keep = false}) async {
    try {
      final r = await s.get('/api/homeworks/${widget.ids[idx]}');
      if (!mounted) return;
      setState(() {
        hw = r;
        error = null;
        if (!keep || cur == null) {
          final list = r['questions'] as List;
          final first = list.firstWhere((q) => q['status'] == 'bad', orElse: () => list.firstWhere((q) => q['status'] == 'doubt', orElse: () => list.isEmpty ? null : list.first));
          sel = first?['id'];
        }
      });
      if (!keep) WidgetsBinding.instance.addPostFrameCallback((_) => _initialView());
      // 有讲解还在生成时,过几秒再取一次
      if ((r['questions'] as List).any((q) => q['explainPending'] == true)) {
        Future.delayed(const Duration(seconds: 4), () { if (mounted) _load(keep: true); });
      }
    } on ApiError catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  /// 翻页:大按钮带字(平板)“‹ 上一页  第 2 / 4 页  下一页 ›”,第一页/最后一页时对应按钮变灰
  Widget _pager(bool tablet) {
    final n = widget.ids.length;
    Widget btn(bool prev) {
      final icon = Icon(prev ? Icons.chevron_left_rounded : Icons.chevron_right_rounded, size: 28);
      final label = Text(prev ? '上一页' : '下一页');
      return FilledButton(
        key: Key(prev ? 'detailPrev' : 'detailNext'),
        onPressed: (prev ? idx > 0 : idx < n - 1) ? () => _go(prev ? -1 : 1) : null,
        style: FilledButton.styleFrom(
          backgroundColor: C.accentSoft,
          foregroundColor: C.accentInk,
          disabledBackgroundColor: C.fill,
          disabledForegroundColor: C.ink3,
          minimumSize: Size(tablet ? 120 : 52, 48),
          padding: EdgeInsets.symmetric(horizontal: tablet ? 14 : 6),
          textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: prev ? [icon, if (tablet) label] : [if (tablet) label, icon]),
      );
    }

    return Row(mainAxisSize: MainAxisSize.min, children: [
      btn(true),
      Padding(
        padding: EdgeInsets.symmetric(horizontal: tablet ? 16 : 8),
        child: Text(widget.onePaper ? '第 ${idx + 1} / $n 页' : '${idx + 1} / $n', style: TextStyle(fontSize: tablet ? 21 : 17, fontWeight: FontWeight.w800, color: C.ink)),
      ),
      btn(false),
    ]);
  }

  void _go(int d) {
    final n = idx + d;
    if (n < 0 || n >= widget.ids.length) return;
    setState(() { idx = n; hw = null; });
    _load();
  }

  void _animateTo(Matrix4 m, bool animate) {
    if (!animate) {
      ac.stop();
      anim = null;
      tc.value = m;
      return;
    }
    anim = Matrix4Tween(begin: tc.value, end: m).animate(CurvedAnimation(parent: ac, curve: Curves.easeInOutCubic));
    ac.forward(from: 0);
  }

  Matrix4 _matrix(double scale, double cx, double cy) {
    final v = viewport!;
    return Matrix4.identity()
      ..translateByDouble(v.width / 2 - cx * scale, v.height / 2 - cy * scale, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  void _fit({bool animate = true}) {
    if (hw == null || viewport == null) return;
    final w = (hw!['width'] as num).toDouble(), h = (hw!['height'] as num).toDouble();
    final sc = (viewport!.width / w < viewport!.height / h ? viewport!.width / w : viewport!.height / h) * 0.96;
    _animateTo(_matrix(sc, w / 2, h / 2), animate);
  }

  /// 刚打开(或翻到另一页)时先看整页,哪几道错了一眼就能看到
  void _initialView() => _fit(animate: false);

  Future<void> _toggleAutoZoom() async {
    final on = !s.autoZoom;
    await s.savePrefs({'autoZoom': on}); // 存到服务端,换设备也还是这个习惯
    if (!mounted) return;
    setState(() {});
    toast(context, on ? '点题目时,照片会自动放大到这道题' : '点题目时不自动放大,用 + − 自己放大');
    final q = cur;
    if (on && q != null) _focus(q);
  }

  void _focus(Map q, {bool animate = true}) {
    if (hw == null || viewport == null) return;
    final w = (hw!['width'] as num).toDouble(), h = (hw!['height'] as num).toDouble();
    final r = q['rect'];
    final rw = (r['w'] as num) * w + 80, rh = (r['h'] as num) * h + 80;
    var sc = (viewport!.width / rw < viewport!.height / rh ? viewport!.width / rw : viewport!.height / rh) * 0.9;
    final fit = (viewport!.width / w < viewport!.height / h ? viewport!.width / w : viewport!.height / h);
    sc = sc.clamp(fit, fit * 2.6);
    _animateTo(_matrix(sc, (r['x'] + r['w'] / 2) * w, (r['y'] + r['h'] / 2) * h), animate);
  }

  void _zoom(double f) {
    if (viewport == null) return;
    final cur = tc.value.getMaxScaleOnAxis();
    final center = tc.toScene(Offset(viewport!.width / 2, viewport!.height / 2));
    _animateTo(_matrix(cur * f, center.dx, center.dy), true);
  }

  void _select(int id, {bool focus = true}) {
    setState(() => sel = id);
    if (focus && s.autoZoom) {
      final q = cur;
      if (q != null) _focus(q);
    }
  }

  Future<void> _judge(String verdict) async {
    final q = cur;
    if (q == null || busy) return;
    setState(() => busy = true);
    try {
      final r = await s.post('/api/questions/${q['id']}/judge', {'verdict': verdict});
      if (!mounted) return;
      setState(() => hw = r);
      toast(context, verdict == 'ok' ? '已改为正确,这道题不进错题集' : '已加入错题集');
      if ((r['questions'] as List).any((x) => x['explainPending'] == true)) {
        Future.delayed(const Duration(seconds: 4), () { if (mounted) _load(keep: true); });
      }
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String get summary {
    final bad = [for (final q in qs) if (q['status'] == 'bad') '${q['label']}'];
    final doubt = qs.where((q) => q['status'] == 'doubt').length;
    // 订正后重拍:上次错、这次改对的题
    final fixed = qs.where((q) => q['fixed'] == true && q['status'] == 'ok').length;
    if (qs.isEmpty) return '这一页没有找到题目';
    if (bad.isEmpty && doubt == 0) return fixed > 0 ? '错题全改对了,真棒!' : '全对,太棒啦!';
    if (bad.isEmpty) return '${fixed > 0 ? '改对了 $fixed 道,' : '没有发现错题,'}还有 $doubt 道等你确认';
    // 具体是哪几道,看下面“要改的”那一行
    return '${fixed > 0 ? '改对了 $fixed 道,还有' : '错了'} ${bad.length} 道${fixed > 0 ? '没对' : ''}${doubt > 0 ? ',还有 $doubt 道等你确认' : ''}';
  }

  @override
  Widget build(BuildContext context) {
    final tablet = isTablet(context);
    final title = hw == null ? '批改结果' : [hw!['subject'], hw!['title']].where((e) => '$e'.isNotEmpty).join(' · ');
    // 顶栏:左边返回和标题,正中间是醒目的“上一页 / 第几页 / 下一页”,删除放在最右边,离翻页远一点,免得点错
    final bar = Container(
      height: 68,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      color: C.card,
      child: Row(children: [
        Expanded(
          child: Row(children: [
            IconButton(key: const Key('detailBack'), onPressed: () => Navigator.pop(context), icon: const Icon(Icons.arrow_back_rounded)),
            Expanded(child: Text(title.isEmpty ? '批改结果' : title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700))),
          ]),
        ),
        if (widget.ids.length > 1) Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: _pager(tablet)),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: hw != null && hw!['kind'] == 'homework'
                ? IconButton(key: const Key('detailDelete'), tooltip: '删除这一页', onPressed: _delete, icon: const Icon(Icons.delete_outline_rounded, color: C.bad))
                : null,
          ),
        ),
      ]),
    );
    Widget body;
    if (error != null && hw == null) {
      body = ErrorRetry(message: error!, onRetry: _load);
    } else if (hw == null) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      final canvas = Container(
        color: C.canvas,
        child: LayoutBuilder(builder: (_, box) {
          final first = viewport == null;
          viewport = Size(box.maxWidth, box.maxHeight);
          if (first) WidgetsBinding.instance.addPostFrameCallback((_) => _initialView());
          return Stack(children: [
            InteractiveViewer(
              transformationController: tc,
              constrained: false,
              minScale: 0.05,
              maxScale: 6,
              boundaryMargin: const EdgeInsets.all(800),
              child: SheetCanvas(hw: hw!, selected: sel, onTapQuestion: (id) => _select(id, focus: false)),
            ),
            Positioned(
              right: 12,
              bottom: 12,
              child: QCard(
                padding: const EdgeInsets.all(4),
                child: Column(children: [
                  IconButton(onPressed: () => _zoom(1.35), icon: const Icon(Icons.add_rounded)),
                  IconButton(onPressed: () => _zoom(1 / 1.35), icon: const Icon(Icons.remove_rounded)),
                  IconButton(tooltip: '看整页', onPressed: _fit, icon: const Icon(Icons.fit_screen_rounded)),
                  const SizedBox(width: 40, child: Divider(height: 8, color: C.line)),
                  // 点题目时自动放大 / 手动放大 的开关
                  InkWell(
                    key: const Key('autoZoom'),
                    borderRadius: BorderRadius.circular(10),
                    onTap: _toggleAutoZoom,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                      child: Column(children: [
                        Icon(s.autoZoom ? Icons.center_focus_strong_rounded : Icons.center_focus_weak_rounded, color: s.autoZoom ? C.accent : C.ink3),
                        const SizedBox(height: 2),
                        Text(s.autoZoom ? '自动放大' : '手动放大', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: s.autoZoom ? C.accent : C.ink3)),
                      ]),
                    ),
                  ),
                ]),
              ),
            ),
          ]);
        }),
      );
      final panel = _panel();
      body = tablet
          ? Row(children: [Expanded(child: canvas), Container(width: 440, color: C.card, child: panel)])
          : Column(children: [Expanded(flex: 5, child: canvas), Expanded(flex: 6, child: Container(color: C.card, child: panel))]);
    }
    return Scaffold(body: SafeArea(child: Column(children: [bar, const Divider(height: 1, color: C.line), Expanded(child: body)])));
  }

  Widget _chipRow(String label, Color labelColor, List items, String keyPrefix, {bool big = false}) {
    return SizedBox(
      height: big ? 62 : 54,
      child: Row(children: [
        Container(
          width: 74,
          padding: const EdgeInsets.only(left: 16),
          child: Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: labelColor, height: 1.2)),
        ),
        Expanded(
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.fromLTRB(4, 8, 16, 4), children: [
            for (final x in items)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Material(
                  color: x['id'] == sel ? statusColor(x['status']) : statusSoft(x['status']),
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    key: Key('$keyPrefix${x['index']}'),
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => _select(x['id']),
                    child: Container(
                      constraints: BoxConstraints(minWidth: big ? 54 : 44),
                      padding: EdgeInsets.symmetric(horizontal: big ? 12 : 10),
                      alignment: Alignment.center,
                      child: Text('${x['label']}', style: TextStyle(fontSize: big ? 17 : 15, fontWeight: FontWeight.w700, color: x['id'] == sel ? Colors.white : statusColor(x['status']))),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ]),
    );
  }

  Widget _panel() {
    final q = cur;
    final wrong = [for (final x in qs) if (x['status'] == 'bad' || x['status'] == 'doubt') x];
    final allOk = qs.isNotEmpty && qs.every((x) => x['status'] == 'ok' || x['status'] == 'skip');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        margin: const EdgeInsets.fromLTRB(16, 14, 16, 0),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: allOk ? C.okSoft : C.badSoft, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          Icon(allOk ? Icons.emoji_events_rounded : Icons.error_rounded, color: allOk ? C.ok : C.bad, size: 28),
          const SizedBox(width: 10),
          Expanded(child: Text(summary, key: const Key('summary'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: allOk ? C.okInk : C.badInk))),
        ]),
      ),
      // 要改的题(错的、待确认的)单独一行,挨个点着改;下面一行是全部题
      if (wrong.isNotEmpty) _chipRow('要改的\n${wrong.length} 道', C.badInk, wrong, 'w', big: true),
      _chipRow('全部\n${qs.length} 道', C.ink2, qs, 'q'),
      const SizedBox(height: 4),
      const Divider(height: 1, color: C.line),
      Expanded(
        child: q == null
            ? const EmptyHint(icon: Icons.touch_app_rounded, title: '点一道题看看')
            : SingleChildScrollView(
                key: ValueKey(q['id']),
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Tag('第 ${q['label']} 题 · ${statusText(q['status'])}', bg: statusSoft(q['status']), fg: statusColor(q['status'])),
                    const SizedBox(width: 8),
                    if (q['fixed'] == true && q['status'] == 'ok') ...[const Tag('订正后改对了', bg: C.okSoft, fg: C.okInk), const SizedBox(width: 8)],
                    if (q['crossPage'] == true) ...[const Tag('跨页题 · 已连着前后页一起看', bg: C.statBlue, fg: Color(0xff1d4fa8)), const SizedBox(width: 8)],
                    if ('${q['knowledgePoint']}'.isNotEmpty) Expanded(child: Text('${q['knowledgePoint']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: C.ink2))),
                  ]),
                  const SizedBox(height: 10),
                  if ('${q['stem']}'.isNotEmpty) StemText('${q['stem']}', size: 17),
                  if (s.url(q['figureUrl']).isNotEmpty) ...[const SizedBox(height: 10), QuestionFigure(s.url(q['figureUrl']), aiUrl: s.aiFigure ? s.url(q['figureAiUrl']) : '', aiWaiting: s.aiFigure && q['figureAiStatus'] == 'wait')],
                  // 照片里的这道题(孩子写的原样),对着看哪里写错了;点一下放大
                  if (s.url(q['cropUrl']).isNotEmpty) ...[
                    const SizedBox(height: 12),
                    const Text('照片里的这道题', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: C.ink2)),
                    const SizedBox(height: 6),
                    CropImage(s.url(q['cropUrl'])),
                  ],
                  const SizedBox(height: 12),
                  ..._byStatus(q),
                ]),
              ),
      ),
    ]);
  }

  List<Widget> _byStatus(Map q) {
    switch (q['status']) {
      case 'bad':
        return [
          Analysis(q),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: C.fill, borderRadius: BorderRadius.circular(14)),
            child: const Row(children: [
              Icon(Icons.edit_rounded, color: C.accent, size: 20),
              SizedBox(width: 8),
              Expanded(child: Text('看懂了就在纸上自己改一改。这道题已经放进错题集。', style: TextStyle(color: C.ink2, fontSize: 14))),
            ]),
          ),
          Align(alignment: Alignment.centerLeft, child: TextButton(key: const Key('judgeOk'), onPressed: busy ? null : () => _judge('ok'), child: const Text('判错了?改为正确'))),
        ];
      case 'doubt':
        return [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: C.doubtSoft, borderRadius: BorderRadius.circular(14)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.help_rounded, color: C.doubt),
              const SizedBox(width: 8),
              Expanded(child: Text('这道题我没看清,不敢乱判。${q['doubtReason'] ?? ''}', style: const TextStyle(fontSize: 16, color: C.doubtInk, height: 1.5))),
            ]),
          ),
          const SizedBox(height: 12),
          if ('${q['mine']}'.isNotEmpty) Text('我看到你写的是:${q['mine']}', style: const TextStyle(fontSize: 15, color: C.ink2)),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(border: Border.all(color: C.ok, width: 1.5), borderRadius: BorderRadius.circular(14)),
            child: Text('正确答案:${'${q['answer']}'.isNotEmpty ? q['answer'] : q['right']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: C.okInk)),
          ),
          const SizedBox(height: 14),
          const Text('对照一下,你做对了吗?', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: FilledButton(key: const Key('doubtOk'), onPressed: busy ? null : () => _judge('ok'), style: FilledButton.styleFrom(backgroundColor: C.ok), child: const Text('我做对了'))),
            const SizedBox(width: 10),
            Expanded(child: FilledButton(key: const Key('doubtBad'), onPressed: busy ? null : () => _judge('bad'), style: FilledButton.styleFrom(backgroundColor: C.bad), child: const Text('我做错了'))),
          ]),
        ];
      case 'skip':
        return [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: C.skipSoft, borderRadius: BorderRadius.circular(14)),
            child: Text('${q['skipNote']}'.isEmpty ? '这是一道开放题,没有唯一答案,不参与自动判对错。可以请爸爸妈妈或老师看一看。' : '${q['skipNote']}', style: const TextStyle(fontSize: 16, color: C.ink2, height: 1.5)),
          ),
        ];
      default:
        return [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: C.okSoft, borderRadius: BorderRadius.circular(14)),
            child: Row(children: [
              const Icon(Icons.check_circle_rounded, color: C.ok),
              const SizedBox(width: 8),
              Expanded(child: Text('${q['fixed'] == true ? '上次错了,这次改对啦!' : '做对啦,真棒!'}${'${q['mine']}'.isNotEmpty ? '\n你的答案:${q['mine']}' : ''}', style: const TextStyle(fontSize: 16, color: C.okInk, fontWeight: FontWeight.w700, height: 1.5))),
            ]),
          ),
          Align(alignment: Alignment.centerLeft, child: TextButton(key: const Key('judgeBad'), onPressed: busy ? null : () => _judge('bad'), child: const Text('其实做错了?改为错题', style: TextStyle(color: C.ink2)))),
        ];
    }
  }
}
