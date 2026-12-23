# <img src="icon/PORTIX-icon-1024.png" alt="PORTIX Icon" width="48" height="48"> PORTIX

**Super powered by 关耳同学 · Professional Network Terminal**

## 项目初衷

PORTIX 是一款面向网络工程师的原生 macOS Console 调试工具，主要用于通过 Bluetooth Classic SPP 蓝牙串口适配器连接交换机、防火墙及其他网络设备的 Console 口。

传统 macOS 终端工具用于蓝牙 Console 调试时，通常需要依赖虚拟串口 `/dev/cu.*`，或者操作链路较长、界面复杂。PORTIX 的目标是：

- 直接通过 macOS 原生 Bluetooth Classic SPP / RFCOMM 与蓝牙串口适配器通信。
- 不依赖 `/dev/cu.*` 虚拟串口。
- 使用单一蓝牙适配器快速连接和调试网络设备。
- 提供类似专业终端软件的输入、输出、光标、滚动和历史查看体验。
- 保持原生 macOS 界面风格，适合网络工程师长期使用。

PORTIX 当前不是通用串口管理软件，也不是完整 Xshell / SecureCRT 替代品。它优先解决蓝牙 Console 调试这一明确场景，并在此基础上扩展 SSH、Telnet 和远端设备管理。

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

- SQLite 保存常用设备、备注、收藏、最近连接时间以及日志历史。
- 会话日志默认写入用户 `Downloads` 文件夹。
- 自定义日志目录通过 UserDefaults 和 security-scoped bookmark 持久化，下次启动自动恢复。
- 日志文件使用 `.log` 扩展名，文件名默认格式为：

```text
设备名称_年月日_时分秒.log
```

### 5. 扩展边界

蓝牙通信通过 `ConsoleTransport` 抽象与会话层解耦。后续 SSH、Telnet 可以在不改动终端 UI、日志系统和设备管理主体结构的前提下接入。

当前 SSH / Telnet 仅完成连接表单和交互界面预留，尚未实现网络通信。

## 系统与设备要求

### 运行环境

- macOS 14.0 或更高版本。
- 当前正式发布包提供 Apple Silicon（arm64）构建。
- 需要系统蓝牙支持。
- 首次使用时需要授予 macOS 蓝牙权限。
- 默认日志写入用户 `Downloads` 文件夹。

当前发布包使用本地 ad-hoc 签名，未经过 Apple Developer ID 签名和公证。首次在其他 Mac 上打开时，可能需要在 Finder 中右键选择“打开”。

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

### 连接与设备管理

- 左侧边栏提供唯一“+”添加入口。
- 支持连接 Bluetooth Classic SPP 蓝牙适配器。
- 使用系统原生蓝牙选择器并验证 SPP UUID。
- 支持 WF610Pro RFCOMM Channel 1 兼容回退。
- 支持连接超时、打开失败、意外断开、重连和资源释放。
- 选中的蓝牙适配器自动保存到“常用设备”。
- “常用设备”支持收藏、备注、编辑、删除、最近连接排序和双击连接。
- 不展示系统普通已配对蓝牙设备或附近发现列表。
- 支持“连接远端设备”表单界面预留：
  - SSH / Telnet 协议选择。
  - SSH 默认端口 22，Telnet 默认端口 23。
  - 主机地址、端口、用户名、密码输入。
  - 端口范围 1–65535 校验。
  - 当前点击连接会提示远端连接功能暂未实现。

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

### 蓝牙 Console 专用行为

- 不使用 `/dev/cu.*` 作为主要通信方式。
- 不实现 BLE、GATT、USB 串口或其他通信协议。
- 不自动发送 AT、CRLF 或连接测试字符串。
- 不提供波特率、数据位、校验位、停止位或流控设置页面。
- 连接和收发逻辑不依赖 UI 渲染或日志系统。

### 本地验证与诊断工具

- `Scripts/run_smoke_tests.sh`：SQLite、日志、ANSI 解析、终端输入、滚动协调和路径持久化测试。
- `Scripts/BluetoothSDPProbe.swift`：真实设备只读 SDP 诊断。
- `Scripts/BluetoothRFCOMMProbe.swift`：真实设备只读 RFCOMM 通道探测。
- 不创建模拟 BluetoothTransport，不将模拟数据冒充真实蓝牙通信。

## 计划实现的功能

- **SSH**
  - 实现实际 SSH Transport。
  - 支持用户名/密码与密钥认证。
  - 支持主机指纹确认和首次连接校验。
  - 保存 SSH 连接配置，密码和私钥不能以明文字段保存。
  - 复用现有终端、日志和多标签页架构。

- **Telnet**
  - 实现 Telnet 协议通信。
  - 支持远程设备配置、端口和登录流程。
  - 复用现有终端输入输出和会话日志。

- **设备与服务配置导入导出**
  - 支持导出设备列表。
  - 支持导入设备列表。
  - 支持导出和恢复常用设备、备注、分组及 SSH/Telnet 连接配置。
  - 敏感凭据不入导出文件，或使用明确的加密保护机制。

- **主题系统**
  - 跟随系统浅色/深色模式。
  - 多套终端配色主题。
  - 可选终端字体和字号。
  - 主题设置持久化，不改变终端数据和控制字符行为。

- **设备分组恢复**
  - SSH、Telnet 等连接方式增加后恢复设备分组管理。
  - 分组折叠、重命名、拖动排序。
  - 分组数据继续保存在现有 SQLite 结构中。

- **远程连接配置管理**
  - 保存 SSH / Telnet 主机配置。
  - 常用远端设备收藏。
  - 最近连接记录和快速重连。
  - 与蓝牙适配器统一到设备管理与会话标签页中。
