# SZUWeb

<img src="Resources/Icons/SZUWeb.png" width="104" height="104" alt="SZUWeb 应用图标">

深圳大学校园网桌面客户端。支持教学区 SRun 和宿舍区 ePortal，可在断网时自动认证，查看本机校园网会话，并在注销时暂停重连。认证协议参考自 [ATMLuck/AutoSZUWeb](https://github.com/ATMLuck/AutoSZUWeb)。

## 下载与使用

| 系统 | v1.2.0 下载 | 启动方式 |
| --- | --- | --- |
| macOS 13+，Apple Silicon 或 Intel | [通用 DMG](https://github.com/Leidianzei7/SZUWeb/releases/download/v1.2.0/SZUWeb-1.2.0.dmg) | 打开 DMG，将 SZUWeb 拖入「应用程序」 |
| Windows 10/11 x64 | [Windows ZIP](https://github.com/Leidianzei7/SZUWeb/releases/download/v1.2.0/SZUWeb-1.2.0-windows-x64.zip) | 完整解压，双击文件夹中的 <code>SZUWeb.exe</code> |
| Linux x64，glibc 桌面发行版 | [Linux tar.gz](https://github.com/Leidianzei7/SZUWeb/releases/download/v1.2.0/SZUWeb-1.2.0-linux-x64.tar.gz) | 解压后运行 <code>./SZUWeb/SZUWeb</code>；可在解压目录运行 <code>./install-menu.sh</code> 添加应用菜单图标 |

首次打开后，在「账号」填写学号或校园卡号与统一身份认证密码，点「保存并登录」。在「设置」可选择自动、仅教学区或仅宿舍区。三个平台的下载包、SHA-256 校验值与版本说明见 [GitHub Releases](https://github.com/Leidianzei7/SZUWeb/releases/latest)。

## Windows 和 Linux

桌面版和命令行共用设置、凭据和认证日志。桌面窗口可查看外网状态、本机 IP、当前账号、在线 IP、流量和时长。教学区还会显示套餐与在线设备数。

- 在「设置」开启自动认证或登录时启动。窗口最小化后继续检测，关闭窗口或在系统托盘点「退出」会结束桌面进程。Linux 桌面使用 X11 或 XWayland，托盘图标需要桌面环境支持。
- 在「概览」可以手动认证、刷新状态或注销。认证后会再次检测外网，连续失败三次后每 60 秒重试。教学区优先签名注销，宿舍区会查询网关确认下线。
- Windows 使用当前用户的 DPAPI 保护保存的密码，配置在 <code>%LOCALAPPDATA%\SZUWeb</code>。Linux 使用 <code>$XDG_CONFIG_HOME/SZUWeb</code>（默认 <code>~/.config/SZUWeb</code>），凭据以明文保存，目录权限为 <code>0700</code>，文件权限为 <code>0600</code>。宿舍区按学校网关协议通过校内 HTTP 发送认证请求。
- 两个压缩包均包含 .NET 运行时。Linux 图形界面还需要系统的图形与字体库，中文显示需要中文字体。无图形环境时可以使用同包内的命令行程序。
- 卸载时先退出桌面程序，运行 <code>szuweb-cli reset --yes</code> 清除本地数据和自启动，再删除解压目录。若安装过 Linux 菜单入口，可删除用户数据目录下的 <code>applications/SZUWeb.desktop</code> 和 <code>icons/hicolor/256x256/apps/SZUWeb.png</code>。

在解压后的程序目录中使用 <code>./szuweb-cli</code>；在 Windows PowerShell 使用 <code>.\szuweb-cli.exe</code>。例如下面的命令会通过隐藏输入读取密码。

```sh
./szuweb-cli account set demo-student
./szuweb-cli login
./szuweb-cli status
./szuweb-cli auto on
./szuweb-cli watch        # 适用于无桌面的 Linux，Ctrl+C 退出
./szuweb-cli logout
./szuweb-cli help
```

## macOS 功能

- **菜单栏常驻**：圆角框 “SZUWeb” 图标，右下角徽标显示 未认证 ! / 认证中 … / 已暂停 ‖ / 无网络 × / 未配置 ?；下拉面板可立即认证、注销、开关自动认证。
- **主窗口**：概览（状态、今日成功/失败、校园网在线信息：登录区域、账号、在线 IP、累计流量与时长，教学区另有套餐与在线设备数）、账号、设置、日志、关于。
- **断网自动重连**：每 5–60 秒探测外网，离线时先走教学区（SRun），失败回退宿舍区（ePortal），可指定只用其一。连续失败 3 次后降为每 60 秒重试。
- **识别“已认证但上不了网”**：认证服务器返回成功（或“该设备已在线”）后会再次探测外网；仍不通（如欠费、被限制上网）时显示为“已认证，但无法访问外网”，按失败计入重试退避，通知只发一次，不会反复刷“认证成功”。
- **即时触发**：切换 Wi-Fi、插拔网线、从睡眠唤醒后立即检测。
- **兼容代理 TUN 模式**：连通性探测绑定物理网卡（`IP_BOUND_IF`），Clash / Surge 等开启 TUN 时不会误判为“在线”。
- **注销（教学区 / 宿舍区）**：自动识别本机登录在哪个区域。教学区与网页端一致，走 `rad_user_dm` 签名注销，失败回退 `srun_portal?action=logout`；宿舍区与网页端在线页的“注销”按钮一致，走 `:801/eportal/portal/logout`，注销后再用 `/drcom/chkstatus` 确认已下线。未登录时“注销”按钮变灰，旁边常驻显示原因；注销时会暂停自动认证，避免被立即重新登录。经路由器上网时会提示注销的是路由器的登录。
- **系统通知**：重连成功 / 认证失败（每轮失败只提醒一次），可分别关闭。
- **登录时启动**：macOS 13+ 原生登录项（SMAppService）。
- **日志**：`~/Library/Application Support/SZUWeb/logs/auth_YYYY-MM-DD.log`，保留 30 天，可在窗口内筛选搜索。
- **一键重置 / 卸载**：清除账号配置、设置、日志、登录项、命令行链接，卸载时将应用移到废纸篓。
- **凭据存储**：账号密码以明文 JSON 保存在 `~/Library/Application Support/SZUWeb/credentials.json`，靠访问控制保护：文件 0600、目录 0700（仅当前用户可读写），读取时校验属主、拒绝符号链接、权限被放宽会自动收紧，原子写入，不进入时间机器备份。不依赖钥匙串和签名证书，更新后无需任何授权。
- **旧版本迁移**：1.0 版把账号存在钥匙串。新版首次启动时静默检测，能读就自动迁移；需要授权时提示“授权并迁移”（输入一次 Mac 登录密码）或“重新填写账号”，迁移后删除钥匙串记录，删不掉则提醒一次手动删除。
- 服务器错误码翻译为中文（如 E2553 → 帐号或密码错误）。

## macOS 命令行

在 设置 › 命令行 中点击“安装…”会创建 `/usr/local/bin/szuweb`（需要管理员密码），也可直接调用
`/Applications/SZUWeb.app/Contents/MacOS/SZUWeb <命令>`。

```text
szuweb status                  查看连通性、认证状态与校园网在线信息
szuweb login [账号 密码]        立即认证一次（不填则用已保存账号；账号填学号或卡号均可）
szuweb logout                  注销本机的校园网登录（教学区或宿舍区），并暂停自动认证
szuweb auto on|off             开启 / 关闭后台自动认证（运行中的应用即时同步）
szuweb account show|set|clear  管理保存的账号（set 省略密码时交互输入）
szuweb account migrate         迁移旧版本保存在钥匙串中的账号
szuweb logs [条数]              查看最近日志
szuweb reset --yes             清除全部数据
```

## 从源码构建

### Windows 和 Linux

桌面界面使用 Avalonia，命令行与界面共用 C# 认证核心。构建需要 .NET 10 SDK，打包脚本需要 Python 3.11+。在仓库根目录运行以下命令。Windows 可用 <code>python</code> 代替 <code>python3</code>。

```sh
dotnet run --project desktop/Tests -c Release
dotnet run --project desktop/App
dotnet run --project desktop/Cli -- help
python3 scripts/package_desktop.py win-x64
python3 scripts/package_desktop.py linux-x64
```

打包脚本将自包含压缩包和校验值写入 <code>dist/</code>。GitHub Actions 在 Windows 和 Linux 上分别测试账号存储、认证请求与断网处理，并从实际压缩包启动图形窗口和 CLI。

### macOS

应用运行于 macOS 13+。从源码构建和测试需要带 Swift 6 的 Xcode 或 Command Line Tools。

```bash
./scripts/build.sh            # 构建到 build/SZUWeb.app（本机架构）
./scripts/build.sh --install  # 构建并安装到 /Applications
./scripts/build.sh --dmg      # 通用二进制（Apple Silicon + Intel）打包为 dist/SZUWeb-<版本>.dmg
./scripts/build.sh --test     # 单元测试（含与参考 C++ 实现的 XXTEA 对拍向量）
```

## macOS 分发

`--dmg` 生成的磁盘映像包含 SZUWeb.app、“应用程序”快捷方式和《安装说明.txt》，并附带 `.sha256` 校验值。

- 默认为 ad-hoc 签名、未经 Apple 公证：对方第一次打开会被 Gatekeeper 拦截，需要在“系统设置 › 隐私与安全性”点“仍要打开”（安装说明里有写）。
- 如有 Apple 开发者账号，可签名并公证，对方即可直接打开：

```bash
xcrun notarytool store-credentials szuweb --apple-id <邮箱> --team-id <TEAMID>   # 只需一次
SIGN_ID="Developer ID Application: 姓名 (TEAMID)" NOTARY_PROFILE=szuweb ./scripts/build.sh --dmg
```

说明：

- 仅装 CLT 时新版 SwiftPM 默认构建系统不可用，脚本使用 `--build-system native`。
- macOS 27 SDK 把 `@State` 改成了宏（插件只随 Xcode 提供），代码中用 `ViewState` 类型别名直接使用属性包装器。
- 应用为 ad-hoc 签名。账号不放钥匙串，正是因为没有 Apple 开发者 Team ID 时，钥匙串记录按每次构建的 cdhash 分区，更新后必须重新授权（固定自签名证书也无法避免）。

## 目录结构

```text
Sources/SZUWebCore/   协议核心：SrunCrypto、SrunClient、EPortalClient、Authenticator、
                      NetworkProbe、CredentialStore、Settings、AuthLog、PortalMessages
Sources/SZUWeb/       应用：AppModel（状态机）、App（菜单栏 / 窗口 / 通知）、CLI、Views/
desktop/              Windows 和 Linux 的窗口、托盘、CLI、认证核心与测试
Tests/                Swift 单元测试与两套实现共用的协议向量
scripts/              三平台构建、打包与图标生成
Resources/            Info.plist、安装说明.txt（随 DMG 分发）
design/               历史图标方案稿
```

## 许可证

SZUWeb 使用 [MIT 许可证](LICENSE)。分发包保留 AutoSZUWeb 的原作者声明，Windows 和 Linux 包中的第三方运行库声明见 <code>THIRD-PARTY-NOTICES.txt</code>。
