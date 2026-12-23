import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart' show Options, ResponseType;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'camera.dart';
import 'main.dart';
import 'mistakes.dart' show VariantTag;
import 'store.dart';
import 'theme.dart';

// 点了“确定”卷子就是待回传(打不打印没法知道,出了卷子就能拍照回传批改);draft 是以前的“待打印”,也算待回传
const paperStatus = {'compose': '未确定', 'draft': '待回传', 'printed': '待回传', 'returned': '已回传'};
bool paperWaiting(Map p) => (p['status'] == 'printed' || p['status'] == 'draft') && p['grading'] != true && p['genStatus'] == 'ready';
(Color, Color) paperStatusColor(String s) => switch (s) {
      'compose' => (C.doubtSoft, C.doubtInk),
      'draft' || 'printed' => (const Color(0xffe0edff), const Color(0xff1d4fa8)),
      _ => (C.okSoft, C.okInk),
    };

pw.Font? _font;
Future<pw.Font> _loadFont() async => _font ??= pw.Font.ttf(await rootBundle.load('assets/fonts/LXGWWenKaiLite-Regular.ttf'));

/// 卷子上印的题图:设置里开了“题图 AI 清晰版”、而且已经画好,就印清晰版,不然印原图
String paperFigureUrl(Map it) {
  final ai = '${it['figureAiUrl'] ?? ''}';
  return Store.I.aiFigure && ai.isNotEmpty ? ai : '${it['figureUrl'] ?? ''}';
}

final _figBytes = <String, Uint8List>{}; // 预览每改一次就重新排版,题图不用每次都重新下载

Future<Map<String, pw.MemoryImage>> _loadFigures(List<Map> items) async {
  final out = <String, pw.MemoryImage>{};
  for (final it in items) {
    final u = paperFigureUrl(it);
    if (u.isEmpty || out.containsKey(u)) continue;
    try {
      final b = _figBytes[u] ??= Uint8List.fromList((await Store.I.dio.get<List<int>>(Store.I.url(u), options: Options(responseType: ResponseType.bytes))).data!);
      out[u] = pw.MemoryImage(b);
    } catch (_) {} // 图取不到就只印文字
  }
  return out;
}

/// 卷子上中文的换行:一个字一个字地可以换行,但空括号“（　　）”不拆开、数字算式不拆开,
/// 句末标点和右括号不放在行首、左括号左引号不放在行尾。(pdf 默认只在空格处换行,空括号里的空格会被拆到两行)
final _tokenRe = RegExp(r'[（(][\s　_＿]*[）)]|[A-Za-z0-9.+\-−×÷=＝<>＜＞%_＿]+|\s|.');
const _closing = '，。、；：？！）」』”’》〉,.;:?!)';
const _opening = '（「『“‘《〈(';
List<String> splitZh(String line) {
  final out = <String>[];
  for (final m in _tokenRe.allMatches(line)) {
    final t = m[0]!;
    if (out.isNotEmpty && t.length == 1 && _closing.contains(t)) {
      out[out.length - 1] += t;
    } else if (out.isNotEmpty && out.last.length == 1 && _opening.contains(out.last)) {
      out[out.length - 1] += t;
    } else {
      out.add(t);
    }
  }
  return out;
}

