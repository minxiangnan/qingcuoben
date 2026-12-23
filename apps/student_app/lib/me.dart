import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import 'calendar.dart';
import 'detail.dart';
import 'patch.dart';

import 'home.dart' show ymd;
import 'main.dart';
import 'store.dart';
import 'theme.dart';

class MePage extends StatefulWidget {
  const MePage({super.key});
  @override
  State<MePage> createState() => _MePageState();
}

class _MePageState extends State<MePage> {
  final s = Store.I;

  Future<void> _editChild() async {
    final kid = s.child!;
    final name = TextEditingController(text: kid['name']);
    var grade = kid['grade'] as String;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('修改档案'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(key: const Key('childName'), controller: name, decoration: const InputDecoration(labelText: '昵称')),
              const SizedBox(height: 14),
              const Text('年级(决定讲解用语和出题难度)', style: TextStyle(fontSize: 13, color: C.ink2)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [for (final g in s.grades) Pill(g, selected: grade == g, onTap: () => set(() => grade = g))]),
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')), FilledButton(key: const Key('saveChild'), onPressed: () => Navigator.pop(ctx, true), child: const Text('保存'))],
        ),
      ),
    );
    if (ok != true) return;
    if (name.text.trim().isEmpty) {
      if (mounted) toast(context, '昵称不能为空');
      return;
    }
    try {
      await s.patch('/api/children/${kid['id']}', {'name': name.text.trim(), 'grade': grade});
      await s.refreshMe();
      if (mounted) toast(context, '已保存');
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  /// 进入家长区:设置了 PIN 就先验证
  Future<bool> _parentGate() async {
    if (s.family?['hasPin'] != true) return true;
    final c = TextEditingController();
    String err = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('请家长输入 PIN'),
          content: SizedBox(
            width: 320,
            child: TextField(key: const Key('pinInput'), controller: c, autofocus: true, obscureText: true, keyboardType: TextInputType.number, maxLength: 6, decoration: InputDecoration(labelText: 'PIN', errorText: err.isEmpty ? null : err)),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            FilledButton(
              key: const Key('pinOk'),
              onPressed: () async {
                try {
                  await s.post('/api/family/verify-pin', {'pin': c.text});
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } on ApiError catch (e) {
                  set(() => err = e.message);
                }
              },
              child: const Text('确定'),
            ),
          ],
        ),
      ),
    );
    return ok == true;
  }

  Future<void> _openTodoAdmin() async {
    if (!await _parentGate() || !mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const TodoAdminPage()));
  }

  Future<void> _openCalendar() async {
    if (!await _parentGate() || !mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const SchoolCalendarPage()));
  }

  Future<void> _setPin() async {
    final pwd = TextEditingController(), pin = TextEditingController();
    final has = s.family?['hasPin'] == true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(has ? '修改 / 关闭家长 PIN' : '设置家长 PIN'),
        content: SizedBox(
          width: 380,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('设置后,孩子进不了“家长”里的功能。留空表示关闭 PIN。', style: TextStyle(fontSize: 13, color: C.ink2)),
            const SizedBox(height: 12),
            TextField(key: const Key('pinPwd'), controller: pwd, obscureText: true, decoration: const InputDecoration(labelText: '登录密码(验证是家长本人)')),
            const SizedBox(height: 12),
            TextField(key: const Key('pinNew'), controller: pin, keyboardType: TextInputType.number, obscureText: true, maxLength: 6, decoration: const InputDecoration(labelText: '新 PIN(4~6 位数字)')),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')), FilledButton(key: const Key('pinSave'), onPressed: () => Navigator.pop(ctx, true), child: const Text('保存'))],
      ),
    );
    if (ok != true) return;
    try {
      await s.put('/api/family/pin', {'password': pwd.text, 'pin': pin.text});
      await s.refreshMe();
      if (mounted) toast(context, pin.text.isEmpty ? '已关闭家长 PIN' : '家长 PIN 已设置');
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  Future<void> _password() async {
    final a = TextEditingController(), b = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('修改登录密码'),
        content: SizedBox(
          width: 380,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: a, obscureText: true, decoration: const InputDecoration(labelText: '原密码')),
            const SizedBox(height: 12),
            TextField(controller: b, obscureText: true, decoration: const InputDecoration(labelText: '新密码(至少 6 位)')),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('保存'))],
      ),
    );
    if (ok != true) return;
    try {
      await s.post('/api/auth/password', {'oldPassword': a.text, 'newPassword': b.text});
      if (!mounted) return;
      toast(context, '密码已修改,请重新登录');
      await s.logout();
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  Future<void> _logout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('退出登录?'),
        content: const Text('错题和练习卷都保存在账号里,重新登录就能看到。'),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')), FilledButton(key: const Key('logoutOk'), onPressed: () => Navigator.pop(ctx, true), child: const Text('退出'))],
      ),
    );
    if (ok == true) await s.logout();
  }

  Widget _row(IconData icon, String title, String? sub, VoidCallback? onTap, {Widget? trailing, Key? key}) => InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Row(children: [
            Container(width: 40, height: 40, decoration: BoxDecoration(color: C.fill, borderRadius: BorderRadius.circular(12)), child: Icon(icon, color: C.accent, size: 22)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
                if (sub != null) Text(sub, style: const TextStyle(fontSize: 13, color: C.ink2)),
              ]),
            ),
            trailing ?? (onTap != null ? const Icon(Icons.chevron_right_rounded, color: C.ink3) : const SizedBox()),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: s,
        builder: (context, _) {
          final kid = s.child;
          if (kid == null) return const SizedBox();
          final profile = QCard(
            radius: 20,
            padding: const EdgeInsets.all(18),
            child: Column(children: [
              Row(children: [
                Container(
                  width: 64,
                  height: 64,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(color: C.accent, shape: BoxShape.circle),
                  child: Text('${kid['name']}'.substring(0, 1), style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w700)),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${kid['name']}', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
                    Text('${kid['grade']}', style: const TextStyle(fontSize: 15, color: C.ink2)),
                  ]),
                ),
                OutlinedButton(key: const Key('editChild'), onPressed: _editChild, child: const Text('修改档案')),
              ]),
              if (s.children.length > 1) ...[
                const Divider(height: 26, color: C.line),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(spacing: 8, runSpacing: 8, children: [for (final c in s.children) Pill('${c['name']} · ${c['grade']}', selected: c['id'] == kid['id'], onTap: () => s.pickChild(c['id']))]),
                ),
              ],
              const Divider(height: 26, color: C.line),
              _row(Icons.account_circle_rounded, '账号 ${s.user?['username']}', s.online ? '已同步 · 平板和手机登录同一账号,数据实时同步' : '离线,正在重连…', null,
                  trailing: Icon(s.online ? Icons.cloud_done_rounded : Icons.cloud_off_rounded, color: s.online ? C.ok : C.doubt)),
            ]),
          );
          final parent = QCard(
            radius: 20,
            padding: const EdgeInsets.all(18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('家长', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: C.ink2)),
              const SizedBox(height: 6),
              _row(Icons.edit_note_rounded, '今日作业设置', '把老师在群里发的作业贴进来,布置给孩子', _openTodoAdmin, key: const Key('todoAdmin')),
              _row(Icons.calendar_month_rounded, '上学日历', '节假日和调休已标好,学校另有安排点一下就能改', _openCalendar, key: const Key('schoolCal')),
              _row(Icons.pin_rounded, '家长 PIN', s.family?['hasPin'] == true ? '已开启,孩子进不了家长功能' : '未设置', _setPin, key: const Key('setPin')),
              _row(Icons.key_rounded, '修改登录密码', null, _password),
            ]),
          );
          final prefs = QCard(
            radius: 20,
            padding: const EdgeInsets.all(18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('设置', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: C.ink2)),
              const SizedBox(height: 6),
              _row(Icons.print_rounded, '打印练习卷时默认附答案页', '给家长对答案用,默认关闭', null,
                  trailing: Switch(
                    key: const Key('printAnswers'),
                    value: s.family?['printWithAnswers'] == true,
                    onChanged: (v) async {
                      try {
                        await s.patch('/api/family', {'printWithAnswers': v});
                        await s.refreshMe();
                      } on ApiError catch (e) {
                        if (context.mounted) toast(context, e.message);
                      }
                    },
                  )),
              _row(Icons.center_focus_strong_rounded, '点题目时自动放大', '看批改结果时,点哪道题照片就放大到哪道;关掉就用 + − 自己放大', null,
                  trailing: Switch(
                    key: const Key('autoZoomPref'),
                    value: s.autoZoom,
                    onChanged: (v) async {
                      await s.savePrefs({'autoZoom': v});
                      setState(() {});
                    },
                  )),
              _row(Icons.auto_fix_high_rounded, '题图 AI 清晰版', '错题里的题图(钟面、统计图、七巧板等)用 AI 重新画清楚,核对和原图一致才换上,随时能切回原图', null,
                  trailing: Switch(
                    key: const Key('aiFigurePref'),
                    value: s.aiFigure,
                    onChanged: (v) async {
                      await s.savePrefs({'aiFigure': v});
                      setState(() {});
                      if (v && context.mounted) toast(context, '已打开:错题里的题图会在后台画清楚,每张要几分钟,好了自动换上');
                    },
                  )),
              _row(Icons.dns_rounded, '服务器', s.base, null),
              FutureBuilder<String>(
                  future: Patch.status(),
                  builder: (_, snap) => _row(Icons.system_update_rounded, '版本', '1.0.0 · ${snap.data ?? '…'}', null, key: const Key('appVersion'))),
              _row(Icons.logout_rounded, '退出登录', null, _logout, key: const Key('logout')),
            ]),
          );
          return SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('我的', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
              const SizedBox(height: 14),
              if (isTablet(context))
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: profile),
                  const SizedBox(width: 16),
                  Expanded(child: Column(children: [parent, const SizedBox(height: 16), prefs])),
                ])
              else ...[profile, const SizedBox(height: 16), parent, const SizedBox(height: 16), prefs],
            ]),
          );
        },
      );
}

