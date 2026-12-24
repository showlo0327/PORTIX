# 更新日志

## [2.0] - 2026-12-24

PORTIX v2.0 是全局 UI、本地终端与安全设置能力完善后的正式版本。

### New Features

- 新增 Local Shell Terminal：默认创建本地终端，使用原生 PTY 与当前用户登录 Shell。
- 支持真实命令、交互式输入、UTF-8、ANSI、Ctrl+C／Ctrl+D／Ctrl+Z、PTY resize、退出状态和重新启动。
- 设置中支持修改 Vault 主密码，只重新包装 DEK，不重写已有 SSH 凭据密文。
- 新增“新建本地终端”入口和统一设备连接信息弹窗。

### Dashboard / Improvements

- 完成主窗口外壳、设备侧栏、终端工作区、日志、设置、表单与弹窗的 PORTIX 视觉统一。
- “常用设备”统一展示收藏的蓝牙、SSH 和 Telnet 占位设备。
- 支持 Light／Dark／System 主题、完整 ANSI 16／256／RGB、状态栏光标与画布信息。
- 完成统一搜索、分组、收藏、备注、设备排序及日志历史体验。

### Bug Fixes

- 修复 SSH 回车双换行、终端画布复制粘贴响应和通知弹窗暴露底层 NIO 文本。
- 修复本地 Shell 空提示符按 Enter 不换行、光标行号与提示符显示不一致。
- 修复错误弹窗、删除确认、分组下拉、日志空状态和局部默认蓝色控件。
- 修复本地 Shell 在 App Sandbox 中的 pgrp 警告与重复回显。

### Performance / Internal Improvements

- 本地 Shell 与 SSH 复用统一 `TerminalTransport`、`TerminalSession` 与单个 `NSTextView`。
- 新增真实 PTY、Ctrl 信号、resize、进程回收、ANSI 属性和主密码原子更新测试。
- 保持 App Sandbox、Hardened Runtime、现有 Entitlements 与数据库 schema v4。

### Security

- 发布构建继续使用 Ad-hoc 签名与 Hardened Runtime，未使用 Developer ID 签名或 Apple 公证。
- 本地 Shell 继承 App Sandbox，不绕过文件、网络或进程安全边界。

### Known Limitations

- Telnet、SSH 公钥认证、配置导入导出尚未实现。
- 发布包仅支持 macOS 14+ Apple Silicon ARM64。
- 其他 Mac 首次打开 Ad-hoc 包时可能触发 Gatekeeper 提示。

## [1.5.0] - 2026-12-24

这是 PORTIX 从蓝牙 Console 工具升级为蓝牙与 SSH 一体化网络终端的重要版本。

### 新增

- 新增 SSH 主机管理：支持名称、地址、端口、用户名、分组、备注、收藏、启用状态和最近连接时间。
- 新增真实 SSH 密码认证、交互式 Shell、PTY、终端尺寸同步、多会话、断开与重新连接。
- 新增应用级密码库：首次设置 PORTIX 主密码，每次启动必须解锁，退出时重新锁定。
- 新增 SSH 密码加密存储：使用 PBKDF2-HMAC-SHA256 派生 KEK，以 KEK 包装随机 DEK，再用 AES-256-GCM 加密 SSH 凭据；不使用 macOS Keychain，不保存明文密码。
- 新增 SSH 主机密钥首次信任与指纹变化警告；用户拒绝时取消连接。
- 新增 SSH 已保存密码自动读取和一次性临时密码输入。
- 新增蓝牙与 SSH 统一设备侧栏：
  - 常用蓝牙适配器固定在最上方。
  - 未分组设备与分组设备统一展示。
  - 分组支持折叠、展开、新建、重命名、删除和拖动排序。
  - 排序与展开状态持久化。
  - 蓝牙与 SSH 使用独立数据模型，仅统一展示。
- 新增 SQLite schema 版本管理，数据库升级至 v4：
  - v1：蓝牙数据库基线。
  - v2：SSH 主机与 SSH 分组。
  - v3：密码库元数据与加密 SSH 凭据。
  - v4：SSH 主机收藏字段。
- 新增连续 migration、事务回滚、不完整旧库识别和迁移失败保护。

### 改进

- 蓝牙设备选择恢复为 Apple 原生 `IOBluetoothDeviceSelectorController`。
- 修复 SwiftUI 应用中使用 `runModal()` 导致系统蓝牙选择器空白的问题，改为原生 sheet 与异步回调。
- macOS 蓝牙权限改为按需请求：启动软件时不访问蓝牙，只有点击“连接蓝牙适配器”或连接蓝牙设备时才触发。
- 保留 WF610Pro 的 SDP 无响应兼容回退：验证真实 RFCOMM Channel 1 连接，而不是将配对状态误判为成功。
- 保留并统一蓝牙、SSH 的终端输入输出、窗口尺寸同步、多会话和会话日志体验。
- “+”成为唯一新增设备入口，统一提供“连接蓝牙适配器”和“添加网络设备”。
- 完善 Debug / Release 构建、Smoke Tests、Transport Stage 2 Tests 和 SSHCore Tests。

### 安全与权限

- App Sandbox 开启，仅保留必要权限：
  - Bluetooth。
  - 出站网络连接。
  - 用户选择文件读写。
  - Downloads 文件夹读写。
- 主密码、KEK 和 DEK 不写入 SQLite、UserDefaults、普通配置文件或日志。
- 已保存的 SSH 主机指纹使用应用容器内权限为 `0600` 的本地信任文件记录。
- 发布包继续使用本地 ad-hoc 签名与 Hardened Runtime，未使用 Apple Developer ID 签名或公证。

### 已知限制

- Telnet 目前仅保留入口和说明，尚未实现实际传输。
- SSH 当前支持密码认证，公钥认证仍为后续计划。
- 配置和加密凭据导入导出、主密码修改尚未实现。
- 自动化测试不能替代真实蓝牙适配器、真实交换机和真实 SSH 服务器的兼容性验证。

[2.0]: https://github.com/showlo0327/PORTIX/releases/tag/v2.0
[1.5.0]: https://github.com/showlo0327/PORTIX/releases/tag/v1.5
