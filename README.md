# PORTIX 1.3.0

**Professional Network Terminal**

PORTIX 是一个原生 macOS Bluetooth Classic SPP / RFCOMM Console 调试工具，第一目标设备是 **WF610Pro 蓝牙 RS232 适配器**。它不依赖 `/dev/cu.*` 虚拟串口，也不实现 BLE、GATT 或 USB 串口；SSH / Telnet 当前仅提供连接表单与界面预留。

## 交付内容

- `PORTIX.xcodeproj`：完整 Xcode 工程
- `PORTIX/`：Swift / SwiftUI 源码
- `Config/PORTIX.entitlements`：App Sandbox 与蓝牙权限
- `Tests/SmokeTests.swift`：SQLite、日志和终端解析的本地烟雾测试
- `Scripts/BluetoothSDPProbe.swift`：真实设备的只读 SDP 诊断工具
- `Scripts/BluetoothRFCOMMProbe.swift`：真实设备的无数据 RFCOMM 通道探测工具
- `Scripts/generate_portix_icon.py`：透明背景 1024 母版与 AppIcon 尺寸集生成脚本
- `icon/PORTIX-icon-1024.png`：RGBA 透明背景图标母版
- `docs/screenshots/portix-icon-transparency-preview.png`：透明背景棋盘格预览
- GitHub Releases：`PORTIX-1.3.0-macOS-arm64.zip`（应用二进制由维护者手动上传，不提交到源码仓库）

## 环境与 SDK 验证

实际验证环境：

- Xcode 27.3（Build 27C47）
- macOS SDK 27.3
- Swift 6.4.4 编译器，工程使用 Swift 5 语言模式
- 部署目标 macOS 14.0

在当前 SDK 中确认：

- `IOBluetoothDeviceInquiry`、`IOBluetoothDeviceSelectorController` 和 `IOBluetoothDevicePair` 可用。
- `performSDPQuery(_:uuids:)` 与 `IOBluetoothDeviceAsyncCallbacks.sdpQueryComplete(_:status:)` 可用。
- `openRFCOMMChannelAsync(_:withChannelID:delegate:)` 可用。
- `IOBluetoothRFCOMMChannelDelegate` 的打开、关闭和收数据回调可用。
- `writeSync(_:length:)` 可用；旧的 `write:length:sleep:`、`openRFCOMMChannel:channel:` 已弃用，工程没有使用。
- Swift 3 起变更的 getter 使用当前接口，例如 `addressString`、`nameOrAddress` 对应的现代属性、`close()` 和 `getID()`。`getAddressString()` 等旧 getter 已弃用，工程没有使用。

macOS 27.0 与 27.3 同属 27.x SDK；当前机器实际安装的是 27.3，因此未对 27.0.0 单独编译。

## 构建

直接打开 `PORTIX.xcodeproj`，选择 `PORTIX` scheme 和 My Mac 后运行。

命令行构建：

```bash
xcodebuild \
  -project PORTIX.xcodeproj \
  -scheme PORTIX \
  -configuration Debug \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO \
  build
```

工程默认使用 ad-hoc 本地签名，方便在开发机直接运行。要给其他 Mac 分发，需要在 Xcode 的 Signing & Capabilities 中选择自己的 Team，并使用 Developer ID Application 签名、Hardened Runtime 和 Apple 公证。

## 权限与签名

生成的 `Info.plist` 包含：

- `NSBluetoothAlwaysUsageDescription`

App Sandbox 启用时使用以下 entitlement：

- `com.apple.security.app-sandbox`
- `com.apple.security.device.bluetooth`
- `com.apple.security.files.user-selected.read-write`
- `com.apple.security.files.downloads.read-write`

默认日志目录为用户 `Downloads` 文件夹；自定义日志文件夹通过 `NSOpenPanel` 授权，并持久化路径与 security-scoped bookmark。日志记录期间保持访问权限，停止日志或写入失败时释放权限和文件句柄。

