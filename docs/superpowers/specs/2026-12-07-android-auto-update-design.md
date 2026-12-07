# Android 自动更新模块设计

日期：2026-12-07  
状态：已确认方向，等待实现前 review  
范围：`flowledger` Android 客户端、私有更新服务、发布脚本、Nginx 反代

## 1. 目标

提供一个不依赖国内应用商店的 Android 自动更新模块：

1. App 启动后定期检查更新。
2. 发现新版后提示用户，由用户确认后才下载。
3. 下载完成后校验文件哈希和更新清单签名，再调起系统安装器。
4. 本地脚本可以把 release APK 和签名清单上传到 `https://jjji.online/updates`。
5. 上传凭据只出现在本机发布环境和服务器环境中，永远不进入 APK。

非目标：

- 不做 iOS 自动更新。
- 不做静默安装。
- 不做增量更新。
- 不接入应用商店。
- 不让客户端保存上传密码。

## 2. 基础地址与部署形态

公网入口使用主域名和路径：

```text
https://jjji.online/updates
```

HTTPS 证书只需覆盖 `jjji.online`。不使用 `update.jjji.online`，因为当前证书没有覆盖该子域名。

Nginx 负责：

1. 终止 TLS。
2. 强制 HTTP 80 跳转 HTTPS。
3. 反代更新 API 和当前清单接口。
4. 直接提供已发布的 APK 静态文件。
5. 限制上传请求体大小。

后端更新服务监听本机回环地址：

```text
127.0.0.1:8080
```

Nginx 路由：

```nginx
server {
    listen 80;
    server_name jjji.online;
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl;
    http2 on;
    server_name jjji.online;

    # 使用现有 jjji.online 证书路径。
    ssl_certificate     /etc/nginx/certs/jjji.online.fullchain.pem;
    ssl_certificate_key /etc/nginx/certs/jjji.online.key;

    client_max_body_size 300m;

    location = /updates/flowledger/current.json {
        proxy_pass http://127.0.0.1:8080;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }

    location /updates/api/ {
        proxy_pass http://127.0.0.1:8080;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_request_buffering off;
    }

    location /updates/flowledger/files/ {
        alias /var/lib/flowledger-updates/files/;
        autoindex off;
    }
}
```

如果现有证书路径不同，部署时保留实际证书路径，但域名必须仍是 `jjji.online`。

## 3. 服务端存储

服务数据目录：

```text
/var/lib/flowledger-updates/
```

目录结构：

```text
/var/lib/flowledger-updates/
  current.json
  files/
    1.0.0+1/
      app-release.apk
    1.0.1+2/
      app-release.apk
  staging/
```

规则：

- 版本目录名使用 `versionName+versionCode`，例如 `1.0.1+2`。
- APK 文件名固定为 `app-release.apk`。
- 已发布版本的 APK 内容不可变；同一版本上传不同哈希会被拒绝。
- `current.json` 通过临时文件加原子 rename 更新。
- 删除 `current.json` 或 APK 时必须由管理员显式操作，服务 API 不提供删除接口。

## 4. 更新清单

公开清单地址：

```text
https://jjji.online/updates/flowledger/current.json
```

清单字段：

```json
{
  "schema": 1,
  "appId": "online.jjji.flowledger",
  "versionName": "1.0.1",
  "versionCode": 2,
  "releasedAt": "2026-12-07T12:00:00Z",
  "notes": "修复稳定性问题。",
  "url": "/updates/flowledger/files/1.0.1+2/app-release.apk",
  "sha256": "64 个十六进制字符",
  "size": 52428800,
  "signature": "base64 编码的 Ed25519 签名"
}
```

规则：

- `url` 使用仓库内绝对路径，不写完整域名，便于未来只更换 Nginx 域名。
- 客户端用当前配置的基地址解析 `url`。
- `sha256` 是 APK 原始字节哈希。
- `size` 是 APK 字节数。
- `versionCode` 是唯一比较依据；客户端只接受更高 `versionCode`。
- 清单签名覆盖除 `signature` 以外的全部字段。

签名规范化规则：

1. 深拷贝清单 JSON。
2. 删除 `signature` 字段。
3. 按 key 的 Unicode/UTF-8 代码单元顺序递归排序对象 key。
4. 使用紧凑 JSON 输出，对象冒号和逗号后没有空格。
5. 不换行。
6. 对 UTF-8 字节做 Ed25519 签名。
7. 签名结果做标准 base64，写入 `signature`。

Python、服务端校验和 Dart 客户端必须实现同一规则，并用共享测试向量覆盖。

## 5. 安全模型

### 5.1 凭据

本机发布环境：

