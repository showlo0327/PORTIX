# PORTIX 技术架构与开发交接文档

本文档记录 PORTIX 当前的实现原理、代码结构、功能范围、稳定约束和后续扩展计划，面向后续开发会话使用。

## 1. 项目快照

- 产品名称：PORTIX
- 品牌描述：Super powered by 关耳同学 · Professional Network Terminal
- Bundle ID：`com.portix.app`
- 当前发布基线：`v1.5.0`
- 部署目标：macOS 14.0
- 当前发布架构：Apple Silicon（arm64）
- 技术栈：Swift、SwiftUI、AppKit、IOBluetooth、SQLite、CommonCrypto、CryptoKit、本地 `SSHCore`（SwiftNIO / Citadel）
- 数据目录：`Library/Application Support/PORTIX/portix.sqlite3`
- 默认日志目录：用户 `Downloads`

> 当前功能、权限、密码库和构建发布说明以根目录 `README.md` 与 `CHANGELOG.md` 为准。本文后续章节保留了早期蓝牙与终端实现的技术细节；SSH、VaultSession、统一设备侧栏和 v1–v4 数据库迁移的当前实现可直接从对应源码文件查阅。

## 2. 总体架构

PORTIX 分为五层：

```text
UI 层
  ↓
AppModel / TerminalSession
  ↓
ConsoleTransport（当前为 BluetoothSPPTransport）
  ↓
Bluetooth Classic SPP / RFCOMM
```

横向模块：

- `TerminalEmulator`：ANSI/VT100 解析和屏幕网格。
- `TerminalTextView`：AppKit 终端画布、键盘事件和块状光标。
- `SessionLogger`：屏幕输出与键盘输入的纯文本日志。
- `Database`：设备、分组和日志历史持久化。
- `LogFolderStore`：日志目录路径和安全范围书签持久化。

## 3. 关键文件职责

| 文件 | 职责 |
| --- | --- |
| `PORTIX/PORTIXApp.swift` | 应用入口、WindowGroup、外观 QA 环境变量、菜单命令、关于窗口 |
| `PORTIX/AppModel.swift` | 多标签会话、设备列表、日志状态、连接添加、标签关闭确认 |
| `PORTIX/Models/DeviceModels.swift` | 设备、蓝牙节点、SPP 连接状态、日志历史模型 |
| `PORTIX/Models/TransportModels.swift` | `ConsoleTransport` 和 `TransportEvent` 扩展边界 |
| `PORTIX/Models/TerminalInput.swift` | 键盘输入到远端字节的编码 |
| `PORTIX/Models/TerminalCursor.swift` | 终端行列与文本偏移快照 |
| `PORTIX/Models/TerminalScrollState.swift` | `following` / `detached` / `paused` 滚动状态 |
| `PORTIX/Models/RemoteConnectionModels.swift` | SSH/Telnet 表单草稿和默认端口联动 |
| `PORTIX/Bluetooth/BluetoothBrowser.swift` | 系统蓝牙选择器、设备选择结果、蓝牙配对回调保留 |
| `PORTIX/Bluetooth/BluetoothSPPTransport.swift` | SDP、RFCOMM、WF610Pro 兼容回退、RX/TX |
| `PORTIX/Sessions/TerminalSession.swift` | 单个设备会话，连接状态、收发统计、日志和终端接线 |
| `PORTIX/Sessions/TerminalEmulator.swift` | ANSI/VT100 解析、屏幕网格、ASCII 渲染 |
| `PORTIX/Sessions/SessionLogger.swift` | 纯文本日志、回显去重、增量磁盘写入 |
| `PORTIX/Persistence/Database.swift` | SQLite 表结构和设备/日志历史操作 |
| `PORTIX/Persistence/LogFolderStore.swift` | 日志路径、安全范围书签和默认目录回退 |
| `PORTIX/UI/ContentView.swift` | `NavigationSplitView`、Sheet 和窗口级布局 |
| `PORTIX/UI/DeviceSidebar.swift` | 品牌区、常用设备列表、添加按钮工具栏项 |
| `PORTIX/UI/AddConnectionViews.swift` | “添加连接”Popover 和“会话日志”顶部菜单 |
| `PORTIX/UI/TerminalWorkspaceView.swift` | 标签栏、动作栏、查找、滚动覆盖层和关闭确认 |
| `PORTIX/UI/TerminalTextView.swift` | `NSTextView` 终端画布、直接键盘输入、块状光标 |
| `PORTIX/UI/LogViews.swift` | 模态日志设置 Sheet 和历史日志预览 |
| `PORTIX/UI/RemoteConnectionView.swift` | 远端设备连接表单（当前仅 UI 预留） |
| `PORTIX/UI/DesignSystem.swift` | 颜色、字体、间距、圆角、图文按钮组件 |
| `PORTIX/UI/TerminalTheme.swift` | 浅色/深色终端主题 |
| `Tests/SmokeTests.swift` | SQLite、日志、终端、输入、主题、路径持久化测试 |

