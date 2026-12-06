# 云安卓（cloud-android）：Mac 上的自托管“云手机”

在 Mac 上运行 MuMu Pro，iPhone 通过浏览器（Safari / Chrome）远程查看和触控操作。在家和外出时都通过 Tailscale 访问，**不暴露到公网，也不需要在路由器上开端口转发**。

## 架构

```
iPhone (Safari/Chrome, Tailscale App)
   │  https://<mac>.<tailnet>.ts.net/?phone        ← 只在你的 tailnet 内可达（WireGuard 加密）
   ▼
Tailscale (Mac) ── tailscale serve: HTTPS :443 ──► http://127.0.0.1:8000
                                                   │
                                        ws-scrcpy (Node 22, 只监听 127.0.0.1)
                                                   │ adb (adbkit) + proxy-adb WebSocket
                                                   ▼
                                     adb server ──► 127.0.0.1:16384  MuMu 实例 0 (Android 12)
                                                        └─ scrcpy-server (H.264 视频 + 触控注入)
```

| 组件 | 作用 | 由谁保持运行 |
|---|---|---|
| MuMu Pro | 安卓模拟器；adb 端口通过 `mumutool info 0` 动态获取（当前为 16384） | watchdog |
| adb | 连接 MuMu | watchdog（掉线重连，卡死时重启 adb server） |
| ws-scrcpy | Web 端 scrcpy：视频用 WebCodecs 解码，触控通过 WebSocket 回传 | LaunchAgent `KeepAlive` + watchdog 健康检查 |
| tailscale serve | tailnet 内的 HTTPS 反向代理（自动签发证书） | Tailscale 自身（配置持久化） |
| caffeinate | 插电时阻止系统睡眠（显示器可以熄灭） | LaunchAgent `KeepAlive` |

### 对上游 ws-scrcpy 的修改（`patches/`）
- `ws-scrcpy-bind-host.patch`：给配置文件增加 `host` 选项，让服务只监听 `127.0.0.1`（上游只能监听全部网卡）。另外设置 `SCRCPY_LISTENS_ON_ALL_INTERFACES=false`，视频流全部经由 adb 转发。
- `ws-scrcpy-mobile-mode.patch`：适配 iPhone。
  - `/?phone`：一键进入全屏串流（WebCodecs；不支持时回退到 Broadway），ws/wss 协议自动跟随页面。
  - 手机模式（触屏设备自动开启，或加 `&mobile=1`）：画面铺满屏幕，工具栏收进右上角的 ☰ 按钮；按 `视口 × min(devicePixelRatio, 2)` 请求视频分辨率（弱网时会自动调低），保证清晰；转屏后自动按新方向重新请求；禁用页面滚动、双击缩放和长按菜单。
  - PWA 元数据：在 Safari 里“添加到主屏幕”后，从主屏幕打开没有浏览器地址栏，效果接近原生 App。
  - 自动重连：连接断开（adb 重连、MuMu 重启、ws-scrcpy 重启）5 秒后，页面会自己刷新。MuMu 重启后 adb 端口可能会变（实测在 16384 和 16385 之间切换），watchdog 会把当前的 serial 写进 `selfhost-device.json`，`/?phone` 每次打开时都会读取它。
  - 码率与自适应：默认 4 Mbps、30 帧，关键帧间隔 2 秒（上游默认只有 512 kbps / 24 帧，画面明显糊）。服务器每秒给页面发一个时间戳，页面根据“发送到收到”的延迟增长判断网络是否在排队，排队就降档：4 → 2.5 → 1.5 Mbps（同时把请求分辨率降到 视口 × 1.5）→ 0.8 Mbps（视口 × 1.25），延迟越大一次降得越多；网络持续顺畅 20 秒升回一档，刚升就卡则下次加倍等待（最长 160 秒）；积压超过 5 秒自动重连清掉积压。打开 ☰ 面板时右上角显示当前码率、分辨率和延迟。换档会让编码器重启，画面会顿一下。注意：模拟器只有一个编码器，同时打开多个页面时，最后发出设置的那个页面决定所有人的画质。
  - 修复静止画面黑屏：上游 `drawDecoded()` 会被 `receivedFirstFrame` 标志卡住，导致已经解码的帧画不出来，这里加了一个绘制兜底；另外新客户端加入时，设备有时只给一个全黑的关键帧，如果开流 2 秒后画面还是全黑，会微调一次请求尺寸，促使编码器重新出关键帧（最多 5 次）。

ws-scrcpy 固定在上游提交 `cd6cea6`（见 `config/settings.env`）。`install.sh` 每次都会从这个提交开始重新应用补丁并构建。

## 目录结构