```bash
export AUTO_UPDATE_BASE_URL='https://jjji.online/updates'
export AUTO_UPDATE_USERNAME='你的用户名'

read -rs AUTO_UPDATE_PASSWORD
export AUTO_UPDATE_PASSWORD

export AUTO_UPDATE_SIGNING_KEY="$HOME/.config/flowledger-update/ed25519_private.pem"
```

服务器环境文件，例如 `/etc/flowledger-update/env`：

```bash
FLOWLEDGER_UPDATE_LISTEN=127.0.0.1:8080
UPDATE_USERNAME=发布用户名
UPDATE_PASSWORD=发布密码
UPDATE_PUBLIC_KEY=base64 编码的 Ed25519 公钥
UPDATE_DATA_DIR=/var/lib/flowledger-updates
```

环境文件权限必须是 `0600`，属主为运行更新服务的系统用户。

服务端使用常量时间比较校验 Basic Auth 用户名和密码。

### 5.2 网络与信任边界

- 所有公网请求都走 HTTPS。
- Basic Auth 只用于 `/updates/api/`。
- 当前清单和 APK 下载是公开只读接口。
- 客户端内置 Ed25519 公钥。
- 服务器被攻破时，攻击者最多可以让用户无法检查更新、回滚到旧清单，或下线 APK；除非同时拿到独立保存的 Ed25519 私钥，否则不能伪造新版本。
- 上传凭据泄露时，攻击者没有签名私钥，仍不能发布有效新清单。

### 5.3 防护

- API 只接受固定 appId：`online.jjji.flowledger`。
- 版本目录和清单 `versionName+versionCode` 必须一致。
- 版本字符串使用白名单校验，拒绝路径穿越。
- APK 必须先上传并校验哈希，清单才能发布。
- 发布清单时服务端重新校验签名、哈希、大小和 URL。
- 上传请求体上限由 Nginx 限制为 300MB；服务端同时检查 `Content-Length` 和实际读取长度。
- 部分上传写入 `staging/`，校验通过后原子移动到 `files/`。
- 清单写入 `current.json.tmp`，校验通过后原子 rename 成 `current.json`。

## 6. 服务端 API

### 6.1 上传 APK

```http
PUT /updates/api/releases/{version}/apk HTTP/1.1
Authorization: Basic ...
Content-Type: application/vnd.android.package-archive
X-Flowledger-SHA256: <apk sha256>
```

`{version}` 格式固定为：

```text
<versionName>+<versionCode>
```

例如：

```text
1.0.1+2
```

服务端行为：

1. 校验 Basic Auth。
2. 校验 `{version}`、`Content-Length` 和请求体上限。
3. 流式读取 APK 到 `staging/` 临时文件。
4. 计算 SHA256，并与 header 比对。
5. 如果目标版本目录已有 APK：
   - 哈希相同：幂等成功。
   - 哈希不同：拒绝。
6. 校验通过后移动到 `files/{version}/app-release.apk`。
7. 返回 JSON，包含路径、SHA256 和 size。

### 6.2 发布清单

```http
POST /updates/api/releases/{version}/manifest HTTP/1.1
Authorization: Basic ...
Content-Type: application/json
```

请求体就是完整 `current.json` 清单，包含 `signature` 字段。

服务端行为：

1. 校验 Basic Auth。
2. 解析 JSON。
3. 校验 schema、appId、版本格式。
4. 校验 path `{version}` 等于 `versionName+versionCode`。
5. 使用服务器环境变量里的 Ed25519 公钥校验 `signature`。
6. 校验 URL 指向当前版本的 `app-release.apk`。
7. 校验 APK 已存在、SHA256 和 size 一致。
8. 原子写入 `current.json`。
9. 返回已发布清单。

同一版本的清单如果字节内容不同，发布会被拒绝。要修改更新说明或替换 APK，必须发布更高 `versionCode`。

### 6.3 查询当前清单

```http
GET /updates/flowledger/current.json
```

该接口公开。没有发布时返回 404 JSON。已发布时返回原样 JSON 和 `application/json; charset=utf-8`。

### 6.4 APK 下载

```http
GET /updates/flowledger/files/{version}/app-release.apk
```

该接口公开，由 Nginx 直接从 `/var/lib/flowledger-updates/files/` 提供静态文件。

## 7. 本机发布流程

新增发布脚本：

```text
tool/release_update.py
```

脚本只依赖 Python 标准库和系统 `openssl`。流程：

1. 读取 `pubspec.yaml` 的 `version`，解析 `versionName` 和 `versionCode`。
2. 检查必需环境变量。
3. 执行：

   ```bash
   flutter build apk --release --target-platform android-arm64
   ```

