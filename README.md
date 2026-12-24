# <img src="icon/PORTIX-icon-1024.png" alt="PORTIX Icon" width="48" height="48"> PORTIX

**Super powered by 关耳同学 · Professional Network Terminal**

技术架构与开发交接见 [docs/TECHNICAL.md](docs/TECHNICAL.md)。

## 项目初衷

PORTIX 是一款面向网络工程师的原生 macOS Console 调试工具，主要用于通过 Bluetooth Classic SPP 蓝牙串口适配器连接交换机、防火墙及其他网络设备的 Console 口。

传统 macOS 终端工具用于蓝牙 Console 调试时，通常需要依赖虚拟串口 `/dev/cu.*`，或者操作链路较长、界面复杂。PORTIX 的目标是：

- 直接通过 macOS 原生 Bluetooth Classic SPP / RFCOMM 与蓝牙串口适配器通信。
- 不依赖 `/dev/cu.*` 虚拟串口。
- 使用单一蓝牙适配器快速连接和调试网络设备。
- 提供类似专业终端软件的输入、输出、光标、滚动和历史查看体验。
- 保持原生 macOS 界面风格，适合网络工程师长期使用。

PORTIX 当前不是通用串口管理软件，也不是完整 Xshell / SecureCRT 替代品。它优先解决蓝牙 Console 调试这一明确场景，并已在此基础上接入 SSH 主机管理、应用级加密密码库和真实 SSH 终端会话；Telnet 仍为后续计划。

## 项目原理

### 1. Bluetooth Classic SPP 直连

PORTIX 使用 macOS `IOBluetooth` Framework 实现 Bluetooth Classic SPP，不实现 BLE、GATT 或 USB 串口通信。

核心链路：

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

连接成功不以“设备已配对”或“系统已建立蓝牙链路”为依据。只有 RFCOMM 通道打开回调成功且 `channel.isOpen()` 为真，PORTIX 才认定连接成功。

### 2. WF610Pro 兼容策略

真实 WF610Pro 设备的 SDP 查询可能无响应，但标准 SPP RFCOMM Server 仍然可以通过 Channel 1 连接。

PORTIX 采用以下策略：

1. 优先执行标准 SDP 查询并获取 SPP Channel。
2. SDP 超过 4 秒无响应或失败时，尝试标准 SPP Channel 1。
3. 始终以 RFCOMM 打开回调和 `isOpen()` 作为最终成功判断。
4. 使用兼容通道时，在界面中明确标记“SDP 回退”。

该机制不会将配对状态误判为连接成功，也不会绕过 RFCOMM 通道验证。

### 3. 终端数据流

接收链路：

```text
RFCOMM RX 原始字节
        ↓
TerminalSession
        ├── SessionLogger：纯文本日志
        └── TerminalEmulator：ANSI/VT100 解析与屏幕网格
                    ↓
              ASCII Terminal Canvas
```

发送链路：

```text
键盘 / 粘贴 / 控制字符
        ↓
TerminalInputEncoder
        ↓
ConsoleTransport TX
        ↓
RFCOMM writeSync
        ↓
交换机 Console
```

系统不会在连接成功后自动发送 `AT`、CRLF 或其他探测数据。只有用户主动输入或点击控制字符时才发送数据。

### 4. 设备与日志存储

- SQLite 通过 `PRAGMA user_version` 管理结构版本，当前为 v4，保存蓝牙设备、统一设备分组、SSH 主机与分组、日志历史、密码库元数据及加密 SSH 凭据。
- SSH 设备密码使用独立主密码派生的密钥体系加密后保存，不以明文写入 SQLite、UserDefaults 或日志，也不使用 macOS Keychain。
- 已确认的 SSH 主机指纹保存在应用容器中的 `trusted_ssh_host_keys.json`，首次连接和指纹变化均需用户确认。
- 会话日志默认写入用户 `Downloads` 文件夹。
- 自定义日志目录通过 UserDefaults 和 security-scoped bookmark 持久化，下次启动自动恢复。
- 日志文件使用 `.log` 扩展名，文件名默认格式为：

