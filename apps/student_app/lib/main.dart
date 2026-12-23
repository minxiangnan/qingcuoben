import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_patcher/flutter_patcher.dart';

import 'essays.dart';
import 'home.dart';
import 'me.dart';
import 'mistakes.dart';
import 'papers.dart';
import 'patch.dart';
import 'store.dart';
import 'theme.dart';

bool deviceIsTablet() {
  final view = WidgetsBinding.instance.platformDispatcher.views.first;
  final shortest = view.physicalSize.shortestSide / view.devicePixelRatio;
  return shortest >= 600 || shortest == 0;
}

/// 平板锁横屏,手机锁竖屏(拍照页会临时放开,退出时调这个恢复)
Future<void> applyAppOrientation() => SystemChrome.setPreferredOrientations(
    deviceIsTablet() ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight] : [DeviceOrientation.portraitUp]);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await FlutterPatcher.init(); // 热更新的崩溃保护,要在 runApp 之前
  await applyAppOrientation();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(statusBarColor: Colors.transparent, statusBarIconBrightness: Brightness.dark));
  await Store.I.init();
  runApp(const App());
  if (Store.I.base.isNotEmpty) Patch.check();
}

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: '清错本',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: ListenableBuilder(listenable: Store.I, builder: (_, __) => Store.I.authed ? const Shell() : const LoginPage()),
      );
}

bool isTablet(BuildContext c) => MediaQuery.of(c).size.shortestSide >= 600;

// ---------------- 登录 / 注册 ----------------
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _u = TextEditingController();
  final _p = TextEditingController();
  final _name = TextEditingController();
  final _display = TextEditingController(text: '妈妈');
  String _grade = '三年级';
  bool _register = false, _show = false, _busy = false;
  String _err = '';

  static const _grades = ['一年级', '二年级', '三年级', '四年级', '五年级', '六年级', '七年级', '八年级', '九年级', '高中'];

  @override
  void initState() {
    super.initState();
    if (Store.I.base.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _server();
      });
    }
  }

  Future<void> _submit() async {
    if (Store.I.base.isEmpty) return _server();
    final u = _u.text.trim(), p = _p.text;
    if (u.isEmpty) return setState(() => _err = '请输入账号');
    if (p.length < 6) return setState(() => _err = '密码至少 6 位');
    if (_register && _name.text.trim().isEmpty) return setState(() => _err = '请填写孩子的昵称');
    setState(() {
      _busy = true;
      _err = '';
    });
    try {
      if (_register) {
        await Store.I.register(u, p, _display.text.trim().isEmpty ? '家长' : _display.text.trim(), _name.text.trim(), _grade);
      } else {
        await Store.I.login(u, p);
      }
    } on ApiError catch (e) {
      if (mounted) setState(() => _err = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _server() async {
    final c = TextEditingController(text: Store.I.base);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('服务器地址'),
        content: SizedBox(width: 380, child: TextField(controller: c, keyboardType: TextInputType.url, decoration: const InputDecoration(hintText: 'http://192.168.1.10:48321'))),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')), FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('保存'))],
      ),
    );
    if (v == null) return;
    try {
      await Store.I.setBase(v);
      if (mounted) setState(() => _err = '');
      Patch.check();
    } on ApiError catch (e) {
      if (mounted) setState(() => _err = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final form = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(_register ? '注册家庭账号' : '登录', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
      const SizedBox(height: 4),
      Text(_register ? '一个家庭一个账号,平板和手机都用它登录' : '用家长注册的账号登录', style: const TextStyle(fontSize: 14, color: C.ink2)),
      const SizedBox(height: 20),
      TextField(key: const Key('username'), controller: _u, autocorrect: false, textInputAction: TextInputAction.next, decoration: const InputDecoration(labelText: '账号', prefixIcon: Icon(Icons.person_rounded))),
      const SizedBox(height: 12),
      TextField(
        key: const Key('password'),
        controller: _p,
        obscureText: !_show,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          labelText: '密码',
          prefixIcon: const Icon(Icons.lock_rounded),
          suffixIcon: IconButton(icon: Icon(_show ? Icons.visibility_off_rounded : Icons.visibility_rounded), onPressed: () => setState(() => _show = !_show)),
        ),
      ),
      if (_register) ...[
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: TextField(controller: _name, decoration: const InputDecoration(labelText: '孩子昵称'))),
          const SizedBox(width: 12),
          Expanded(
            child: DropdownButtonFormField<String>(
              initialValue: _grade,
              decoration: const InputDecoration(labelText: '年级'),
              items: [for (final g in _grades) DropdownMenuItem(value: g, child: Text(g))],
              onChanged: (v) => setState(() => _grade = v!),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        TextField(controller: _display, decoration: const InputDecoration(labelText: '家长称呼(如 妈妈)')),
      ],
      if (_err.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_err, style: const TextStyle(color: C.bad, fontSize: 14, fontWeight: FontWeight.w500))),
      const SizedBox(height: 18),
      FilledButton(
        key: const Key('submit'),
        onPressed: _busy ? null : _submit,
        child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)) : Text(_register ? '注册并进入' : '登录'),
      ),
      const SizedBox(height: 6),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        TextButton(onPressed: () => setState(() { _register = !_register; _err = ''; }), child: Text(_register ? '已有账号,去登录' : '还没有账号?注册一个')),
        TextButton(onPressed: _server, child: const Text('服务器设置', style: TextStyle(color: C.ink2))),
      ]),
    ]);

    final brand = Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        width: 64,
        height: 64,
        decoration: BoxDecoration(color: C.accent, borderRadius: BorderRadius.circular(20)),
        child: const Icon(Icons.fact_check_rounded, color: Colors.white, size: 36),
      ),
      const SizedBox(height: 18),
      const Text('清错本', style: TextStyle(fontSize: 40, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      const Text('写完作业拍一拍,\n自己检查、自己改错。', style: TextStyle(fontSize: 20, color: C.ink2, height: 1.5)),
      const SizedBox(height: 22),
      for (final (i, t) in const [(Icons.checklist_rounded, '看今天有哪些作业'), (Icons.photo_camera_rounded, '写完拍照检查'), (Icons.lightbulb_rounded, '看懂错在哪,自己改'), (Icons.print_rounded, '错题出同类题再练')])
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(children: [Icon(i, color: C.accent, size: 24), const SizedBox(width: 10), Text(t, style: const TextStyle(fontSize: 16))]),
        ),
    ]);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: isTablet(context)
                ? ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 940),
                    child: Row(children: [
                      Expanded(child: brand),
                      const SizedBox(width: 40),
                      SizedBox(width: 440, child: QCard(radius: 24, padding: const EdgeInsets.all(28), child: form)),
                    ]),
                  )
                : form,
          ),
        ),
      ),
    );
  }
}