/// A4 纵向练习卷:卷头(昵称、专题、日期、批次码)、题目(选项/小题各占一行,有图的把图印在题目下面)、题下留白、
/// 四角定位块、页脚批次码与页码;答案为独立末页。
Future<Uint8List> buildPaperPdf(Map p, String kidName, {required bool withAnswers}) async {
  final font = await _loadFont();
  final doc = pw.Document(title: '${p['title']} ${p['id']}', author: '清错本');
  final items = (p['items'] as List).cast<Map>();
  final figs = await _loadFigures(items);
  final base = pw.TextStyle(font: font, fontSize: 13, lineSpacing: 3);
  // 按中文规则换行的文字(空格自己算一个“字”,所以词间距设成 0)
  // 全角空格换成半角空格再排:这个字体的全角空格画出来像个顿号,空括号“（　　）”会印成“（、、）”
  pw.Widget txt(String t, [pw.TextStyle? st]) => pw.Text(t.replaceAll('　', '   '), style: (st ?? base).copyWith(wordSpacing: 0), lineSplitter: splitZh);
  final theme = pw.PageTheme(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(42, 40, 42, 36),
    theme: pw.ThemeData.withFont(base: font, bold: font),
    buildBackground: (ctx) => pw.FullPage(
      ignoreMargins: true,
      child: pw.Stack(children: [
        for (final a in [pw.Alignment.topLeft, pw.Alignment.topRight, pw.Alignment.bottomLeft, pw.Alignment.bottomRight])
          pw.Align(alignment: a, child: pw.Container(margin: const pw.EdgeInsets.all(18), width: 12, height: 12, color: PdfColors.black)),
      ]),
    ),
  );
  pw.Widget footer(pw.Context ctx) => pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        pw.Text('清错本 · ${p['id']}', style: pw.TextStyle(font: font, fontSize: 9, color: PdfColors.grey700)),
        pw.Text('第 ${ctx.pageNumber} 页 / 共 ${ctx.pagesCount} 页', style: pw.TextStyle(font: font, fontSize: 9, color: PdfColors.grey700)),
      ]);
  pw.Widget header(String title) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
          pw.Expanded(child: pw.Text(title, style: pw.TextStyle(font: font, fontSize: 20))),
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: pw.BoxDecoration(border: pw.Border.all(width: 1.2), borderRadius: pw.BorderRadius.circular(4)),
            child: pw.Text('${p['id']}', style: pw.TextStyle(font: font, fontSize: 13, letterSpacing: 1)),
          ),
        ]),
        pw.SizedBox(height: 8),
        pw.Row(children: [
          pw.Text('姓名:$kidName', style: base.copyWith(fontSize: 11)),
          pw.SizedBox(width: 24),
          pw.Text('学科:${p['subject']}', style: base.copyWith(fontSize: 11)),
          pw.SizedBox(width: 24),
          pw.Text('日期:${p['dayLabel']}', style: base.copyWith(fontSize: 11)),
          pw.Spacer(),
          pw.Text('共 ${items.length} 题', style: base.copyWith(fontSize: 11)),
        ]),
        pw.SizedBox(height: 6),
        pw.Divider(thickness: 1.2, height: 1),
        pw.SizedBox(height: 12),
      ]);
  // 题下留白:按题型估计孩子需要的书写空间(够写就行,不浪费纸)
  double gap(Map it) {
    final t = '${it['text']}', a = '${it['answer']}';
    final lines = stemLines(t);
    // 选择题(①②③、A B C D):答案填在括号里
    if (lines.any((l) => RegExp(r'^([①②③④⑤⑥⑦⑧⑨⑩]|[A-D]\. )').hasMatch(l))) return 16;
    if (t.contains('竖式') || t.contains('脱式') || t.contains('解方程')) return 90;
    // 应用题:要写算式和答句
    if ((t.contains('多少') || t.contains('几') || t.contains('?') || t.contains('？')) && t.length > 20) return 64;
    // 填空:答案写在括号、横线上
    if (t.contains('(') || t.contains('（') || t.contains('__') || t.contains('□')) return 16;
    return a.length > 6 ? 40 : 24;
  }

  // 短的口算题(一行、没有图、不用列竖式):一行排三道,答案写在等号后面
  bool short(Map it) {
    final t = '${it['text']}'.trim();
    if ('${it['figureUrl'] ?? ''}'.isNotEmpty || stemLines(t).length > 1) return false;
    if (t.contains('竖式') || t.contains('脱式') || t.contains('解方程')) return false;
    return t.length <= 18 && '${it['answer']}'.length <= 8;
  }

  pw.Widget no(Map it) => pw.SizedBox(width: 24, child: pw.Text('${it['no']}.', style: base));
  // 每道题标出是原题还是变式题
  pw.Widget tag(Map it) => pw.Container(
        margin: const pw.EdgeInsets.only(right: 5, top: 1),
        padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 1),
        decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey600, width: 0.6), borderRadius: const pw.BorderRadius.all(pw.Radius.circular(3))),
        child: pw.Text(it['kind'] == 'variant' ? '变式' : '原题', style: base.copyWith(fontSize: 8, color: PdfColors.grey700)),
      );

  // 题目:题干一段,选项/小题各一行、稍微缩进。有图的:不宽的图放在题目右边,很宽的图(路线图等)放在下面
  pw.Widget stem(Map it) {
    // 选项都很短(如“①48 ②56 ③58”)就排在一行,省纸
    final lines = stemLines('${it['text']}');
    final opts = lines.where((l) => RegExp(r'^([①②③④⑤⑥⑦⑧⑨⑩]|[A-D]\. )').hasMatch(l)).toList();
    final inline = opts.length >= 2 && opts.every((l) => l.length <= 14);
    final text = pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      for (final l in lines)
        if (!inline || !opts.contains(l)) pw.Padding(padding: pw.EdgeInsets.only(left: isStemOption(l) ? 12 : 0, bottom: 2), child: txt(l)),
      if (inline)
        pw.Padding(
          padding: const pw.EdgeInsets.only(left: 12, bottom: 2),
          child: pw.Wrap(spacing: 28, runSpacing: 2, children: [for (final l in opts) txt(l)]),
        ),
    ]);
    final img = figs[paperFigureUrl(it)];
    if (img == null) return text;
    final w = (img.width ?? 100).toDouble(), h = (img.height ?? 100).toDouble();
    if (w / h < 2.2) {
      final k = math.min(math.min(170 / w, 150 / h), 1.5);
      return pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Expanded(child: text),
        pw.SizedBox(width: 10),
        pw.Image(img, width: w * k, height: h * k, fit: pw.BoxFit.contain),
      ]);
    }
    final k = math.min(math.min(430 / w, 120 / h), 1.5);
    return pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      text,
      pw.Padding(padding: const pw.EdgeInsets.only(top: 4), child: pw.Image(img, width: w * k, height: h * k, fit: pw.BoxFit.contain)),
    ]);
  }

  // 一道一道排:连着的短口算题三道一行,别的题占一整行。每行是单独的一块,换页只在两行之间
  final body = <pw.Widget>[header('${p['title']}')];
  for (var i = 0; i < items.length;) {
    if (short(items[i])) {
      final run = <Map>[];
      while (i < items.length && short(items[i]) && run.length < 3) {
        run.add(items[i++]);
      }
      body.add(pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 22),
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          for (var c = 0; c < 3; c++)
            pw.Expanded(
              child: c < run.length
                  ? pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [no(run[c]), tag(run[c]), pw.Expanded(child: txt('${run[c]['text']}'))])
                  : pw.SizedBox(),
            ),
        ]),
      ));
    } else {
      final it = items[i++];
      body.add(pw.Padding(
        padding: pw.EdgeInsets.only(bottom: gap(it) + 8),
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [no(it), tag(it), pw.Expanded(child: stem(it))]),
      ));
    }
  }
  doc.addPage(pw.MultiPage(pageTheme: theme, footer: footer, build: (ctx) => body));

  if (withAnswers) {
    // 答案页:短答案四个一行,长的单占一行
    final rows = <pw.Widget>[header('${p['title']} · 答案')];
    pw.Widget ans(Map it) => pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [no(it), pw.Expanded(child: txt('${it['answer']}'))]);
    for (var i = 0; i < items.length;) {
      if ('${items[i]['answer']}'.length <= 8) {
        final run = <Map>[];
        while (i < items.length && '${items[i]['answer']}'.length <= 8 && run.length < 4) {
          run.add(items[i++]);
        }
        rows.add(pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 8),
          child: pw.Row(children: [for (var c = 0; c < 4; c++) pw.Expanded(child: c < run.length ? ans(run[c]) : pw.SizedBox())]),
        ));
      } else {
        rows.add(pw.Padding(padding: const pw.EdgeInsets.only(bottom: 8), child: ans(items[i++])));
      }
    }
    doc.addPage(pw.MultiPage(pageTheme: theme, footer: footer, build: (ctx) => rows));
  }
  return doc.save();
}

