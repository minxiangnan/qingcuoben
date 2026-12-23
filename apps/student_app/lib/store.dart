import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

const defaultBase = String.fromEnvironment('API_BASE');

class ApiError implements Exception {
  final String message;
  final int? code;
  ApiError(this.message, [this.code]);
  @override
  String toString() => message;
}

/// 待上传的照片(本地持久化,App 重启后继续)。
class Shot {
  final String clientId;
  final String path;
  final String batchId;
  final String kind; // homework / paper
  final String paperId;
  final int pageNo;
  /// 这一批一共几页:服务端等整批到齐再批改,题目跨页才能连着看
  final int pageCount;
  final int childId;
  final DateTime at;
  /// 重拍“没看清”的那页:它的批改记录 id,传上去后顶替它
  final int replaces;
  String state; // waiting / uploading / failed
  Shot({required this.clientId, required this.path, required this.batchId, required this.kind, required this.paperId, required this.pageNo, this.pageCount = 1, required this.childId, required this.at, this.replaces = 0, this.state = 'waiting'});
  Map<String, dynamic> toJson() => {'clientId': clientId, 'path': path, 'batchId': batchId, 'kind': kind, 'paperId': paperId, 'pageNo': pageNo, 'pageCount': pageCount, 'childId': childId, 'at': at.toIso8601String(), 'replaces': replaces};
  static Shot fromJson(Map<String, dynamic> j) => Shot(clientId: j['clientId'], path: j['path'], batchId: j['batchId'], kind: j['kind'], paperId: j['paperId'] ?? '', pageNo: j['pageNo'] ?? 1, pageCount: j['pageCount'] ?? 1, childId: j['childId'], at: DateTime.parse(j['at']), replaces: j['replaces'] ?? 0);
}

class Store extends ChangeNotifier {
  Store._();
  static final Store I = Store._();

  late SharedPreferences _prefs;
  late Dio dio;
  String base = defaultBase;
  String? token;
  Map<String, dynamic>? user;
  Map<String, dynamic>? family;
  List<dynamic> children = [];
  List<String> grades = [];
  int? childId;
  bool ready = false;

  /// 服务端推送事件(homework / todos / paper / mistakes)与本地队列变化。
  final events = StreamController<Map<String, dynamic>>.broadcast();
  WebSocketChannel? _ws;
  Timer? _wsRetry;
  Timer? _ping;
  bool online = false;

  final List<Shot> queue = [];
  bool _pumping = false;

  /// 刚提交、等待自动打开结果的作业批次
  String? watchBatch;
  String? watchEssayBatch; // 刚交的作文:批改好了在作文页自动打开
  /// 重拍某一页时,批改好后自动打开的是这一页
  int? watchPageNo;

  Map<String, dynamic>? get child {
    for (final c in children) {
      if (c['id'] == childId) return c as Map<String, dynamic>;
    }
    return children.isEmpty ? null : children.first as Map<String, dynamic>;
  }

