# <img src="icon/PORTIX-icon-1024.png" alt="PORTIX Icon" width="48" height="48"> PORTIX

**Super powered by 关耳同学 · Professional Network Terminal**

PORTIX 是一款面向 macOS 的轻量级网络运维工具，强调原生、简单、稳定，适合日常网络设备调试与终端操作。

## 项目介绍

PORTIX 主要面向以下场景：

- 蓝牙串口调试。
- SSH 远程设备管理。
- 本地 Shell 终端。
- 网络设备连接配置管理。
- 多终端会话管理。

它优先解决蓝牙 Console 调试这一明确场景，并在此基础上提供 SSH、本地 Shell、应用级加密密码库和统一终端工作区。PORTIX 不是完整 Xshell、SecureCRT 或 iTerm2 替代品，也不以堆叠复杂功能为目标。

## v2.0 主要功能

### 终端与连接

- macOS 原生 Bluetooth Classic SPP／RFCOMM 串口连接。
- SSH 远程连接和交互式终端。
- 本地 Shell 终端：启动并解锁 PORTIX 后默认打开“本地终端”，可直接执行 macOS 命令。
- 蓝牙、SSH 和本地 Shell 共享标签栏、终端画布、光标、滚动、复制粘贴与会话管理。
- 多会话标签及终端切换。
- 终端尺寸同步：SSH 与本地 Shell 使用 PTY resize，蓝牙保持 Console 输入行为。
- ANSI 16 色、256 色与 RGB 真彩色支持。
- Return、Keypad Enter、Tab、Backspace、Escape、方向键及 Ctrl+C／Ctrl+D／Ctrl+Z。
- 终端内查找、复制全部、清屏、快捷键、自动跟随、暂停显示与回到底部。

### 设备与界面

- 统一设备侧栏，蓝牙设备和 SSH 主机在同一列表中管理。
- “常用设备”统一展示收藏的蓝牙、SSH 和 Telnet 占位设备。
- 设备分组、收藏、搜索、备注、启用状态和排序。
- 设备连接信息弹窗，集中展示协议、地址、端口、用户名、分组与密码保存状态。
- 浅色、深色和跟随系统三种主题。
- 全宽顶部栏、设备侧栏、终端工作区和底部状态栏。
- 统一 PORTIX 主题的 Sheet、确认框、错误弹窗、菜单和表单控件。
- 底部状态栏显示连接状态，以及连接后的编码、光标行列和终端画布尺寸。

### SSH 与密码库

- SSH 主机新增、查询、编辑、删除、收藏、启用／停用、备注、排序和最近连接时间。
- 支持域名、IPv4 和 IPv6 地址，端口范围为 1–65535。
- SSH 主机支持独立分组、重命名、删除、折叠和排序。
- SSH 密码认证、交互式 Shell、断开、重新连接和同一主机的多个独立会话。
- 首次连接显示真实 SSH 主机密钥 SHA-256 指纹并请求确认。
- 已信任主机密钥发生变化时显示警告，拒绝则取消连接。
- 应用级密码库：每次启动都需要解锁，关闭应用后重新锁定。
- 使用独立随机 DEK，配合 PBKDF2-HMAC-SHA256 与 AES-256-GCM 保护 SSH 凭据。
- 支持在设置中验证当前主密码后安全修改主密码，只重新包装 DEK，不重写已保存的 SSH 密文。
- 不使用 macOS Keychain，不在数据库、UserDefaults、普通日志或终端历史中保存明文主密码或 SSH 密码。

### 会话日志

- 按用户操作开启和关闭当前会话日志。
- 日志为 `.log` 纯文本，记录屏幕输出与键盘输入，不包含文件头、时间戳、TX／RX 标记或 HEX。
- 默认保存到用户 `Downloads`，支持自定义目录及 security-scoped bookmark 持久化。
- 支持查看历史日志、预览前 512 KB、使用默认应用打开或在访达中显示。
- 蓝牙、SSH 和本地 Shell 复用同一日志链路；本地 Shell 日志不会自动开启。

## 系统要求

- macOS 14.0 或更高版本。
- Apple Silicon（arm64）。
- 使用 SSH 时需要可用的出站网络连接。
- 使用蓝牙适配器时需要 macOS 支持的 Bluetooth Classic 设备。
- 首次启动需要设置 PORTIX 主密码；之后每次启动都需要解锁密码库。

v2.0 发布包只提供 ARM64 构建，不包含 Intel x86_64 架构。

当前构建与自动化测试环境：