## 4. 蓝牙连接原理

### 4.1 设备选择

左侧标题栏只有一个“+”按钮，弹出“添加连接”面板：

- 连接蓝牙适配器：调用已有 `AppModel.connectBluetoothAdapter()`。
- 连接远端设备：打开 SSH/Telnet 表单，目前不建立网络连接。

蓝牙适配器流程：

```text
IOBluetoothDeviceSelectorController
    → SPP UUID 0x1101
    → 选择设备
    → 保存到常用设备
    → 创建或复用 TerminalSession
    → BluetoothSPPTransport.connect
```

### 4.2 SDP 与 RFCOMM

`BluetoothSPPTransport` 的主流程：

1. 规范化蓝牙地址，统一保存为 `AA:BB:CC:DD:EE:FF`。
2. 调用 `performSDPQuery` 查询 SPP UUID `0x1101`。
3. 从 SDP 记录读取 RFCOMM Channel ID。
4. 使用 `openRFCOMMChannelAsync` 打开 RFCOMM。
5. 只有在 `rfcommChannelOpenComplete` 返回 `kIOReturnSuccess` 且 `channel.isOpen()` 为真时进入 `.connected`。

### 4.3 WF610Pro 兼容回退

WF610Pro 的 SDP 查询可能无响应，但标准 SPP RFCOMM Server 可通过 Channel 1 连接。

当前稳定策略：

- SDP 发起后安排 4 秒兼容回退定时器。
- SDP 无响应或失败时尝试标准 SPP Channel 1。
- 兼容连接成功后状态中包含 `SDP 兼容回退`。
- 回退路径仍必须通过 RFCOMM 打开回调和 `isOpen()` 验证。

**稳定约束：不要在常规 UI 或日志任务中修改 `BluetoothSPPTransport.swift`、SDP 查询、Channel 1 回退或连接超时逻辑。**

### 4.4 数据收发

- RX：`rfcommChannelData:data:length:` 产生 `TransportEvent.received`。
- TX：串行 `ioQueue` 调用 `writeSync`，按 RFCOMM MTU 分片。
- 发送事件通过 `ConsoleTransport.send` 入队，不绕过 `TerminalSession`。
- 连接成功后不自动发送 `AT`、CRLF 或任何探测字符串。

## 5. 终端实现

### 5.1 输入链路

```text
TerminalCanvasTextView.keyDown
    → TerminalInputEncoder
    → TerminalSession.sendTerminalInput
    → ConsoleTransport.send
    → BluetoothSPPTransport.write
```

已实现映射：

- 普通字符：立即发送 UTF-8 字节。
- Return：CRLF，`0x0D 0x0A`。
- Tab：`0x09`。
- Backspace：根据配置发送 `0x7F` 或 `0x08`。
- Escape：`0x1B`。
- Ctrl+C / Ctrl+D / Ctrl+Z：`0x03` / `0x04` / `0x1A`。
- 方向键：普通模式 `ESC [ A/B/C/D`，应用光标模式 `ESC O A/B/C/D`。
- Cmd+C：复制选中文本。
- Cmd+V：规范化换行为 CRLF 后发送。

### 5.2 屏幕状态

`TerminalEmulator` 维护：

- 行、列、字符、ANSI 属性。
- 光标行列、保存光标、光标可见性。
- 应用光标键模式。
- 最多 5000 行、240 列基础屏幕状态。
- CR、LF、退格、Tab、清屏、清行、光标移动和基础 SGR 属性。

当前终端固定 ASCII 渲染，不再包含 HEX 模式、HEX 缓冲或切换入口。

### 5.3 光标与滚动

