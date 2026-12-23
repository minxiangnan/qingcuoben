import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_patcher/flutter_patcher.dart';

import 'store.dart';

/// 热更新:启动后向自己的服务器要补丁,装好后下次打开 App 生效。
/// 只有用 `dart run flutter_patcher build` 打的包才能收补丁,`flutter run` 时这里什么都不做。
class Patch {
  static bool _checking = false;

  /// 下载了新补丁、等下次打开生效时为 true
  static final pending = ValueNotifier<bool>(false);

  static Future<void> check() async {
    if (_checking) return;
    _checking = true;
    try {
      if (!await FlutterPatcher.isAvailable) return;
      final t = await FlutterPatcher.patchTarget;
      final r = await Store.I.dio.get<List<int>>('/api/app/patch',
          queryParameters: {'file': t.fileName, 'fingerprint': t.fingerprint, 'after': t.acceptedSeq}, options: Options(responseType: ResponseType.bytes));
      final bytes = r.data;
      if (r.statusCode != 200 || bytes == null || bytes.isEmpty) return;
      final res = await FlutterPatcher.applyPatchBytes(bytes);
      if (res.ok) pending.value = true;
      debugPrint('patch: ok=${res.ok} ${res.error?.name ?? ''} ${res.message ?? ''}');
    } catch (e) {
      debugPrint('patch check failed: $e');
    } finally {
      _checking = false;
    }
  }

  /// “我的”页显示用:当前跑的是安装包自带的代码,还是哪个补丁
  static Future<String> status() async {
    if (!await FlutterPatcher.isAvailable) return '开发版(不接收热更新)';
    final diag = await FlutterPatcher.lastBootDiagnostic;
    final running = diag?.status == PatchBootStatus.patched ? '补丁 ${diag?.patchVersion}' : '安装包原版';
    final installed = await FlutterPatcher.currentVersion;
    final waiting = pending.value || (installed ?? '') != ((diag?.status == PatchBootStatus.patched ? diag?.patchVersion : null) ?? '');
    return waiting ? '$running,更新已下载,下次打开生效' : running;
  }
}
