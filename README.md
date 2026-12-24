# <img src="icon/PORTIX-icon-1024.png" alt="PORTIX Icon" width="48" height="48"> PORTIX

**Super powered by 关耳同学 · Professional Network Terminal**

PORTIX 是一款面向 macOS 的原生网络运维与终端工具，聚焦蓝牙串口调试、SSH 远程管理和本地 Shell 操作。它强调简单、稳定与安全，在统一的终端工作区中管理连接、会话、日志和凭据。

当前版本：**PORTIX v2.0 修正版**

## 项目定位

PORTIX 主要服务于以下场景：

- 使用蓝牙 SPP／RFCOMM 适配器调试串口 Console。
- 通过 SSH 连接和管理远程网络设备。
- 使用本地 Shell 执行日常命令与诊断。
- 统一管理设备、分组、收藏、会话日志和加密凭据。

PORTIX 追求清晰、克制、符合 macOS 使用习惯的工具体验，不以堆叠复杂功能为目标。

## 系统要求

- macOS 14.0 或更高版本。
- Apple Silicon（arm64）。
- SSH 连接需要可用的出站网络。
- 蓝牙连接需要 macOS 支持的 Bluetooth Classic SPP／RFCOMM 设备。
- 首次启动需要创建 PORTIX 主密码，之后每次启动都需要解锁密码库。

## 安装

