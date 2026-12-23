import 'dart:async';

import 'package:flutter/material.dart';

import 'detail.dart';
import 'main.dart';
import 'mistake_entry.dart';
import 'store.dart';
import 'theme.dart';

const mistakeStates = {'todo': '待攻克', 'practicing': '巩固练习中', 'mastered': '已掌握'};
(Color, Color) mistakeStateColor(String s) => switch (s) {
      'todo' => (C.badSoft, C.badInk),
      'practicing' => (C.doubtSoft, C.doubtInk),
      'mastered' => (C.okSoft, C.okInk),
      _ => (C.skipSoft, C.skip),
    };

class MistakesPage extends StatefulWidget {
  final bool active;
  final VoidCallback goPapers;
  const MistakesPage({super.key, required this.active, required this.goPapers});
  @override
  State<MistakesPage> createState() => _MistakesPageState();
}

class _MistakesPageState extends State<MistakesPage> {
  final s = Store.I;
  String subject = '', state = 'todo', cause = '', range = 'all';
  List items = [];
  Map tally = {};
  bool loading = true;
  String? error;
  int? sel;
  StreamSubscription? _sub;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = s.events.stream.listen((e) {
      if (['homework', 'mistakes', 'paper', 'child', 'reconnected'].contains(e['type'])) _load();
    });
  }

  @override
  void didUpdateWidget(MistakesPage old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _load();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (!s.authed) return;
    try {
      final r = await s.get('/api/children/${s.cid}/mistakes', q: {'subject': subject, 'state': state, 'causeType': cause, 'range': range});
      if (!mounted) return;
      setState(() {
        items = r['items'];
        tally = r['tally'];
        loading = false;
        error = null;
        if (!items.any((m) => m['id'] == sel)) sel = isTablet(context) && items.isNotEmpty ? items.first['id'] : null;
      });
    } on ApiError catch (e) {
      if (mounted) setState(() { loading = false; error = e.message; });
    }
  }

  void _set(VoidCallback f) {
    setState(() { f(); loading = true; });
    _load();
  }

  Widget _filterRow(String label, List<(String, String)> opts, String cur, ValueChanged<String> on) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          SizedBox(width: 44, child: Text(label, style: const TextStyle(fontSize: 13, color: C.ink2, fontWeight: FontWeight.w700))),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [for (final o in opts) Padding(padding: const EdgeInsets.only(right: 8), child: Pill(o.$2, selected: cur == o.$1, onTap: () => on(o.$1)))]),
            ),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final tablet = isTablet(context);
    final filters = Column(children: [
      _filterRow('状态', [('todo', '待攻克 ${tally['todo'] ?? 0}'), ('practicing', '巩固练习中 ${tally['practicing'] ?? 0}'), ('mastered', '已掌握 ${tally['mastered'] ?? 0}'), ('all', '全部')], state, (v) => _set(() => state = v)),
      _filterRow('学科', [('', '全部'), for (final x in subjects) (x, x)], subject, (v) => _set(() => subject = v)),
      _filterRow('错因', [('', '全部'), for (final x in causeTypes) (x, x)], cause, (v) => _set(() => cause = v)),
      _filterRow('时间', const [('all', '全部'), ('today', '今天'), ('7d', '近 7 天'), ('30d', '近 30 天')], range, (v) => _set(() => range = v)),
    ]);

    Widget list;
    if (error != null && items.isEmpty) {
      list = ErrorRetry(message: error!, onRetry: _load);
    } else if (loading && items.isEmpty) {
      list = const Center(child: CircularProgressIndicator());
    } else if (items.isEmpty) {
      final filtered = subject.isNotEmpty || cause.isNotEmpty || range != 'all' || state != 'todo';
      list = filtered
          ? EmptyHint(icon: Icons.filter_alt_off_rounded, title: '没有符合条件的错题', sub: '换个筛选条件看看', action: OutlinedButton(onPressed: () => _set(() { subject = ''; cause = ''; range = 'all'; state = 'todo'; }), child: const Text('清除筛选')))
          : const EmptyHint(icon: Icons.emoji_events_rounded, title: '待攻克的错题清零啦!', sub: '拍照检查作业后,做错的题会自动收到这里;书上、卷子上的错题可以点右上角“拍错题”自己录入');
    } else {
      list = GridView.builder(
        padding: const EdgeInsets.only(bottom: 20, top: 4),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: tablet ? 2 : 1, mainAxisSpacing: 12, crossAxisSpacing: 12, mainAxisExtent: 168),
        itemCount: items.length,
        itemBuilder: (_, i) => _card(items[i]),
      );
    }

    final left = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(children: [
          const Text('错题集', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
          const Spacer(),
          // 书上、卷子上做错的题(没拍照检查过的)也能自己拍下来,框出来录入
          FilledButton.icon(
            key: const Key('addMistake'),
            onPressed: () async {
              await openMistakeEntry(context);
              _load();
            },
            icon: const Icon(Icons.add_a_photo_rounded),
            label: const Text('拍错题'),
          ),
        ]),
      ),
      filters,
      Expanded(child: list),
    ]);
    final selected = items.cast<Map?>().firstWhere((m) => m!['id'] == sel, orElse: () => null);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 0, 0),
      child: tablet
          ? Row(children: [
              Expanded(child: Padding(padding: const EdgeInsets.only(right: 16), child: left)),
              Container(
                width: 420,
                decoration: const BoxDecoration(color: C.card, border: Border(left: BorderSide(color: C.line))),
                child: selected == null ? const EmptyHint(icon: Icons.menu_book_rounded, title: '点一道错题看详情') : MistakeDetail(key: ValueKey(selected['id']), m: selected, onChanged: _load, goPapers: widget.goPapers),
              ),
            ])
          : Padding(padding: const EdgeInsets.only(right: 20), child: left),
    );
  }

  Widget _card(Map m) {
    final q = m['question'] as Map;
    final sc = mistakeStateColor(m['state']);
    final on = m['id'] == sel;
    return QCard(
      border: Border.all(color: on ? C.accent : Colors.transparent, width: 2),
      padding: const EdgeInsets.all(14),
      onTap: () {
        if (isTablet(context)) {
          setState(() => sel = m['id']);
        } else {
          Navigator.push(context, MaterialPageRoute(builder: (_) => Scaffold(appBar: AppBar(title: const Text('错题详情')), body: MistakeDetail(m: m, onChanged: () { _load(); Navigator.pop(context); }, goPapers: widget.goPapers))));
        }
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Tag.subject(m['subject']),
          const SizedBox(width: 6),
          Tag(mistakeStates[m['state']] ?? '', bg: sc.$1, fg: sc.$2),
          if (m['source'] == 'variant') ...[const SizedBox(width: 6), const VariantTag()],
          const Spacer(),
          Text('${m['dayLabel']}', style: const TextStyle(fontSize: 12, color: C.ink3)),
        ]),
        const SizedBox(height: 8),
        Expanded(child: Text('${q['stem']}', maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, height: 1.45, fontFamily: 'serif'))),
        Row(children: [
          const Icon(Icons.lightbulb_rounded, size: 15, color: C.doubt),
          const SizedBox(width: 4),
          Expanded(child: Text('${m['causeType']} · ${q['knowledgePoint']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: C.ink2))),
        ]),
      ]),
    );
  }
}