/// 删掉一张练习卷:先说清楚删了会怎样,确认了再删。删掉了返回 true。
Future<bool> deletePaper(BuildContext context, Map p) async {
  final msg = switch (p['status']) {
    'printed' || 'draft' => '这张卷子还没回传。删掉后,卷子里的错题回到“待攻克”,打印出来的纸就不用回传了。',
    'returned' => '卷子和回传结果一起删掉;错题掌握情况、做错进了错题集的变式题都保留。',
    _ => '删掉后这张卷子就没有了,要的话可以重新出。',
  };
  if (!await confirmDelete(context, '删掉练习卷 ${p['id']}?', msg) || !context.mounted) return false;
  try {
    await Store.I.delete('/api/papers/${p['id']}');
    if (context.mounted) toast(context, '已删除');
    return true;
  } on ApiError catch (e) {
    if (context.mounted) toast(context, e.message);
    return false;
  }
}

// ---------------- 练习卷列表 ----------------
class PapersPage extends StatefulWidget {
  final bool active;
  const PapersPage({super.key, required this.active});
  @override
  State<PapersPage> createState() => _PapersPageState();
}

class _PapersPageState extends State<PapersPage> {
  final s = Store.I;
  List items = [];
  String filter = '';
  bool loading = true;
  String? error;
  StreamSubscription? _sub;
  String? watch; // 正在等回传结果的练习卷
  bool _routeOpen = false;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = s.events.stream.listen((e) {
      if (['paper', 'child', 'reconnected', 'queue'].contains(e['type'])) _load();
    });
    _poll = Timer.periodic(const Duration(seconds: 6), (_) {
      if (items.any((p) => p['grading'] == true || p['genStatus'] == 'generating')) _load();
    });
  }

  @override
  void didUpdateWidget(PapersPage old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _load();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (!s.authed) return;
    try {
      final r = await s.get('/api/children/${s.cid}/papers');
      if (!mounted) return;
      setState(() { items = r['items']; loading = false; error = null; });
      // 回传批改完成后自动打开结果
      if (watch != null && widget.active && !_routeOpen) {
        final p = items.cast<Map?>().firstWhere((x) => x!['id'] == watch, orElse: () => null);
        if (p != null && p['status'] == 'returned' && p['grading'] != true) {
          watch = null;
          _push(ResultPage(paper: p));
        }
      }
    } on ApiError catch (e) {
      if (mounted) setState(() { loading = false; error = e.message; });
    }
  }

  Future<void> _push(Widget page) async {
    _routeOpen = true;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    _routeOpen = false;
    _load();
  }

  Future<void> _return(Map p) async {
    final ok = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => CameraPage(paper: p)));
    if (ok == true && mounted) {
      watch = p['id'];
      toast(context, '已提交,批改好了会自动打开结果');
      _load();
    }
  }

  Future<void> _pickReturn() async {
    final waiting = items.where((p) => paperWaiting(p)).toList();
    if (waiting.length == 1) return _return(waiting.first);
    final p = await showModalBottomSheet<Map>(
      context: context,
      backgroundColor: C.card,
      constraints: const BoxConstraints(maxWidth: 480),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(18), children: [
          const Text('这是哪一张练习卷?', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          const Text('对照卷子右上角的编号选一下', style: TextStyle(fontSize: 14, color: C.ink2)),
          const SizedBox(height: 10),
          for (final p in waiting)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Tag.subject(p['subject']),
              title: Text('${p['title']}', style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${p['id']} · ${p['dayLabel']} · ${(p['items'] as List).length} 题'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.pop(ctx, p),
            ),
        ]),
      ),
    );
    if (p != null) _return(p);
  }

  @override
  Widget build(BuildContext context) {
    final shown = filter.isEmpty ? items : items.where((p) => (p['status'] == 'draft' ? 'printed' : p['status']) == filter).toList();
    final waiting = items.where((p) => paperWaiting(p)).length;
    final uploading = s.queue.where((q) => q.kind == 'paper').map((q) => q.paperId).toSet();
    Widget body;
    if (error != null && items.isEmpty) {
      body = ErrorRetry(message: error!, onRetry: _load);
    } else if (loading && items.isEmpty) {
      body = const Center(child: CircularProgressIndicator());
    } else if (shown.isEmpty) {
      body = EmptyHint(icon: Icons.description_rounded, title: items.isEmpty ? '还没有练习卷' : '这里是空的', sub: items.isEmpty ? '从错题里挑几道,出同类题再练一练' : null);
    } else {
      body = GridView.builder(
        padding: const EdgeInsets.only(bottom: 20),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: isTablet(context) ? 2 : 1, mainAxisSpacing: 12, crossAxisSpacing: 12, mainAxisExtent: 176),
        itemCount: shown.length,
        itemBuilder: (_, i) => _card(shown[i], uploading.contains(shown[i]['id'])),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Expanded(child: Text('练习卷', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700))),
          if (waiting > 0) ...[
            OutlinedButton.icon(key: const Key('returnPaper'), onPressed: _pickReturn, icon: const Icon(Icons.photo_camera_rounded), label: const Text('拍照回传练习卷')),
            const SizedBox(width: 10),
          ],
          FilledButton.icon(key: const Key('newPaper'), onPressed: () => _push(const ComposePage()), icon: const Icon(Icons.add_rounded), label: const Text('新建练习卷')),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          for (final o in const [('', '全部'), ('printed', '待回传'), ('returned', '已回传')])
            Padding(padding: const EdgeInsets.only(right: 8), child: Pill(o.$2, selected: filter == o.$1, onTap: () => setState(() => filter = o.$1))),
        ]),
        const SizedBox(height: 12),
        Expanded(child: body),
      ]),
    );
  }

  Widget _card(Map p, bool uploading) {
    final sc = paperStatusColor(p['status']);
    final grading = p['grading'] == true || uploading;
    final gen = p['genStatus'];
    Widget action;
    if (gen == 'generating') {
      action = Text('出题中 ${p['genDone']}/${p['genTotal']}…', style: const TextStyle(color: C.doubtInk, fontWeight: FontWeight.w700));
    } else if (gen == 'failed') {
      action = OutlinedButton(
        onPressed: () async {
          try {
            await s.post('/api/papers/${p['id']}/regenerate');
          } on ApiError catch (e) {
            if (mounted) toast(context, e.message);
          }
          _load();
        },
        child: const Text('出题没成功,重试'));
    } else if (grading) {
      action = const Row(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5)),
        SizedBox(width: 8),
        Text('批改中…', style: TextStyle(color: C.ink2, fontWeight: FontWeight.w700)),
      ]);
    } else if (p['status'] == 'printed' || p['status'] == 'draft') {
      // 出了卷子就能拍照回传;打印在“打印”里(看卷子、打印、导出 PDF)
      action = Row(mainAxisSize: MainAxisSize.min, children: [
        OutlinedButton.icon(key: Key('paperPrint${p['id']}'), onPressed: () => _push(PaperPage(id: p['id'])), style: OutlinedButton.styleFrom(minimumSize: const Size(64, 44)), icon: const Icon(Icons.print_rounded, size: 20), label: const Text('打印')),
        const SizedBox(width: 8),
        FilledButton.icon(key: Key('paperReturn${p['id']}'), onPressed: () => _return(p), style: FilledButton.styleFrom(minimumSize: const Size(64, 44)), icon: const Icon(Icons.photo_camera_rounded, size: 20), label: const Text('拍照回传')),
      ]);
    } else {
      action = OutlinedButton(onPressed: () => _push(ResultPage(paper: p)), style: OutlinedButton.styleFrom(minimumSize: const Size(64, 44)), child: const Text('查看结果'));
    }
    return QCard(
      key: Key('paper${p['id']}'),
      onTap: gen == 'ready' ? () => _push(p['status'] == 'returned' ? ResultPage(paper: p) : PaperPage(id: p['id'])) : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Tag.subject(p['subject']),
          const SizedBox(width: 6),
          Tag(paperStatus[p['status']] ?? '', bg: sc.$1, fg: sc.$2),
          const Spacer(),
          Text('${p['id']}', style: const TextStyle(fontSize: 13, color: C.ink3, fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: 8),
        Text('${p['title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        Text('${p['dayLabel']} · ${(p['picks'] as List).length} 道错题 · 共 ${(p['items'] as List).length} 题', style: const TextStyle(fontSize: 13, color: C.ink2)),
        const Spacer(),
        Row(children: [
          IconButton(
            key: Key('paperDel${p['id']}'),
            tooltip: '删除这张练习卷',
            onPressed: grading
                ? null
                : () async {
                    if (await deletePaper(context, p)) _load();
                  },
            icon: const Icon(Icons.delete_outline_rounded, color: C.ink3),
          ),
          const Spacer(),
          action,
        ]),
      ]),
    );
  }
}

