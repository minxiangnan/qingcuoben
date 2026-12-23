import 'package:flutter/material.dart';

import 'home.dart' show ymd;
import 'store.dart';
import 'theme.dart';

/// 家长:上学日历。法定节假日和调休已按国家安排标好;学校另有安排时(运动会放假、补课等)
/// 点一下那天在“上学 / 放假”之间切换,再点一下恢复。布置作业时按这里自动算哪天交。
class SchoolCalendarPage extends StatefulWidget {
  const SchoolCalendarPage({super.key});
  @override
  State<SchoolCalendarPage> createState() => _SchoolCalendarPageState();
}

class _SchoolCalendarPageState extends State<SchoolCalendarPage> {
  final s = Store.I;
  late DateTime month = DateTime(DateTime.now().year, DateTime.now().month);
  List days = [];
  bool hasOfficial = true, loading = true;
  String? error;
  String? saving; // 正在保存的那天

  String get _m => '${month.year}-${month.month.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final m = _m;
    try {
      final r = await s.get('/api/family/calendar', q: {'month': m});
      if (!mounted || m != _m) return;
      setState(() {
        days = r['days'];
        hasOfficial = r['hasOfficial'] == true;
        loading = false;
        error = null;
      });
    } on ApiError catch (e) {
      if (mounted) setState(() { loading = false; error = e.message; });
    }
  }

  void _shift(int n) {
    setState(() {
      month = DateTime(month.year, month.month + n);
      loading = true;
    });
    _load();
  }

  Future<void> _toggle(Map d) async {
    if (saving != null) return;
    // 改过的再点一下恢复国家安排;没改过的切成相反
    final school = d['custom'] == true ? null : !(d['school'] as bool);
    setState(() => saving = d['day']);
    try {
      final r = await s.put('/api/family/calendar', {'day': d['day'], 'school': school});
      if (!mounted) return;
      setState(() {
        final i = days.indexWhere((x) => x['day'] == d['day']);
        if (i >= 0) days[i] = r;
      });
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => saving = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final today = ymd(DateTime.now());
    final lead = days.isEmpty ? 0 : DateTime.parse(days.first['day']).weekday - 1; // 周一开头
    final grid = GridView.count(
      crossAxisCount: 7,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      childAspectRatio: 1.05,
      children: [
        for (final w in const ['一', '二', '三', '四', '五', '六', '日'])
          Center(child: Text(w, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: C.ink2))),
        for (var i = 0; i < lead; i++) const SizedBox(),
        for (final d in days) _cell(d, d['day'] == today),
      ],
    );
    final body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        IconButton(key: const Key('calPrev'), onPressed: () => _shift(-1), icon: const Icon(Icons.chevron_left_rounded, size: 30)),
        Expanded(child: Text('${month.year} 年 ${month.month} 月', textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700))),
        IconButton(key: const Key('calNext'), onPressed: () => _shift(1), icon: const Icon(Icons.chevron_right_rounded, size: 30)),
      ]),
      const SizedBox(height: 8),
      if (error != null)
        ErrorRetry(message: error!, onRetry: () { setState(() => loading = true); _load(); })
      else if (loading && days.isEmpty)
        const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
      else
        grid,
      const SizedBox(height: 14),
      Wrap(spacing: 16, runSpacing: 6, children: [
        _legend(C.accentSoft, null, '上学'),
        _legend(const Color(0xfff1f2f0), null, '放假'),
        _legend(Colors.white, C.doubt, '家长改过'),
      ]),
      const SizedBox(height: 10),
      Text(
        '法定节假日和调休已按国家安排标好${hasOfficial ? '' : '(这一年的国家安排还没有数据,只按周末算)'}。'
        '学校另有安排时(运动会放假、补课等),点一下那天就能改,再点一下恢复。布置作业时按这里自动算哪天交。',
        style: const TextStyle(fontSize: 13, color: C.ink2, height: 1.5),
      ),
    ]);
    return Scaffold(
      appBar: AppBar(title: const Text('家长 · 上学日历', style: TextStyle(fontWeight: FontWeight.w700))),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: QCard(radius: 20, padding: const EdgeInsets.all(18), child: body),
            ),
          ),
        ),
      ),
    );
  }

  Widget _cell(Map d, bool isToday) {
    final school = d['school'] == true;
    final custom = d['custom'] == true;
    final reason = '${d['reason'] ?? ''}';
    final label = reason.isNotEmpty && reason != '周末' ? reason.replaceFirst('家长设为', '') : (school ? '上学' : '休息');
    return Material(
      color: school ? C.accentSoft : const Color(0xfff1f2f0),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        key: Key('cal${d['day']}'),
        borderRadius: BorderRadius.circular(12),
        onTap: () => _toggle(d),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: custom ? Border.all(color: C.doubt, width: 2) : isToday ? Border.all(color: C.accent, width: 2) : null,
          ),
          alignment: Alignment.center,
          child: saving == d['day']
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : Column(mainAxisSize: MainAxisSize.min, children: [
                  Text('${int.parse('${d['day']}'.substring(8))}', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: school ? C.accentInk : C.ink3)),
                  Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: school ? C.accentInk : C.ink3)),
                ]),
        ),
      ),
    );
  }

  Widget _legend(Color bg, Color? border, String text) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 14, height: 14, decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(4), border: Border.all(color: border ?? const Color(0xffdddddd), width: border != null ? 2 : 1))),
        const SizedBox(width: 6),
        Text(text, style: const TextStyle(fontSize: 13, color: C.ink2)),
      ]);
}