## 蓝牙连接实现

### 1. 设备发现和配对

- 左侧标题栏只保留“+”和系统原生侧边栏收起按钮，其他连接按钮不再占用顶部工具栏。
- “+”弹出原生“添加连接”面板，包含“连接蓝牙适配器”和“连接远端设备”两个入口。
- “连接蓝牙适配器”调用 `IOBluetoothDeviceSelectorController`，并用 SPP UUID `0x1101` 让系统验证所选设备。
- 选中适配器后自动保存并加入“常用设备”、选中当前设备并发起 SPP 连接。
- 左侧设备栏不再展示普通“已配对设备”、“附近发现”或普通“设备”分区，避免暴露无关个人蓝牙设备，也避免重复添加适配器。
- “连接远端设备”提供 SSH / Telnet 表单、协议端口联动和输入校验，仅完成 UI 预留，暂不建立网络连接。
- 底层仍保留经典蓝牙查询与配对回调实现，但不将其作为主界面的设备入口。

### 2. SPP 服务查询

连接主流程：

1. 规范化蓝牙地址。IOBluetooth 可能返回 `DC-0D-30-20-04-81`，PORTIX 统一保存为 `DC:0D:30:20:04:81`。
2. 调用 `performSDPQuery` 查询 SPP UUID `0x1101`。
3. 成功后通过 `getServiceRecord(for:)` 和 `getRFCOMMChannelID` 取得真实 Channel ID。
4. 使用 `openRFCOMMChannelAsync` 直接建立 RFCOMM 通道。
5. 只有 `rfcommChannelOpenComplete` 返回 `kIOReturnSuccess` 且 `channel.isOpen()` 为真，界面才进入“RFCOMM 已连接”。

设备“已配对”绝不等于连接成功。

### WF610Pro 兼容策略

在真实 WF610Pro 上观察到：

- SDP 服务查询 30 秒内不产生响应，独立只读诊断工具也得到相同结果。
- 设备的标准 SPP RFCOMM 服务器仍可直接通过 Channel 1 连接。

因此 PORTIX 采用：

- **SDP 优先**：正常设备必须使用 SDP 返回的 Channel。
- SDP 4 秒无响应或失败时，尝试标准 SPP Channel 1。
- 仍以 RFCOMM 打开回调和 `isOpen()` 作为唯一成功判断。
- 成功后界面标记“SDP 兼容回退”，不会把回退隐藏成普通 SDP 成功。
- 设备若仍然不可达或 Channel 1 打开失败，则根据真实 RFCOMM 错误返回失败。

这不是模拟连接，也没有绕过 RFCOMM 通道验证。

### 3. 数据收发

- RX：`rfcommChannelData:data:length:` 收到原始字节后立即送入日志队列，再送入终端解析器。
- TX：独立的 `ioQueue` 串行队列调用 `writeSync`，按 RFCOMM MTU 分片。
- 蓝牙状态、打开/关闭、发送和接收都通过 `ConsoleTransport` 事件接口进入会话层。
- `ConsoleTransport` 是预留的 SSH 扩展边界；当前只实现 `BluetoothSPPTransport`。

## 设备管理

SQLite 数据库位于 App Sandbox 容器内：

```text
Library/Application Support/PORTIX/portix.sqlite3
```

数据表：

- `device_groups`：分组名称、排序、展开状态
- `devices`：蓝牙地址主键、名称、分组、收藏、最近连接时间、备注、排序
- `log_history`：日志路径、设备标识、开始时间

数据库继续保留默认分组：核心交换机、接入交换机、防火墙、无线设备、其他设备。

主界面隐藏分组管理、分组组织和拖动排序，侧栏只展示“常用设备”；通过“+”中的“连接蓝牙适配器”选择的新适配器会自动加入常用设备，并在数据库层静默归入旧的“其他设备”分组。分组表、模型、默认数据和相关数据库方法全部保留，后续加入 SSH/Telnet 时可恢复分组界面。

