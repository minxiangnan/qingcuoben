import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import 'camera.dart';
import 'main.dart' show isTablet;
import 'store.dart';
import 'theme.dart';

/// 作文:写之前列提纲,写完拍照批改(错别字、要改的句子、写得好的地方、总评、示范修改),错别字本。
const _purple = Color(0xff6b4fbb);
const _purpleSoft = Color(0xffefeafb);

(Color, Color) levelColor(String l) => switch (l) {
      '优' => (C.okSoft, C.okInk),
      '良' => (C.statBlue, const Color(0xff1d4fa8)),
      '中' => (C.doubtSoft, C.doubtInk),
      _ => (C.badSoft, C.badInk),
    };

Widget stars(int n, {double size = 18}) => Row(mainAxisSize: MainAxisSize.min, children: [
      for (var i = 0; i < 5; i++) Icon(i < n ? Icons.star_rounded : Icons.star_outline_rounded, size: size, color: i < n ? const Color(0xfff2b01e) : C.ink3),
    ]);

Future<bool> _openCamera(BuildContext context, Map essay) async {
  final ok = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => CameraPage(essay: essay)));
  if (ok == true && context.mounted) toast(context, '已提交,批改好了会自动打开');
  return ok == true;
}

// ---------------- 作文首页 ----------------
class EssaysPage extends StatefulWidget {
  final bool active;
  const EssaysPage({super.key, required this.active});
  @override
  State<EssaysPage> createState() => _EssaysPageState();
}

