import AppKit
import SwiftUI

struct DeviceSidebar: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var browser: BluetoothBrowser
    @State private var searchText = ""
    @State private var deviceEditor: DeviceEditorContext?
    @State private var isPairedExpanded = true

    var body: some View {
        VStack(spacing: 0) {
            brandHeader
            Divider()

            List(selection: $model.selectedDeviceAddress) {
                savedDevicesSections
                pairedSection
                discoveredSection
            }
            .listStyle(.sidebar)
            .searchable(text: $searchText, placement: .toolbar, prompt: "搜索设备名称或地址")
        }
        .sheet(item: $deviceEditor) { context in
            DeviceEditorView(context: context)
                .environmentObject(model)
        }
    }

    private var brandHeader: some View {
        HStack(spacing: BCSpace.x2) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 0) {
                Text("PORTIX")
                    .font(BCFont.brandTitle)
                    .foregroundStyle(BCColor.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Text("Professional Network Terminal")
                    .font(BCFont.brandSubtitle)
                    .foregroundStyle(BCColor.secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, BCSpace.x3)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private var savedDevicesSections: some View {
        if !filteredFavoriteDevices.isEmpty {
            Section {
                deviceList(filteredFavoriteDevices)
            } header: {
                BCSectionHeader(title: "收藏", systemImage: "star.fill")
                    .textCase(nil)
            }
        }

        Section {
            if filteredRegularDevices.isEmpty {
                if let emptySavedText {
                    Text(emptySavedText)
                        .font(BCFont.caption)
                        .foregroundStyle(BCColor.secondaryText)
                        .padding(.vertical, 6)
                }
            } else {
                deviceList(filteredRegularDevices)
            }
        } header: {
            BCSectionHeader(
                title: "设备",
                systemImage: "rectangle.stack",
                action: {
                    deviceEditor = DeviceEditorContext(mode: .add, name: "", address: "")
                },
                actionHelp: "添加设备"
            )
            .textCase(nil)
        }
    }

    private var emptySavedText: String? {
        if !searchText.isEmpty,
           filteredFavoriteDevices.isEmpty,
           filteredRegularDevices.isEmpty {
            return "没有匹配的已保存设备。"
        }
        if model.devices.isEmpty {
            return "尚未保存设备。点击标题旁的 + 添加。"
        }
        return nil
    }

    @ViewBuilder
    private func deviceList(_ devices: [DeviceRecord]) -> some View {
        ForEach(devices) { device in
            DeviceRow(device: device)
                .tag(device.address)
                .contextMenu {
                    Button("连接") {
                        model.selectedDeviceAddress = device.address
                        model.connectSelected()
                    }
                    Button("编辑") {
                        deviceEditor = DeviceEditorContext(mode: .edit(device))
                    }
                    Divider()
                    Button("删除", role: .destructive) {
                        model.deleteDevice(address: device.address)
                    }
                }
        }
    }

    private var pairedSection: some View {
        Section {
            if isPairedExpanded {
                if filteredPairedPeers.isEmpty {
                    Text("没有可显示的已配对设备。")
                        .font(BCFont.caption)
                        .foregroundStyle(BCColor.secondaryText)
                        .padding(.vertical, 6)
                } else {
                    ForEach(filteredPairedPeers) { peer in
                        PeerRow(peer: peer, isSaved: isSaved(peer), browser: browser)
                            .tag(peer.address)
                    }
                }
            }
        } header: {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isPairedExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Label("已配对设备", systemImage: "link")
                        .font(BCFont.sectionHeader)
                        .symbolRenderingMode(.monochrome)
                        .foregroundStyle(BCColor.secondaryText)
                    Spacer()
                    if !filteredPairedPeers.isEmpty {
                        Text("\(filteredPairedPeers.count)")
                            .font(.system(size: 11, weight: .regular, design: .monospaced))
                            .foregroundStyle(BCColor.secondaryText)
                    }
                    Image(systemName: isPairedExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(BCColor.secondaryText)
                        .frame(width: 14)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .textCase(nil)
            .accessibilityLabel("已配对设备")
            .accessibilityValue(isPairedExpanded ? "已展开" : "已折叠")
            .accessibilityHint("点击\(isPairedExpanded ? "折叠" : "展开")已配对设备")
        }
    }

    private var discoveredSection: some View {
        Section {
            if let error = browser.errorMessage {
                Text(error)
                    .font(BCFont.caption)
                    .foregroundStyle(.red)
                    .padding(.vertical, 4)
            }
            if filteredDiscoveredPeers.isEmpty {
                Text(browser.isScanning ? "正在搜索经典蓝牙设备…" : "点击工具栏“扫描”查找 WF610Pro。")
                    .font(BCFont.caption)
                    .foregroundStyle(BCColor.secondaryText)
                    .padding(.vertical, 6)
            } else {
                ForEach(filteredDiscoveredPeers) { peer in
                    PeerRow(peer: peer, isSaved: isSaved(peer), browser: browser)
                        .tag(peer.address)
                }
            }
            Button {
                browser.presentSystemDeviceSelector()
            } label: {
                Label("系统蓝牙选择器…", systemImage: "list.bullet.rectangle")
                    .font(BCFont.caption)
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(BCColor.secondaryText)
            }
            .buttonStyle(.plain)
            .padding(.vertical, 4)
            .help("调用 macOS 系统蓝牙设备选择与 SPP 验证")
        } header: {
            HStack(spacing: 6) {
                Label("附近发现", systemImage: "dot.radiowaves.left.and.right")
                    .symbolRenderingMode(.monochrome)
                Spacer()
                if browser.isScanning {
                    ProgressView()
                        .controlSize(.mini)
                }
            }
            .font(BCFont.sectionHeader)
            .foregroundStyle(BCColor.secondaryText)
            .textCase(nil)
        }
    }

    private func isSaved(_ peer: BluetoothPeer) -> Bool {
        model.devices.contains(where: { $0.address == peer.address })
    }

    private var sortedFavoriteDevices: [DeviceRecord] {
        model.favoriteDevices.sorted(by: recencySort)
    }

    private var sortedRegularDevices: [DeviceRecord] {
        model.devices
            .filter { !$0.isFavorite }
            .sorted(by: recencySort)
    }

    private func recencySort(_ lhs: DeviceRecord, _ rhs: DeviceRecord) -> Bool {
        switch (lhs.lastConnectedAt, rhs.lastConnectedAt) {
        case let (left?, right?) where left != right:
            return left > right
        case (nil, _?):
            return false
        case (_?, nil):
            return true
        default:
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private var pairedPeers: [BluetoothPeer] {
        browser.peers.filter {
            $0.isPaired && !$0.isDiscoveredInScan && !$0.isFromSystemSelector
                && !isSaved($0)
        }
    }

    private var discoveredPeers: [BluetoothPeer] {
        browser.peers.filter {
            ($0.isDiscoveredInScan || $0.isFromSystemSelector) && !isSaved($0)
        }
    }

    private var filteredFavoriteDevices: [DeviceRecord] {
        filterDevices(sortedFavoriteDevices)
    }

    private var filteredRegularDevices: [DeviceRecord] {
        filterDevices(sortedRegularDevices)
    }

    private func filterDevices(_ devices: [DeviceRecord]) -> [DeviceRecord] {
        guard !searchText.isEmpty else { return devices }
        return devices.filter {
            $0.name.localizedCaseInsensitiveContains(searchText)
                || $0.address.localizedCaseInsensitiveContains(searchText)
                || $0.notes.localizedCaseInsensitiveContains(searchText)
        }
    }

    private var filteredPairedPeers: [BluetoothPeer] {
        filterPeers(pairedPeers)
    }

    private var filteredDiscoveredPeers: [BluetoothPeer] {
        filterPeers(discoveredPeers)
    }

    private func filterPeers(_ peers: [BluetoothPeer]) -> [BluetoothPeer] {
        guard !searchText.isEmpty else { return peers }
        return peers.filter {
            $0.name.localizedCaseInsensitiveContains(searchText)
                || $0.address.localizedCaseInsensitiveContains(searchText)
        }
    }
}

private struct DeviceRow: View {
    @EnvironmentObject private var model: AppModel
    let device: DeviceRecord

    var body: some View {
        HStack(spacing: BCSpace.x2) {
            Image(systemName: statusSymbol)
                .font(.system(size: 12, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(isSelected ? selectedTextColor : statusColor)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name)
                    .font(BCFont.primaryMedium)
                    .foregroundStyle(isSelected ? selectedTextColor : BCColor.primaryText)
                    .lineLimit(1)
                Text(device.address)
                    .font(BCFont.monospacedMetadata)
                    .foregroundStyle(
                        isSelected
                            ? selectedTextColor.opacity(0.82)
                            : BCColor.secondaryText
                    )
                    .lineLimit(1)
            }
            Spacer(minLength: BCSpace.x1)
            Button {
                model.toggleFavorite(address: device.address)
            } label: {
                Image(systemName: device.isFavorite ? "star.fill" : "star")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(
                        device.isFavorite
                            ? selectedStarColor
                            : (isSelected ? selectedTextColor : BCColor.secondaryText)
                    )
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help(device.isFavorite ? "取消收藏" : "收藏")
        }
        .frame(minHeight: BCMetrics.deviceRow - 6)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            model.selectedDeviceAddress = device.address
            model.connectSelected()
        }
    }

    private var statusSymbol: String {
        guard let session = model.activeSession,
              session.deviceAddress == device.address else {
            return "circle"
        }
        return session.connectionState.symbolName
    }

    private var isSelected: Bool {
        model.selectedDeviceAddress == device.address
    }

    private var selectedTextColor: Color {
        Color(nsColor: .alternateSelectedControlTextColor)
    }

    private var selectedStarColor: Color {
        isSelected ? selectedTextColor : .yellow
    }

    private var statusColor: Color {
        guard let session = model.activeSession,
              session.deviceAddress == device.address else {
            return BCColor.secondaryText
        }
        switch session.connectionState {
        case .connected: return .green
        case .failed: return .red
        case .resolvingSDP, .openingRFCOMM: return .orange
        default: return BCColor.secondaryText
        }
    }
}

private struct PeerRow: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var browser: BluetoothBrowser
    let peer: BluetoothPeer
    let isSaved: Bool
    @State private var isHovered = false

    init(peer: BluetoothPeer, isSaved: Bool, browser: BluetoothBrowser) {
        self.peer = peer
        self.isSaved = isSaved
        self.browser = browser
    }

    var body: some View {
        HStack(spacing: BCSpace.x2) {
            Image(systemName: peer.isPaired ? "link.circle.fill" : "wave.3.right")
                .font(.system(size: 12, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(
                    isSelected
                        ? selectedTextColor
                        : (peer.isPaired ? .green : BCColor.secondaryText)
                )
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(peer.name)
                    .font(BCFont.primaryMedium)
                    .foregroundStyle(isSelected ? selectedTextColor : BCColor.primaryText)
                    .lineLimit(1)
                Text(peer.address)
                    .font(BCFont.monospacedMetadata)
                    .foregroundStyle(
                        isSelected
                            ? selectedTextColor.opacity(0.82)
                            : BCColor.secondaryText
                    )
                    .lineLimit(1)
            }
            Spacer(minLength: BCSpace.x1)
            if !isSaved {
                Button {
                    model.remember(peer: peer)
                } label: {
                    Image(systemName: "plus.circle")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .foregroundStyle(isSelected ? selectedTextColor : BCColor.secondaryText)
                .opacity(isHovered ? 1 : 0.35)
                .help("保存到设备列表")
            }
            if !peer.isPaired {
                Button {
                    browser.pair(address: peer.address)
                } label: {
                    Image(systemName: "key")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .foregroundStyle(isSelected ? selectedTextColor : BCColor.secondaryText)
                .opacity(isHovered ? 1 : 0.35)
                .help("发起配对")
            }
            Button {
                model.selectedDeviceAddress = peer.address
                model.connect(peer: peer)
            } label: {
                Image(systemName: "link")
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .foregroundStyle(
                isSelected
                    ? selectedTextColor
                    : (isHovered ? Color.accentColor : BCColor.secondaryText)
            )
            .help("建立 SPP 连接")
        }
        .frame(minHeight: BCMetrics.peerRow - 6)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .contextMenu {
            Button(peer.isPaired ? "重新配对" : "配对") {
                browser.pair(address: peer.address)
            }
            Button("保存到设备列表") {
                model.remember(peer: peer)
            }
            .disabled(isSaved)
        }
    }

    private var isSelected: Bool {
        model.selectedDeviceAddress == peer.address
    }

    private var selectedTextColor: Color {
        Color(nsColor: .alternateSelectedControlTextColor)
    }
}