顶部标题栏只保留“+”添加按钮和系统原生侧边栏收起按钮；收起侧边栏后仍显示原生展开按钮。“添加连接”统一由左侧“+”发起，右侧标签栏不再重复放置“+”。

## 1.3.0 更新

- 终端改为画布内直接交互：连接后自动聚焦，支持字符实时发送、块状闪烁光标、Return / Tab / Backspace / Escape、方向键、Ctrl+C/D/Z、Cmd+C/Cmd+V。
- 终端固定使用 ASCII 显示，移除主页面 ASCII / HEX 切换入口与 HEX 渲染状态。
- 移除右下角悬浮命令栏；主页面顶部右侧提供“会话日志”，操作栏左对齐展示“查找、复制全部、清屏、快捷键、自动跟随”图文按钮。
- 会话日志固定输出与屏显和键盘输入一致的 `.log` 纯文本，不包含文件头、时间戳、方向、HEX、RFCOMM 分包或转义控制序列；本地输入与远端回显自动去重。
- 会话日志设置改为模态 Sheet，只保留保存路径；默认保存到用户 Downloads，自定义位置通过 UserDefaults + security-scoped bookmark 持久化。
- 左侧设备栏移除普通已配对设备、附近发现和普通设备分区，只展示“常用设备”；“+”统一提供“连接蓝牙适配器”和“连接远端设备”两个入口。
- 新增 SSH / Telnet 远端连接表单 UI：默认端口 22 / 23 联动、端口范围校验、密码安全输入；当前点击连接会明确提示尚未实现。
- 所有设备标签均显示关闭按钮；关闭已连接会话前弹出确认，关闭最后一个标签后显示统一空状态。
- 蓝牙连接、SDP、WF610Pro RFCOMM Channel 1 回退、终端解析和 SQLite 数据结构保持稳定。

## 1.2.1 左上角品牌与侧栏布局

- 移除无连接时显示 `Console` 的窗口标题回退，窗口与空状态统一使用 `PORTIX`。
- 终端功能中的 Console、Terminal 等专业术语保持不变。
- 主界面改用原生 `NavigationSplitView`，删除自定义 Sidebar Toggle，仅保留系统原生 Sidebar Toggle。
- PORTIX 品牌标题、22 pt 应用图标和 `Professional Network Terminal` 副标题独立放在侧栏顶部，不再与 Toolbar 按钮处于同一自定义行。
- 品牌头增加 14 pt 顶部留白、10 pt 底部留白和原生分隔线，与设备列表自然分隔。
- 原生搜索字段移动到 Toolbar 右侧，使品牌头成为侧栏顶部第一项。
- 保留原有 240/276/320 pt 侧栏宽度、设备行、折叠状态和全部操作。
- 浅色与深色验收截图：`docs/screenshots/portix-sidebar-light.jpg`、`docs/screenshots/portix-sidebar-dark.jpg`。

## 1.2.0 品牌与图标更新

- 软件正式名称统一为 **PORTIX**，副标题为 **Professional Network Terminal**。
- Bundle ID 更新为 `com.portix.app`。
- Xcode 工程、Scheme、Target、可执行文件、应用产物和 README 统一重命名。
- 应用内日志头、错误提示、应用支持目录和数据库文件名统一使用 PORTIX 品牌。
- 图标采用白色底、石墨黑终端主体和蓝色连接标志；去除源图外部背景并生成透明 Alpha 的 1024×1024 RGBA 母版。
- AppIcon 提供完整 macOS 16/32/128/256/512/1024 像素的 1x/2x 尺寸集。
- QA 外观环境变量更名为 `PORTIX_APPEARANCE=light|dark`。
- 由于 Bundle ID 已调整，旧品牌沙盒容器中的历史数据不会被新应用自动继承。

## 1.1.3 更新