// ---------------- 新建练习卷:选错题 ----------------
class ComposePage extends StatefulWidget {
  final List<int>? preselect;
  const ComposePage({super.key, this.preselect});
  @override
  State<ComposePage> createState() => _ComposePageState();
}

class _ComposePageState extends State<ComposePage> {
  final s = Store.I;
  List items = [];
  final picked = <int>{};
  String mode = 'variant';
  int per = 2;
  bool loading = true;
  DateTimeRange? range; // 日历上选的起止日期;null = 全部时间

  static String _ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  List get shown {
    final r = range;
    if (r == null) return items;
    final a = _ymd(r.start), b = _ymd(r.end);
    return [for (final m in items) if ('${m['day']}'.compareTo(a) >= 0 && '${m['day']}'.compareTo(b) <= 0) m];
  }

  /// 换时间段:只看这段时间的错题,并默认全部勾上
  void _setRange(DateTimeRange? r) => setState(() {
        range = r;
        picked
          ..clear()
          ..addAll(shown.map((m) => m['id'] as int));
      });

  Future<void> _pickRange() async {
    final n = DateTime.now();
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(n.year - 2),
      lastDate: n,
      initialDateRange: range ?? DateTimeRange(start: n.subtract(const Duration(days: 6)), end: n),
      helpText: '选一段时间',
      saveText: '确定',
      builder: (ctx, child) => Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520, maxHeight: 640), child: ClipRRect(borderRadius: BorderRadius.circular(20), child: child))),
    );
    if (r == null || !mounted) return;
    _setRange(r);
  }
  String? error;
  Map? generating;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await s.get('/api/children/${s.cid}/mistakes', q: {'state': 'todo'});
      if (!mounted) return;
      setState(() {
        items = r['items'];
        loading = false;
        if (widget.preselect != null) {
          range = null;
          picked
            ..clear()
            ..addAll(items.where((m) => widget.preselect!.contains(m['id'])).map((m) => m['id'] as int));
        } else {
          // 默认本周(周一到今天)
          final n = DateTime.now(), t = DateTime(n.year, n.month, n.day);
          range = DateTimeRange(start: t.subtract(Duration(days: t.weekday - 1)), end: t);
          picked
            ..clear()
            ..addAll(shown.map((m) => m['id'] as int));
        }
      });
    } on ApiError catch (e) {
      if (mounted) setState(() { loading = false; error = e.message; });
    }
  }

  int get _total => mode == 'variant' ? picked.length * (1 + per) : picked.length;

  Future<void> _start() async {
    if (picked.isEmpty) return toast(context, '至少勾选 1 道错题');
    // 二次确认:说清楚要出多少道题
    final n = picked.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('出一张 $_total 道题的练习卷?'),
        content: Text(
          mode == 'variant'
              ? '选了 $n 道错题,每道出原题 1 道 + 变式题 $per 道,一共 $_total 道题(原题 $n 道、变式题 ${n * per} 道)。\n\n变式题要现出,大约等半分钟到一分钟,出好了会提醒你。'
              : '选了 $n 道错题,把这 $n 道原题重新出一遍,一共 $_total 道题。',
          style: const TextStyle(fontSize: 16, height: 1.55),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('再想想')),
          FilledButton(key: const Key('confirmCompose'), onPressed: () => Navigator.pop(ctx, true), child: Text('开始出题 · $_total 题')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final ids = [for (final m in items) if (picked.contains(m['id'])) m['id']];
      final p = await s.post('/api/children/${s.cid}/papers', {'mistakeIds': ids, 'mode': mode, 'perCount': per});
      if (!mounted) return;
      setState(() => generating = p);
      _watch();
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  void _watch() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) async {
      try {
        final p = await s.get('/api/papers/${generating!['id']}');
        if (!mounted) return;
        setState(() => generating = p);
        if (p['genStatus'] == 'ready') {
          _timer?.cancel();
          Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => PaperPage(id: p['id'])));
        } else if (p['genStatus'] == 'failed') {
          _timer?.cancel();
        }
      } catch (_) {}
    });
  }

  @override
  Widget build(BuildContext context) {
    if (generating != null) return _progress();
    final list = shown;
    final all = list.isNotEmpty && list.every((m) => picked.contains(m['id']));
    Widget body;
    if (error != null) {
      body = ErrorRetry(message: error!, onRetry: _load);
    } else if (loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (items.isEmpty) {
      body = const EmptyHint(icon: Icons.emoji_events_rounded, title: '没有待攻克的错题', sub: '拍照检查作业后,做错的题会出现在这里');
    } else {
      final r = range;
      final ranges = Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Row(children: [
          OutlinedButton.icon(
            key: const Key('rangePick'),
            onPressed: _pickRange,
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 44)),
            icon: const Icon(Icons.calendar_month_rounded, size: 20),
            label: Text(r == null ? '按日期选' : '${r.start.month}月${r.start.day}日 - ${r.end.month}月${r.end.day}日'),
          ),
          if (r != null) ...[const SizedBox(width: 4), TextButton(key: const Key('rangeClear'), onPressed: () => _setRange(null), child: const Text('看全部'))],
          const Spacer(),
          Text(r == null ? '全部时间 · ${list.length} 道' : '这段时间 · ${list.length} 道', style: const TextStyle(fontSize: 14, color: C.ink2, fontWeight: FontWeight.w700)),
        ]),
      );
      body = Column(children: [
        ranges,
        Expanded(child: list.isEmpty
          ? const EmptyHint(icon: Icons.event_available_rounded, title: '这段时间没有待攻克的错题', sub: '换一个时间段看看')
          : ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: list.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (_, i) {
          final m = list[i], q = m['question'];
          final on = picked.contains(m['id']);
          return QCard(
            key: Key('pick${m['id']}'),
            border: Border.all(color: on ? C.accent : Colors.transparent, width: 2),
            padding: const EdgeInsets.all(12),
            onTap: () => setState(() => on ? picked.remove(m['id']) : picked.add(m['id'])),
            child: Row(children: [
              Icon(on ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded, color: on ? C.accent : C.ink3, size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [Tag.subject(m['subject']), if (m['source'] == 'variant') ...[const SizedBox(width: 6), const VariantTag()], const SizedBox(width: 8), Expanded(child: Text('${q['knowledgePoint']} · ${m['causeType']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: C.ink2))), Text('${m['dayLabel']}', style: const TextStyle(fontSize: 12, color: C.ink3))]),
                  const SizedBox(height: 6),
                  Text('${q['stem']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, height: 1.4, fontFamily: 'serif')),
                ]),
              ),
            ]),
          );
        },
      )),
      ]);
    }
    final side = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('怎么出题', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      const SizedBox(height: 10),
      for (final o in const [('variant', '原题 + 同类变式题', '先重做原题,再做几道容易犯同样错误的新题'), ('orig', '只重做原错题', '把做错的题原样再做一遍')])
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: QCard(
            border: Border.all(color: mode == o.$1 ? C.accent : C.stroke, width: mode == o.$1 ? 2 : 1),
            padding: const EdgeInsets.all(12),
            onTap: () => setState(() => mode = o.$1),
            child: Row(children: [
              Icon(mode == o.$1 ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded, color: mode == o.$1 ? C.accent : C.ink3),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(o.$2, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)), Text(o.$3, style: const TextStyle(fontSize: 13, color: C.ink2))])),
            ]),
          ),
        ),
      if (mode == 'variant') ...[
        const SizedBox(height: 4),
        const Text('每道错题出几道变式题', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: C.ink2)),
        const SizedBox(height: 8),
        Row(children: [for (final n in [1, 2, 3]) Padding(padding: const EdgeInsets.only(right: 8), child: Pill('$n 道', selected: per == n, onTap: () => setState(() => per = n)))]),
      ],
      const SizedBox(height: 14),
      Text('出题难度按${s.child?['grade']}来。', style: const TextStyle(fontSize: 13, color: C.ink2)),
      const Spacer(),
      FilledButton(key: const Key('startCompose'), onPressed: picked.isEmpty ? null : _start, child: Text(picked.isEmpty ? '先勾选错题' : '开始出题 · ${picked.length} 道错题 · 共 $_total 题')),
    ]);
    return Scaffold(
      appBar: AppBar(
        title: const Text('新建练习卷', style: TextStyle(fontWeight: FontWeight.w700)),
        actions: [if (items.isNotEmpty) TextButton(key: const Key('pickAll'), onPressed: () => setState(() => all ? picked.clear() : picked.addAll(list.map((m) => m['id'] as int))), child: Text(all ? '取消全选' : '全选')), const SizedBox(width: 8)],
      ),
      body: SafeArea(
        child: isTablet(context)
            ? Row(children: [Expanded(child: body), Container(width: 380, color: C.card, padding: const EdgeInsets.all(18), child: side)])
            : Column(children: [Expanded(child: body), Container(height: 380, color: C.card, padding: const EdgeInsets.all(16), child: side)]),
      ),
    );
  }

  /// 出题中途退出:这张还没确定的卷子不要了
  Future<void> _quitGenerating() async {
    final failed = generating?['genStatus'] == 'failed';
    if (!failed) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('不出这张卷子了?'),
          content: const Text('题目还在出,退出后这张卷子就不要了。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('接着等')),
            FilledButton(key: const Key('quitCompose'), style: FilledButton.styleFrom(backgroundColor: C.bad), onPressed: () => Navigator.pop(ctx, true), child: const Text('不出了')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    _timer?.cancel();
    try {
      await s.delete('/api/papers/${generating!['id']}');
    } catch (_) {}
    if (mounted) Navigator.pop(context);
  }

  Widget _progress() {
    final p = generating!;
    final failed = p['genStatus'] == 'failed';
    final total = (p['genTotal'] as int?) ?? 1, done = (p['genDone'] as int?) ?? 0;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _quitGenerating();
      },
      child: Scaffold(
      appBar: AppBar(leading: BackButton(onPressed: _quitGenerating)),
      body: Center(
        child: SizedBox(
          width: 420,
          child: QCard(
            radius: 24,
            padding: const EdgeInsets.all(28),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(failed ? Icons.error_rounded : Icons.auto_awesome_rounded, size: 48, color: failed ? C.bad : C.accent),
              const SizedBox(height: 12),
              Text(failed ? '出题没成功' : '正在出题…', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(failed ? '网络可能不太好,再试一次' : '第 ${done.clamp(0, total)} / $total 道错题的同类题已出好', style: const TextStyle(color: C.ink2)),
              const SizedBox(height: 16),
              if (!failed) ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: total == 0 ? null : done / total, minHeight: 8, backgroundColor: C.line)),
              if (failed)
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  TextButton(onPressed: _quitGenerating, child: const Text('返回')),
                  const SizedBox(width: 10),
                  FilledButton(
                    onPressed: () async {
                      try {
                        final r = await s.post('/api/papers/${p['id']}/regenerate');
                        setState(() => generating = r);
                        _watch();
                      } on ApiError catch (e) {
                        if (mounted) toast(context, e.message);
                      }
                    },
                    child: const Text('重试'),
                  ),
                ]),
            ]),
          ),
        ),
      ),
      ),
    );
  }
}