```text
设备名称_年月日_时分秒.log
```

### 5. 扩展边界

蓝牙与 SSH 统一通过 `TerminalTransport` 抽象接入 `TerminalSession`，共享终端画布、键盘输入、窗口尺寸同步、多会话和会话日志能力。SSH 协议栈封装在本地 `SSHCore` Swift Package 中，界面层只接收受控的会话状态与主机密钥确认请求。

Telnet 当前仅保留协议入口和参数占位，不会把 Telnet 配置保存成 SSH 主机，也不会发起网络连接。

## 系统与设备要求

### 运行环境

- macOS 14.0 或更高版本。
- 当前正式发布包提供 Apple Silicon（arm64）构建。
- 首次启动需要设置 PORTIX 主密码；之后每次启动都需要解锁密码库。
- 使用 SSH 时需要可用的出站网络连接。
- 使用蓝牙适配器时需要系统蓝牙支持；macOS 蓝牙权限仅在首次点击“连接蓝牙适配器”或连接蓝牙设备时请求。
- 默认日志写入用户 `Downloads` 文件夹。

当前发布包使用本地 ad-hoc 签名并启用 Hardened Runtime，未经过 Apple Developer ID 签名和公证。首次在其他 Mac 上打开时，可能需要在 Finder 中右键选择“打开”。

### 蓝牙硬件

- 需要 macOS 支持的 Bluetooth Classic 设备。
- 推荐蓝牙适配器：WF610Pro 蓝牙 RS232 适配器。
- 其他提供标准 Bluetooth Classic SPP / RFCOMM 服务的串口适配器可按标准 SDP 流程尝试连接。
- 不支持仅提供 BLE / GATT 的蓝牙模块。
- 通过 RS232 Console 线连接交换机、防火墙或其他网络设备的 Console 口。

### 构建环境

已验证环境：

- Xcode 27.3
- macOS SDK 27.3
- Swift 5 语言模式
- 部署目标 macOS 14.0

## 目前实现的功能

> 本节随当前版本整体更新，不再追加逐版本功能流水账。

### 启动锁与应用级密码库

- 首次启动使用独立界面创建 PORTIX 主密码，必须输入两次且长度至少 8 个字符。
- 每次重新启动 PORTIX 都必须输入主密码解锁；解锁前不会进入主界面、加载 SSH 凭据或恢复终端会话。
- 主密码不保存到 SQLite、UserDefaults、配置文件或 Keychain。
- 使用 CommonCrypto PBKDF2-HMAC-SHA256 派生 KEK，当前迭代次数由密码库元数据记录。
- 使用随机 DEK 和 CryptoKit AES-256-GCM 加密 SSH 设备密码；每次新增或更新凭据都会生成新的随机 Nonce。
- 密文使用绑定格式版本、凭据 ID、SSH 主机 ID 和密钥版本的稳定 AAD，不能跨主机或跨用途替换。
- 支持保存、更新和删除 SSH 主机密码；编辑主机时密码框留空会保留原密码。
- 未保存密码的 SSH 主机连接时提供一次性密码输入，不会自动落入数据库。
- 应用退出时锁定密码库并丢弃会话中的 DEK 引用；不会删除密码库元数据或已保存的加密凭据。

### 蓝牙 Console

- 使用 Apple 原生 `IOBluetoothDeviceSelectorController` 选择蓝牙适配器，并以原生 sheet 呈现，避免 SwiftUI 模态循环阻塞系统蓝牙状态回调。
- 启动时不主动访问蓝牙；只有点击“+”→“连接蓝牙适配器”或连接已保存蓝牙设备时才触发系统蓝牙权限请求。
- 支持 Bluetooth Classic SPP / RFCOMM 直连，不依赖 `/dev/cu.*`。
- 优先执行 SDP 查询并解析 SPP UUID `0x1101` 与 RFCOMM Channel。
- 支持 WF610Pro SDP 无响应时的 RFCOMM Channel 1 兼容回退，并以真实 RFCOMM 打开结果作为连接成功依据。
- 支持连接超时、打开失败、意外断开、重新连接和资源释放。
- 选中的蓝牙适配器自动保存，可设置备注、收藏、编辑、删除并按最近连接时间排序。