- 终端输出区升级为独立 Terminal Canvas：外部工作区使用浅灰/深灰背景，画布使用独立白色/深色背景。
- 浅色 Canvas 为白色，深色 Canvas 为独立近黑蓝灰，两者均不直接复用外部工作区颜色。
- Canvas 使用 10 pt 连续圆角、1 pt 低对比度动态边框，无自定义阴影。
- 终端内容边距调整为水平 18 pt、垂直 16 pt；终端内部仍由 `NSScrollView` 单独绘制 Canvas 背景，SwiftUI 不重复叠加终端背景。
- Canvas 与右下角悬浮命令栏分别位于外部工作区和独立悬浮材质层，命令栏不压住输出。
- 增加 `PORTIX_APPEARANCE=light|dark` QA 环境变量，用于生成外观一致的真实浅色/深色截图；正常启动不设置该变量时仍跟随系统外观。

## 1.1.2 更新

- 将横跨终端底部的固定命令栏改为右下角悬浮命令栏，最大宽度 560 pt，水平/垂直安全边距 18 pt。
- 命令栏使用原生 Regular Material、8 pt 连续圆角和 0.5 pt 细边框，不增加厚重阴影。
- 终端滚动区域底部预留 74 pt 空间；自动滚动时最新输出位于命令栏上方，不被遮挡。
- 输入框保持视觉主体，Enter 与纸飞机发送按钮继续调用同一 CRLF 发送逻辑。
- 常驻控制字符收敛为 Ctrl+C、Ctrl+Z、TAB；Ctrl+D 和 ESC 移入更多菜单，字节内容不变。
- 发送错误改为命令栏内的轻量错误图标与原生 Popover，不再额外占用整行布局。
- 窗口缩小时命令栏保持 18 pt 左右边距并随可用宽度收缩，不覆盖设备侧栏和顶部工具栏。

## 1.1.1 更新

- ASCII / HEX 使用同一份持续接收的数据：HEX 模式下 ASCII 终端缓冲仍同步更新，切回 ASCII 不丢数据。
- 滚动统一为 `following`、`detached`、`paused` 三态。
- 默认自动跟随底部；手动上滚自动进入 detached，新数据不会强制拉回，回到底部后恢复 following。
- detached 时显示轻量“回到底部”按钮；paused 时显示“显示已暂停 / 恢复显示”提示。
- 暂停只冻结视口位置，不影响 RFCOMM 接收、RX 字节统计、终端缓冲更新和 SessionLogger 写入。
- 恢复显示或回到底部后自动跳到最新输出。
- 终端工具栏的滚动菜单图标随状态变化：跟随、离开底部、暂停显示。

## 1.1.0 更新

- 新增统一 Design Tokens：语义颜色、系统字体角色、间距、圆角、控件高度和状态展示。
- 采用原生 macOS Toolbar、Sidebar List、Search、Inspector、Sheet 与系统材质；取消固定 App Accent 色，跟随系统强调色。
- 重设计设备侧栏：紧凑两行设备行、原生选择高亮、统一图标语言、悬浮操作、保留收藏和已配对设备折叠。
- 合并会话状态栏与终端工具栏为单一上下文栏；窄宽度或打开日志 Inspector 时自动切换紧凑模式。
- 新增 Terminal 专属浅色、深色和高对比度动态主题，终端统一使用 SF Mono 13 pt 与 18 pt 行高。
- 重设计多标签、日志状态、RX/TX 统计、ASCII/HEX 切换、查找、复制、清屏和滚动控制。
- 日志设置改为原生右侧 Inspector；历史日志改为原生列表和 Terminal 风格预览。
- 更新设备编辑和配对 Sheet 的标题、间距、字号与按钮层级。
- 工具栏统一为扫描、连接、重连、日志与更多菜单，并保留侧栏显示/隐藏按钮。
- `BluetoothSPPTransport.swift`、RFCOMM 逻辑、SQLite 结构和 `SessionLogger` 写入逻辑未修改。