// ---------------- 练习卷预览 / 打印 ----------------
class PaperPage extends StatefulWidget {
  final String id;
  const PaperPage({super.key, required this.id});
  @override
  State<PaperPage> createState() => _PaperPageState();
}

class _PaperPageState extends State<PaperPage> {
  final s = Store.I;
  Map? p;
  String? error;
  bool withAnswers = false;
  bool busy = false;

  bool get composing => p?['status'] == 'compose'; // 刚出好、还没点“确定”

  @override
  void initState() {
    super.initState();
    withAnswers = s.family?['printWithAnswers'] == true;
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await s.get('/api/papers/${widget.id}');
      if (mounted) setState(() { p = r; error = null; });
    } on ApiError catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  Future<void> _edit(String action, Map body) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final r = await s.post('/api/papers/${widget.id}/$action', body);
      if (mounted) setState(() => p = r);
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// 看过题目、点了“确定”:卷子才放进练习卷列表,待回传(可以打印出来做,做完拍照回传)
  Future<void> _confirm() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final r = await s.post('/api/papers/${widget.id}/confirm');
      if (!mounted) return;
      setState(() => p = r);
      toast(context, '卷子出好了:可以打印出来做,做完点“拍照回传”批改');
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// 没点“确定”就退出:这张卷子不要了
  Future<void> _discard() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('不要这张卷子了?'),
        content: const Text('还没点“确定”,退出后这张卷子就不保存了。'),
        actions: [
          TextButton(key: const Key('discardCancel'), onPressed: () => Navigator.pop(ctx, false), child: const Text('接着看')),
          FilledButton(key: const Key('discardPaper'), style: FilledButton.styleFrom(backgroundColor: C.bad), onPressed: () => Navigator.pop(ctx, true), child: const Text('不要了')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await s.delete('/api/papers/${widget.id}');
    } catch (_) {}
    if (mounted) Navigator.pop(context);
  }

