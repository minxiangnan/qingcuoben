import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

/// 界面颜色与排版。
class C {
  static const bg = Color(0xfff3f9f6);
  static const card = Colors.white;
  static const line = Color(0xffe8f0ec);
  static const stroke = Color(0xffd5e0da);
  static const inputLine = Color(0xffc6d3cc);
  static const fill = Color(0xffedf5f1);
  static const fill2 = Color(0xffe4eee9);
  static const canvas = Color(0xffe6efea);
  static const ink = Color(0xff1f2a37);
  static const ink2 = Color(0xff566573);
  static const ink3 = Color(0xff647380);
  static const accent = Color(0xff088457);
  static const accentDown = Color(0xff066a45);
  static const accentSoft = Color(0xffdcf5e9);
  static const accentInk = Color(0xff065f3f);
  static const sun = Color(0xffffd84d);
  static const sunSoft = Color(0xfffff4cc); // 周末/假期作业的标题底色
  static const sunInk = Color(0xff8a6100);
  static const ok = Color(0xff2e8b57);
  static const okSoft = Color(0xffe3f1e8);
  static const okInk = Color(0xff1d5a38);
  static const bad = Color(0xffc8483c);
  static const badSoft = Color(0xfff9e5e1);
  static const badInk = Color(0xff8c2d24);
  static const doubt = Color(0xffb7821a);
  static const doubtSoft = Color(0xfff8edcf);
  static const doubtInk = Color(0xff6e4c08);
  static const causeBg = Color(0xfffff5d1);
  static const skip = Color(0xff7a7d83);
  static const skipSoft = Color(0xffedf1ef);
  static const statBlue = Color(0xffe8f1ff);
  static const statGreen = Color(0xffe1f6ea);
  static const statRed = Color(0xffffebe6);
}

const subjects = ['数学', '语文', '英语', '科学', '道法', '其他'];
const causeTypes = ['计算粗心', '审题漏条件/漏单位', '概念/公式未掌握', '字词/单词拼写错', '步骤跳步不规范'];

(Color, Color) subjectColor(String s) => switch (s) {
      '数学' => (const Color(0xffe0edff), const Color(0xff1d4fa8)),
      '语文' => (const Color(0xffffe6e0), const Color(0xffa8351b)),
      '英语' => (const Color(0xffece5ff), const Color(0xff5a3ab8)),
      '科学' => (const Color(0xffd9f4ee), const Color(0xff0b6b5a)),
      '道法' => (const Color(0xfffff0d0), const Color(0xff7a5200)),
      _ => (const Color(0xffe9eef1), const Color(0xff47525c)),
    };

Color statusColor(String s) => switch (s) { 'ok' => C.ok, 'bad' => C.bad, 'doubt' => C.doubt, _ => C.skip };
Color statusSoft(String s) => switch (s) { 'ok' => C.okSoft, 'bad' => C.badSoft, 'doubt' => C.doubtSoft, _ => C.skipSoft };
String statusText(String s) => switch (s) { 'ok' => '正确', 'bad' => '错误', 'doubt' => '存疑', _ => '开放题' };

const cardShadow = [
  BoxShadow(color: Color(0x14104030), blurRadius: 2, offset: Offset(0, 1)),
  BoxShadow(color: Color(0x0f104030), blurRadius: 12, offset: Offset(0, 4)),
];

ThemeData buildTheme() {
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(seedColor: C.accent, primary: C.accent, surface: C.card, error: C.bad),
    scaffoldBackgroundColor: C.bg,
    splashFactory: InkRipple.splashFactory,
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: C.ink, displayColor: C.ink),
    appBarTheme: const AppBarTheme(backgroundColor: C.bg, foregroundColor: C.ink, elevation: 0, scrolledUnderElevation: 0, centerTitle: false),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: C.accent,
        minimumSize: const Size(64, 52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: C.accent,
        minimumSize: const Size(64, 48),
        side: const BorderSide(color: C.accent, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
      ),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: C.accent, minimumSize: const Size(44, 44))),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      hintStyle: const TextStyle(color: Color(0xffb3bac2), fontWeight: FontWeight.w400), // 示例文字要明显比真内容浅
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: C.inputLine)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: C.inputLine)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: C.accent, width: 1.5)),
    ),
    dialogTheme: DialogThemeData(backgroundColor: C.card, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24))),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: C.ink,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      width: 420,
    ),
  );
}

/// 通用白卡片
class QCard extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  final double radius;
  final Color color;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Border? border;
  const QCard({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.radius = 14, this.color = C.card, this.onTap, this.onLongPress, this.border});
  @override
  Widget build(BuildContext context) {
    final box = Container(
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(radius), boxShadow: cardShadow, border: border),
      padding: padding,
      child: child,
    );
    if (onTap == null && onLongPress == null) return box;
    return Material(
      color: Colors.transparent,
      child: InkWell(borderRadius: BorderRadius.circular(radius), onTap: onTap, onLongPress: onLongPress, child: box),
    );
  }
}