## 1.0.1 更新

- 主界面移除分组标题、分组折叠、移动分组、新建/编辑/删除分组等入口。
- 设备编辑表单移除“所属分组”选择，不改变已有设备的数据库分组值。
- 已保存设备按收藏和普通设备直接列出，并按最近连接时间、名称排序。
- “已配对设备”标题整行可点击，右侧显示展开/折叠箭头与数量，切换使用 0.2 秒 ease-in-out 动画。
- 折叠状态只保存在侧栏视图本地，不修改 `BluetoothBrowser`、`TerminalSession` 或蓝牙连接状态。
- `BluetoothSPPTransport.swift`、SDP 查询和 WF610Pro 的 RFCOMM Channel 1 兼容回退保持不变。

## Terminal

- 多标签页，每个标签页独立连接、终端 buffer、日志器和统计
- 所有标签页都显示关闭按钮；已连接会话关闭前弹出确认，未连接或已断开会话直接关闭
- 确认关闭时断开对应会话并停止其日志；关闭当前标签后切换到相邻标签，关闭最后一个后在终端区域显示空状态
- 点击终端画布或连接成功后自动获得键盘焦点，直接在画布中输入
- 普通字符实时发送；Return 发送 `CRLF`；远端回显不重复本地显示
- Tab、Backspace、Escape、Ctrl+C/D/Z 与上下左右方向键直接映射为终端输入
- 支持普通/应用光标模式（DECCKM `?1h/?1l`）和远端光标显示/隐藏（DECTCEM `?25h/?25l`）
- 网格状态驱动块状光标：焦点时闪烁，失焦时低强调度，位置跟随 ANSI 光标移动、回车、换行和退格
- Cmd+C 复制选中文本，Cmd+V 将剪贴板文本规范化为 CRLF 后发送
- ANSI SGR 颜色、光标移动、清行/清屏、保存/恢复光标等基础 VT100 序列
- 终端画布固定使用 ASCII 文本显示，不提供 HEX 切换入口或历史模式恢复
- 终端操作栏左对齐展示图文按钮：查找、复制全部、清屏、快捷键、自动跟随
- 顶部连接状态和 RX/TX 常驻文字已移除；连接状态仍通过标签状态图标与终端提示表达
- 浅色/深色模式下使用系统语义颜色
- 不提供波特率、数据位、校验位、停止位或流控配置页面

终端是专用 Console 的基础 ANSI/VT100 实现，不是完整 xterm 兼容层；滚动区域、鼠标上报和除光标键/光标显示之外的 DEC private mode 暂未实现。

## SessionLogger

- 窗口顶部工具栏最右侧提供“会话日志”菜单，可执行“开启会话日志 / 关闭会话日志”和打开“会话日志设置”
- 会话日志设置以模态 Sheet 打开，只保留保存路径，并通过“确定 / 取消”关闭
- 自定义保存路径使用 UserDefaults + 安全范围书签持久化，下次启动自动恢复
- 默认文件名按 `设备名称_年月日_时分秒.log` 自动生成
- 支持暂停/继续
- 固定输出 `.log`，界面不提供 TXT、LOG、HEX 格式选择
- 同时记录屏幕输出和键盘输入；远端回显会去重，不会因为本地输入与回显而重复写入
- ANSI/VT100 光标移动、覆盖、回退、分页等控制序列会先转换为普通屏幕文字
- 不包含文件头、时间戳、TX/RX 方向、字节长度、RFCOMM 分包、转义后的 `\\r\\n` 或 HEX
- 键盘输入会直接进入日志，包括远端关闭回显时的密码输入；日志属于敏感文件，请妥善保管
- 自动文件名：`设备名称_年月日_时分秒.log`
- 自定义目录、默认目录、历史日志列表和预览
- 独立串行磁盘队列增量写入，蓝牙/RFCOMM 回调不等待磁盘 I/O
- 写入失败时展示错误并停止记录，避免静默丢日志
- 文件初始权限为 `0600`