  Future<void> _print() async {
    try {
      final bytes = await buildPaperPdf(p!, s.child!['name'], withAnswers: withAnswers);
      final ok = await Printing.layoutPdf(onLayout: (_) async => bytes, name: '清错本_${p!['id']}', format: PdfPageFormat.a4);
      if (ok && mounted) toast(context, '打印好了。做完后点“拍照回传”批改');
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message);
    } catch (_) {
      if (mounted) toast(context, '没找到打印机,可以改用“导出 / 分享 PDF”');
    }
  }

  Future<void> _share() async {
    try {
      final bytes = await buildPaperPdf(p!, s.child!['name'], withAnswers: withAnswers);
      final ok = await Printing.sharePdf(bytes: bytes, filename: '清错本_${s.child!['name']}_${p!['subject']}_${p!['id']}.pdf');
      if (ok && mounted) toast(context, '已导出。做完后点“拍照回传”批改');
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message);
    } catch (_) {
      if (mounted) toast(context, '导出没成功,再试一次');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (p == null) {
      return Scaffold(appBar: AppBar(), body: error != null ? ErrorRetry(message: error!, onRetry: _load) : const Center(child: CircularProgressIndicator()));
    }
    final paper = p!;
    final status = '${paper['status']}';
    final editable = status == 'compose'; // 点了“确定”就不能再改(可能已经打印出来做了)
    final items = (paper['items'] as List).cast<Map>();
    final sc = paperStatusColor(status);
    final list = ListView(padding: const EdgeInsets.all(14), children: [
      Row(children: [Tag.subject(paper['subject']), const SizedBox(width: 6), Tag(paperStatus[status] ?? '', bg: sc.$1, fg: sc.$2), const Spacer(), Text('${paper['id']}', style: const TextStyle(fontWeight: FontWeight.w700, color: C.ink2))]),
      const SizedBox(height: 10),
      if (composing)
        Container(
          padding: const EdgeInsets.all(12),
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(color: C.doubtSoft, borderRadius: BorderRadius.circular(14)),
          child: const Text('看看题目合不合适:不合适的可以“换一题”或“剔除”,右边的卷子会跟着变。都满意了点右下角“确定”,这张卷子才会放进练习卷,之后就能打印、做完拍照回传。', style: TextStyle(fontSize: 14, color: C.doubtInk, height: 1.5)),
        )
      else
        // 点了“确定”的卷子:题目不能再改,做完拍照回传
        const Padding(padding: EdgeInsets.only(bottom: 8), child: Text('卷子已经出好,题目不能再改。打印出来做,做完点右下角“拍照回传”批改。', style: TextStyle(fontSize: 13, color: C.ink2))),
      for (final it in items)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: QCard(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Text('第 ${it['no']} 题', style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(width: 8),
                Tag(it['kind'] == 'orig' ? '原错题' : '变式题', bg: it['kind'] == 'orig' ? C.badSoft : C.accentSoft, fg: it['kind'] == 'orig' ? C.badInk : C.accentInk),
              ]),
              const SizedBox(height: 6),
              StemText('${it['text']}', size: 15),
              if ('${it['figureUrl'] ?? ''}'.isNotEmpty) ...[
                const SizedBox(height: 8),
                QuestionFigure(s.url(it['figureUrl']), aiUrl: s.aiFigure ? s.url(it['figureAiUrl']) : ''),
              ],
              if (editable)
                Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  if (it['kind'] == 'variant') TextButton.icon(key: Key('swap${it['no']}'), onPressed: busy ? null : () => _edit('swap', {'pick': it['pick'], 'vi': it['vi']}), icon: const Icon(Icons.autorenew_rounded, size: 18), label: const Text('换一题')),
                  TextButton.icon(
                    key: Key('drop${it['no']}'),
                    onPressed: busy || items.length <= 1 ? null : () => _edit('drop', {'pick': it['pick'], 'vi': it['vi']}),
                    style: TextButton.styleFrom(foregroundColor: C.bad),
                    icon: const Icon(Icons.remove_circle_outline_rounded, size: 18),
                    label: const Text('剔除'),
                  ),
                ]),
            ]),
          ),
        ),
    ]);
    // 按 A4 纸一页一页看:一整页正好放进预览区,上下滑看下一页
    final preview = Container(
      color: C.canvas,
      child: LayoutBuilder(
        builder: (_, c) => PdfPreview(
          key: ValueKey('${paper['items'].length}-${paper['items'].map((e) => e['text']).join().hashCode}-$withAnswers'),
          build: (_) => buildPaperPdf(paper, s.child!['name'], withAnswers: withAnswers),
          useActions: false,
          dpi: 160,
          maxPageWidth: math.min(c.maxWidth - 32, (c.maxHeight - 28) / PdfPageFormat.a4.height * PdfPageFormat.a4.width),
          previewPageMargin: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          canChangePageFormat: false,
          canChangeOrientation: false,
          canDebug: false,
          initialPageFormat: PdfPageFormat.a4,
          scrollViewDecoration: const BoxDecoration(color: C.canvas),
          loadingWidget: const CircularProgressIndicator(),
        ),
      ),
    );
    final actions = Container(
      color: C.card,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(children: [
        Switch(value: withAnswers, onChanged: (v) => setState(() => withAnswers = v)),
        const SizedBox(width: 6),
        const Expanded(child: Text('最后附一页答案(给家长看)', style: TextStyle(fontSize: 14, color: C.ink2))),
        if (busy) const Padding(padding: EdgeInsets.only(right: 12), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5))),
        if (composing) ...[
          OutlinedButton(key: const Key('discardPaperBtn'), onPressed: busy ? null : _discard, child: const Text('不要了')),
          const SizedBox(width: 10),
          FilledButton.icon(key: const Key('confirmPaper'), onPressed: busy ? null : _confirm, icon: const Icon(Icons.check_rounded), label: const Text('确定')),
        ] else ...[
          OutlinedButton.icon(key: const Key('sharePdf'), onPressed: _share, icon: const Icon(Icons.ios_share_rounded), label: const Text('导出 / 分享 PDF')),
          const SizedBox(width: 10),
          FilledButton.icon(key: const Key('printPdf'), onPressed: _print, icon: const Icon(Icons.print_rounded), label: const Text('打印')),
        ],
        if (status == 'printed' || status == 'draft') ...[
          const SizedBox(width: 10),
          FilledButton.icon(
            onPressed: () async {
              final ok = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => CameraPage(paper: paper)));
              if (ok == true && context.mounted) Navigator.pop(context);
            },
            icon: const Icon(Icons.photo_camera_rounded),
            label: const Text('拍照回传'),
          ),
        ],
      ]),
    );
    return PopScope(
      canPop: !composing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _discard();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text('${paper['title']}', style: const TextStyle(fontWeight: FontWeight.w700)),
          actions: [
            if (!composing)
              IconButton(
                key: const Key('paperDelete'),
                tooltip: '删除这张练习卷',
                onPressed: paper['grading'] == true
                    ? null
                    : () async {
                        if (await deletePaper(context, paper) && context.mounted) Navigator.pop(context);
                      },
                icon: const Icon(Icons.delete_outline_rounded, color: C.bad),
              ),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(
          child: Column(children: [
            Expanded(child: isTablet(context) ? Row(children: [SizedBox(width: 400, child: list), Expanded(child: preview)]) : preview),
            const Divider(height: 1, color: C.line),
            actions,
          ]),
        ),
      ),
    );
  }
}