class _EssaysPageState extends State<EssaysPage> {
  final s = Store.I;
  final title = TextEditingController(), req = TextEditingController();
  List items = [];
  List typos = [];
  bool loading = true, busy = false;
  String? error;
  StreamSubscription? _sub;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = s.events.stream.listen((e) {
      if (['essay', 'queue', 'reconnected', 'child'].contains(e['type'])) _load();
    });
  }

  @override
  void didUpdateWidget(EssaysPage old) {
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
      final r = await Future.wait([s.get('/api/children/${s.cid}/essays'), s.get('/api/children/${s.cid}/essay-typos')]);
      if (!mounted) return;
      setState(() {
        items = r[0]['items'];
        typos = r[1]['items'];
        loading = false;
        error = null;
      });
      _maybeOpen();
    } on ApiError catch (e) {
      if (mounted) setState(() { loading = false; error = e.message; });
    }
  }

  /// 刚交的作文批改好了:在作文页就自动打开结果
  void _maybeOpen() {
    final b = s.watchEssayBatch;
    if (b == null || !widget.active || _opening) return;
    if (s.queue.any((q) => q.batchId == b)) return;
    final e = items.cast<Map?>().firstWhere((x) => x!['batchId'] == b, orElse: () => null);
    if (e == null || e['stage'] == 'grade' || e['stage'] == 'up') return;
    s.watchEssayBatch = null;
    _open(e);
  }

  /// 去别的页面前把输入框的焦点彻底清掉,回来时键盘就不会自己弹出来
  void _dropFocus() => FocusManager.instance.primaryFocus?.unfocus(disposition: UnfocusDisposition.scope);

  Future<void> _open(Map e) async {
    _dropFocus();
    _opening = true;
    final hasPages = (e['pageCount'] ?? 0) > 0 || e['stage'] != 'plan';
    await Navigator.push(context, MaterialPageRoute(builder: (_) => hasPages ? EssayDetailPage(id: e['id']) : EssayOutlinePage(id: e['id'])));
    _opening = false;
    _load();
  }

  Future<void> _outline() async {
    if (title.text.trim().isEmpty) return toast(context, '先写上作文题目');
    setState(() => busy = true);
    try {
      final e = await s.post('/api/children/${s.cid}/essays/outline', {'title': title.text.trim(), 'requirement': req.text.trim()});
      if (!mounted) return;
      title.clear();
      req.clear();
      _dropFocus();
      await Navigator.push(context, MaterialPageRoute(builder: (_) => EssayOutlinePage(id: e['id'])));
      _load();
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _delete(Map e) async {
    if (e['stage'] == 'grade') return toast(context, '正在批改,等批改完再删');
    final t = '${e['title']}'.isEmpty ? '这篇作文' : '《${e['title']}》';
    if (!await confirmDelete(context, '删掉$t?', '提纲、照片和批改结果会一起删掉,删了就找不回来了。')) return;
    try {
      await s.delete('/api/essays/${e['id']}');
      _load();
    } on ApiError catch (err) {
      if (mounted) toast(context, err.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (error != null && items.isEmpty) return ErrorRetry(message: error!, onRetry: () { setState(() => loading = true); _load(); });
    final camera = Material(
      color: _purple,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        key: const Key('essayCamera'),
        borderRadius: BorderRadius.circular(20),
        onTap: () {
          _dropFocus();
          _openCamera(context, {});
        },
        child: Container(
          constraints: const BoxConstraints(minHeight: 104),
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: const Row(children: [
            CircleAvatar(radius: 30, backgroundColor: Colors.white, child: Icon(Icons.photo_camera_rounded, color: _purple, size: 32)),
            SizedBox(width: 16),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('拍照批改作文', style: TextStyle(color: Colors.white, fontSize: 23, fontWeight: FontWeight.w700)),
                SizedBox(height: 2),
                Text('写完拍下来:找错别字、改句子、给评语', style: TextStyle(color: Color(0xffe6defa), fontSize: 14)),
              ]),
            ),
            Icon(Icons.chevron_right_rounded, color: Colors.white, size: 30),
          ]),
        ),
      ),
    );
    final plan = QCard(
      radius: 20,
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Row(children: [
          Icon(Icons.lightbulb_rounded, color: Color(0xfff2b01e)),
          SizedBox(width: 8),
          Text('写之前,先列个提纲', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: 4),
        const Text('写上题目,告诉你开头、中间、结尾怎么写,还有好词好句', style: TextStyle(fontSize: 13, color: C.ink2)),
        const SizedBox(height: 12),
        TextField(key: const Key('essayTitle'), controller: title, decoration: const InputDecoration(hintText: '作文题目,如:我的好朋友'), textInputAction: TextInputAction.next),
        const SizedBox(height: 8),
        TextField(key: const Key('essayReq'), controller: req, decoration: const InputDecoration(hintText: '要求(可以不填),如:写一件事,300 字左右'), onSubmitted: (_) => _outline()),
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const Key('essayOutlineBtn'),
          onPressed: busy ? null : _outline,
          icon: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.auto_awesome_rounded),
          label: const Text('帮我列提纲'),
        ),
      ]),
    );
    final total = typos.fold<int>(0, (a, t) => a + (t['count'] as int));
    final book = QCard(
      radius: 20,
      padding: const EdgeInsets.all(16),
      onTap: () {
        _dropFocus();
        Navigator.push(context, MaterialPageRoute(builder: (_) => const TypoBookPage()));
      },
      child: Row(children: [
        Container(width: 44, height: 44, decoration: BoxDecoration(color: C.badSoft, borderRadius: BorderRadius.circular(12)), child: const Icon(Icons.spellcheck_rounded, color: C.bad)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('错别字本', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            Text(typos.isEmpty ? '作文里写错的字会记在这里' : '写错过 ${typos.length} 个字:${typos.take(4).map((t) => '${t['wrong']}→${t['right']}').join('  ')}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: C.ink2)),
          ]),
        ),
        if (total > 0) Tag('$total 次', bg: C.badSoft, fg: C.badInk),
        const Icon(Icons.chevron_right_rounded, color: C.ink3),
      ]),
    );
    final listTitle = const Text('我的作文', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700));
    final list = loading && items.isEmpty
        ? const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
        : items.isEmpty
            ? const QCard(child: EmptyHint(icon: Icons.edit_note_rounded, title: '还没有作文', sub: '先列个提纲,或者写完直接拍照批改'))
            : Column(children: [for (final e in items) Padding(padding: const EdgeInsets.only(bottom: 10), child: _card(e))]);
    if (!isTablet(context)) {
      return ListView(padding: const EdgeInsets.all(16), children: [camera, const SizedBox(height: 14), plan, const SizedBox(height: 14), book, const SizedBox(height: 18), listTitle, const SizedBox(height: 10), list]);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          flex: 10,
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('作文', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              camera,
              const SizedBox(height: 14),
              plan,
              const SizedBox(height: 14),
              book,
            ]),
          ),
        ),
        const SizedBox(width: 20),
        Expanded(
          flex: 11,
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(top: 6, bottom: 20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [listTitle, const SizedBox(height: 10), list]),
          ),
        ),
      ]),
    );
  }

  Widget _card(Map e) {
    final stage = '${e['stage']}';
    final level = '${e['level'] ?? ''}';
    final thumb = s.url(e['thumbUrl']);
    final title = '${e['title']}'.isEmpty ? '(没写题目)' : '${e['title']}';
    Widget status;
    if (stage == 'done') {
      final c = levelColor(level);
      status = Row(mainAxisSize: MainAxisSize.min, children: [Tag(level, bg: c.$1, fg: c.$2), const SizedBox(width: 6), stars(e['stars'] ?? 0, size: 16)]);
    } else {
      final (t, bg, fg) = switch (stage) {
        'plan' => (e['outlineStatus'] == 'running' ? '正在列提纲…' : e['outlineStatus'] == 'fail' ? '提纲没列出来' : '列了提纲,还没交', _purpleSoft, _purple),
        'up' => ('上传中…', C.fill, C.ink2),
        'grade' => ('批改中…', C.doubtSoft, C.doubtInk),
        _ => ('没批改成功', C.badSoft, C.badInk),
      };
      status = Tag(t, bg: bg, fg: fg);
    }
    return QCard(
      key: Key('essay${e['id']}'),
      radius: 16,
      padding: const EdgeInsets.all(12),
      onTap: () => _open(e),
      onLongPress: () => _delete(e),
      child: Row(children: [
        Container(
          width: 54,
          height: 70,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: _purpleSoft, borderRadius: BorderRadius.circular(10)),
          child: thumb.isNotEmpty ? CachedNetworkImage(imageUrl: thumb, fit: BoxFit.cover) : const Icon(Icons.format_list_bulleted_rounded, color: _purple),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              status,
              if ((e['pageCount'] ?? 0) > 1) Text('共 ${e['pageCount']} 页', style: const TextStyle(fontSize: 13, color: C.ink2, fontWeight: FontWeight.w600)),
              if (stage == 'done') Text('错别字 ${e['typoCount']} 个', style: TextStyle(fontSize: 13, color: (e['typoCount'] ?? 0) > 0 ? C.badInk : C.okInk, fontWeight: FontWeight.w600)),
              Text('${e['day']}'.substring(5).replaceFirst('-', '月') + '日', style: const TextStyle(fontSize: 12, color: C.ink3)),
            ]),
          ]),
        ),
        const Icon(Icons.chevron_right_rounded, color: C.ink3),
      ]),
    );
  }
}