默认日志目录：

```text
~/Downloads/
```

格式说明：

- `.log`：UTF-8 纯文本流，只包含屏幕可见文字和键盘输入；换行是真实换行字符，不包含控制序列转义文本或 HEX Dump。

## 测试

### 本地组件烟雾测试

```bash
./Scripts/run_smoke_tests.sh
```

测试真实 SQLite 文件操作、日志位置持久化、SSH/Telnet 端口联动、日志写入、ANSI 解析，以及 TerminalTheme 在 Aqua / Dark Aqua 下的动态背景和前景解析；不创建模拟 BluetoothTransport，也不把模拟数据冒充蓝牙通信。

### 真实硬件诊断

```bash
xcrun swiftc -framework IOBluetooth Scripts/BluetoothSDPProbe.swift -o /tmp/sdp-probe
/tmp/sdp-probe DC:0D:30:20:04:81

xcrun swiftc -framework IOBluetooth Scripts/BluetoothRFCOMMProbe.swift -o /tmp/rfcomm-probe
/tmp/rfcomm-probe DC:0D:30:20:04:81 1
```

这两个工具只读探测真实设备；RFCOMM 探测成功后会立即关闭通道，不发送数据。

## 2026-12-22 真实 WF610Pro 验证记录

设备：

- 名称：WF610Pro
- 地址：`DC:0D:30:20:04:81`
- 系统报告：在线，未连接，测试时 RSSI −56 dBm

结果：

- 独立 SDP 探测：`performSDPQuery result=0`，30 秒内无回调。
- 独立 RFCOMM 探测：Channel 1，`open status=0`，`isOpen=true`，MTU 512。
- PORTIX：SDP 等待 4 秒后使用兼容回退，收到 RFCOMM 打开成功回调。
- UI 状态：`RFCOMM 已连接 · Channel 1 · MTU 512 · SDP 兼容回退`。
- 真实发送：CRLF 2 字节 + `AT\r\n` 4 字节，TX 合计 6 字节。
- 真实 RX：本次测试 RX 为 0 字节，WF610Pro 的 RS232 后端没有返回数据。
- 停止日志后，实际文件内容包含：

```text
[2026-12-22 23:29:21.435] TX 2B  \r\n
[2026-12-22 23:29:26.835] TX 4B  AT\r\n
```

因此，真实 Classic Bluetooth 连接、SDP 回退、RFCOMM 打开、实际 TX 和原始 TX 日志已经通过 WF610Pro 验证。该次最初测试没有收到 RX，后续复测补齐了 RX 观察。

后续复测中，WF610Pro 曾收到 1–45 字节不等的真实 RX 数据，确认 RFCOMM 收包回调、终端显示与 RX 字节统计可以工作；是否持续收到数据取决于 RS232 后端设备输出。

## 2026-12-23 PORTIX 1.1.0 UI 回归

在真实 WF610Pro 上完成：

- SDP 4 秒回退后打开 Channel 1，MTU 512，连接状态正确显示。
- 工具栏扫描、连接/断开、重连、日志开关、更多菜单、侧栏显示/隐藏均在浅色模式下可见。
- 打开日志 Inspector 后，上下文栏自动切换为紧凑模式，状态、RX/TX、ASCII/HEX 与查找无换行挤压。
- 开始日志后发送 CRLF，界面显示 TX 2 B，Inspector 显示当前文件 `38 B · 1 条`。
- 历史日志 Sheet 可读取真实 TX 日志并在 Terminal 风格预览中显示。
- 隐藏侧栏、折叠/展开已配对设备不会中断 RFCOMM 连接。
- 测试完成后已手动断开 WF610Pro。

## 2026-12-23 PORTIX 1.1.1 滚动与显示回归