```
<项目目录>/   (例如 git clone 下来的 cloud-android/)
├── install.sh / uninstall.sh
├── bin/
│   ├── start.sh / stop.sh       立即启动 / 停止（stop 后到下次登录前都不会自动拉起）
│   ├── status.sh                一屏看完所有组件的健康状态
│   ├── watchdog.sh              自愈逻辑（MuMu / adb / scrcpy-server / ws-scrcpy / Tailscale）
│   ├── ws-scrcpy-run.sh         ws-scrcpy 启动入口（由 launchd 调用）
│   ├── tailscale-serve.sh       on | off | status | url
│   ├── firewall.sh              apply | revert | status（需要 sudo）
│   └── lib.sh
├── config/settings.env          路径、端口、间隔等配置（不含任何密码或 token）
├── config/ws-scrcpy.yaml        ws-scrcpy 运行配置（host: 127.0.0.1）
├── launchagents/*.plist.in      LaunchAgent 模板（install.sh 渲染后拷到 ~/Library/LaunchAgents）
├── patches/                     对 ws-scrcpy 的补丁
├── ws-scrcpy/                   上游源码和构建产物（install.sh 生成）
├── logs/                        watchdog.log, ws-scrcpy.log（超过 5MB 自动截断）
└── state/                       install.sh 装了哪些包、防火墙原状态、构建戳
```

系统里只会多出这 3 个文件：`~/Library/LaunchAgents/com.selfhost-android.{watchdog,ws-scrcpy,caffeinate}.plist`。

## 安装

```bash
cd <项目目录>
./install.sh                              # 缺什么装什么（Homebrew），构建 ws-scrcpy，加载 LaunchAgent
sudo ./bin/firewall.sh apply              # 可选但强烈建议：见下面的“安全”一节
```

Tailscale（第一次）：
1. 点菜单栏的 Tailscale 图标 → **Log in**，在浏览器里登录；首次运行时 macOS 会请求“添加 VPN 配置”，点允许。
2. 在 Tailscale 管理后台 → **DNS** 页面：确认 **MagicDNS** 已开启，并开启 **HTTPS Certificates**。
3. `./bin/tailscale-serve.sh on`，它会打印出 iPhone 上要访问的地址。

## iPhone 上怎么连

1. 在 App Store 安装 **Tailscale**，登录**同一个账号**，打开 VPN 开关。
2. 用 Safari（或 Chrome）打开：`https://<mac 主机名>.<tailnet>.ts.net/?phone`
   （随时可以用 `./bin/tailscale-serve.sh url` 查看这个地址。）
3. 推荐：Safari → 分享 → **添加到主屏幕**。之后从主屏幕图标打开就是全屏、没有地址栏。
4. 使用技巧：
   - 竖屏应用竖着拿，横屏游戏横着拿，画面会自动铺满并重新请求分辨率（MuMu 保持 2560×1440 横屏）。
   - 右上角半透明的 ☰：打开返回、主页、多任务、音量、截图、键盘等按钮。
   - 打字：☰ → 最下面的“更多”按钮 → 文本框输入后发送。
   - 想看设备列表或其他播放器：打开 `https://<…>.ts.net/`（不带 `?phone`）。

在家里和外出时用的是同一个地址：Tailscale 会自动选择直连或中继。

## 自愈行为（watchdog，每 10 秒检查一次）

| 情况 | 处理 |
|---|---|
| 登录后 | launchd 启动 3 个 agent；watchdog 发现 MuMu 没在运行就执行 `open -g -a MuMuPlayer` 和 `mumutool open 0` |
| MuMu 退出、崩溃或重启 | 同上，最多每 120 秒尝试一次 `open`，避免重复操作 |
| adb 断开或 offline | `adb disconnect` + `adb connect 127.0.0.1:<port>`；连续失败 6 次就重启 adb server，同时重启 ws-scrcpy |
| 设备上的 scrcpy-server 消失 30 秒 | 重启 ws-scrcpy（它会重新推送并启动 scrcpy-server） |
| ws-scrcpy 无响应或崩溃 | launchd `KeepAlive` 立即重新拉起；HTTP 检查连续失败 3 次也会重启 |
| Tailscale 没在运行 | `open -g -a Tailscale` |

> 注意：手动关闭 MuMu 后，watchdog 会在 10 秒内把它重新打开。真想停下来，请用 `./bin/stop.sh --mumu`。

## 常见故障排查

先运行 `./bin/status.sh`，标红的那一项就是问题所在。日志在 `logs/watchdog.log` 和 `logs/ws-scrcpy.log`。

**adb 掉线 / iPhone 上画面卡住**
- `tail -f logs/watchdog.log`：通常 10 到 60 秒内能看到 `back online`。
- 手动处理：`adb disconnect 127.0.0.1:16384; adb connect 127.0.0.1:16384`；还不行就 `adb kill-server && adb start-server`，然后 `launchctl kickstart -k gui/$(id -u)/com.selfhost-android.ws-scrcpy`。
- 端口变了（比如重建了 MuMu 实例）：脚本会通过 `mumutool info 0` 自动读取新端口。如果实例编号不是 0，修改 `config/settings.env` 里的 `MUMU_INDEX`。
- `/?phone` 页面在连接断开 5 秒后会自动刷新。如果一直是黑屏，就点一下屏幕或者手动刷新，强制让画面更新。