// ---------------- 回传结果 / 掌握销项 ----------------
class ResultPage extends StatelessWidget {
  final Map paper;
  const ResultPage({super.key, required this.paper});

  @override
  Widget build(BuildContext context) {
    final result = (paper['result'] as Map?) ?? {};
    final items = ((result['items'] as List?) ?? []).cast<Map>();
    final failed = ((result['failedMistakeIds'] as List?) ?? []).cast<int>();
    final passed = ((result['passedMistakeIds'] as List?) ?? []).cast<int>();
    final picks = (paper['picks'] as List).cast<Map>();
    final right = items.where((i) => i['ok'] == true).length;
    return Scaffold(
      appBar: AppBar(title: Text('${paper['title']} · 回传结果', style: const TextStyle(fontWeight: FontWeight.w700))),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: ListView(padding: const EdgeInsets.all(18), children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: failed.isEmpty ? C.okSoft : C.doubtSoft, borderRadius: BorderRadius.circular(20)),
                child: Row(children: [
                  Icon(failed.isEmpty ? Icons.emoji_events_rounded : Icons.flag_rounded, size: 40, color: failed.isEmpty ? C.ok : C.doubt),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(failed.isEmpty ? '全部过关,太棒啦!' : '${passed.length} 道错题已掌握,还有 ${failed.length} 道要再练练', key: const Key('resultSummary'), style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: failed.isEmpty ? C.okInk : C.doubtInk)),
                      Text('这张卷子共 ${items.length} 题,做对 $right 题', style: const TextStyle(color: C.ink2)),
                    ]),
                  ),
                ]),
              ),
              const SizedBox(height: 14),
              for (final pk in picks) ...[
                () {
                  final mid = pk['mistakeId'];
                  final rows = items.where((i) => i['mistakeId'] == mid).toList();
                  final ok = passed.contains(mid);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: QCard(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Tag(ok ? '已掌握' : '回到待攻克', bg: ok ? C.okSoft : C.badSoft, fg: ok ? C.okInk : C.badInk),
                          const SizedBox(width: 8),
                          Expanded(child: Text('${pk['original']['knowledgePoint']}', style: const TextStyle(fontSize: 13, color: C.ink2))),
                        ]),
                        const SizedBox(height: 6),
                        Text('原错题:${pk['original']['text']}', style: const TextStyle(fontSize: 15, color: C.ink2, fontFamily: 'serif')),
                        const Divider(height: 20, color: C.line),
                        for (final r in rows)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Icon(r['ok'] == true ? Icons.check_circle_rounded : (r['ok'] == false ? Icons.cancel_rounded : Icons.help_rounded), color: r['ok'] == true ? C.ok : (r['ok'] == false ? C.bad : C.doubt), size: 22),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Padding(
                                      padding: const EdgeInsets.only(right: 6, top: 1),
                                      child: Tag(r['kind'] == 'variant' ? '变式题' : '原题', bg: r['kind'] == 'variant' ? C.accentSoft : C.badSoft, fg: r['kind'] == 'variant' ? C.accentInk : C.badInk),
                                    ),
                                    Expanded(child: Text('${r['no']}. ${r['text']}', style: const TextStyle(fontSize: 15, height: 1.4))),
                                  ]),
                                  if (r['kind'] == 'variant' && r['ok'] == false) const Text('这道变式题做错了,已加入错题集(标着“变式题”)', style: TextStyle(fontSize: 13, color: C.badInk, fontWeight: FontWeight.w600)),
                                  Text('你写的:${'${r['mine']}'.isEmpty ? '(没看到作答)' : r['mine']}${r['ok'] == true ? '' : '   正确:${r['answer']}'}', style: TextStyle(fontSize: 14, color: r['ok'] == true ? C.okInk : C.badInk)),
                                  if ('${r['cause'] ?? ''}'.isNotEmpty) Text('${r['cause']}', style: const TextStyle(fontSize: 13, color: C.doubtInk)),
                                ]),
                              ),
                            ]),
                          ),
                      ]),
                    ),
                  );
                }(),
              ],
              if (failed.isNotEmpty)
                FilledButton.icon(
                  onPressed: () => Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => ComposePage(preselect: failed))),
                  icon: const Icon(Icons.replay_rounded),
                  label: const Text('针对未过关错题再出一轮'),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}