// ---------------- 家长:今日作业设置 ----------------
class TodoAdminPage extends StatefulWidget {
  const TodoAdminPage({super.key});
  @override
  State<TodoAdminPage> createState() => _TodoAdminPageState();
}

class _Item {
  String subject;
  final TextEditingController c;
  _Item(this.subject, String text) : c = TextEditingController(text: text);
}

class _TodoAdminPageState extends State<TodoAdminPage> {
  final s = Store.I;
  final text = TextEditingController();
  final items = <_Item>[];
  String msg = '';
  bool dirty = false, loading = true, busy = false;
  List hws = []; // 孩子今天拍的作业
  int doneCount = 0, pubCount = 0; // 已发布的清单里孩子勾了几项
  DateTime? dueDay; // 家长选的交作业日期;null = 自动(下一个上学日)
  DateTime? defaultDue; // 自动算出来的交作业日期
  StreamSubscription? _sub;

  @override
  void initState() {
    super.initState();
    _load();
    _loadWork();
    _sub = s.events.stream.listen((e) {
      if (['homework', 'todos'].contains(e['type'])) _loadWork();
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  /// 孩子做得怎么样:勾了几项、拍了哪些页(实时刷新,不动正在编辑的清单)
  Future<void> _loadWork() async {
    try {
      final d = ymd(DateTime.now());
      final r = await Future.wait([s.get('/api/children/${s.cid}/homeworks', q: {'day': d}), s.get('/api/children/${s.cid}/todos', q: {'day': d})]);
      if (!mounted) return;
      setState(() {
        hws = r[0]['items'];
        // 周末也算上周五布置、周一交的那份
        final t = [for (final l in (r[1]['lists'] as List? ?? [{'items': r[1]['items']}])) ...l['items']];
        pubCount = t.length;
        doneCount = t.where((x) => x['done'] == true).length;
      });
    } catch (_) {}
  }

  Future<void> _load() async {
    try {
      final r = await s.get('/api/children/${s.cid}/todos', q: {'day': ymd(DateTime.now())});
      if (!mounted) return;
      setState(() {
        items
          ..clear()
          ..addAll([for (final t in r['items']) _Item(t['subject'], t['text'])]);
        text.text = r['meta']?['sourceText'] ?? '';
        defaultDue = DateTime.tryParse('${r['defaultDue'] ?? ''}');
        dueDay = r['dueAuto'] == false ? DateTime.tryParse('${r['dueDay'] ?? ''}') : null;
        loading = false;
      });
    } on ApiError catch (e) {
      if (mounted) setState(() { loading = false; msg = e.message; });
    }
  }

  /// 上学日历改了以后,只更新自动算出的交作业日期,不动正在编辑的清单
  Future<void> _refreshDue() async {
    try {
      final r = await s.get('/api/children/${s.cid}/todos', q: {'day': ymd(DateTime.now())});
      if (mounted) setState(() => defaultDue = DateTime.tryParse('${r['defaultDue'] ?? ''}'));
    } catch (_) {}
  }

  Future<void> _parse() async {
    if (text.text.trim().isEmpty) return setState(() => msg = '先把老师群里的作业粘贴进来');
    try {
      final r = await s.post('/api/todos/parse', {'text': text.text});
      if (!mounted) return;
      final got = r['items'] as List;
      setState(() {
        msg = r['message'];
        if (got.isNotEmpty) {
          items
            ..clear()
            ..addAll([for (final t in got) _Item(t['subject'], t['text'])]);
          dirty = true;
        }
      });
    } on ApiError catch (e) {
      if (mounted) setState(() => msg = e.message);
    }
  }

  Future<void> _publish() async {
    setState(() => busy = true);
    try {
      await s.put('/api/children/${s.cid}/todos', {
        'items': [for (final i in items) if (i.c.text.trim().isNotEmpty) {'subject': i.subject, 'text': i.c.text.trim()}],
        'sourceText': text.text,
        'dueDay': dueDay == null ? null : ymd(dueDay!),
      }, q: {'day': ymd(DateTime.now())});
      if (!mounted) return;
      toast(context, '已发布,${s.child!['name']}的设备已同步');
      Navigator.pop(context);
    } on ApiError catch (e) {
      if (mounted) setState(() { msg = e.message; busy = false; });
    }
  }

  static const _wk = ['一', '二', '三', '四', '五', '六', '日'];
  String _dayText(DateTime d) => '周${_wk[d.weekday - 1]} ${d.month}月${d.day}日';

  /// 哪天交:默认自动(下一个上学日,周末、法定节假日、调休和家长改过的上学日历都算进去),也可以改成明天或任选一天
  Widget _dueChooser() {
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final auto = defaultDue;
    final custom = dueDay;
    void pick(DateTime? d) => setState(() {
          dueDay = d;
          dirty = true;
          msg = '有改动还没发布';
        });
    Widget chip(String label, bool on, VoidCallback onTap, {Key? key}) => ChoiceChip(key: key, label: Text(label), selected: on, onSelected: (_) => onTap(), showCheckmark: false);
    final sameAsTomorrow = auto != null && auto.year == tomorrow.year && auto.month == tomorrow.month && auto.day == tomorrow.day;
    final customIsTomorrow = custom != null && custom.year == tomorrow.year && custom.month == tomorrow.month && custom.day == tomorrow.day;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('哪天交', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: C.ink2)),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        chip(auto == null ? '下一个上学日' : '下一个上学日 · ${_dayText(auto)}', custom == null, () => pick(null), key: const Key('dueAuto')),
        if (!sameAsTomorrow) chip('明天 · ${_dayText(tomorrow)}', customIsTomorrow, () => pick(tomorrow), key: const Key('dueTomorrow')),
        chip(custom != null && !customIsTomorrow ? '${_dayText(custom)} 交' : '选日期…', custom != null && !customIsTomorrow, () async {
          final d = await showDatePicker(context: context, initialDate: custom ?? auto ?? tomorrow, firstDate: tomorrow, lastDate: tomorrow.add(const Duration(days: 119)), helpText: '选择交作业的日期');
          if (d != null) pick(d);
        }, key: const Key('dueCustom')),
      ]),
      const SizedBox(height: 6),
      Text(
        custom == null
            ? '自动按上学日历算:周五布置的周一交,放假前布置的开学那天交,调休上课也算上学日。交之前的每一天,孩子都能看到这份作业。'
            : '交之前的每一天,孩子都能看到这份作业。',
        style: const TextStyle(fontSize: 12, color: C.ink2, height: 1.4),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const Key('openCalendar'),
          onPressed: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => const SchoolCalendarPage()));
            _refreshDue();
          },
          icon: const Icon(Icons.calendar_month_rounded, size: 18),
          label: const Text('学校另有安排?改上学日历'),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final paste = QCard(
      radius: 20,
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('粘贴老师群消息', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: C.ink2)),
        const SizedBox(height: 10),
        TextField(key: const Key('pasteBox'), controller: text, maxLines: 9, decoration: const InputDecoration(hintText: '例如:\n数学:\n1. 课时练习(十二)\n2. 口算题卡第 15 页\n语文:\n1. 背诵《古诗二首》')),
        const SizedBox(height: 10),
        Row(children: [
          const Expanded(child: Text('先写学科(如“数学:”),下面每行一项;行首序号会自动去掉。', style: TextStyle(fontSize: 12, color: C.ink2))),
          const SizedBox(width: 10),
          OutlinedButton(key: const Key('parseBtn'), onPressed: _parse, child: const Text('识别作业')),
        ]),
      ]),
    );
    final list = QCard(
      radius: 20,
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('今天的作业 · ${items.length} 项', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: C.ink2))),
          Flexible(child: Text(msg, style: TextStyle(fontSize: 13, color: dirty ? C.doubtInk : C.okInk))),
        ]),
        const SizedBox(height: 10),
        if (loading) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
        if (!loading && items.isEmpty)
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(border: Border.all(color: C.inputLine), borderRadius: BorderRadius.circular(14)),
            child: const Text('还没有作业。粘贴群消息后点“识别作业”,或手动添加。', textAlign: TextAlign.center, style: TextStyle(color: C.ink2)),
          ),
        for (final it in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(children: [
              Material(
                color: subjectColor(it.subject).$1,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => setState(() { it.subject = subjects[(subjects.indexOf(it.subject) + 1) % subjects.length]; dirty = true; msg = '有改动还没发布'; }),
                  child: Container(width: 60, height: 48, alignment: Alignment.center, child: Text(it.subject, style: TextStyle(fontWeight: FontWeight.w700, color: subjectColor(it.subject).$2))),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(child: TextField(controller: it.c, onChanged: (_) { if (!dirty) setState(() { dirty = true; msg = '有改动还没发布'; }); }, decoration: const InputDecoration(hintText: '作业内容', isDense: true))),
              IconButton(onPressed: () => setState(() { items.remove(it); dirty = true; msg = '有改动还没发布'; }), icon: const Icon(Icons.delete_outline_rounded, color: C.ink2)),
            ]),
          ),
        TextButton.icon(key: const Key('addTodo'), onPressed: () => setState(() { items.add(_Item(items.isEmpty ? '数学' : items.last.subject, '')); dirty = true; msg = '有改动还没发布'; }), icon: const Icon(Icons.add_rounded), label: const Text('添加一项')),
        const SizedBox(height: 6),
        _dueChooser(),
        const SizedBox(height: 12),
        FilledButton(key: const Key('publishBtn'), onPressed: busy ? null : _publish, child: Text('发布给${s.child?['name']}')),
      ]),
    );
    final work = QCard(
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('${s.child?['name']}今天写的作业', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: C.ink2)),
          const Spacer(),
          if (pubCount > 0) Text('清单已勾 $doneCount / $pubCount 项', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: doneCount == pubCount ? C.accent : C.ink2)),
        ]),
        const SizedBox(height: 12),
        if (hws.isEmpty)
          const Text('还没有拍作业。孩子写完拍照后,这里会出现他写的每一页和批改结果。', style: TextStyle(fontSize: 14, color: C.ink2))
        else
          SizedBox(
            height: 250,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: hws.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (_, i) {
                final h = hws[i], c = h['counts'] as Map, stage = h['stage'];
                return InkWell(
                  key: Key('work${h['id']}'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: stage != 'done'
                      ? null
                      : () async {
                          final ids = [for (final x in hws) if (x['stage'] == 'done') x['id'] as int];
                          await Navigator.push(context, MaterialPageRoute(builder: (_) => DetailPage(ids: ids, index: ids.indexOf(h['id']))));
                          _loadWork();
                        },
                  child: SizedBox(
                    width: 150,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(
                        child: Container(
                          width: 150,
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(color: C.canvas, borderRadius: BorderRadius.circular(12), border: Border.all(color: C.stroke)),
                          child: (h['thumbUrl'] as String).isEmpty ? const Icon(Icons.image_rounded, color: C.ink3) : CachedNetworkImage(imageUrl: s.url(h['thumbUrl']), fit: BoxFit.cover, alignment: Alignment.topCenter),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        stage == 'done' ? '第 ${i + 1} 页 · 对 ${c['ok']} 错 ${c['bad']}' : (stage == 'fail' ? '第 ${i + 1} 页 · 没批改成功' : '第 ${i + 1} 页 · 批改中…'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: stage == 'done' && c['bad'] > 0 ? C.bad : C.ink),
                      ),
                    ]),
                  ),
                );
              },
            ),
          ),
      ]),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('家长 · 今日作业设置', style: TextStyle(fontWeight: FontWeight.w700))),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: isTablet(context)
              ? Column(children: [Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: paste), const SizedBox(width: 16), Expanded(child: list)]), const SizedBox(height: 16), work])
              : Column(children: [paste, const SizedBox(height: 16), list, const SizedBox(height: 16), work]),
        ),
      ),
    );
  }
}