- 真实 WF610Pro 已连接，Channel 1、MTU 512、SDP 兼容回退正常。
- 在“显示已暂停”状态下继续接收 RFCOMM：界面 RX 增至 36 B，TX 6 B，当前日志文件增至 486 B / 12 条。
- 暂停显示期间切换 HEX，再切回 ASCII；HEX 模式期间收到的数据仍完整保留在 ASCII 终端缓冲。
- 恢复显示后状态恢复为“自动跟随已开启”，暂停提示消失，并跳到最新输出。
- 日志 Inspector、测试完成后的停止日志与手动断开均正常。
- AppKit 滚动协调器自动化测试使用 600 行可滚动终端内容验证：
  - 手动上滚进入 detached，新数据不会强制拉回。
  - 手动回到底部恢复 following。
  - 显式 paused 不会被普通滚动手势解除，直到点击“恢复显示”。

## 2026-12-23 PORTIX 1.1.2 悬浮命令栏回归

- 修改前截图：`docs/screenshots/command-bar-before.jpg`
- 修改后截图：`docs/screenshots/command-bar-after.jpg`
- 真实 WF610Pro 连接后，在悬浮输入框键入 `AT` 并按 Return：TX 从 0 增至 4 B，确认保留 CRLF。
- 输入 `OK` 后点击纸飞机按钮：TX 增至 8 B。
- 点击 Ctrl+C、Ctrl+Z、TAB：TX 增至 11 B。
- 通过更多菜单发送 Ctrl+D 和 ESC：TX 增至 13 B。
- 暂停提示位于终端视口内、命令栏上方，两者不重叠；命令栏不覆盖终端最新输出。

## 2026-12-23 PORTIX 1.1.3 Terminal Canvas 回归

截图：

- `docs/screenshots/terminal-canvas-before-light.jpg`
- `docs/screenshots/terminal-canvas-after-light.jpg`
- `docs/screenshots/terminal-canvas-before-dark.jpg`
- `docs/screenshots/terminal-canvas-after-dark.jpg`

背景绘制层级：

- SwiftUI 工作区只绘制外部 `workspaceBackground`。
- Terminal Canvas 的实际背景由 `TerminalTextView` 内的 `NSScrollView` 单独绘制，SwiftUI 不再叠加第二层画布背景。
- 圆角裁剪和 1 pt 边框由 SwiftUI 图层完成；终端文本由透明 `NSTextView` 绘制在 Canvas 上。
- 悬浮命令栏位于 Canvas 下方的外部工作区，使用独立 Regular Material。

验证结果：

- 浅色模式：外部浅灰工作区、白色 Canvas、低对比度 1 pt 边框和 10 pt 圆角均清晰可见。
- 深色模式：外部系统深灰、Canvas 使用独立近黑蓝灰、边框为低对比度浅灰，没有直接反转浅色配色。
- 终端内容内边距为水平 18 pt、垂直 16 pt。
- Smoke Test 验证浅色 Canvas 比浅色工作区更亮、深色 Canvas 比深色工作区更暗，且前景与背景对比正确。
- 深色模式下真实 WF610Pro 仍可连接并发送 CRLF，TX 2 B；RFCOMM 逻辑未受视觉改造影响。

## 已知边界

- WF610Pro 本次 SDP 无响应属于已观察到的设备行为；其他设备仍按 SDP 标准流程获取 Channel。
- 当前 `dist/PORTIX.app` 为 arm64 ad-hoc 构建，适合本机直接运行；跨机器分发需要正式 Developer ID 签名和公证。
- 真实 RX 验收依赖一个会返回数据的 RS232 对端。
- 当前不包含 BLE、GATT、USB 串口和其他传输；SSH / Telnet 仅完成连接表单与交互界面，不建立网络连接。

## 发布

- 当前版本：`v1.3.0`
- 目标平台：Apple Silicon（arm64）
- Release 附件：`PORTIX-1.3.0-macOS-arm64.zip`
- 源码仓库不包含 `dist/`、`release/`、zip 或原始 ISO 文件。