### SSH 主机与真实连接

- 支持 SSH 主机新增、查询、编辑、删除、收藏、启用/停用、备注、排序和最近连接时间。
- 支持域名、IPv4 和 IPv6 地址；端口范围为 1–65535；不要求主机名或地址组合全局唯一。
- SSH 主机支持独立分组、重命名、删除、折叠和排序；删除分组时主机保留并回到“未分组”。
- 使用现有密码认证流程连接华为、H3C 等网络设备和常见 Linux SSH 服务器。
- 已保存密码在解锁期间可由 `VaultSession` 自动读取用于新建 SSH 连接，无需重复输入主密码。
- 首次连接显示服务器主机密钥指纹并请求确认；已信任主机的指纹发生变化时再次警告并要求用户确认，拒绝则取消连接。
- SSH 会话复用统一终端、输入输出、尺寸同步、多会话标签和会话日志。
- 支持连接中状态、连接失败提示、断开、重新连接，以及关闭标签时清理对应 SSH 会话。
- 同一主机可建立多个独立会话，并避免重复点击意外创建重复任务。
- 不在列表、详情、普通日志或终端历史中展示已保存密码。

### 统一设备侧栏

- 左侧边栏使用统一设备布局，不再按“蓝牙设备 / SSH 主机”拆成两个主 Tab。
- “常用蓝牙适配器”固定在最上方，仅展示收藏的蓝牙适配器。
- 未分组设备固定在下方最前，用户分组依次排列并可折叠、展开和拖动排序。
- 分组顺序和折叠状态持久化到 SQLite，重新打开应用后保持。
- 蓝牙与 SSH 使用各自独立的数据模型和数据库表，只在展示层统一，不将 SSH 主机写入蓝牙设备表。
- 设备行通过统一尺寸的右下角标识区分蓝牙和 SSH。
- 支持收藏、启用状态、连接状态、选中、右键菜单、移动分组和删除；删除设备前提供确认。
- 删除分组或重命名、排序统一分组时同步维护对应的蓝牙与 SSH 分组数据，不丢失原设备。
- 左上角“+”是唯一新增入口，提供“连接蓝牙适配器”和“添加网络设备”。
- “添加网络设备”复用完整 SSH 主机编辑流程；Telnet 目前仅保留协议占位提示，不会保存错误数据。

### 终端

- 终端画布内直接输入，无需独立输入框。
- 连接成功后自动聚焦终端。
- 支持块状光标及焦点、失焦、远端光标隐藏状态。
- 支持普通字符实时发送、Return CRLF、Tab、Backspace、Escape。
- 支持 Ctrl+C、Ctrl+D、Ctrl+Z。
- 支持上下左右方向键及普通/应用光标模式。
- 支持 Cmd+C 复制、Cmd+V 粘贴并规范化为 CRLF。
- 支持 ANSI SGR 颜色、光标移动、清行、清屏、保存/恢复光标等基础 VT100 行为。
- 固定使用 ASCII 文本显示，不提供 HEX 切换入口。
- 支持文本查找、复制全部、清屏、快捷键、自动跟随、暂停显示和回到底部。
- 支持多会话标签页。
- 所有标签页均可关闭；关闭已连接会话前要求确认。
- 关闭最后一个标签后显示统一空状态。
- 支持浅色和深色模式。

当前终端不是完整 xterm 兼容实现。鼠标上报、完整扩展终端模式及部分高级控制序列尚未支持。

### 会话日志

