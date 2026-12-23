# 清错本 · QingCuoBen

清错本是一套可以部署在家里的 AI 作业批改与错题练习工具。家长把老师的作业清单贴进网页，孩子按科目查看，写完后拍照检查。批改结果会在照片上标出错题和存疑题，孩子可以订正、重拍，再从错题集生成练习卷。

网页支持直接上传单页作业。Android 客户端支持连续拍照、跨页批改和练习卷回传。系统还提供作文提纲、作文批改和错别字本。

## 本地快速启动

准备好 Git、Docker 和 Docker Compose v2.20 或更高版本。在 macOS、Linux 或 Windows WSL 终端中执行以下命令。

~~~sh
git clone https://github.com/minxiangnan/qingcuoben.git
cd qingcuoben
sh scripts/start.sh
~~~

首次运行会构建网页和后端镜像，启动 MySQL 8.0 和 RustFS，创建数据表、存储桶和管理员。脚本会打印访问地址。网页、API 和 WebSocket 共用一个随机五位数端口，后续运行沿用根目录 `.env` 中的配置。

### 从登录到第一次批改

1. 打开终端打印的网址。在本机查看 `.env` 中的 `BOOTSTRAP_ADMIN_USERNAME` 和 `BOOTSTRAP_ADMIN_PASSWORD`，用初始管理员账号登录。初始密码只在创建管理员时使用。
2. 打开 **运维 → 批改模型**，填写接口地址、视觉模型名和 API 密钥，点击 **保存配置**。本地免鉴权服务可留空密钥。
3. 退出管理员账号，点击 **还没有账号？注册一个**，填写家庭账号、孩子昵称和年级。
4. 进入 **批改记录 → 上传作业照片**，选择一张清晰的 JPEG、PNG 或 WebP 图片，单张上限 20 MB。批改完成后点击缩略图查看逐题结果。可在详情里改判。

暂时跳过第 2 步也能注册家庭、发布作业清单、勾选完成和设置上学日历。AI 批改、出题和作文辅导需要可用的模型服务。

### 模型配置

选择支持图片输入、Chat Completions 和 JSON 输出的 OpenAI 兼容接口。填写基础地址，例如 `https://api.example.com/v1`，程序会追加 `/chat/completions`。推理强度选“由模型决定”时使用 `max_tokens`，选低、中、高时使用 `reasoning_effort` 和 `max_completion_tokens`。

- 本地模型运行在 Docker Desktop 宿主机时，可使用 `http://host.docker.internal:模型端口/v1`。Linux 下可使用容器可达的主机地址。
- 备用视觉模型与主模型默认共用接口。设置 `MINIMAX_API_KEY` 可启用额外的 MiniMax-M4 接口。题图清晰版需要支持 `/images/edits` 的生图模型。
- 可在首次启动后编辑 `.env` 的 `LLM_BASE_URL`、`LLM_MODEL`、`LLM_API_KEY` 等字段，再次运行启动脚本。后台保存的设置优先。后台录入的密钥加密保存在 MySQL 中，切换接口地址时应重新填写。
- 作业原图和裁图保存在自己的 RustFS 中。识别、批改、讲解或出题时，相关照片、题目和年级会发送到所配置的模型服务。需要全本地处理时，请仅配置本地模型。

## 手机和平板访问

默认仅本机访问。要在家庭局域网使用，将根目录 `.env` 的 `QCB_BIND` 改为电脑的局域网 IPv4 地址，再运行 `sh scripts/start.sh`。设备连接同一个网络，在 App 首次启动的“服务器地址”中填写脚本打印的完整地址，例如 `http://192.168.1.10:48321`。使用家庭账号登录。登录页右下角可重新设置地址。

Android 开发环境使用 Flutter 3.50.1、JDK 17、Android SDK 和 Git。连接已开启 USB 调试的设备后运行以下命令。

~~~sh
cd apps/student_app
flutter pub get
flutter run
~~~

调试时可通过 `--dart-define=API_BASE=...` 预设地址。安装包、独立签名和补丁发布见 [热更新说明](HOTUPDATE.md)。

## 数据库与日常维护

[MySQL 初始化脚本](infra/mysql/01-schema.sql) 包含 15 张业务表及索引、外键和唯一约束。Compose 在新数据卷上自动导入。自备 MySQL 8.0 时可手工执行以下命令。

~~~sh
mysql -u root -p -e 'CREATE DATABASE IF NOT EXISTS qingcuoben CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;'
mysql -u root -p qingcuoben < infra/mysql/01-schema.sql
~~~

后端启动时创建初始管理员。家庭和孩子资料由用户自行注册。MySQL 和 RustFS 仅在 Compose 内部网络提供服务。

| 操作 | 在仓库根目录执行 |
| --- | --- |
| 查看地址和端口 | `docker compose port web 80` |
| 检查状态 | `docker compose ps` |
| 查看后端日志 | `docker compose logs --tail=100 api` |
| 停止并保留数据卷 | `docker compose down` |
| 启动或更新 | `sh scripts/start.sh` |

访问网页地址下的 `/api/health` 可检查数据库、对象存储及模型配置状态。`modelConfigured` 表示已填写模型与接口地址。实际连通性可通过上传作业和 **运维 → AI 调用** 检查。

备份时一并保存根目录 `.env`、`mysql-data` 和 `rustfs-data` 数据卷。恢复时使用原来的密钥，尤其是用于解密模型配置的 `MODEL_CONFIG_KEY`。端口冲突时，修改 `.env` 中的 `QCB_PORT` 为 10000 至 65535 之间的可用端口，再执行启动脚本。

## 开发与授权

[孩子端](apps/student_app) 使用 Flutter，[家长和管理后台](apps/parent_web) 使用 React、TypeScript 和 Vite，[后端](services/api) 使用 FastAPI、SQLAlchemy 和 MySQL 任务队列。

前端开发时先启动 Compose，在 `apps/parent_web` 执行 `pnpm install --frozen-lockfile` 和 `pnpm dev`。Vite 选择独立的随机五位数端口，读取根目录的 `QCB_PORT` 并代理 API。使用独立后端可设置 `QCB_API` 指向该服务。

源代码按 [GNU AGPL v3.0](LICENSE) 授权，SPDX 标识为 `AGPL-3.0-only`。通过网络向用户提供修改版服务时，请向这些用户提供相应源代码的获取入口。字体和依赖的授权见 [第三方声明](THIRD_PARTY_NOTICES.md)。