**MuMu 没启动**
- `"/Applications/MuMuPlayer.app/Contents/MacOS/mumutool" info all` 看实例状态。
- 检查 watchdog 是否在运行：`./bin/status.sh`。如果你之前执行过 `stop.sh`，用 `./bin/start.sh` 恢复。
- **MuMu 有新版本，或者上次是异常退出（崩溃、被强杀）时**，再次打开会先运行 **MuMuInstaller**（更新/修复窗口），需要有人点一下才会继续。这时 watchdog 只会等待，并在日志里写 `MuMuInstaller ... is running -> waiting`。如果你人在外面，可以用 macOS 的屏幕共享通过 Tailscale 连回 Mac（`vnc://<mac 主机名>`，需要先在“系统设置 → 通用 → 共享”里打开屏幕共享）去点掉。
- 建议在 MuMu 设置里关闭“自动更新”，有更新时回家再手动装，这样可以减少无人值守时卡住的情况。
- 手动更新 MuMu 前先运行 `./bin/stop.sh`，更新完再运行 `./bin/start.sh`，避免 watchdog 在安装过程中去拉起 MuMu。

**Tailscale 断开 / iPhone 打不开地址**
- iPhone：确认 Tailscale App 里的 VPN 开关是开着的，并且和 Mac 登录的是同一个账号。
- Mac：菜单栏 Tailscale 显示 Connected；`./bin/status.sh` 的 Tailscale 一节应该全绿。
- `./bin/tailscale-serve.sh status` 应该显示 `https://… → http://127.0.0.1:8000`；没有的话执行 `./bin/tailscale-serve.sh on`。
- 证书错误：在管理后台开启 HTTPS Certificates 后，第一次访问需要等几秒签发证书。
- Mac 睡着了：合盖或者用电池时系统会睡眠，Mac 需要插电并且不合盖（或者接外接显示器合盖使用）。

**画面糊 / 延迟高**
- 外出时如果走的是 DERP 中继，延迟会明显升高：在 Mac 上执行 `tailscale ping <iPhone 名>` 看是不是 `via DERP`。
- 在 ☰ → 最下面的“更多”面板里可以调低码率或最大 FPS（也可以在设备列表页的 “Configure stream” 里调）。

## 安全

- ws-scrcpy 只监听 `127.0.0.1:8000`；外部访问只能通过 `tailscale serve`（**不是** funnel），也就是只有你 tailnet 里的设备能访问。没有任何端口暴露到公网，路由器上也不需要做任何配置。
- ⚠️ **MuMu 自身**的 adb（`*:16384`、`*:5555`）和控制端口（`*:21000`）对局域网开放，而且 adb **不需要授权**。`sudo ./bin/firewall.sh apply` 会开启 macOS 应用防火墙，并阻止 MuMuPlayer 和 MuMuEmulator 的入站连接（本机 127.0.0.1 不受影响）。
- 能访问网页的人就能控制模拟器（还包括 adb shell 和文件管理功能），所以不要把 Mac 分享给你 tailnet 里不信任的人。
- 脚本里没有任何密码或 token。

## 贡献代码 / 防泄露

仓库里有两层检查，防止把密钥或个人信息提交上来：
- **本地 pre-commit 钩子**（`.githooks/pre-commit`，`./install.sh` 会自动启用；也可以手动启用：`git config core.hooksPath .githooks`）：提交前检查新增内容里有没有 token/私钥/Tailscale key/硬编码密码、个人路径（`/Users/<名字>/`）、真实的 `*.ts.net` 主机名、局域网 IP、个人邮箱，以及 `.env`、`*.pem`、`logs/`、`state/` 这类文件。另外，提交身份的邮箱必须是 GitHub noreply 地址（在 github.com/settings/emails 里能查到）。
- **GitHub Actions**（`.github/workflows/secret-scan.yml`）：每次 push 或 PR 都会用同一套规则扫描整个仓库，检查全部历史里的提交邮箱，再用 gitleaks 扫一遍全部历史。
- 手动扫描：`.githooks/pre-commit --all`
- 文档里请一律使用占位符，比如 `<mac>.<tailnet>.ts.net`、`127.0.0.1`。

## 卸载

```bash
./uninstall.sh            # 移除 LaunchAgent、停止服务、关闭 tailscale serve、还原防火墙
./uninstall.sh --purge    # 另外：卸载 install.sh 装过的 Homebrew 包（见 state/installed-by-us.txt）、
                          #      删除 ws-scrcpy 构建、日志、状态，以及设备上的 scrcpy-server.jar
```
本项目不会修改 pmset、电源设置和 MuMu 的设置，所以这些不需要还原。
