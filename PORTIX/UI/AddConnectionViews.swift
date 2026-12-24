import SwiftUI

struct AddConnectionButton: View {
    @EnvironmentObject private var model: AppModel
    @State private var showsPopover = false
    @State private var pendingAction: PendingAction?

    private enum PendingAction {
        case bluetooth
        case remote
    }

    var body: some View {
        PortixPrimaryButton(
            title: "添加连接",
            systemImage: "plus",
            isFullWidth: true,
            help: "添加连接"
        ) {
            showsPopover.toggle()
        }
        .popover(isPresented: $showsPopover, arrowEdge: .bottom) {
            AddConnectionPopover(
                connectBluetooth: {
                    pendingAction = .bluetooth
                    showsPopover = false
                },
                connectRemote: {
                    pendingAction = .remote
                    showsPopover = false
                }
            )
            .onDisappear {
                guard let action = pendingAction else { return }
                pendingAction = nil
                DispatchQueue.main.async {
                    switch action {
                    case .bluetooth:
                        // Let the AppKit popover finish closing before attaching
                        // IOBluetoothUI's native sheet to the main window.
                        model.connectBluetoothAdapter()
                    case .remote:
                        model.ensureUnifiedGroupsForSSH()
                        model.isRemoteConnectionPresented = true
                    }
                }
            }
        }
    }
}

struct SessionLogToolbarMenu: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var logger: SessionLogger

    init(session: TerminalSession) {
        self.logger = session.logger
    }

    var body: some View {
        PortixMenuButton(
            systemImage: logger.isLogging ? "record.circle.fill" : "record.circle",
            title: "会话日志",
            isActive: logger.isLogging,
            help: logger.isLogging ? "会话日志正在记录" : "开启会话日志或打开日志设置"
        ) {
            Button(logger.isLogging ? "关闭会话日志" : "开启会话日志") {
                model.toggleLoggingForActiveSession()
            }
            Button("会话日志设置") {
                model.isLogSettingsPresented = true
            }
        }
    }
}

private struct AddConnectionPopover: View {
    let connectBluetooth: () -> Void
    let connectRemote: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("添加连接")
                .font(PortixTypography.sectionHeader)
                .foregroundStyle(PortixColors.textSecondary)
                .padding(.horizontal, PortixSpacing.x3)
                .padding(.top, PortixSpacing.x3)
                .padding(.bottom, PortixSpacing.x2)

            PortixDivider()

            AddConnectionRow(
                systemImage: "wave.3.right.circle.fill",
                title: "连接蓝牙适配器",
                description: "选择 Bluetooth Classic SPP 串口适配器",
                action: connectBluetooth
            )

            AddConnectionRow(
                systemImage: "network",
                title: "添加网络设备",
                description: "添加 SSH 网络主机",
                action: connectRemote
            )
        }
        .padding(.bottom, PortixSpacing.x1)
        .frame(width: 320)
    }
}

private struct AddConnectionRow: View {
    let systemImage: String
    let title: String
    let description: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: PortixSpacing.x3) {
                Image(systemName: systemImage)
                    .font(.system(size: PortixIconSize.action, weight: .medium))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(PortixColors.accentForeground)
                    .frame(width: 30, height: 30)
                    .background(
                        PortixColors.activeBackground,
                        in: RoundedRectangle(
                            cornerRadius: PortixRadius.control,
                            style: .continuous
                        )
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(PortixTypography.primaryMedium)
                        .foregroundStyle(PortixColors.textPrimary)
                    Text(description)
                        .font(PortixTypography.caption)
                        .foregroundStyle(PortixColors.textSecondary)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, PortixSpacing.x2)
            .padding(.vertical, PortixSpacing.x2)
            .background(
                isHovered ? PortixColors.textPrimary.opacity(0.06) : Color.clear,
                in: RoundedRectangle(
                    cornerRadius: PortixRadius.control,
                    style: .continuous
                )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, PortixSpacing.x1)
        .onHover { isHovered = $0 }
    }
}