4. 读取 `build/app/outputs/flutter-apk/app-release.apk`。
5. 计算 SHA256 和 size。
6. 构造不含签名的清单。
7. 按 spec 的规范化规则生成签名原文。
8. 使用 Ed25519 私钥签名。
9. 把签名写入清单。
10. 上传 APK。
11. 发布清单。
12. GET 当前清单，确认返回内容与本地生成内容一致。

支持参数：

- `--notes`：更新说明。
- `--dry-run`：构造并打印清单，不构建、不上传。
- `--skip-build`：复用现有 APK，用于服务器联调；默认仍会校验哈希。

签名私钥保存在本机用户目录，不进入仓库：

```text
~/.config/flowledger-update/ed25519_private.pem
```

公钥会写入客户端源码。

## 8. 客户端架构

### 8.1 模块位置

```text
lib/domain/update/update_manifest.dart
lib/domain/update/update_version.dart
lib/infra/update/update_api.dart
lib/infra/update/update_downloader.dart
lib/infra/update/update_signature.dart
lib/infra/update/update_preferences.dart
lib/application/update/update_controller.dart
lib/ui/widgets/update_dialog.dart
android/.../UpdateInstaller.kt
```

如果现有目录风格更适合，实现时可以按仓库既有模式调整文件名，但职责边界不变。

### 8.2 配置

客户端内置：

```text
更新基地址：https://jjji.online/updates
appId：online.jjji.flowledger
Ed25519 公钥：base64 字符串
```

当前版本通过 `package_info_plus` 读取 `versionName` 和 `versionCode`。

### 8.3 检查更新

设置页提供“检查更新”。

App 启动后：

1. 隐私政策同意后才允许自动检查。
2. 自动检查默认开启。
3. 距上次检查不足 24 小时则跳过。
4. 请求超时 10 秒。
5. 网络失败、清单缺失、签名失败都静默忽略，不打扰用户。
6. 手动检查时显示明确错误。

自动检查偏好持久化：

- `updateCheckEnabled`
- `lastUpdateCheckAt`
- `ignoredVersionCode`

用户在弹窗中选择“忽略此版本”后，同一 `versionCode` 不再自动弹窗。

### 8.4 更新判断

客户端只在以下情况提示更新：

```text
manifest.appId == online.jjji.flowledger
manifest.schema == 1
manifest.versionCode > 当前 versionCode
Ed25519 签名校验通过
```

不允许降级安装。

### 8.5 下载

用户确认后才开始下载。

下载状态机：

```text
idle -> checking -> available -> downloading -> verifying -> readyToInstall
```

失败路径：

```text
downloading -> failed
verifying -> failed
readyToInstall -> installRequested
installRequested -> failed
```

下载文件保存到应用 cache 目录：

```text
<cacheDir>/update/app-release.apk
```

规则：

- 使用流式下载并通知进度。
- 下载中断或取消时删除部分文件。
- 下载完成后先计算 SHA256，再与清单比对。
- 校验通过后才允许调起安装器。
- 安装成功由 Android 系统重启应用接管；Flutter 侧不需要等待结果。
- 启动时清理 `update/` 下不再匹配 `current.json` 的旧下载文件。

### 8.6 安装器

新增 Android MethodChannel：

```text
online.jjji.flowledger/update_installer
```

Dart 调用：

```dart
install(String apkPath)
```

Kotlin 行为：

1. 用 `FileProvider` 为 APK 生成 content URI。
2. 创建 `ACTION_VIEW` Intent。
3. 设置 MIME：

   ```text
   application/vnd.android.package-archive
   ```

4. 添加：

   ```text
   FLAG_GRANT_READ_URI_PERMISSION
   FLAG_ACTIVITY_NEW_TASK
   ```

5. 如果系统报告没有安装未知应用权限，引导用户到当前应用的系统“安装未知应用”设置页。

Android manifest 增加：

```xml
<uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES" />
```

FileProvider 路径增加 cache/update 目录。

## 9. 用户交互

### 9.1 设置页

设置页新增一组更新入口：

```text
检查更新
自动检查更新：开/关
当前版本：<versionName>+<versionCode>
```

手动检查状态：

```text
正在检查...
已是最新版本
发现新版本...
下载中 xx%
校验中...
已下载，点击安装
检查失败：<原因>
```

### 9.2 更新弹窗

自动发现新版后显示弹窗：

```text
发现新版本 1.0.1

修复稳定性问题。

大小：50.0 MB
发布时间：2026-12-07
```

按钮：

- `立即更新`：开始下载。
- `稍后`：关闭。
- `忽略此版本`：记录 `ignoredVersionCode`。

下载只在用户点击“立即更新”后发生。系统安装器弹出后，最终安装仍由 Android 用户确认或系统策略决定。

## 10. 错误处理

### 客户端