class MistakeDetail extends StatefulWidget {
  final Map m;
  final VoidCallback onChanged;
  final VoidCallback goPapers;
  const MistakeDetail({super.key, required this.m, required this.onChanged, required this.goPapers});
  @override
  State<MistakeDetail> createState() => _MistakeDetailState();
}

class _MistakeDetailState extends State<MistakeDetail> {

  Future<void> _act(String action, String okMsg) async {
    try {
      await Store.I.post('/api/mistakes/${widget.m['id']}/$action');
      if (!mounted) return;
      toast(context, okMsg);
      widget.onChanged();
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  Future<void> _remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('移除这道错题?'),
        content: const Text('移除后它不会再出现在错题集和练习卷里。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('先留着')),
          FilledButton(key: const Key('confirmRemove'), style: FilledButton.styleFrom(backgroundColor: C.bad), onPressed: () => Navigator.pop(ctx, true), child: const Text('移除')),
        ],
      ),
    );
    if (ok == true) _act('remove', '已移除');
  }

  Widget _card(String title, String? hint, Widget child) => Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        decoration: BoxDecoration(color: C.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: C.line, width: 1.5)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: C.ink2)),
            if (hint != null) ...[const SizedBox(width: 8), Text(hint, style: const TextStyle(fontSize: 12, color: C.ink3))],
          ]),
          const SizedBox(height: 8),
          child,
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final m = widget.m, q = m['question'] as Map;
    final sc = mistakeStateColor(m['state']);
    final log = (m['log'] as List?) ?? [];
    final crop = Store.I.url(q['cropUrl']);
    return ListView(padding: const EdgeInsets.all(18), children: [
      Row(children: [
        Tag.subject(m['subject']),
        const SizedBox(width: 6),
        Tag(mistakeStates[m['state']] ?? '', bg: sc.$1, fg: sc.$2),
        if (m['source'] == 'variant') ...[const SizedBox(width: 6), const VariantTag()],
        const SizedBox(width: 8),
        Expanded(child: Text('${m['dayLabel']} · ${m['homeworkTitle']}', maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: const TextStyle(fontSize: 12, color: C.ink3))),
      ]),
      // 巩固卷里做错的变式题:说清楚来源,把原题也摆出来对照
      if (m['source'] == 'variant') ...[
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xfff1ecff), borderRadius: BorderRadius.circular(14), border: Border.all(color: const Color(0xffcbbdf3))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('这是巩固卷${m['paperId'] == null ? '' : ' ${m['paperId']} '}里的变式题,做错了', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Color(0xff5a3fa8))),
            if ('${m['originStem'] ?? ''}'.isNotEmpty) ...[
              const SizedBox(height: 6),
              const Text('它是这道原错题的变式:', style: TextStyle(fontSize: 13, color: C.ink2)),
              const SizedBox(height: 2),
              StemText('${m['originStem']}', size: 15),
            ],
          ]),
        ),
      ],
      const SizedBox(height: 12),
      // 两张卡片:整理后的题目、我写的原图,都完整显示;原图点一下可以放大
      _card('整理后的题目', null, Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        StemText('${q['stem']}', key: const Key('stemCard')),
        if (Store.I.url(q['figureUrl']).isNotEmpty) ...[const SizedBox(height: 10), QuestionFigure(Store.I.url(q['figureUrl']), aiUrl: Store.I.aiFigure ? Store.I.url(q['figureAiUrl']) : '', aiWaiting: Store.I.aiFigure && q['figureAiStatus'] == 'wait')],
      ])),
      if (crop.isNotEmpty) ...[
        const SizedBox(height: 10),
        _card(
          '我写的原图',
          '点图片可以放大',
          CropImage(crop),
        ),
      ],
      const SizedBox(height: 14),
      Analysis(q),
      if (log.isNotEmpty) ...[
        const SizedBox(height: 18),
        const Text('练习记录', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: C.ink2)),
        const SizedBox(height: 6),
        for (final l in log.reversed)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 64, child: Text('${l['d']}', style: const TextStyle(fontSize: 13, color: C.ink3))),
              Expanded(child: Text('${l['t']}', style: const TextStyle(fontSize: 14, color: C.ink2))),
            ]),
          ),
      ],
      const SizedBox(height: 18),
      Wrap(spacing: 10, runSpacing: 10, children: [
        if (m['state'] == 'practicing') FilledButton.icon(onPressed: widget.goPapers, icon: const Icon(Icons.description_rounded), label: const Text('去练习卷页回传')),
        if (m['state'] == 'mastered') OutlinedButton.icon(key: const Key('resetMistake'), onPressed: () => _act('reset', '已重置为待攻克'), icon: const Icon(Icons.restart_alt_rounded), label: const Text('重置为待攻克')),
        OutlinedButton.icon(
          key: const Key('removeMistake'),
          onPressed: _remove,
          style: OutlinedButton.styleFrom(foregroundColor: C.bad, side: const BorderSide(color: C.bad, width: 1.5)),
          icon: const Icon(Icons.delete_outline_rounded),
          label: const Text('移除'),
        ),
      ]),
    ]);
  }
}


/// 巩固卷里做错的变式题,在错题集里醒目标出来
class VariantTag extends StatelessWidget {
  const VariantTag({super.key});
  @override
  Widget build(BuildContext context) => const Tag('变式题', bg: Color(0xffe9e1ff), fg: Color(0xff5a3fa8));
}