// ---------------- 提纲 ----------------
class EssayOutlinePage extends StatefulWidget {
  final int id;
  const EssayOutlinePage({super.key, required this.id});
  @override
  State<EssayOutlinePage> createState() => _EssayOutlinePageState();
}

class _EssayOutlinePageState extends State<EssayOutlinePage> {
  final s = Store.I;
  Map? e;
  String? error;
  StreamSubscription? _sub;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = s.events.stream.listen((ev) {
      if (ev['type'] == 'essay' && ev['id'] == widget.id) _load();
    });
    // 推送断了也能等到提纲
    _poll = Timer.periodic(const Duration(seconds: 4), (_) {
      if (e?['outlineStatus'] == 'running') _load();
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await s.get('/api/essays/${widget.id}');
      if (mounted) setState(() { e = r; error = null; });
    } on ApiError catch (err) {
      if (mounted) setState(() => error = err.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final o = e?['outline'] as Map?;
    Widget body;
    if (error != null && e == null) {
      body = ErrorRetry(message: error!, onRetry: _load);
    } else if (e == null || e!['outlineStatus'] == 'running') {
      body = const Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          CircularProgressIndicator(color: _purple),
          SizedBox(height: 16),
          Text('正在帮你列提纲,大约 20 秒…', style: TextStyle(fontSize: 16, color: C.ink2)),
        ]),
      );
    } else if (o == null) {
      body = Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('提纲没列出来', style: TextStyle(fontSize: 17)),
          const SizedBox(height: 12),
          FilledButton(onPressed: () async { await s.post('/api/essays/${widget.id}/outline/retry', {}); _load(); }, child: const Text('再试一次')),
        ]),
      );
    } else {
      final structure = (o['structure'] as List?) ?? [];
      body = SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Text('${e!['title']}', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700))),
                if ('${o['genre'] ?? ''}'.isNotEmpty) Tag('${o['genre']}', bg: _purpleSoft, fg: _purple),
                if ('${o['wordCount'] ?? ''}'.isNotEmpty) ...[const SizedBox(width: 8), Tag('${o['wordCount']}', bg: C.fill, fg: C.ink2)],
              ]),
              if ('${e!['requirement']}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text('要求:${e!['requirement']}', style: const TextStyle(color: C.ink2))),
              const SizedBox(height: 14),
              _box('先审题', Icons.search_rounded, const Color(0xfffff6d6), C.doubtInk, Text('${o['understand'] ?? ''}', style: const TextStyle(fontSize: 17, height: 1.6))),
              const SizedBox(height: 14),
              const Text('怎么写', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              for (var i = 0; i < structure.length; i++) _step(i + 1, structure[i] as Map, last: i == structure.length - 1),
              const SizedBox(height: 10),
              if (((o['words'] as List?) ?? []).isNotEmpty)
                _box('用得上的好词', Icons.auto_awesome_rounded, _purpleSoft, _purple,
                    Wrap(spacing: 8, runSpacing: 8, children: [for (final w in o['words']) Chip(label: Text('$w', style: const TextStyle(fontSize: 16)), backgroundColor: Colors.white, side: const BorderSide(color: Color(0xffd9cff5)))])),
              const SizedBox(height: 12),
              if (((o['sentences'] as List?) ?? []).isNotEmpty)
                _box('好句可以这样写', Icons.format_quote_rounded, C.statBlue, const Color(0xff1d4fa8),
                    Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final t in o['sentences']) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('“$t”', style: const TextStyle(fontSize: 16, height: 1.6)))])),
              const SizedBox(height: 12),
              if (((o['remind'] as List?) ?? []).isNotEmpty)
                _box('要注意', Icons.flag_rounded, C.badSoft, C.badInk,
                    Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final t in o['remind']) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('· $t', style: const TextStyle(fontSize: 16, height: 1.5)))])),
              const SizedBox(height: 90),
            ]),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('作文提纲', style: TextStyle(fontWeight: FontWeight.w700))),
      body: SafeArea(child: body),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: o == null
          ? null
          : FloatingActionButton.extended(
              key: const Key('essayWriteDone'),
              backgroundColor: _purple,
              foregroundColor: Colors.white,
              onPressed: () async {
                if (await _openCamera(context, {'id': widget.id, 'title': e!['title']}) && context.mounted) Navigator.pop(context);
              },
              icon: const Icon(Icons.photo_camera_rounded),
              label: const Text('写完了,拍照批改', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            ),
    );
  }

  Widget _box(String title, IconData icon, Color bg, Color fg, Widget child) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Icon(icon, color: fg, size: 20), const SizedBox(width: 6), Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: fg))]),
          const SizedBox(height: 8),
          child,
        ]),
      );

  Widget _step(int n, Map st, {bool last = false}) => IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Column(children: [
            CircleAvatar(radius: 15, backgroundColor: _purple, child: Text('$n', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700))),
            if (!last) Expanded(child: Container(width: 2, color: const Color(0xffd9cff5))),
          ]),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: QCard(
                radius: 14,
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${st['part']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text('${st['tip']}', style: const TextStyle(fontSize: 16, height: 1.55)),
                  if ('${st['example'] ?? ''}'.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: C.fill, borderRadius: BorderRadius.circular(10)),
                      child: Text('示范:${st['example']}', style: const TextStyle(fontSize: 15, height: 1.55, color: C.ink2)),
                    ),
                  ],
                ]),
              ),
            ),
          ),
        ]),
      );
}

