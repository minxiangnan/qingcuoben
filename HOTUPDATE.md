# 清错本 Android 安装包与热更新

项目锁定了 [flutter_patcher](https://github.com/minxiangnan/flutter_patcher) 的 Git 提交。每个部署方自行生成签名密钥并管理基线。使用与构建时一致的 Flutter SDK、JDK 17 和 Android SDK。

## 第一次打包

~~~sh
cd apps/student_app
flutter pub get
dart run flutter_patcher init
~~~

将生成的 `flutter_patcher.yaml` 中的 `trust.enabled` 设置为 `true`。私钥由插件保存在本机的密钥库中。将密钥和签名配置保存到私有备份。Android 默认使用调试签名供本地测试，正式分发时请配置自己的 Android 发布签名。

~~~sh
flutter analyze --no-fatal-infos
dart run flutter_patcher build android --strategy so
~~~

核对输出中的 `signed` 为 `true`，将 `app` 字段对应的 APK 路径传给安装脚本。在仓库根目录运行以下命令，并按设备提示完成安装。

~~~sh
scripts/install_tablet.sh /path/to/app-release.apk
~~~

将每次构建生成的 `apps/student_app/.flutter_patcher/baselines/` 及对应构建号保存到独立的私有 Git 仓库或受控存储。每个安装包都有独立基线，生成该包的补丁时需要原始基线和私钥。

## 更新已安装的 App

修改 Dart 代码、纯 Dart 依赖、添加或更新资源时可以发补丁。以下命令从仓库根目录执行，默认使用本地 Compose 的实际地址，交互式读取管理员密码。其他服务器通过 `QCB_API` 指定，管理员用户名通过 `BOOTSTRAP_ADMIN_USERNAME` 指定。

~~~sh
scripts/publish_patch.sh
~~~

脚本为每个基线构建补丁并上传。可以用 `QCB_BUILDS` 指定构建号。彻底关闭 App 后再打开一次下载补丁，第二次冷启动生效。在“我的”页确认补丁序号并验证改动。需要撤回时执行 `scripts/publish_patch.sh --withdraw`。

修改 Android 或 iOS 工程、升级 Flutter 或原生插件、删除资源、最新构建报告 `PATCH_NATIVE_CHANGE` 时，取 pubspec 和基线中最大的构建号加一，修改 `pubspec.yaml` 后按上述方式重新打包安装。保留旧版基线以便继续维护旧设备。