- 主页面顶部最右侧提供“会话日志”菜单。
- 支持开启和关闭当前会话日志。
- 会话日志固定输出 `.log` 纯文本。
- 内容为屏幕输出和键盘输入，不包含：
  - 文件头。
  - 时间戳。
  - TX / RX 方向标记。
  - HEX。
  - RFCOMM 分包记录。
  - 转义形式的 `\r\n` 或 ANSI 控制序列。
- 本地键盘输入与远端回显自动去重，不产生重复字符。
- 支持记录远端未回显的输入，包括密码；日志属于敏感文件，应妥善保管。
- 日志设置使用模态 Sheet，仅配置保存路径。
- 默认保存到用户 `Downloads`。
- 自定义目录在点击“确定”后持久化，下次启动自动恢复。
- 支持查看历史日志。
- 磁盘写入使用独立串行队列，不阻塞蓝牙数据回调。
- 蓝牙与 SSH 会话均通过同一 `TerminalSession` 日志链路记录，关闭会话前刷新并关闭文件。
- 不自动发送 AT、CRLF、连接测试字符串，不提供蓝牙虚拟串口参数页面，不实现 BLE、GATT 或 USB 串口。

### 数据库与升级

- SQLite 使用 `PRAGMA user_version` 管理 schema 版本，当前为 v4。
- v1 为 PORTIX 蓝牙数据库基线，v2 新增 SSH 主机与分组，v3 新增应用级密码库元数据与加密 SSH 凭据，v4 新增 SSH 主机收藏字段。
- 新数据库按 v1 → v2 → v3 → v4 顺序初始化；旧数据库根据完整结构和约束识别后连续迁移。
- 每个 migration 使用 `BEGIN IMMEDIATE`，DDL 与版本更新处于同一事务；失败会完整回滚并保留原版本。
- 旧数据库无法识别或结构不完整时拒绝擅自标记版本，不删除、覆盖或清空已有设备、分组、日志和凭据数据。
- 五个默认蓝牙分组、已有蓝牙设备和日志历史均在迁移与重复初始化测试中保留。

### 本地验证与诊断工具

- `Scripts/run_smoke_tests.sh`：数据库连续迁移与回滚、SSH/蓝牙 CRUD、密码库加密与凭据生命周期、日志、ANSI 解析、终端输入、滚动协调和路径持久化测试。
- `Scripts/run_transport_tests.sh`：统一 TerminalTransport、蓝牙与 SSH 适配、连接生命周期和并发边界测试。
- `SSHCore`：独立 SSH 模型、主机密钥拒绝、错误密码、密码登录与 PTY Shell 往返测试。
- `Scripts/BluetoothSDPProbe.swift`：真实设备只读 SDP 诊断。
- `Scripts/BluetoothRFCOMMProbe.swift`：真实设备只读 RFCOMM 通道探测。
- 自动化测试不冒充真实蓝牙适配器或真实交换机验证；真实设备兼容性仍需硬件确认。

## 计划实现的功能

- **Telnet**
  - 实现 Telnet 协议通信。
  - 支持远程设备配置、端口和登录流程。
  - 复用现有终端输入输出和会话日志。

- **SSH 增强**
  - 支持公钥/私钥认证及对应凭据保护。
  - 改进主机密钥信任记录管理，但不增加冗余的复杂管理流程。
  - 完善更多网络设备与服务器兼容性验证。

- **设备与服务配置导入导出**
  - 支持导出和导入蓝牙设备、SSH 主机、备注、收藏与分组配置。
  - 支持在用户明确选择时加密导出和恢复配置；默认不导出明文敏感凭据。
  - 导入前提供明确的冲突处理策略。

- **主题系统**
  - 跟随系统浅色/深色模式。
  - 多套终端配色主题。
  - 可选终端字体和字号。
  - 主题设置持久化，不改变终端数据和控制字符行为。

- **密码库维护**
  - 主密码修改与密码库重新包装流程。
  - 保持现有 KEK/DEK 分层，不因修改主密码重新加密全部 SSH 凭据。