- `TerminalCanvasTextView` 在光标单元格绘制块状光标。
- 聚焦时闪烁，失焦后显示低强调度非活动光标。
- 终端接收未回显输入时不自动本地回显，避免密码或远端回显重复。
- 滚动状态：
  - `following`：自动跟随底部。
  - `detached`：用户上滚查看历史，新数据不强制拉回。
  - `paused`：显式暂停显示位置，但接收、统计、缓冲和日志继续运行。

### 5.4 标签页

- 所有标签页使用同一 `TerminalTabChip`。
- 所有标签页均显示关闭按钮。
- 关闭 `.connected` 会话前显示确认弹窗；其他状态直接关闭。
- 关闭当前标签后切换到相邻标签。
- 关闭最后一个标签后不自动创建替代会话，详情区显示空状态。
- 下一次连接会重新创建会话标签。

## 6. 会话日志实现

### 6.1 输出内容

日志固定为 `.log` UTF-8 纯文本，包含：

- ANSI 解析后的屏幕可见文字。
- 键盘输入。

不包含：

- 文件头。
- 时间戳。
- TX/RX 方向。
- 字节长度。
- HEX。
- RFCOMM 分包边界。
- 转义形式的 `\r\n` 或 ANSI 控制序列。
- 日志格式选择项。

### 6.2 回显去重

`SessionLogger` 在串行队列中维护 `ScreenTextLog`：

- 键盘输入立即按真实屏幕语义插入当前行。
- 入队可回显字符或换行。
- RFCOMM RX 到达时，优先消耗匹配的待回显队列。
- 未回显输入（例如密码）仍保留在日志中。
- 普通远端输出不匹配时清除待回显队列，避免长期误过滤。

### 6.3 文件写入

- 使用 `FileHandle` 增量修改当前未提交行。
- 换行时提交整行，并更新 `committedByteOffset`。
- 使用独立 utility 串行队列，不阻塞主线程和蓝牙回调。
- 支持暂停、恢复、停止和停止前刷新当前行。
- 文件权限为 `0600`。

### 6.4 保存路径

- 默认目录：用户 `Downloads`。
- 自定义目录通过 `LogFolderStore` 持久化：
  - `UserDefaults` 路径键。
  - security-scoped bookmark。
- 设置界面为模态 Sheet，仅保留保存路径。
- 点击“取消”不应用改动。
- 点击“确定”保存并关闭。
- 日志记录期间，`SessionLogger.start` 获取目录访问权限，停止或失败时释放。

### 6.5 安全提醒

按当前产品要求，未回显的键盘输入也会进入日志，包括密码输入。日志属于敏感文件，不应在文档或示例中承诺自动识别所有密码提示。

## 7. 设备管理

### 7.1 SQLite

表结构：

- `device_groups`：分组名称、排序、展开状态。
- `devices`：蓝牙地址主键、名称、分组、收藏、最近连接时间、备注、排序。
- `log_history`：日志路径、设备地址、设备名称、开始时间。

分组 UI 当前隐藏，但表、迁移历史、默认分组和数据库方法全部保留。

### 7.2 当前侧栏

- 只展示“常用设备”，即收藏设备按最近连接时间排序。
- 通过“连接蓝牙适配器”新增的设备自动加入常用设备。
- 支持双击连接、上下文菜单连接、编辑、删除和收藏切换。

## 8. 当前已实现功能

### 连接与设备

- Bluetooth Classic SPP 直连。
- SPP UUID 系统选择器。
- WF610Pro SDP 失败后的 Channel 1 回退。
- 设备自动记忆、备注、收藏、编辑、删除、最近连接排序。
- 重连、超时、失败与断开处理。
- 添加连接 Popover。
- 蓝牙适配器连接入口。
- SSH/Telnet 表单 UI 预留。

### 终端

- 直接键盘输入。
- 块状光标与焦点控制。
- ANSI/VT100 基础解析。
- 普通/应用方向键模式。
- Cmd+C/Cmd+V。
- 查找、复制全部、清屏、快捷键、自动跟随。
- 多标签页和连接关闭确认。
- 固定 ASCII，无 HEX 入口。

### 日志

- 纯文本 `.log`。
- 屏幕输出 + 键盘输入。
- 回显去重。
- 顶部“会话日志”菜单。
- 开始/关闭日志。
- 模态日志设置。
- 默认 Downloads。
- 自定义路径持久化。
- 历史日志查看。

