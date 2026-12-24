import AppKit
import SwiftUI

struct DeviceSidebar: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        UnifiedDeviceSidebarContent(
            model: model,
            sshManager: model.sshHostManager
        )
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                AddConnectionToolbarButton()
                    .environmentObject(model)
            }
        }
    }
}

private struct SSHDeleteConfirmation: Identifiable {
    enum Kind {
        case host(SSHHostRecord)
        case group(SSHHostGroupRecord)
    }

    let id = UUID()
    let kind: Kind

    init(host: SSHHostRecord) {
        kind = .host(host)
    }

    init(group: SSHHostGroupRecord) {
        kind = .group(group)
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
