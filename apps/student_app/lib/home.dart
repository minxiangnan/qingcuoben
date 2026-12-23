import 'dart:async';
import 'dart:math' as math;
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import 'camera.dart';
import 'detail.dart';
import 'grading.dart';
import 'main.dart';
import 'store.dart';
import 'theme.dart';

String ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
const _wk = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
String hm(String? iso) {
  if (iso == null) return '';
  final d = DateTime.tryParse(iso);
  return d == null ? '' : '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

class HomePage extends StatefulWidget {
  final bool active;
  const HomePage({super.key, required this.active});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final s = Store.I;
  DateTime day = DateTime.now();
  List todos = []; // 这天要做的全部作业项(所有清单合起来)
  List lists = []; // 这天要做的清单:这天布置的 + 之前布置、还没到交作业日的(如周末作业)
  Map dayInfo = {}; // 这天上不上学:school / dayNote
  List hws = [];
  Map? stats;
  bool loading = true;
  String? error;
  StreamSubscription? _sub;
  Timer? _debounce;
  Timer? _poll;
  bool _detailOpen = false;

  bool get isToday => ymd(day) == ymd(DateTime.now());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _sub = s.events.stream.listen((e) {
      if (['homework', 'todos', 'queue', 'reconnected', 'child', 'mistakes'].contains(e['type'])) {
        _debounce?.cancel();
        _debounce = Timer(const Duration(milliseconds: 250), _load);
      }
    });
    s.addListener(_onStore);
    // 兜底轮询:有批改中的照片而推送断了时,也能看到结果
    _poll = Timer.periodic(const Duration(seconds: 6), (_) {
      if (hws.any((h) => h['stage'] == 'grade' || h['stage'] == 'up')) _load();
    });
  }

  void _onStore() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!isToday && hws.isEmpty) day = DateTime.now();
      _load();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sub?.cancel();
    _debounce?.cancel();
    _poll?.cancel();
    s.removeListener(_onStore);
    super.dispose();
  }

  Future<void> _load() async {
    if (!s.authed) return;
    final d = ymd(day);
    try {
      final r = await Future.wait([
        s.get('/api/children/${s.cid}/todos', q: {'day': d}),
        s.get('/api/children/${s.cid}/homeworks', q: {'day': d}),
        s.get('/api/children/${s.cid}/stats', q: {'day': d}),
      ]);
      if (!mounted || d != ymd(day)) return;
      setState(() {
        lists = (r[0]['lists'] as List?) ?? [if ((r[0]['items'] as List).isNotEmpty) {'items': r[0]['items'], 'meta': r[0]['meta'], 'isToday': true, 'title': ''}];
        todos = [for (final l in lists) ...l['items']];
        dayInfo = {'school': r[0]['school'] ?? true, 'dayNote': r[0]['dayNote'] ?? ''};
        hws = r[1]['items'];
        stats = r[2];
        loading = false;
        error = null;
      });
      _maybeAutoOpen();
    } on ApiError catch (e) {
      if (mounted) setState(() { loading = false; error = e.message; });
    }
  }

  /// 同一批全部完成后,自动打开该批第一张的批改结果
  void _maybeAutoOpen() {
    final b = s.watchBatch;
    if (b == null || !widget.active || _detailOpen) return;
    if (s.queue.any((q) => q.batchId == b)) return;
    final mine = hws.where((h) => h['batchId'] == b).toList();
    if (mine.isEmpty || mine.any((h) => h['stage'] == 'grade' || h['stage'] == 'up')) return;
    s.watchBatch = null;
    final pageNo = s.watchPageNo;
    s.watchPageNo = null;
    final done = mine.where((h) => h['stage'] == 'done').toList();
    if (done.isEmpty) return;
    // 重拍某一页时打开的是那一页
    final redo = pageNo == null ? null : done.where((h) => h['pageNo'] == pageNo).lastOrNull;
    if (pageNo != null && redo == null) return; // 重拍的那页还是没看清,留在首页让他再拍
    _open((redo ?? done.first)['id']);
  }

  Future<void> _open(int id) async {
    // 在同一份作业(同一次连拍)的几页之间翻
    final h = hws.cast<Map?>().firstWhere((h) => h!['id'] == id, orElse: () => null);
    final b = '${h?['batchId'] ?? ''}';
    final same = b.isEmpty ? [h] : (hws.where((x) => '${x['batchId']}' == b).toList()..sort((x, y) => (x['pageNo'] as int).compareTo(y['pageNo'] as int)));
    final ids = [for (final x in same) if (x != null && x['stage'] == 'done') x['id'] as int];
    if (ids.isEmpty) return;
    _detailOpen = true;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => DetailPage(ids: ids, index: ids.indexOf(id).clamp(0, ids.length - 1), onePaper: true)));
    _detailOpen = false;
    _load();
  }

  static const _wkShort = ['一', '二', '三', '四', '五', '六', '日'];

  /// 交作业那天怎么说:明天交 / 周一(12月7日)交 / 12月20日交(从正在看的这天算)
  String _dueText(DateTime due) {
    final base = DateTime(day.year, day.month, day.day);
    final n = DateTime(due.year, due.month, due.day).difference(base).inDays;
    if (n == 1) return '明天交';
    if (n <= 7) return '周${_wkShort[due.weekday - 1]}(${due.month}月${due.day}日)交';
    return '${due.month}月${due.day}日交';
  }

  String _bannerSub(Map kid) {
    final left = todos.where((t) => t['done'] != true).length;
    final note = '${dayInfo['dayNote'] ?? ''}';
    if (dayInfo['school'] == false) {
      final why = note.isEmpty || note == '周末' ? '' : '$note,';
      if (todos.isEmpty) return isToday ? '${why}今天不上学,写了作业也可以拍照检查' : '$why这一天不上学';
      return left > 0 ? '$why今天不上学,还有 $left 项作业没做' : '$why作业都做完啦,好好玩吧';
    }
    if (note == '调休上课') return isToday ? '今天调休要上学,先看看有哪些作业' : '这天调休上学';
    return isToday ? '${kid['name']},先看看今天有哪些作业吧' : '这是${day.month}月${day.day}日的作业';
  }

  /// 一份作业清单:标题行(周末作业 · 周一交 · 还有 2 天),再按学科列出每一项
  List<Widget> _listSection(Map l) {
    final items = l['items'] as List;
    final groups = <String, List>{};
    for (final t in items) {
      (groups[t['subject']] ??= []).add(t);
    }
    final due = DateTime.tryParse('${l['dueDay'] ?? ''}');
    final assigned = DateTime.tryParse('${l['assignedDay'] ?? ''}');
    final title = '${l['title'] ?? ''}';
    final base = DateTime(day.year, day.month, day.day);
    final daysLeft = due == null ? 0 : DateTime(due.year, due.month, due.day).difference(base).inDays;
    // 只有“今天布置、明天交”的普通清单不加标题行,和以前一样
    final plain = l['isToday'] == true && title.isEmpty && daysLeft <= 1 && lists.length == 1;
    final meta = l['meta'] as Map?;
    final allDone = items.every((t) => t['done'] == true);
    return [
      if (!plain)
        Container(
          margin: const EdgeInsets.only(top: 14),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(color: title.isNotEmpty ? C.sunSoft : C.fill, borderRadius: BorderRadius.circular(14)),
          child: Row(children: [
            Icon(title.isNotEmpty ? Icons.wb_sunny_rounded : Icons.event_note_rounded, size: 22, color: title.isNotEmpty ? C.sunInk : C.ink2),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text([if (title.isNotEmpty) title else '作业', if (due != null) _dueText(due)].join(' · '), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: C.ink)),
                if (assigned != null && l['isToday'] != true)
                  Text('${assigned.month}月${assigned.day}日布置', style: const TextStyle(fontSize: 12, color: C.ink2)),
              ]),
            ),
            if (due != null && daysLeft > 1 && !allDone)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                child: Text('还有 $daysLeft 天', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: C.ink2)),
              )
            else if (allDone)
              const Icon(Icons.check_circle_rounded, color: C.ok, size: 22),
          ]),
        ),
      for (final sub in subjects)
        if (groups[sub] != null) ...[
          Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 4),
            child: Row(children: [
              Tag.subject(sub),
              const SizedBox(width: 8),
              Text('${groups[sub]!.where((t) => t['done'] == true).length} / ${groups[sub]!.length}', style: const TextStyle(fontSize: 13, color: C.ink2)),
            ]),
          ),
          for (final t in groups[sub]!)
            InkWell(
              key: Key('todo${t['id']}'),
              borderRadius: BorderRadius.circular(12),
              onTap: () => _toggle(t),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(children: [
                  Icon(t['done'] ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, size: 28, color: t['done'] ? C.ok : C.ink3),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text('${t['text']}',
                        style: TextStyle(fontSize: 17, color: t['done'] ? C.ink3 : C.ink, decoration: t['done'] ? TextDecoration.lineThrough : null, decorationColor: C.ink3)),
                  ),
                ]),
              ),
            ),
        ],
      if (meta != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text('${meta['publishedBy']} ${hm(meta['publishedAt'])} 布置', style: const TextStyle(fontSize: 12, color: C.ink3)),
        ),
    ];
  }

  Future<void> _toggle(Map t) async {
    final v = !(t['done'] as bool);
    setState(() => t['done'] = v);
    try {
      await s.patch('/api/todos/${t['id']}', {'done': v});
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => t['done'] = !v);
      toast(context, e.message);
    }
  }

  Future<void> _camera({Map? redo}) async {
    final ok = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => CameraPage(redo: redo)));
    if (ok == true && mounted) {
      toast(context, '已提交,批改好了会自动打开');
      _load();
    }
  }

  /// “没看清”的页:同一张照片再批一遍也还是看不清,引导他重拍这一页。
  Future<void> _unreadable(Map h, int n) async {
    final act = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('第 $n 页没看清'),
        content: Text('${h['error'] ?? ''}'.isEmpty ? '照片上的字看不清,重拍一张就好。' : '${h['error']}\n\n重拍一张就好,会自动换掉这一页。', style: const TextStyle(fontSize: 16, height: 1.5)),
        actions: [
          TextButton(key: const Key('unreadableDelete'), onPressed: () => Navigator.pop(ctx, 'delete'), child: const Text('不要这页了', style: TextStyle(color: C.bad))),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('等会儿')),
          FilledButton.icon(key: const Key('unreadableRedo'), onPressed: () => Navigator.pop(ctx, 'redo'), icon: const Icon(Icons.photo_camera_rounded), label: const Text('重拍这一页')),
        ],
      ),
    );
    if (!mounted) return;
    if (act == 'redo') {
      await _camera(redo: h);
    } else if (act == 'delete') {
      try {
        await s.delete('/api/homeworks/${h['id']}');
        _load();
      } on ApiError catch (e) {
        if (mounted) toast(context, e.message);
      }
    }
  }

  void _shift(int n) {
    final d = day.add(Duration(days: n));
    if (d.isAfter(DateTime.now())) return;
    setState(() { day = d; loading = true; });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final kid = s.child;
    if (kid == null) return const SizedBox();
    if (error != null && todos.isEmpty && hws.isEmpty) return ErrorRetry(message: error!, onRetry: () { setState(() => loading = true); _load(); });
    final left = _todoColumn(kid);
    final right = _rightColumn();
    if (isTablet(context)) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 10, child: left),
          const SizedBox(width: 20),
          Expanded(flex: 11, child: right),
        ]),
      );
    }
    return ListView(padding: const EdgeInsets.all(16), children: [left, const SizedBox(height: 16), right]);
  }

  // ---------- 左:日期横幅 + 作业清单 ----------
  Widget _todoColumn(Map kid) {
    final done = todos.where((t) => t['done'] == true).length;
    final total = todos.length;
    final banner = Container(
      decoration: BoxDecoration(color: C.accent, borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: Stack(children: [
        Positioned(right: -30, top: -40, child: Container(width: 130, height: 130, decoration: const BoxDecoration(color: C.sun, shape: BoxShape.circle))),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 14, 16, 14),
          child: Row(children: [
            IconButton(key: const Key('prevDay'), onPressed: () => _shift(-1), icon: const Icon(Icons.chevron_left_rounded, color: Colors.white, size: 30)),
            Flexible(
              fit: isToday ? FlexFit.tight : FlexFit.loose,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${day.month}月${day.day}日 ${_wk[day.weekday - 1]}${isToday ? ' · 今天' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(_bannerSub(kid), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xffd9f3e8), fontSize: 14)),
              ]),
            ),
            if (!isToday) ...[
              // 放在日期和右箭头之间的正中,离“后一天”箭头远一点,免得点错
              Expanded(
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown, // 手机上横幅窄,按钮缩小也不溢出
                    child: FilledButton.icon(
                      key: const Key('backToday'),
                      onPressed: () {
                        setState(() {
                          day = DateTime.now();
                          loading = true;
                        });
                        _load();
                      },
                      style: FilledButton.styleFrom(
                        foregroundColor: C.accentInk,
                        backgroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        shape: const StadiumBorder(),
                        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                      ),
                      icon: const Icon(Icons.today_rounded, size: 18),
                      label: const Text('回到今天'),
                    ),
                  ),
                ),
              ),
              IconButton(key: const Key('nextDay'), onPressed: () => _shift(1), icon: const Icon(Icons.chevron_right_rounded, color: C.ink, size: 30)),
            ],
          ]),
        ),
      ]),
    );

    Widget body;
    if (loading && todos.isEmpty) {
      body = const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()));
    } else if (todos.isEmpty) {
      final off = dayInfo['school'] == false;
      body = EmptyHint(
        icon: off ? Icons.beach_access_rounded : Icons.event_available_rounded,
        title: off ? (isToday ? '今天不上学,没有要做的作业' : '这一天不上学,没有作业') : (isToday ? '今天还没有布置作业' : '这一天没有布置作业'),
        sub: isToday ? (off ? '写了作业照样可以拍照检查;想多练练可以去“练习卷”' : '请爸爸妈妈在“我的 → 家长”里布置,或者直接拍照检查') : null,
      );
    } else {
      body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Text('已完成 $done / $total', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: C.ink2)),
          const SizedBox(width: 12),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: total == 0 ? 0 : done / total, minHeight: 8, backgroundColor: C.line, color: C.ok),
            ),
          ),
        ]),
        if (done == total)
          Container(
            margin: const EdgeInsets.only(top: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: C.okSoft, borderRadius: BorderRadius.circular(14)),
            child: Row(children: [
              const Icon(Icons.celebration_rounded, color: C.ok),
              const SizedBox(width: 8),
              Expanded(child: Text(isToday ? '今天的作业全部完成啦,真棒!记得拍照检查一遍。' : '这一天的作业全部完成啦!', style: const TextStyle(color: C.okInk, fontWeight: FontWeight.w700))),
            ]),
          ),
        for (final l in lists) ..._listSection(l),
      ]);
    }
    final list = QCard(radius: 20, padding: const EdgeInsets.all(18), child: body);
    if (!isTablet(context)) return Column(children: [banner, const SizedBox(height: 16), list]);
    return Column(children: [
      banner,
      const SizedBox(height: 16),
      Expanded(child: SingleChildScrollView(padding: const EdgeInsets.only(bottom: 20), child: list)),
    ]);
  }

  // ---------- 右:拍照入口、统计、当天拍的作业 ----------
  Widget _rightColumn() {
    final pending = s.queue.where((q) => q.kind == 'homework' && q.childId == s.cid && ymd(q.at) == ymd(day)).toList();
    // 正在重拍顶替的“没看清”页先藏起来,只显示新拍的那张
    final hws = this.hws.where((h) => !pending.any((q) => q.replaces == h['id'])).toList();
    bool busy(dynamic h) => h['stage'] == 'grade' || h['stage'] == 'up';
    final working = hws.where(busy).length + pending.length;
    // 进度按“一批”算:这一批还有页没好,整批的页都算进总数
    final active = {for (final h in hws) if (busy(h)) '${h['batchId']}', for (final q in pending) q.batchId};
    final inBatch = hws.where((h) => active.contains('${h['batchId']}')).toList();
    final batchTotal = inBatch.length + pending.length;
    final batchDone = inBatch.where((h) => !busy(h)).length;
    final papers = _papers(hws, pending);
    final children = <Widget>[
      if (isToday)
        Material(
          color: C.accent,
          borderRadius: BorderRadius.circular(20),
          child: InkWell(
            key: const Key('openCamera'),
            borderRadius: BorderRadius.circular(20),
            onTap: _camera,
            child: Container(
              constraints: const BoxConstraints(minHeight: 112),
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: Row(children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                  child: const Icon(Icons.photo_camera_rounded, color: C.accent, size: 34),
                ),
                const SizedBox(width: 18),
                const Expanded(
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('拍照检查作业', style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w700)),
                    SizedBox(height: 2),
                    Text('写完了就拍一拍,可以连着拍好几页', style: TextStyle(color: Color(0xffd9f3e8), fontSize: 14)),
                  ]),
                ),
                const Icon(Icons.chevron_right_rounded, color: Colors.white, size: 32),
              ]),
            ),
          ),
        ),
      if (working > 0) GradingCard(total: batchTotal, done: batchDone, uploading: pending.length),
      Row(children: [
        Expanded(child: _stat('批改题数', '${stats?['graded'] ?? 0}', C.statBlue, const Color(0xff1d4fa8))),
        const SizedBox(width: 10),
        Expanded(child: _stat('正确率', stats?['accuracy'] == null ? '—' : '${stats!['accuracy']}%', C.statGreen, const Color(0xff226b43))),
        const SizedBox(width: 10),
        Expanded(child: _stat('待攻克', '${stats?['todoMistakes'] ?? 0}', C.statRed, const Color(0xffb23a2f))),
      ]),
      Text(isToday ? '今天拍的作业' : '这一天拍的作业', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      if (hws.isEmpty && pending.isEmpty)
        QCard(
          child: EmptyHint(icon: Icons.photo_library_rounded, title: isToday ? '还没有拍作业' : '这一天没有拍作业', sub: isToday ? '写完作业后点上面的绿色按钮' : null),
        )
      else
        // 一次连拍是一份作业,一份一张卡片;还在上传、批改的排最前面,不用往下翻就能看到进度
        LayoutBuilder(builder: (_, box) {
          // 缩略图宽度按这一栏的宽度算:两份两页的作业正好能并排放下
          final pw = (((box.maxWidth - 12) / 2 - 32) / 2).floorToDouble().clamp(90.0, 130.0);
          return Wrap(spacing: 12, runSpacing: 12, children: [
            for (final g in papers) if (g.busy) _paperCard(g, pw, box.maxWidth),
            for (final g in papers) if (!g.busy) _paperCard(g, pw, box.maxWidth),
          ]);
        }),
    ];
    final col = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final w in children) Padding(padding: const EdgeInsets.only(bottom: 14), child: w),
    ]);
    return isTablet(context) ? SingleChildScrollView(padding: const EdgeInsets.only(bottom: 20), child: col) : col;
  }

  Widget _stat(String label, String value, Color bg, Color fg) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(fontSize: 12, color: C.ink2)),
          Text(value, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: fg)),
        ]),
      );

  /// 按“份”归拢:同一次连拍(同一个 batchId)的页是一份,按页码排好。
  List<_Paper> _papers(List hws, List<Shot> pending) {
    final map = <String, _Paper>{};
    for (final h in hws) {
      final b = '${h['batchId'] ?? ''}';
      (map[b.isEmpty ? 'h${h['id']}' : b] ??= _Paper()).pages.add(_PageItem(hw: h as Map));
    }
    for (final q in pending) {
      (map[q.batchId.isEmpty ? 's${q.clientId}' : q.batchId] ??= _Paper()).pages.add(_PageItem(shot: q));
    }
    for (final g in map.values) {
      g.pages.sort((a, b) => a.pageNo.compareTo(b.pageNo));
    }
    return map.values.toList();
  }

  Future<void> _deletePaper(_Paper g) async {
    final n = g.pages.length;
    final bad = g.pages.where((p) => p.hw?['stage'] == 'done').fold<int>(0, (a, p) => a + ((p.hw!['counts']['bad'] ?? 0) as int));
    final ok = await confirmDelete(
      context,
      n > 1 ? '删掉这份作业(共 $n 页)?' : '删掉这页作业?',
      g.done.isEmpty ? '照片会被删掉。' : '${n > 1 ? '这 $n 页' : '这一页'}的批改结果${bad > 0 ? '和它带来的 $bad 道错题' : ''}会一起删掉,删了就找不回来了。',
    );
    if (!ok) return;
    try {
      for (final p in g.pages) {
        if (p.hw != null) await s.delete('/api/homeworks/${p.hw!['id']}');
        if (p.shot != null) await s.dropShot(p.shot!);
      }
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message);
    }
    _load();
  }

  Future<void> _tapPage(_PageItem p) async {
    final q = p.shot;
    if (q != null) {
      if (q.state == 'failed') s.retryShot(q);
      return;
    }
    final h = p.hw!;
    if (h['stage'] == 'fail' && h['unreadable'] == true) {
      _unreadable(h, p.pageNo);
    } else if (h['stage'] == 'fail') {
      try {
        await s.post('/api/homeworks/${h['id']}/retry');
        _load();
      } on ApiError catch (e) {
        if (mounted) toast(context, e.message);
      }
    } else if (h['stage'] == 'done') {
      _open(h['id']);
    } else {
      toast(context, '还在批改,好了会自动打开');
    }
  }

  /// 一份作业一张卡片:这一份的每一页都摆出来(一行放不下就折到下一行,不收起成“+N”),
  /// 每页上画题框、标页码;哪页没看清、还在批改就标在哪页上。点哪页就从哪页打开,长按删整份。
  Widget _paperCard(_Paper g, double pageW, double maxW) {
    final n = g.pages.length;
    final pw = n == 1 ? (pageW * 1.25).roundToDouble() : pageW;
    // 卡片里一行能放几页(卡片内边距 8、边框 1、页和页之间 6)
    final perRow = math.max(1, math.min(n, ((maxW - 18 + 6) / (pw + 6)).floor()));
    final rowW = perRow * pw + (perRow - 1) * 6;
    final first = g.pages.first.hw;
    final iw = (first?['width'] as num?) ?? 0, ih = (first?['height'] as num?) ?? 0;
    final ph = iw > 0 && ih > 0 ? (pw * ih / iw).clamp(pw * 0.7, pw * 1.5).toDouble() : pw * 1.3;
    final anyFail = g.pages.any((p) => p.failed);
    int sum(String k) => g.done.fold<int>(0, (a, p) => a + ((p.hw!['counts'][k] ?? 0) as int));
    final subjects = {for (final p in g.done) '${p.hw!['subject']}'}..remove('');
    final title = g.done.map((p) => '${p.hw!['title']}').firstWhere((t) => t.isNotEmpty, orElse: () => '');
    final at = first != null ? hm(first['createdAt']) : '${g.pages.first.shot!.at.hour.toString().padLeft(2, '0')}:${g.pages.first.shot!.at.minute.toString().padLeft(2, '0')}';
    return Material(
      color: C.card,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        key: Key('paper${first?['id'] ?? g.pages.first.shot!.clientId}'),
        borderRadius: BorderRadius.circular(16),
        onLongPress: g.busy ? null : () => _deletePaper(g),
        child: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: anyFail ? C.bad : C.stroke, width: anyFail ? 2 : 1)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
              width: rowW,
              child: Wrap(spacing: 6, runSpacing: 6, children: [for (final p in g.pages) _pageThumb(p, pw, ph)]),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: rowW,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text(at, style: const TextStyle(fontSize: 13, color: C.ink2)),
                  if (n > 1)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(color: C.accentSoft, borderRadius: BorderRadius.circular(8)),
                      child: Text('共 $n 页', style: const TextStyle(fontSize: 12, color: C.accentInk, fontWeight: FontWeight.w700)),
                    ),
                  if (g.busy)
                    Text(g.pages.any((p) => p.shot != null) ? '上传中' : '批改中 ${g.done.length}/$n', style: const TextStyle(fontSize: 13, color: C.ink2, fontWeight: FontWeight.w700))
                  else if (g.done.isNotEmpty) ...[
                    Text('对 ${sum('ok')}', style: const TextStyle(fontSize: 13, color: C.okInk, fontWeight: FontWeight.w500)),
                    Text('错 ${sum('bad')}', style: const TextStyle(fontSize: 13, color: C.badInk, fontWeight: FontWeight.w700)),
                    if (sum('fixed') > 0) Text('改对 ${sum('fixed')}', style: const TextStyle(fontSize: 13, color: C.okInk, fontWeight: FontWeight.w700)),
                    if (sum('doubt') > 0) Text('存疑 ${sum('doubt')}', style: const TextStyle(fontSize: 13, color: C.doubtInk, fontWeight: FontWeight.w500)),
                  ],
                ]),
                if (subjects.isNotEmpty || title.isNotEmpty)
                  Text([subjects.join('、'), title].where((e) => e.isNotEmpty).join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: C.ink3)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _pageThumb(_PageItem p, double w, double h) {
    final hw = p.hw, q = p.shot;
    final stage = hw?['stage'];
    final unreadable = hw?['unreadable'] == true;
    return GestureDetector(
      key: Key(hw != null ? 'hw${hw['id']}' : 'shot${q!.clientId}'),
      onTap: () => _tapPage(p),
      child: Container(
        width: w,
        height: h,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: C.canvas, borderRadius: BorderRadius.circular(10), border: Border.all(color: C.line)),
        child: Stack(fit: StackFit.expand, children: [
          if (q != null)
            Image.file(File(q.path), fit: BoxFit.cover, cacheWidth: 300)
          else if ('${hw!['thumbUrl']}'.isNotEmpty)
            LayoutBuilder(
              builder: (_, box) => Stack(fit: StackFit.expand, children: [
                CachedNetworkImage(imageUrl: s.url(hw['thumbUrl']), fit: BoxFit.fill, fadeInDuration: const Duration(milliseconds: 200), errorWidget: (_, _, _) => const Icon(Icons.image_rounded, color: C.ink3)),
                if (stage == 'done')
                  for (final qq in hw['questions'] as List)
                    Positioned(
                      left: qq['rect']['x'] * box.maxWidth,
                      top: qq['rect']['y'] * box.maxHeight,
                      width: qq['rect']['w'] * box.maxWidth,
                      height: qq['rect']['h'] * box.maxHeight,
                      child: Container(
                        decoration: BoxDecoration(
                          border: Border.all(color: statusColor(qq['status']), width: qq['status'] == 'bad' ? 2 : 1),
                          borderRadius: BorderRadius.circular(2),
                          color: qq['status'] == 'bad' ? const Color(0x22c8483c) : null,
                        ),
                      ),
                    ),
              ]),
            ),
          // 页码
          Positioned(
            left: 5,
            top: 5,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(color: const Color(0xcc1f2a37), borderRadius: BorderRadius.circular(9)),
              child: Text('第${p.pageNo}页', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
            ),
          ),
          if (q != null && q.state != 'failed') ScanOverlay(label: q.state == 'uploading' ? '上传中' : '等待上传', icon: Icons.cloud_upload_rounded),
          if (stage == 'grade' || stage == 'up') const ScanOverlay(),
          if (p.failed)
            Container(
              color: const Color(0xd9c8483c),
              alignment: Alignment.center,
              padding: const EdgeInsets.all(6),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(unreadable ? Icons.photo_camera_rounded : Icons.refresh_rounded, color: Colors.white, size: 26),
                const SizedBox(height: 4),
                Text(q != null ? '上传没成功' : (unreadable ? '没看清' : '没成功'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14)),
                Text(unreadable ? '点一下重拍' : '点一下重试', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 11)),
              ]),
            ),
        ]),
      ),
    );
  }
}

/// 一份作业里的一页:已经传到服务器的(hw),或者还在本机排队上传的(shot)。
class _PageItem {
  final Map? hw;
  final Shot? shot;
  _PageItem({this.hw, this.shot});
  int get pageNo => (hw?['pageNo'] as int?) ?? shot?.pageNo ?? 1;
  bool get failed => shot?.state == 'failed' || hw?['stage'] == 'fail';
}

/// 一份作业 = 同一次连拍的几页。
class _Paper {
  final pages = <_PageItem>[];
  bool get busy => pages.any((p) => (p.shot != null && p.shot!.state != 'failed') || p.hw?['stage'] == 'grade' || p.hw?['stage'] == 'up');
  List<_PageItem> get done => pages.where((p) => p.hw?['stage'] == 'done').toList();
}