### 界面

- 原生 macOS SwiftUI 界面。
- 浅色/深色模式。
- 品牌侧栏。
- 顶部左侧“+”和原生侧栏按钮。
- 顶部右侧“会话日志”。
- 左对齐图文动作栏。

## 9. 构建与测试

### Smoke Tests

```bash
./Scripts/run_smoke_tests.sh
```

覆盖：

- SQLite 设备和分组。
- 日志内容。
- 日志文件名。
- ANSI 解析。
- 终端输入映射。
- 滚动协调器。
- 浅色/深色终端主题。
- SSH/Telnet 默认端口和校验。
- 日志目录持久化。

### Debug / Release

```bash
xcodebuild \
  -project PORTIX.xcodeproj \
  -scheme PORTIX \
  -configuration Debug \
  -derivedDataPath /private/tmp/portix_derived_clean \
  CODE_SIGNING_ALLOWED=NO \
  build
```

```bash
xcodebuild \
  -project PORTIX.xcodeproj \
  -scheme PORTIX \
  -configuration Release \
  -derivedDataPath /private/tmp/portix_release_derived_clean \
  build
```

### 真实蓝牙诊断

- `Scripts/BluetoothSDPProbe.swift`
- `Scripts/BluetoothRFCOMMProbe.swift`

诊断工具只读探测，RFCOMM 探测成功后立即关闭，不发送数据。

## 10. 已知边界与技术注意事项

- `TerminalEmulator` 是基础 ANSI/VT100 实现，不是完整 xterm。
- 当前不支持鼠标上报和全部 DEC private mode。
- SSH/Telnet 只完成表单 UI，没有网络协议实现。
- 蓝牙日志包含键盘输入和可能的密码，必须谨慎分享。
- `SessionLogger` 的回显过滤是基于待回显队列的启发式逻辑；复杂 Shell 重绘行为需要真实设备验证。
- `LogFolderStore` 始终保存路径，书签创建失败时回退到路径恢复；正式沙盒环境中应验证 bookmark 权限。
- 分组 UI 隐藏但数据库保留，未来恢复时不要删除数据。
- `BluetoothSPPTransport.swift` 的 SDP 和 Channel 1 回退是已验证核心，修改前必须备份并有真实设备验证计划。

## 11. 计划功能与建议接入方式

### SSH

- 新增 `SSHTransport`，实现 `ConsoleTransport`。
- SSH 会话复用 `TerminalSession` 的事件模型。
- 认证凭据使用 Keychain，不以明文写入 SQLite 或导出文件。
- 实现主机指纹确认和首次连接信任流程。
- 接入现有终端和日志链路，不复制 UI 逻辑。

### Telnet

- 新增 `TelnetTransport`，实现 `ConsoleTransport`。
- 处理基础 Telnet 选项协商和终端类型。
- 复用远程连接表单配置。

### 设备列表导入导出

- 使用带版本号的 JSON 格式。
- 导出设备名称、地址、分组、收藏、备注、最近连接时间。
- 远程配置单独结构，敏感凭据默认不导出。
- 导入前提供冲突策略：合并、覆盖或跳过。

### 主题

- 扩展 `TerminalTheme` 为多主题配置。
- 主题选择持久化。
- 支持跟随系统浅色/深色和独立终端配色。
- 不改变 ANSI 解析和终端控制字符行为。

### 分组恢复

- SSH/Telnet 加入后恢复分组 UI。
- 复用现有 SQLite 分组表和默认分组。
- 恢复分组折叠、重命名、拖动排序。

### 远端配置管理

- 保存 SSH/Telnet 主机配置。
- 常用远程设备收藏和最近连接。
- 与蓝牙设备统一进入设备侧栏和会话标签页。

## 12. 下个会话建议步骤

1. 执行 `git status --short --branch`，确认当前未提交改动。
2. 先阅读本文件和根目录 `README.md`。
3. 任何蓝牙任务先阅读 `BluetoothSPPTransport.swift`，不要先改 UI。
4. 修改后至少运行 Smoke Tests、Debug 和 Release 构建。
5. 若修改日志格式，检查 `SessionLogger` 与 `SmokeTests` 的期望文本。
6. 若修改设备目录或 SQLite，保证旧数据库兼容和默认分组保留。
7. 不在未要求的情况下自动提交、推送或替换 Release 附件。