  int get cid => child!['id'] as int;
  bool get authed => token != null && user != null && child != null;

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    base = _prefs.getString('base') ?? defaultBase;
    token = _prefs.getString('token');
    childId = _prefs.getInt('childId');
    _buildDio();
    try {
      for (final s in _prefs.getStringList('queue') ?? []) {
        final shot = Shot.fromJson(jsonDecode(s));
        if (File(shot.path).existsSync()) queue.add(shot);
      }
    } catch (_) {}
    if (token != null) {
      try {
        _apply(await get('/api/auth/me'));
        _connectWs();
        _pump();
      } on ApiError catch (e) {
        if (e.code == 401) await _clear();
      }
    }
    ready = true;
    notifyListeners();
  }

  void _buildDio() {
    dio = Dio(BaseOptions(baseUrl: base, connectTimeout: const Duration(seconds: 10), receiveTimeout: const Duration(seconds: 120), sendTimeout: const Duration(seconds: 120)));
    dio.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      if (token != null) o.headers['Authorization'] = 'Bearer $token';
      h.next(o);
    }));
  }

  Future<void> setBase(String v) async {
    final address = v.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(address);
    if (uri == null || !['http', 'https'].contains(uri.scheme) || uri.host.isEmpty ||
        uri.userInfo.isNotEmpty || uri.path.isNotEmpty || uri.hasQuery || uri.hasFragment) {
      throw ApiError('请填写完整服务器地址，例如 http://192.168.1.10:48321');
    }
    if (base == address) return;
    if (queue.isNotEmpty) throw ApiError('请先处理待上传的照片，再切换服务器');
    await _clear();
    base = address;
    await _prefs.setString('base', base);
    _buildDio();
    notifyListeners();
  }

  String url(String? rel) => (rel == null || rel.isEmpty) ? '' : (rel.startsWith('http') ? rel : '$base$rel');

  // ---------------- HTTP ----------------
  Future<dynamic> _req(Future<Response> Function() f) async {
    try {
      final r = await f();
      return r.data;
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      final data = e.response?.data;
      if (code == 401 && token != null && !(e.requestOptions.path.contains('/auth/login'))) {
        await _clear();
        notifyListeners();
      }
      if (data is Map && data['message'] != null) throw ApiError('${data['message']}', code);
      if (data is Map && data['detail'] != null) throw ApiError(data['detail'] is String ? data['detail'] : '填写的内容不对,请检查一下', code);
      if (e.type == DioExceptionType.connectionError || e.type == DioExceptionType.connectionTimeout || e.error is SocketException) {
        throw ApiError('连不上服务器,检查一下网络');
      }
      throw ApiError('出了点小问题,请稍后再试', code);
    }
  }

  Future<dynamic> get(String p, {Map<String, dynamic>? q}) => _req(() => dio.get(p, queryParameters: q));
  Future<dynamic> post(String p, [Object? body]) => _req(() => dio.post(p, data: body ?? {}));
  Future<dynamic> put(String p, Object body, {Map<String, dynamic>? q}) => _req(() => dio.put(p, data: body, queryParameters: q));
  Future<dynamic> patch(String p, Object body) => _req(() => dio.patch(p, data: body));

  // ---------------- 登录态 ----------------
  void _apply(Map data) {
    user = Map<String, dynamic>.from(data['user']);
    family = data['family'] == null ? null : Map<String, dynamic>.from(data['family']);
    children = List.from(data['children'] ?? []);
    grades = List<String>.from(data['grades'] ?? []);
    if (children.isNotEmpty && !children.any((c) => c['id'] == childId)) childId = children.first['id'];
  }

  Future<void> _afterAuth(Map data) async {
    if (data['family'] == null || (data['children'] as List).isEmpty) {
      throw ApiError('请使用有孩子档案的家庭账号登录');
    }
    token = data['token'];
    await _prefs.setString('token', token!);
    _apply(data);
    if (childId != null) await _prefs.setInt('childId', childId!);
    _connectWs();
    _pump();
    notifyListeners();
  }

  Future<void> login(String u, String p) async => _afterAuth(await post('/api/auth/login', {'username': u, 'password': p}));

  Future<void> register(String u, String p, String display, String childName, String grade) async =>
      _afterAuth(await post('/api/auth/register', {'username': u, 'password': p, 'displayName': display, 'childName': childName, 'grade': grade}));

  Future<void> refreshMe() async {
    _apply(await get('/api/auth/me'));
    notifyListeners();
  }

  Future<void> pickChild(int id) async {
    childId = id;
    await _prefs.setInt('childId', id);
    notifyListeners();
    events.add({'type': 'child'});
  }

  Future<void> _clear() async {
    token = null;
    user = null;
    family = null;
    children = [];
    await _prefs.remove('token');
    _ws?.sink.close();
    _ws = null;
    _ping?.cancel();
    _wsRetry?.cancel();
    online = false;
  }

  Future<void> logout() async {
    await _clear();
    notifyListeners();
  }

  // ---------------- WebSocket ----------------
  void _connectWs() {
    _wsRetry?.cancel();
    _ws?.sink.close();
    if (token == null) return;
    final uri = Uri.parse('${base.replaceFirst('http', 'ws')}/api/ws?token=$token');
    try {
      final ch = WebSocketChannel.connect(uri);
      _ws = ch;
      ch.ready.then((_) {
        online = true;
        notifyListeners();
        events.add({'type': 'reconnected'});
      }).catchError((_) {});
      ch.stream.listen((msg) {
        try {
          final m = jsonDecode(msg as String) as Map<String, dynamic>;
          if (m['type'] != 'pong') events.add(m);
        } catch (_) {}
      }, onDone: _wsLost, onError: (_) => _wsLost());
      _ping?.cancel();
      _ping = Timer.periodic(const Duration(seconds: 25), (_) {
        try {
          _ws?.sink.add('ping');
        } catch (_) {}
      });
    } catch (_) {
      _wsLost();
    }
  }

  void _wsLost() {
    if (online) {
      online = false;
      notifyListeners();
    }
    _wsRetry?.cancel();
    if (token != null) _wsRetry = Timer(const Duration(seconds: 4), _connectWs);
  }

  // ---------------- 上传队列 ----------------
  /// 拍照页的远近微调(变焦倍数),调完记住
  // 这些偏好存在服务端(跟着孩子走),本地只是内存里的副本
  Map get prefs => (child?['prefs'] as Map?) ?? const {};
  double get camZoom => (prefs['camZoom'] as num?)?.toDouble() ?? 1.0;
  String get camMode => prefs['camMode'] == 'full' ? 'full' : 'frame';
  /// 批改详情里点题目时,照片自动放大到这道题(关掉就只标出来,用 + − 自己放大)
  bool get autoZoom => prefs['autoZoom'] != false;
  /// 题图 AI 清晰版:错题里的题图用生图模型画清楚(核对和原图一致才用),默认关
  bool get aiFigure => prefs['aiFigure'] == true;

  Future<void> savePrefs(Map<String, dynamic> p) async {
    final c = child;
    if (c == null) return;
    c['prefs'] = {...prefs, ...p};
    try {
      await patch('/api/children/${c['id']}/prefs', p);
    } catch (_) {} // 没存上不打断拍照,下次调整时再存
  }

  Future<dynamic> delete(String p) => _req(() => dio.delete(p));

  /// 拍错题:上传整张照片(同一个 clientId 重传不会重复建),返回照片记录(id、imageUrl、width、height)
  Future<Map> uploadMistakePhoto(String path, String clientId) async {
    final form = FormData.fromMap({'file': await MultipartFile.fromFile(path, filename: '$clientId.jpg'), 'clientId': clientId});
    return Map.from(await _req(() => dio.post('/api/children/$cid/mistake-photos', data: form)));
  }

  /// 拍错题:AI 整理框出来的这道题(rect = [x, y, w, h],0~1)。模型要写半分钟左右,多等一会儿
  Future<Map> recognizeMistake(int photoId, List<double> rect) async => Map.from(await _req(
      () => dio.post('/api/mistake-photos/$photoId/recognize', data: {'rect': rect}, options: Options(receiveTimeout: const Duration(minutes: 5)))));

  Future<void> _saveQueue() async => _prefs.setStringList('queue', queue.map((s) => jsonEncode(s.toJson())).toList());

  /// 把拍好的照片加入上传队列。返回 batchId。
  /// [redo] 不为空 = 重拍“没看清”的那一页:只传一张,接着用它的批次和页码,传上去后顶替它。
  Future<String> submitShots(List<String> paths, {String kind = 'homework', String paperId = '', Map? redo}) async {
    final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/shots');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    if (redo != null) paths = paths.take(1).toList();
    final redoBatch = redo == null ? '' : '${redo['batchId'] ?? ''}';
    final batch = redoBatch.isNotEmpty ? redoBatch : const Uuid().v4();
    for (var i = 0; i < paths.length; i++) {
      final id = const Uuid().v4();
      final dst = '${dir.path}/$id.jpg';
      await File(paths[i]).copy(dst);
      queue.add(Shot(
        clientId: id,
        path: dst,
        batchId: batch,
        kind: kind,
        paperId: paperId,
        pageNo: redo != null ? (redo['pageNo'] as int? ?? 1) : i + 1,
        pageCount: redo != null ? 1 : paths.length,
        childId: cid,
        at: DateTime.now(),
        replaces: redo != null ? redo['id'] as int : 0,
      ));
    }
    if (kind == 'essay') watchEssayBatch = batch;
    if (kind == 'homework') {
      watchBatch = batch;
      watchPageNo = redo != null ? redo['pageNo'] as int? : null;
    }
    await _saveQueue();
    notifyListeners();
    events.add({'type': 'queue'});
    _pump();
    return batch;
  }

  void retryShot(Shot s) {
    s.state = 'waiting';
    notifyListeners();
    _pump();
  }

  Future<void> dropShot(Shot s) async {
    queue.remove(s);
    try {
      File(s.path).deleteSync();
    } catch (_) {}
    await _saveQueue();
    notifyListeners();
  }

  Future<void> _pump() async {
    if (_pumping || token == null) return;
    _pumping = true;
    try {
      while (true) {
        final i = queue.indexWhere((s) => s.state == 'waiting');
        if (i < 0) break;
        final s = queue[i];
        s.state = 'uploading';
        notifyListeners();
        try {
          final form = FormData.fromMap({
            'file': await MultipartFile.fromFile(s.path, filename: '${s.clientId}.jpg'),
            'clientId': s.clientId,
            'batchId': s.batchId,
            'kind': s.kind,
            'paperId': s.paperId,
            'pageNo': s.pageNo,
            'pageCount': s.pageCount,
            if (s.replaces > 0) 'replaces': s.replaces,
          });
          if (s.kind == 'essay') {
            // 作文:paperId 里放的是先列了提纲的那篇作文 id(没有就是新的一篇)
            final ef = FormData.fromMap({
              'file': await MultipartFile.fromFile(s.path, filename: '${s.clientId}.jpg'),
              'clientId': s.clientId,
              'batchId': s.batchId,
              'pageNo': s.pageNo,
              'pageCount': s.pageCount,
              'essayId': int.tryParse(s.paperId) ?? 0,
            });
            await _req(() => dio.post('/api/children/${s.childId}/essays/pages', data: ef));
          } else {
            await _req(() => dio.post('/api/children/${s.childId}/homeworks', data: form));
          }
          queue.remove(s);
          try {
            File(s.path).deleteSync();
          } catch (_) {}
          await _saveQueue();
          // 练习卷回传:整批传完后通知服务端开始批改
          if (s.kind == 'paper' && !queue.any((x) => x.batchId == s.batchId)) {
            try {
              await post('/api/papers/${s.paperId}/return', {'batchId': s.batchId});
            } catch (_) {}
          }
          events.add({'type': 'queue', 'uploaded': s.clientId, 'kind': s.kind, 'paperId': s.paperId});
        } on ApiError {
          s.state = 'failed';
        }
        notifyListeners();
      }
    } finally {
      _pumping = false;
    }
  }
}
