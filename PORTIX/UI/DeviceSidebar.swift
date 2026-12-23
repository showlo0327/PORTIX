import AppKit
import SwiftUI

struct DeviceSidebar: View {
    @EnvironmentObject private var model: AppModel
    @State private var deviceEditor: DeviceEditorContext?

    var body: some View {
        VStack(spacing: 0) {
            brandHeader
            Divider()

            List(selection: $model.selectedDeviceAddress) {
                commonDevicesSection
            }
            .listStyle(.sidebar)
        }
        .sheet(item: $deviceEditor) { context in
            DeviceEditorView(context: context)
                .environmentObject(model)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                AddConnectionToolbarButton()
                    .environmentObject(model)
            }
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

    private var commonDevicesSection: some View {
        Section {
            if sortedFavoriteDevices.isEmpty {
                Text("暂无常用设备。点击左上角“+”连接蓝牙适配器。")
                    .font(BCFont.caption)
                    .foregroundStyle(BCColor.secondaryText)
                    .padding(.vertical, 6)
            } else {
                deviceList(sortedFavoriteDevices)
            }
        } header: {
            BCSectionHeader(title: "常用设备", systemImage: "star.fill")
                .textCase(nil)
        }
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

    private var sortedFavoriteDevices: [DeviceRecord] {
        model.favoriteDevices.sorted(by: recencySort)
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
            .help(device.isFavorite ? "移出常用设备" : "加入常用设备")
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