- Xcode 27.3
- macOS SDK 27.3
- Swift 5 语言模式
- Deployment Target macOS 14.0

## 安装

发布包将在 GitHub 的 [Releases](https://github.com/showlo0327/PORTIX/releases) 页面提供。本次不预填具体版本附件地址，实际文件名与校验值以正式发布页为准。

安装步骤：

1. 下载 `PORTIX-2.0-macOS-arm64.zip`。
2. 使用 Finder 或 `ditto` 解压，得到 `PORTIX.app`。
3. 将 `PORTIX.app` 拖入“应用程序”文件夹。
4. 首次启动时创建 PORTIX 主密码，之后使用该主密码解锁。

### 关于签名与 Gatekeeper

v2.0 本地发布包使用 **Ad-hoc 签名**，保持 Hardened Runtime 与 App Sandbox，但**没有 Apple Developer ID 签名，也没有经过 Apple 公证**。Ad-hoc 签名不等同于 Developer ID 签名。

从网络下载到其他 Mac 后，首次打开可能被 Gatekeeper 阻止。请在确认 ZIP 来源可信、校验值匹配后，通过 Finder 右键“打开”，或前往“系统设置 → 隐私与安全性”为 PORTIX 选择“仍要打开”。不要为了运行 PORTIX 全局关闭 Gatekeeper，也不要修改系统整体安全策略。

如需无 Gatekeeper 警告地公开分发，需要由持有 Apple Developer ID Application 证书的维护者重新签名、使用 `notarytool` 公证并 Staple。

## 使用概览

### 本地终端

- 解锁 PORTIX 后默认打开“本地终端”。
- 使用当前用户 `$SHELL`，不可用时回退 `/bin/zsh`，再回退 `/bin/sh`。
- 使用原生 POSIX PTY，不是 `Process` 标准管道模拟。
- 支持 `pwd`、`whoami`、`date`、`ping`、`clear` 和系统 OpenSSH 等交互命令。
- Shell 退出后显示退出代码或终止信号，并可从界面重新启动。
- “更多”菜单可新建额外本地终端。

本地 Shell 继承 PORTIX 当前进程的 App Sandbox 权限，不会绕过系统沙盒限制。macOS App Sandbox 会限制子进程的完整终端 job-control ioctl；本地终端在沙盒内使用兼容模式运行，部分依赖完整作业控制的 Shell 功能可能受限，但不会通过关闭 Sandbox 或扩大权限绕过。

### 蓝牙 Console

- 点击“添加连接 → 蓝牙连接”，使用 macOS 原生 `IOBluetoothDeviceSelectorController` 选择 SPP 适配器。
- 优先执行 SDP 查询并解析 SPP UUID `0x1101` 与 RFCOMM Channel。
- 针对 WF610Pro SDP 无响应场景，支持 RFCOMM Channel 1 兼容回退。
- 只有 RFCOMM 通道成功打开才判定为连接成功，配对状态本身不视为连接成功。
- 使用兼容通道时，界面显示“SDP 回退”。
- 蓝牙输入回车保持 Console 习惯的 CRLF；粘贴文本按 Console 配置规范化换行。

PORTIX 不实现 BLE、GATT 或 USB 串口通信，不依赖 `/dev/cu.*` 虚拟串口。

### SSH

- 点击“添加连接 → 远程连接”，选择 SSH 并填写主机、端口、用户名、密码、分组与备注。
- 未保存密码时使用一次性密码，仅用于当前连接。
- 连接后可在同一终端工作区输入命令、调整窗口尺寸、复制粘贴、查找和记录日志。
- Telnet 当前仅提供与 SSH 一致的占位表单，不会保存为 SSH 主机，也不会发起连接。

## 技术架构

### 蓝牙链路

```text
IOBluetoothDeviceSelectorController
        ↓
选择 SPP 蓝牙串口适配器
        ↓
SDP 查询 SPP UUID 0x1101
        ↓
获取 RFCOMM Channel ID
        ↓
IOBluetoothRFCOMMChannel
        ↓
WF610Pro / RS232 Console
```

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

键盘、粘贴和控制字符经 `TerminalInputEncoder` 与会话输入配置发送。蓝牙使用 Console CRLF；SSH 与本地 PTY 使用单 CR，并把换行、回显和行编辑交给对端或本地 Shell。

SSH 协议栈封装在本地 `SSHCore` Swift Package 中。本地 Shell 使用 `forkpty`、独立 GCD I/O 队列、`TIOCSWINSZ`、进程退出 source 和 `waitpid` 回收，不引入第三方终端模拟器或 PTY 依赖。

### 存储与安全

- SQLite 使用 `PRAGMA user_version` 管理结构，当前 schema 为 v4。
- v1 为 PORTIX 蓝牙数据库基线。
- v2 新增 SSH 主机与分组。
- v3 新增应用级密码库元数据与加密 SSH 凭据。
- v4 新增 SSH 主机收藏字段。
- 每个 migration 使用 `BEGIN IMMEDIATE`，DDL 与版本更新处于同一事务；失败会完整回滚。
- 主密码通过 PBKDF2-HMAC-SHA256 派生 KEK；随机 DEK 使用 AES-256-GCM 包装，SSH 凭据再由 DEK 加密。
- 主密码修改只使用新 Salt 重新包装同一个 DEK，不改变已有 SSH 凭据密文。
- 主机指纹保存在应用容器中权限为 `0600` 的本地信任文件。
- 应用启用 App Sandbox 与 Hardened Runtime，Entitlements 仅保留 Bluetooth、出站网络、用户选择文件读写和 Downloads 读写。

## 测试

- `Scripts/run_smoke_tests.sh`
  - 数据库迁移与回滚、SSH／蓝牙 CRUD、Vault、日志、ANSI、终端输入、剪贴板、滚动与主题。
- `Scripts/run_transport_tests.sh`
  - TerminalTransport 抽象、蓝牙与 SSH 适配、生命周期和并发边界。
- `Scripts/run_local_shell_tests.sh`
  - 真实 PTY 与真实 zsh：启动、命令、UTF-8、ANSI、Ctrl+C、Ctrl+D、Ctrl+Z、resize、退出状态、重启与进程回收。
- `SSHCore`
  - SSH 模型、主机密钥拒绝、错误密码、登录和 PTY Shell 往返。

自动化测试不能代替真实蓝牙适配器、真实交换机或用户 SSH 服务器的最终硬件兼容性确认。

## v2.0 Release Notes

完整历史见 [CHANGELOG.md](CHANGELOG.md)。

### New Features

- 新增本地 Shell 终端与默认本地终端标签。
- 新增原生 POSIX PTY、窗口尺寸同步、退出状态展示和重新启动。
- 新增设置中修改 Vault 主密码，安全重新包装 DEK。
- 新增会话日志主题化设置、历史日志与预览体验。
- 新增统一连接信息弹窗和完整设备右键菜单。

### Dashboard / Improvements

- 完成 PORTIX 全局 UI 重构：主窗口外壳、设备侧栏、终端工作区、日志、表单与设置。
- “常用设备”统一展示所有已收藏的蓝牙、SSH 和 Telnet 占位设备。
- 完成 Light／Dark／System 主题、终端 ANSI 颜色与状态栏编码／光标／画布信息。
- 统一错误、删除确认、SSH 提示、分组和连接弹窗视觉。

### Bug Fixes

- 修复 SSH 回车发送双换行、终端剪贴板复制粘贴响应链和原生错误弹窗暴露 NIO 诊断文本。
- 修复本地 Shell 空提示符按 Enter 不换行的问题。
- 修复分组下拉层级、日志空预览重复提示和主题残留默认蓝色控件。
- 修复并验证蓝牙原生选择器保持 `beginSheetModal(for:)` 异步调用链。

### Performance / Internal Improvements

- 本地 Shell 与 SSH 复用统一 `TerminalTransport`、`TerminalSession` 和单个 `NSTextView`。
- 新增真实 PTY 自动化测试、ANSI 前景／背景属性回归和主密码更新原子性测试。
- 保持 App Sandbox、Hardened Runtime、数据库迁移和安全模块边界。

### Thanks

感谢所有参与真实设备调试、界面验收与回归测试的使用者。

## 已知限制与后续计划

- Telnet 目前只有入口与占位说明，尚未实现传输。
- SSH 当前仅支持密码认证，不提供公钥、SSH Agent、多跳或 SFTP。
- 不提供配置导入导出、密钥管理或团队共享凭据。
- 发布包仅支持 macOS 14+ 的 Apple Silicon ARM64。
- 当前为 Ad-hoc 签名且未公证，其他 Mac 首次运行可能出现 Gatekeeper 提示。
- App Sandbox 下的本地 Shell 继承沙盒文件与网络权限；完整终端作业控制受 macOS 沙盒策略限制。

后续版本将根据实际需求评估 Telnet、SSH 认证增强、安全的配置导入导出及更多终端主题，不以增加复杂度为目标。