class Tag extends StatelessWidget {
  final String text;
  final Color bg;
  final Color fg;
  const Tag(this.text, {super.key, required this.bg, required this.fg});
  factory Tag.subject(String s) {
    final c = subjectColor(s);
    return Tag(s, bg: c.$1, fg: c.$2);
  }
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(9)),
        child: Text(text, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: fg)),
      );
}

/// 筛选胶囊:选中 = 主色底白字
class Pill extends StatelessWidget {
  final String text;
  final bool selected;
  final VoidCallback onTap;
  const Pill(this.text, {super.key, required this.selected, required this.onTap});
  @override
  Widget build(BuildContext context) => Material(
        color: selected ? C.accent : C.fill,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 36, minWidth: 44),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [Text(text, style: TextStyle(fontSize: 14, fontWeight: selected ? FontWeight.w700 : FontWeight.w500, color: selected ? Colors.white : C.ink2))]),
          ),
        ),
      );
}

void toast(BuildContext context, String msg) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg, style: const TextStyle(fontSize: 15)), duration: const Duration(seconds: 3)));
}

class EmptyHint extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? sub;
  final Widget? action;
  const EmptyHint({super.key, required this.icon, required this.title, this.sub, this.action});
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 72,
              height: 72,
              decoration: const BoxDecoration(color: C.accentSoft, shape: BoxShape.circle),
              child: Icon(icon, size: 36, color: C.accent),
            ),
            const SizedBox(height: 14),
            Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700), textAlign: TextAlign.center),
            if (sub != null) ...[const SizedBox(height: 6), Text(sub!, style: const TextStyle(fontSize: 14, color: C.ink2), textAlign: TextAlign.center)],
            if (action != null) ...[const SizedBox(height: 16), action!],
          ]),
        ),
      );
}

class ErrorRetry extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const ErrorRetry({super.key, required this.message, required this.onRetry});
  @override
  Widget build(BuildContext context) => EmptyHint(
        icon: Icons.wifi_off_rounded,
        title: '没连上',
        sub: message,
        action: OutlinedButton(onPressed: onRetry, child: const Text('再试一次')),
      );
}


/// 删除前的二次确认。确认返回 true。
Future<bool> confirmDelete(BuildContext context, String title, String message) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('先不删')),
        FilledButton(key: const Key('confirmDelete'), style: FilledButton.styleFrom(backgroundColor: C.bad), onPressed: () => Navigator.pop(ctx, true), child: const Text('删除')),
      ],
    ),
  );
  return ok == true;
}

/// 整理后的题目排版:选项(①②③…、A. B. C. D.)和小题((1)(2)…)各占一行,空括号统一成“（　　）”。
List<String> stemLines(String raw) {
  var t = raw.replaceAll('\r', '').trim();
  t = t.replaceAll(RegExp(r'[（(][\s_＿　]*[）)]'), '（　　）');
  t = t.replaceAllMapped(RegExp(r'\s*([①②③④⑤⑥⑦⑧⑨⑩])'), (m) => '\n${m[1]}');
  t = t.replaceAllMapped(RegExp(r'(^|[。？?！!；;：:，,\s）)])\s*([A-D])\s*[\.．、:：]\s*'), (m) => '${m[1]}\n${m[2]}. ');
  t = t.replaceAllMapped(RegExp(r'([。？?！!；;\s])\s*([（(][1-9][）)])'), (m) => '${m[1]}\n${m[2]}');
  return t.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
}

bool isStemOption(String line) => RegExp(r'^([①②③④⑤⑥⑦⑧⑨⑩]|[A-D]\. |[（(][1-9][）)])').hasMatch(line);

/// 整理后的题目:题干一段,选项/小题各一行、稍微缩进。
class StemText extends StatelessWidget {
  final String stem;
  final double size;
  const StemText(this.stem, {super.key, this.size = 18});
  @override
  Widget build(BuildContext context) {
    final lines = stemLines(stem);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (var i = 0; i < lines.length; i++)
        Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : (isStemOption(lines[i]) ? 6 : 10), left: isStemOption(lines[i]) ? 10 : 0),
          child: Text(lines[i], style: TextStyle(fontSize: isStemOption(lines[i]) ? size - 1 : size, height: 1.6, color: C.ink, fontWeight: isStemOption(lines[i]) ? FontWeight.w400 : FontWeight.w500, letterSpacing: .3)),
        ),
    ]);
  }
}