// ---------------- 主框架 ----------------
class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _tab = 0;
  static const _items = [
    (Icons.checklist_rounded, Icons.checklist_rtl_rounded, '今日作业'),
    (Icons.menu_book_outlined, Icons.menu_book_rounded, '错题集'),
    (Icons.description_outlined, Icons.description_rounded, '练习卷'),
    (Icons.edit_note_outlined, Icons.edit_note_rounded, '作文'),
    (Icons.person_outline_rounded, Icons.person_rounded, '我的'),
  ];

  int? _pressed; // 手指正按着的那一项,用来做按下的缩小反馈
  static const _itemH = 76.0, _pillTop = 12.0;

  // 平板左侧导航:只有一块选中底色,点别的项时从原位置滑过去。
  // (以前每项各有一块底色同时淡入淡出,中间会出现两块灰底。)
  Widget _sideNav() {
    return SizedBox(
      width: 88,
      height: _itemH * _items.length,
      child: Stack(children: [
        AnimatedPositioned(
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          left: 16,
          top: _tab * _itemH + _pillTop,
          width: 56,
          height: 32,
          child: const DecoratedBox(decoration: BoxDecoration(color: C.accentSoft, borderRadius: BorderRadius.all(Radius.circular(16)))),
        ),
        Column(children: [
          for (var i = 0; i < _items.length; i++)
            GestureDetector(
              key: Key('nav$i'),
              behavior: HitTestBehavior.opaque,
              onTapDown: (_) => setState(() => _pressed = i),
              onTapCancel: () => setState(() => _pressed = null),
              onTap: () => setState(() {
                _pressed = null;
                _tab = i;
              }),
              child: AnimatedScale(
                scale: _pressed == i ? 0.9 : 1,
                duration: const Duration(milliseconds: 120),
                child: SizedBox(
                  width: 88,
                  height: _itemH,
                  child: Padding(
                    padding: const EdgeInsets.only(top: _pillTop),
                    child: Column(children: [
                      SizedBox(
                        height: 32,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          child: Icon(_tab == i ? _items[i].$2 : _items[i].$1, key: ValueKey(_tab == i), color: _tab == i ? C.accent : C.ink3, size: 24),
                        ),
                      ),
                      const SizedBox(height: 4),
                      AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 200),
                        style: TextStyle(fontSize: 12, fontWeight: _tab == i ? FontWeight.w700 : FontWeight.w500, color: _tab == i ? C.accentInk : C.ink2),
                        child: Text(_items[i].$3),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = IndexedStack(index: _tab, children: [
      HomePage(active: _tab == 0),
      MistakesPage(active: _tab == 1, goPapers: () => setState(() => _tab = 2)),
      PapersPage(active: _tab == 2),
      EssaysPage(active: _tab == 3),
      const MePage(),
    ]);
    if (!isTablet(context)) {
      return Scaffold(
        body: SafeArea(child: pages),
        bottomNavigationBar: NavigationBar(
          height: 64,
          selectedIndex: _tab,
          backgroundColor: C.card,
          indicatorColor: C.accentSoft,
          onDestinationSelected: (i) => setState(() => _tab = i),
          destinations: [for (final it in _items) NavigationDestination(icon: Icon(it.$1), selectedIcon: Icon(it.$2, color: C.accent), label: it.$3)],
        ),
      );
    }
    return Scaffold(
      body: SafeArea(
        child: Row(children: [
          Container(
            width: 88,
            color: C.card,
            child: Column(children: [
              const SizedBox(height: 16),
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: C.accent, borderRadius: BorderRadius.circular(14)),
                child: const Icon(Icons.fact_check_rounded, color: Colors.white, size: 26),
              ),
              const SizedBox(height: 18),
              _sideNav(),
              const Spacer(),
              ListenableBuilder(
                listenable: Store.I,
                builder: (_, __) => Tooltip(
                  message: Store.I.online ? '已同步' : '离线,正在重连',
                  child: Icon(Store.I.online ? Icons.cloud_done_rounded : Icons.cloud_off_rounded, size: 20, color: Store.I.online ? C.ok : C.doubt),
                ),
              ),
              const SizedBox(height: 16),
            ]),
          ),
          const VerticalDivider(width: 1, color: C.line),
          Expanded(child: pages),
        ]),
      ),
    );
  }
}