// ---------------- 批改结果 ----------------
class EssayDetailPage extends StatefulWidget {
  final int id;
  const EssayDetailPage({super.key, required this.id});
  @override
  State<EssayDetailPage> createState() => _EssayDetailPageState();
}

class _EssayDetailPageState extends State<EssayDetailPage> {
  final s = Store.I;
  Map? e;
  String? error;
  int? sel; // 选中的错别字
  StreamSubscription? _sub;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = s.events.stream.listen((ev) {
      if (ev['type'] == 'essay' && ev['id'] == widget.id) _load();
    });
    _poll = Timer.periodic(const Duration(seconds: 5), (_) {
      if (e?['stage'] == 'grade' || e?['stage'] == 'up') _load();
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await s.get('/api/essays/${widget.id}');
      if (mounted) setState(() { e = r; error = null; });
    } on ApiError catch (err) {
      if (mounted) setState(() => error = err.message);
    }
  }

  Future<void> _delete() async {
    final t = '${e!['title']}'.isEmpty ? '这篇作文' : '《${e!['title']}》';
    if (!await confirmDelete(context, '删掉$t?', '照片和批改结果会一起删掉,删了就找不回来了。')) return;
    try {
      await s.delete('/api/essays/${widget.id}');
      if (mounted) Navigator.pop(context);
    } on ApiError catch (err) {
      if (mounted) toast(context, err.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = e?['result'] as Map?;
    final title = e == null ? '作文' : ('${e!['title']}'.isEmpty ? '作文' : '《${e!['title']}》');
    Widget body;
    if (error != null && e == null) {
      body = ErrorRetry(message: error!, onRetry: _load);
    } else if (e == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (e!['stage'] == 'grade' || e!['stage'] == 'up') {
      body = const Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          CircularProgressIndicator(color: _purple),
          SizedBox(height: 16),
          Text('老师正在认真看你的作文,大约 1 分钟…', style: TextStyle(fontSize: 16, color: C.ink2)),
        ]),
      );
    } else if (e!['stage'] == 'fail' || r == null) {
      body = Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('${e!['error'] ?? '批改没成功'}'.isEmpty ? '批改没成功' : '${e!['error']}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 17)),
          const SizedBox(height: 12),
          Wrap(spacing: 10, children: [
            FilledButton(onPressed: () async { await s.post('/api/essays/${widget.id}/regrade', {}); _load(); }, child: const Text('再批一次')),
            OutlinedButton(onPressed: () => _openCamera(context, {'id': widget.id, 'title': e!['title']}), child: const Text('重新拍')),
          ]),
        ]),
      );
    } else {
      final pages = _pages(r);
      final panel = _panel(r);
      body = isTablet(context)
          ? Row(children: [Expanded(child: pages), Container(width: 470, color: C.card, child: panel)])
          : Column(children: [Expanded(flex: 4, child: pages), Expanded(flex: 6, child: Container(color: C.card, child: panel))]);
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        actions: [if (e != null && e!['stage'] != 'grade') IconButton(key: const Key('essayDelete'), tooltip: '删除', onPressed: _delete, icon: const Icon(Icons.delete_outline_rounded, color: C.bad))],
      ),
      body: SafeArea(child: body),
    );
  }

  /// 左边:作文照片,错别字圈出来、标上序号;点右边的错别字,这里对应的那个变黄
  Widget _pages(Map r) {
    final typos = (r['typos'] as List?) ?? [];
    final pages = (e!['pages'] as List?) ?? [];
    return Container(
      color: C.canvas,
      child: ListView(padding: const EdgeInsets.all(14), children: [
        for (final p in pages)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: InteractiveViewer(
              maxScale: 4,
              child: AspectRatio(
                aspectRatio: (p['width'] ?? 0) > 0 && (p['height'] ?? 0) > 0 ? p['width'] / p['height'] : 0.75,
                child: LayoutBuilder(
                  builder: (_, box) => Stack(children: [
                    Positioned.fill(child: CachedNetworkImage(imageUrl: s.url(p['url']), fit: BoxFit.fill)),
                    if (pages.length > 1)
                      Positioned(
                        left: 8,
                        top: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(color: const Color(0xcc1f2a37), borderRadius: BorderRadius.circular(12)),
                          child: Text('第 ${p['no']} 页 / 共 ${pages.length} 页', style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700)),
                        ),
                      ),
                    for (var i = 0; i < typos.length; i++)
                      if (typos[i]['page'] == p['no'] && typos[i]['rect'] != null)
                        Positioned(
                          left: (typos[i]['rect'][0] as num) * box.maxWidth - 4,
                          top: (typos[i]['rect'][1] as num) * box.maxHeight - 4,
                          width: (typos[i]['rect'][2] as num) * box.maxWidth + 8,
                          height: (typos[i]['rect'][3] as num) * box.maxHeight + 8,
                          child: GestureDetector(
                            onTap: () => setState(() => sel = i),
                            child: Stack(clipBehavior: Clip.none, children: [
                              Positioned.fill(
                                child: Container(
                                  decoration: BoxDecoration(
                                    border: Border.all(color: C.bad, width: sel == i ? 3.5 : 2.5),
                                    borderRadius: BorderRadius.circular(8),
                                    color: sel == i ? const Color(0x55ffd84d) : const Color(0x22c8483c),
                                  ),
                                ),
                              ),
                              Positioned(
                                right: -10,
                                top: -10,
                                child: CircleAvatar(radius: 10, backgroundColor: C.bad, child: Text('${i + 1}', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700))),
                              ),
                            ]),
                          ),
                        ),
                  ]),
                ),
              ),
            ),
          ),
      ]),
    );
  }

  Widget _section(String title, IconData icon, Color color, List<Widget> children) => Padding(
        padding: const EdgeInsets.only(top: 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [Icon(icon, size: 20, color: color), const SizedBox(width: 6), Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: color))]),
          const SizedBox(height: 8),
          ...children,
        ]),
      );

  Widget _panel(Map r) {
    final level = '${r['level'] ?? ''}';
    final lc = levelColor(level);
    final typos = (r['typos'] as List?) ?? [];
    final sentences = (r['sentences'] as List?) ?? [];
    final highlights = (r['highlights'] as List?) ?? [];
    final suggestions = (r['suggestions'] as List?) ?? [];
    final polished = r['polished'] as Map?;
    final prev = r['prev'] as Map?;
    return ListView(padding: const EdgeInsets.fromLTRB(18, 16, 18, 24), children: [
      Row(children: [
        Container(
          width: 64,
          height: 64,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: lc.$1, borderRadius: BorderRadius.circular(18)),
          child: Text(level, style: TextStyle(fontSize: level.length > 1 ? 22 : 30, fontWeight: FontWeight.w800, color: lc.$2)),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            stars(r['stars'] ?? 0, size: 24),
            const SizedBox(height: 4),
            Text('大约 ${r['wordCount'] ?? 0} 字 · 错别字 ${typos.length} 个', style: const TextStyle(fontSize: 14, color: C.ink2)),
            if (r['onTopic'] == false) const Text('有点跑题了,再看看题目要求', style: TextStyle(fontSize: 14, color: C.badInk, fontWeight: FontWeight.w700)),
          ]),
        ),
      ]),
      if (prev != null) ...[
        const SizedBox(height: 12),
        _prevCard(prev, r),
      ],
      _section('老师的话', Icons.record_voice_over_rounded, _purple, [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: _purpleSoft, borderRadius: BorderRadius.circular(14)),
          child: Text('${r['summary'] ?? ''}', style: const TextStyle(fontSize: 16, height: 1.65)),
        ),
      ]),
      _section('错别字 ${typos.length} 个', Icons.spellcheck_rounded, C.badInk, [
        if (typos.isEmpty)
          const Text('没有错别字,真棒!', style: TextStyle(fontSize: 15, color: C.okInk, fontWeight: FontWeight.w700))
        else ...[
          Wrap(spacing: 10, runSpacing: 10, children: [
            for (var i = 0; i < typos.length; i++)
              Material(
                color: sel == i ? const Color(0xfffff1b8) : C.badSoft,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  key: Key('typo$i'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => setState(() => sel = sel == i ? null : i),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      CircleAvatar(radius: 10, backgroundColor: C.bad, child: Text('${i + 1}', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700))),
                      const SizedBox(width: 8),
                      Text('${typos[i]['wrong']}', style: const TextStyle(fontSize: 22, color: C.badInk, decoration: TextDecoration.lineThrough, decorationColor: C.bad)),
                      const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: Icon(Icons.arrow_forward_rounded, size: 18, color: C.ink3)),
                      Text('${typos[i]['right']}', style: const TextStyle(fontSize: 24, color: C.okInk, fontWeight: FontWeight.w800)),
                      if ('${typos[i]['word'] ?? ''}'.isNotEmpty) Padding(padding: const EdgeInsets.only(left: 8), child: Text('${typos[i]['word']}', style: const TextStyle(fontSize: 15, color: C.ink2))),
                      if (((e!['pages'] as List?) ?? []).length > 1) Padding(padding: const EdgeInsets.only(left: 6), child: Text('第${typos[i]['page']}页', style: const TextStyle(fontSize: 12, color: C.ink3))),
                    ]),
                  ),
                ),
              ),
          ]),
          if (sel != null && sel! < typos.length && '${typos[sel!]['sentence'] ?? ''}'.isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 8), child: Text('原句:${typos[sel!]['sentence']}', style: const TextStyle(fontSize: 14, color: C.ink2, height: 1.5))),
          const SizedBox(height: 6),
          const Text('点一个字,左边照片上会标出来。把正确的字照着写三遍,已经记进“错别字本”。', style: TextStyle(fontSize: 13, color: C.ink3)),
        ],
      ]),
      if (sentences.isNotEmpty)
        _section('要改的句子', Icons.edit_rounded, C.doubtInk, [
          for (final x in sentences)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(border: Border.all(color: C.line, width: 1.5), borderRadius: BorderRadius.circular(14)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if ('${x['type'] ?? ''}'.isNotEmpty) Tag('${x['type']}', bg: C.doubtSoft, fg: C.doubtInk),
                const SizedBox(height: 6),
                Text('${x['original']}', style: const TextStyle(fontSize: 15, height: 1.55, color: C.badInk, decoration: TextDecoration.lineThrough, decorationColor: Color(0x99c8483c))),
                const SizedBox(height: 4),
                Text('${x['suggestion']}', style: const TextStyle(fontSize: 16, height: 1.55, color: C.okInk, fontWeight: FontWeight.w600)),
                if ('${x['reason'] ?? ''}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text('${x['reason']}', style: const TextStyle(fontSize: 13, color: C.ink2))),
              ]),
            ),
        ]),
      if (highlights.isNotEmpty)
        _section('写得好的地方', Icons.thumb_up_alt_rounded, C.okInk, [
          for (final h in highlights)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: C.okSoft, borderRadius: BorderRadius.circular(14)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('“${h['text']}”', style: const TextStyle(fontSize: 16, height: 1.55, fontWeight: FontWeight.w600)),
                if ('${h['why'] ?? ''}'.isNotEmpty) Text('${h['why']}', style: const TextStyle(fontSize: 14, color: C.okInk, height: 1.5)),
              ]),
            ),
        ]),
      if (suggestions.isNotEmpty)
        _section('下次可以这样写', Icons.tips_and_updates_rounded, const Color(0xff1d4fa8), [
          for (var i = 0; i < suggestions.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                CircleAvatar(radius: 11, backgroundColor: C.statBlue, child: Text('${i + 1}', style: const TextStyle(fontSize: 12, color: Color(0xff1d4fa8), fontWeight: FontWeight.w700))),
                const SizedBox(width: 8),
                Expanded(child: Text('${suggestions[i]}', style: const TextStyle(fontSize: 15, height: 1.55))),
              ]),
            ),
        ]),
      if (polished != null && '${polished['improved'] ?? ''}'.isNotEmpty)
        _section('示范修改', Icons.auto_fix_high_rounded, _purple, [
          const Text('你写的', style: TextStyle(fontSize: 13, color: C.ink3)),
          Text('${polished['original'] ?? ''}', style: const TextStyle(fontSize: 15, height: 1.6, color: C.ink2)),
          const SizedBox(height: 8),
          const Text('可以改成', style: TextStyle(fontSize: 13, color: _purple, fontWeight: FontWeight.w700)),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: _purpleSoft, borderRadius: BorderRadius.circular(14)),
            child: Text('${polished['improved']}', style: const TextStyle(fontSize: 16, height: 1.65)),
          ),
        ]),
      if ('${e!['text'] ?? ''}'.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('识别出的全文', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: C.ink2)),
              children: [Align(alignment: Alignment.centerLeft, child: Text('${e!['text']}', style: const TextStyle(fontSize: 15, height: 1.7)))],
            ),
          ),
        ),
      const SizedBox(height: 14),
      FilledButton.icon(
        key: const Key('essayRetake'),
        style: FilledButton.styleFrom(backgroundColor: _purple),
        onPressed: () => _openCamera(context, {'id': widget.id, 'title': e!['title']}),
        icon: const Icon(Icons.photo_camera_rounded),
        label: const Text('改好后再拍一次,看看进步了没有'),
      ),
    ]);
  }

  Widget _prevCard(Map prev, Map r) {
    final before = prev['typoCount'] ?? 0, now = ((r['typos'] as List?) ?? []).length;
    const order = ['加油', '中', '良', '优'];
    final up = order.indexOf('${r['level']}') > order.indexOf('${prev['level']}') || now < before || (r['stars'] ?? 0) > (prev['stars'] ?? 0);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: up ? C.okSoft : C.fill, borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        Icon(up ? Icons.trending_up_rounded : Icons.compare_arrows_rounded, color: up ? C.ok : C.ink2),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '和上一次(${'${prev['day']}'.substring(5).replaceFirst('-', '月')}日)比:等级 ${prev['level']}→${r['level']},错别字 $before→$now 个${up ? ',进步了!' : ''}',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: up ? C.okInk : C.ink2),
          ),
        ),
      ]),
    );
  }
}

