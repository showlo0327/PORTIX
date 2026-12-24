# 更新日志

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

[1.5.0]: https://github.com/showlo0327/PORTIX/releases/tag/v1.5