1. 前往 GitHub [Releases](https://github.com/showlo0327/PORTIX/releases) 下载适合 Apple Silicon 的 PORTIX 安装包；实际文件名与校验值以发布页附件为准。
2. 使用 Finder 或 `ditto` 解压，得到 `PORTIX.app`。
3. 将 `PORTIX.app` 移动到“应用程序”文件夹。
4. 启动 PORTIX，按提示创建主密码并进入应用。

### 签名与 Gatekeeper

PORTIX 使用 **Ad-hoc 签名**，启用 App Sandbox 与 Hardened Runtime，但没有 Apple Developer ID 签名，也没有经过 Apple 公证。

从网络下载到其他 Mac 后，首次打开可能被 Gatekeeper 阻止。请先确认安装包来源可信且校验值匹配，再通过 Finder 右键“打开”，或前往“系统设置 → 隐私与安全性”为 PORTIX 选择“仍要打开”。不要为了运行应用而关闭 Gatekeeper 或修改系统整体安全策略。

## 使用概览

### 本地终端

- 解锁 PORTIX 后默认打开“本地终端”，也可以通过“更多”菜单新建额外会话。
- 使用当前用户的 `$SHELL`，不可用时依次回退到 `/bin/zsh` 和 `/bin/sh`。
- 使用原生 POSIX PTY，支持交互式命令、窗口尺寸同步、退出状态展示和重新启动。
- 可以运行 `pwd`、`whoami`、`date`、`ping`、`clear` 和系统 OpenSSH 等常用命令。
- 本地 Shell 继承 PORTIX 的 App Sandbox 权限。Bluetooth、出站网络与 ICMP 回包接收所需权限均已配置，本地 `ping` 可以正常收发 ICMP。
- macOS 沙盒会限制子进程使用完整的终端 job-control ioctl，因此本地 Shell 使用兼容模式运行，部分依赖完整作业控制的功能可能受限。

### 蓝牙 Console

- 通过“添加连接 → 蓝牙连接”打开 macOS 原生蓝牙设备选择器。
- 优先执行 SDP 查询，解析 SPP UUID `0x1101` 与 RFCOMM Channel。
- 针对 WF610Pro 等 SDP 无响应场景，支持 RFCOMM Channel 1 兼容回退，并在界面显示“SDP 回退”。
- 只有 RFCOMM 通道成功打开才判定连接成功。
- 蓝牙输入保持 Console 习惯的 CRLF；粘贴文本会按 Console 配置规范化换行。

PORTIX 不实现 BLE、GATT、USB 串口或 `/dev/cu.*` 虚拟串口通信。

### SSH

- 通过“添加连接 → 远程连接”添加 SSH 主机，填写主机、端口、用户名、密码、分组和备注。
- 支持域名、IPv4 与 IPv6 地址，端口范围为 1–65535。
- 连接后可在统一终端工作区输入命令、调整终端尺寸、复制粘贴、查找和记录日志。
- 首次连接显示真实主机密钥 SHA-256 指纹并请求确认；已信任密钥发生变化时会发出警告，拒绝后取消连接。
- 支持在“设置 → 密码库”验证当前主密码后修改主密码，修改后下次启动使用新密码解锁。

## 安全与隐私

- 应用级 Vault 每次启动都需要解锁，退出后重新锁定。
- 使用独立随机数据加密密钥（DEK），配合 PBKDF2-HMAC-SHA256 与 AES-256-GCM 保护 SSH 凭据。
- 修改主密码时使用新 Salt 重新包装同一个 DEK，不重写已有 SSH 凭据密文。
- 主密码与 SSH 密码不会写入数据库、UserDefaults、普通日志或终端历史，也不使用 macOS Keychain 保存 Vault 主密码。
- SSH 主机指纹保存在应用容器内权限为 `0600` 的本地信任文件中。
- App Sandbox 与 Hardened Runtime 保持开启。Entitlements 仅包含蓝牙、入站与出站网络、用户选择文件读写以及 Downloads 读写。

## 技术架构

### 终端数据流

```text
Bluetooth SPP / SSH PTY / Local PTY
        ↓
TerminalTransport
        ↓
TerminalSession
        ├── SessionLogger：纯文本日志
        └── TerminalEmulator：ANSI／VT100 解析与屏幕网格
                    ↓
         单个 NSTextView 终端画布
```

- Bluetooth、SSH 和本地 Shell 复用统一的传输、会话、日志和终端显示链路。
- 蓝牙输入使用 Console CRLF；SSH 与本地 PTY 使用单 CR，把换行、回显和行编辑交给对端或本地 Shell。
- SSH 协议栈封装在本地 `SSHCore` Swift Package 中。
- 本地 Shell 使用 `forkpty`、独立 GCD I/O 队列、`TIOCSWINSZ`、进程退出 source 和 `waitpid` 回收，不引入第三方终端模拟器或 PTY 依赖。

### 数据与存储

- 使用 SQLite 保存设备、SSH 主机、分组、应用设置相关数据及 Vault 元数据。
- 使用 `PRAGMA user_version` 管理 schema，当前为 v4；迁移使用事务，失败时完整回滚。
- SSH 凭据密文由 Vault 的 DEK 通过 AES-256-GCM 保护。
- 会话日志为 `.log` 纯文本，默认保存到用户 `Downloads`，也支持自定义目录。

## 自动化测试

- `Scripts/run_smoke_tests.sh`：数据库迁移与回滚、设备 CRUD、Vault、日志、ANSI、终端输入、剪贴板、滚动与主题。
- `Scripts/run_transport_tests.sh`：TerminalTransport 抽象、蓝牙与 SSH 适配、生命周期和并发边界。
- `Scripts/run_local_shell_tests.sh`：真实 PTY 与 zsh 的启动、命令、UTF-8、ANSI、空 Enter、控制字符、resize、退出、重启、进程回收及异常输出保护。
- `SSHCore`：SSH 模型、主机密钥拒绝、错误密码、密码登录和 PTY Shell 往返。

自动化测试不能替代真实蓝牙适配器、网络设备或 SSH 服务器的最终实机确认。

## 功能清单

### 终端与连接

- [x] 原生 Bluetooth Classic SPP／RFCOMM 串口连接与 SDP 查询。
- [x] SSH 远程连接、密码认证、交互式 Shell 和主机密钥信任机制。
- [x] 本地 Shell 终端，支持常用 macOS 命令和真实 ICMP `ping`。
- [x] 蓝牙、SSH 与本地 Shell 多标签会话及统一终端工作区。
- [x] 终端尺寸同步、光标行列显示与底部状态信息。
- [x] ANSI 16 色、256 色与 RGB 真彩色显示。
- [x] Return、Keypad Enter、Tab、Backspace、Escape、方向键及 Ctrl+C／Ctrl+D／Ctrl+Z。
- [x] 终端复制、粘贴、查找、复制全部、清屏、自动跟随、暂停显示和回到底部。
- [x] 异常高频输出保护，停止失控命令后自动恢复 Shell 提示符。

### 设备与界面

- [x] 统一设备侧栏，在同一列表中管理蓝牙设备和 SSH 主机。
- [x] “常用设备”按收藏时间统一展示已收藏设备。
- [x] 设备分组、收藏、搜索、备注、启用状态、排序、重命名和删除。
- [x] 添加连接、编辑设备、连接信息和删除确认等原生主题弹窗。
- [x] 原生蓝牙设备选择器及异步 Sheet 呈现。
- [x] Light、Dark 和 System 三种主题，运行期间即时切换并持久化。
- [x] 全宽顶部栏、设备侧栏、终端工作区与底部状态栏的统一视觉。
- [x] 设置页面、密码库、会话日志、表单、菜单和提示框的主题适配。

### 安全、日志与会话

- [x] 应用级加密密码库，启动解锁、退出锁定。
- [x] 使用随机 DEK、PBKDF2-HMAC-SHA256 与 AES-256-GCM 保护 SSH 凭据。
- [x] 在设置中验证当前主密码后安全修改主密码。
- [x] 首次信任 SSH 主机密钥，并检测已信任密钥变化。
- [x] 按会话开启和关闭纯文本日志。
- [x] 自定义日志目录、历史日志列表、日志预览、默认应用打开和访达显示。
- [x] 单会话退出、重新连接和多会话独立管理。

### 尚未实现

- [ ] 配置导入导出。
- [ ] Telnet 远程连接。
- [ ] 终端高亮关键字。
- [ ] FTP 上传。
- [ ] 自定义终端画布背景。