// ---------------- 错别字本 ----------------
class TypoBookPage extends StatefulWidget {
  const TypoBookPage({super.key});
  @override
  State<TypoBookPage> createState() => _TypoBookPageState();
}

class _TypoBookPageState extends State<TypoBookPage> {
  final s = Store.I;
  List? items;
  String? error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await s.get('/api/children/${s.cid}/essay-typos');
      if (mounted) setState(() { items = r['items']; error = null; });
    } on ApiError catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (error != null && items == null) {
      body = ErrorRetry(message: error!, onRetry: _load);
    } else if (items == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (items!.isEmpty) {
      body = const EmptyHint(icon: Icons.emoji_events_rounded, title: '还没有错别字,真棒!', sub: '作文批改后,写错的字会记在这里');
    } else {
      body = ListView(padding: const EdgeInsets.all(20), children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: const Color(0xfffff6d6), borderRadius: BorderRadius.circular(14)),
          child: const Row(children: [
            Icon(Icons.edit_rounded, color: C.doubtInk),
            SizedBox(width: 8),
            Expanded(child: Text('每个字照着正确的写三遍,读一读它组的词,下次就不会写错啦。写错次数多的排在前面。', style: TextStyle(fontSize: 15, height: 1.5, color: C.doubtInk))),
          ]),
        ),
        const SizedBox(height: 14),
        Wrap(spacing: 12, runSpacing: 12, children: [
          for (final t in items!)
            SizedBox(
              width: isTablet(context) ? 300 : double.infinity,
              child: QCard(
                radius: 16,
                padding: const EdgeInsets.all(14),
                child: Row(children: [
                  Text('${t['wrong']}', style: const TextStyle(fontSize: 30, color: C.badInk, decoration: TextDecoration.lineThrough, decorationColor: C.bad)),
                  const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Icon(Icons.arrow_forward_rounded, color: C.ink3)),
                  Text('${t['right']}', style: const TextStyle(fontSize: 38, color: C.okInk, fontWeight: FontWeight.w800)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if ((t['words'] as List).isNotEmpty) Text((t['words'] as List).join('  '), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                      Text('写错 ${t['count']} 次', style: TextStyle(fontSize: 13, color: (t['count'] as int) > 1 ? C.badInk : C.ink2, fontWeight: FontWeight.w600)),
                      Text((t['essays'] as List).map((x) => '《${x['title']}》').join(' '), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: C.ink3)),
                    ]),
                  ),
                ]),
              ),
            ),
        ]),
      ]);
    }
    return Scaffold(appBar: AppBar(title: const Text('错别字本', style: TextStyle(fontWeight: FontWeight.w700))), body: SafeArea(child: body));
  }
}
