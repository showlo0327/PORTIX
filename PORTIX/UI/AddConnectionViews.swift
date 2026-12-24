import SwiftUI

struct AddConnectionToolbarButton: View {
    @EnvironmentObject private var model: AppModel
    @State private var showsPopover = false
    @State private var pendingAction: PendingAction?

    private enum PendingAction {
        case bluetooth
        case remote
    }

    var body: some View {
        Button {
            showsPopover.toggle()
        } label: {
            Image(systemName: "plus")
        }
        .help("添加连接")
        .accessibilityLabel("添加连接")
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
        Menu {
            Button(logger.isLogging ? "关闭会话日志" : "开启会话日志") {
                model.toggleLoggingForActiveSession()
            }
            Button("会话日志设置") {
                model.isLogSettingsPresented = true
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: logger.isLogging ? "record.circle.fill" : "record.circle")
                    .symbolRenderingMode(.hierarchical)
                Text("会话日志")
                if logger.isLogging {
                    Circle()
                        .fill(logger.isPaused ? Color.orange : Color.red)
                        .frame(width: 6, height: 6)
                }
            }
            .font(BCFont.status)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(logger.isLogging ? "会话日志正在记录" : "开启会话日志或打开日志设置")
        .accessibilityLabel("会话日志")
    }
}

private struct AddConnectionPopover: View {
    let connectBluetooth: () -> Void
    let connectRemote: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("添加连接")
                .font(BCFont.status)
                .foregroundStyle(BCColor.secondaryText)
                .padding(.horizontal, BCSpace.x3)
                .padding(.top, BCSpace.x3)
                .padding(.bottom, BCSpace.x2)

            Divider()

            AddConnectionRow(
                systemImage: "wave.3.right.circle.fill",
                title: "连接蓝牙适配器",
                description: "选择 Bluetooth Classic SPP 串口适配器",
                action: connectBluetooth
            )

            AddConnectionRow(
                systemImage: "network",
                title: "添加网络设备",
                description: "添加 SSH 或 Telnet 主机",
                action: connectRemote
            )
        }
        .padding(.bottom, BCSpace.x1)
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
            HStack(spacing: BCSpace.x3) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24, height: 24)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(BCFont.primaryMedium)
                        .foregroundStyle(BCColor.primaryText)
                    Text(description)
                        .font(BCFont.caption)
                        .foregroundStyle(BCColor.secondaryText)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, BCSpace.x3)
            .padding(.vertical, BCSpace.x2)
            .background(
                isHovered ? BCColor.subtleHover : Color.clear,
                in: RoundedRectangle(cornerRadius: BCRadius.control)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, BCSpace.x1)
        .onHover { isHovered = $0 }
    }
}