/// 全屏看一张图:双指放大、拖动;点一下或点右上角关闭。
Future<void> openImageViewer(BuildContext context, String url) {
  return Navigator.push(
    context,
    PageRouteBuilder(
      opaque: false,
      barrierColor: Colors.black,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (ctx, _, _) => Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Stack(children: [
            Positioned.fill(
              child: GestureDetector(
                onTap: () => Navigator.pop(ctx),
                child: InteractiveViewer(
                  minScale: 1,
                  maxScale: 6,
                  // 先铺满屏幕(保持比例),再用两根手指放大
                  child: Hero(tag: url, child: CachedNetworkImage(imageUrl: url, width: double.infinity, height: double.infinity, fit: BoxFit.contain, filterQuality: FilterQuality.high)),
                ),
              ),
            ),
            Positioned(
              right: 12,
              top: 12,
              child: IconButton.filled(
                key: const Key('viewerClose'),
                style: IconButton.styleFrom(backgroundColor: const Color(0x66ffffff)),
                onPressed: () => Navigator.pop(ctx),
                icon: const Icon(Icons.close_rounded, color: Colors.white),
              ),
            ),
            const Positioned(
              left: 0,
              right: 0,
              bottom: 16,
              child: Text('两根手指可以放大 · 点一下关闭', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70, fontSize: 13)),
            ),
          ]),
        ),
      ),
    ),
  );
}

/// 题目里的图:按宽度完整显示,点一下全屏放大
/// 照片里截出来的这道题(孩子写的原样):按宽度完整显示,不裁剪,点一下全屏放大。
class CropImage extends StatelessWidget {
  final String url;
  const CropImage(this.url, {super.key});
  @override
  Widget build(BuildContext context) => GestureDetector(
        key: const Key('cropZoom'),
        onTap: () => openImageViewer(context, url),
        child: Hero(
          tag: url,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Stack(children: [
              CachedNetworkImage(imageUrl: url, width: double.infinity, fit: BoxFit.fitWidth, filterQuality: FilterQuality.high, placeholder: (_, _) => const SizedBox(height: 120, child: Center(child: CircularProgressIndicator()))),
              Positioned(
                right: 8,
                bottom: 8,
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: const BoxDecoration(color: Color(0x991f2a37), shape: BoxShape.circle),
                  child: const Icon(Icons.zoom_in_rounded, color: Colors.white, size: 20),
                ),
              ),
            ]),
          ),
        ),
      );
}

/// 题目里的图(原样从高清原图上截的):整张图按宽度缩小显示(高的图最高 320),点一下全屏放大。
class QuestionFigure extends StatefulWidget {
  final String url;
  /// AI 清晰版(设置里打开了、而且已经画好并核对过才有);有的话默认显示它,可以切回原图
  final String aiUrl;
  /// AI 清晰版还在后台画
  final bool aiWaiting;
  const QuestionFigure(this.url, {super.key, this.aiUrl = '', this.aiWaiting = false});
  @override
  State<QuestionFigure> createState() => _QuestionFigureState();
}

class _QuestionFigureState extends State<QuestionFigure> {
  bool original = false; // 有 AI 清晰版时,孩子点了“看原图”
  String get shown => widget.aiUrl.isNotEmpty && !original ? widget.aiUrl : widget.url;

  @override
  void didUpdateWidget(QuestionFigure old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) original = false;
  }

  /// 图上面一行:标明是 AI 清晰版,能切回原图;还在画的时候说一声
  Widget? get _aiBar {
    if (widget.aiUrl.isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: original ? C.fill : const Color(0xffe3f1ff), borderRadius: BorderRadius.circular(8)),
            child: Text(original ? '原图' : 'AI 清晰版 · 已核对和原图一致', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: original ? C.ink2 : const Color(0xff1d4fa8))),
          ),
          const Spacer(),
          TextButton(
            key: const Key('figureToggle'),
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
            onPressed: () => setState(() => original = !original),
            child: Text(original ? '看 AI 清晰版' : '看原图'),
          ),
        ]),
      );
    }
    if (widget.aiWaiting) {
      return const Padding(
        padding: EdgeInsets.only(bottom: 6),
        child: Text('AI 正在把这张图画清楚,好了会自动换上', style: TextStyle(fontSize: 12, color: C.ink3)),
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final bar = _aiBar;
    final fig = _figure();
    return bar == null ? fig : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [bar, fig]);
  }

  Widget _figure() {
    final url = shown;
    return GestureDetector(
      key: const Key('figureZoom'),
      onTap: () => openImageViewer(context, url),
      // 整张图都显示出来:宽图按宽度缩小,高图最高 320;框和图一样大,靠左放。
      // “点图可以放大”写在图下面,不压在图上(宽图缩小后很矮,压上去会挡住题目内容)
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Hero(
          tag: url,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 320),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: CachedNetworkImage(imageUrl: url, fit: BoxFit.contain, filterQuality: FilterQuality.high, placeholder: (_, _) => const SizedBox(height: 100, width: 100)),
            ),
          ),
        ),
        const Padding(
          padding: EdgeInsets.only(top: 4),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.zoom_in_rounded, size: 16, color: C.ink3),
            SizedBox(width: 2),
            Text('点图可以放大', style: TextStyle(fontSize: 12, color: C.ink3)),
          ]),
        ),
      ]),
    );
  }
}