| 场景 | 行为 |
| --- | --- |
| 自动检查网络失败 | 静默忽略 |
| 手动检查网络失败 | 显示失败原因 |
| 清单 404 | 视为暂无更新 |
| JSON/schema 错误 | 视为暂无有效更新，记录诊断 |
| 签名失败 | 不提示更新，记录诊断 |
| versionCode 不高于当前 | 视为已是最新 |
| 下载中断 | 删除部分文件，状态失败 |
| SHA256 不匹配 | 删除文件，状态失败 |
| 系统拒绝安装请求 | 提示用户检查“安装未知应用”授权 |

### 服务端

| 场景 | 状态 |
| --- | --- |
| API 未带 Basic Auth | 401 |
| Basic Auth 错误 | 401 |
| 版本格式非法 | 400 |
| APK 哈希不一致 | 400 |
| APK 超过上限 | 413 |
| 清单签名无效 | 400 |
| APK 未上传或哈希不一致 | 409 |
| 清单缺少必填字段 | 400 |
| 同版本内容变化 | 409 |
| 读写失败 | 500 JSON |

## 11. 隐私与合规

自动检查会向 `jjji.online` 发送普通 HTTPS GET 请求，服务端日志可能包含时间、IP、User-Agent 和请求路径。请求本身不携带用户账单数据、邮箱凭据、短信内容或本地流水。

需要在隐私文档中补充：

1. 自动检查更新会访问 `https://jjji.online/updates`。
2. 用户可以在设置中关闭自动检查。
3. APK 下载和安装只在用户点击更新后发生。
4. 应用不会自动上传本地账单数据。

## 12. 测试计划

### 12.1 Dart 单元测试

覆盖：

1. manifest 解析和缺失字段校验。
2. 签名规范化结果的稳定性和 key 排序。
3. Ed25519 有效签名通过、篡改字段失败。
4. versionCode 只接受更高版本。
5. URL 解析结果正确。
6. 下载状态机迁移。
7. SHA256 校验通过和失败路径。
8. 自动检查 24 小时间隔。
9. 忽略版本逻辑。

### 12.2 Python 单元测试

覆盖：

1. Basic Auth 成功和失败。
2. 版本路径校验和路径穿越拒绝。
3. APK 流式上传、哈希校验和 staging 原子移动。
4. APK 大小上限。
5. 同版本不同哈希拒绝。
6. manifest 签名校验。
7. 清单 URL/SHA/size 与已上传 APK 一致性校验。
8. current.json 原子发布。
9. 未授权 API 返回 401。
10. 公开 GET 不要求 Basic Auth。

### 12.3 联调验证

1. 本地启动更新服务。
2. `--dry-run` 打印清单。
3. 上传一个测试 APK 并 GET 校验 SHA256。
4. 发布清单并 GET 当前清单。
5. 使用真实 Ed25519 key 签名。
6. 篡改清单或 APK，确认服务端和客户端都拒绝。
7. `nginx -t` 后 reload。
8. curl 验证 HTTP 80 跳 HTTPS。
9. curl 验证未带凭据的 API 返回 401。
10. curl 验证公开清单和 APK 可下载。

### 12.4 真机验证

在荣耀 Magic4 Pro 上验证：

1. 设置页手动检查。
2. 自动检查发现新版。
3. 忽略此版本后不再自动弹窗。
4. 下载进度和取消。
5. SHA256 校验通过。
6. 调起系统安装器。
7. 覆盖安装后版本号正确。
8. 关闭自动检查后启动不访问更新接口。
9. 清单签名被篡改时不显示更新。

### 12.5 构建验证

实现完成后必须通过：

```bash
flutter analyze
flutter test
python3 -m unittest discover -s test -p '*update*_test.py'
flutter build apk --release --target-platform android-arm64
```

## 13. 交付物

代码与配置：

1. `server/update_server.py`
2. `server/deploy/flowledger-update.service`
3. `server/deploy/nginx-jjji-online.conf`
4. `server/deploy/env.example`
5. `tool/release_update.py`
6. 客户端 update 模块
7. 设置页更新入口
8. Android 安装器 channel
9. FileProvider 和 manifest 权限更新
10. Python/Dart 测试

文档：

1. 本设计 spec。
2. 服务器部署说明。
3. 发布操作说明。
4. 隐私文档中关于更新请求的说明。

## 14. 发布前人工检查

1. `jjji.online` HTTPS 证书有效且覆盖当前域名。
2. Nginx 80 端口跳转 443。
3. 安全组已放行 TCP 80 和 TCP 443。
4. 服务器环境文件权限是 0600。
5. 服务只监听 `127.0.0.1:8080`。
6. Ed25519 私钥不在仓库中。
7. 客户端内置公钥与服务器公钥一致。
8. API 未带凭据返回 401。
9. APK 未上传时无法发布清单。
10. 真机覆盖升级成功且本地数据保留。
