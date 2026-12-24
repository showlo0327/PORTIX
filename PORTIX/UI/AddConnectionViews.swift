import SwiftUI

struct AddConnectionButton: View {
    @Binding var isPresented: Bool

    var body: some View {
        PortixPrimaryButton(
            title: "添加连接",
            systemImage: "plus",
            isFullWidth: true,
            help: "添加连接"
        ) {
            isPresented.toggle()
        }
    }
}

struct AddConnectionMenu: View {
    let connectBluetooth: () -> Void
    let connectRemote: () -> Void

    var body: some View {
        VStack(spacing: 2) {
            AddConnectionMenuRow(
                title: "蓝牙连接",
                description: "扫描并连接 SPP 串口适配器",
                action: connectBluetooth
            ) {
                BluetoothRunemark()
                    .stroke(
                        style: StrokeStyle(
                            lineWidth: 1.7,
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
                    .frame(width: 16, height: 16)
            }

            AddConnectionMenuRow(
                title: "远程连接",
                description: "SSH / Telnet 主机",
                action: connectRemote
            ) {
                TerminalPromptMark()
                    .stroke(
                        style: StrokeStyle(
                            lineWidth: 1.7,
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
                    .frame(width: 16, height: 16)
            }
        }
        .padding(6)
        .frame(height: 118)
        .background(
            PortixColors.surface,
            in: RoundedRectangle(
                cornerRadius: PortixRadius.popover,
                style: .continuous
            )
        )
        .overlay {
            RoundedRectangle(
                cornerRadius: PortixRadius.popover,
                style: .continuous
            )
            .strokeBorder(PortixColors.elevatedBorder, lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.24), radius: 18, x: 0, y: 8)
    }
}

private struct AddConnectionMenuRow<Icon: View>: View {
    let title: String
    let description: String
    let action: () -> Void
    @ViewBuilder let icon: () -> Icon

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                icon()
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
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(
                isHovered ? PortixColors.textPrimary.opacity(0.055) : Color.clear,
                in: RoundedRectangle(
                    cornerRadius: PortixRadius.control,
                    style: .continuous
                )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel("\(title)，\(description)")
    }
}

private struct BluetoothRunemark: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 16
        let sy = rect.height / 16

        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }

        var path = Path()
        path.move(to: point(7, 1))
        path.addLine(to: point(12, 5))
        path.addLine(to: point(4, 11))
        path.move(to: point(4, 5))
        path.addLine(to: point(12, 11))
        path.addLine(to: point(7, 15))
        path.addLine(to: point(7, 1))
        return path
    }
}

private struct TerminalPromptMark: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 16
        let sy = rect.height / 16

        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }

        var path = Path()
        path.move(to: point(2.5, 4))
        path.addLine(to: point(6.5, 8))
        path.addLine(to: point(2.5, 12))
        path.move(to: point(8, 12))
        path.addLine(to: point(13.5, 12))
        return path
    }
}

struct SessionLogToolbarMenu: View {
    @ObservedObject var logger: SessionLogger
    @Binding var isPresented: Bool

    init(session: TerminalSession, isPresented: Binding<Bool>) {
        self.logger = session.logger
        self._isPresented = isPresented
    }

    var body: some View {
        PortixToolbarButton(
            systemImage: logger.isLogging ? "record.circle.fill" : "record.circle",
            title: "会话日志",
            isActive: isPresented,
            help: logger.isLogging ? "会话日志正在记录" : "开启会话日志或打开日志设置"
        ) {
            isPresented.toggle()
        }
    }
}

struct SessionLogMenuContent: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var logger: SessionLogger
    let dismiss: () -> Void

    init(session: TerminalSession, dismiss: @escaping () -> Void) {
        self.logger = session.logger
        self.dismiss = dismiss
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if logger.isLogging && logger.isPaused {
                AppMoreMenuSectionTitle(title: "日志记录已暂停")
            }

            AppMoreMenuRow(
                title: logger.isLogging ? "关闭会话日志" : "开启会话日志",
                systemImage: logger.isLogging ? "stop.circle.fill" : "record.circle"
            ) {
                dismiss()
                model.toggleLoggingForActiveSession()
            }

            PortixDivider()
                .padding(.vertical, 4)

            AppMoreMenuRow(
                title: "会话日志设置…",
                systemImage: "gearshape"
            ) {
                dismiss()
                DispatchQueue.main.async {
                    model.isLogSettingsPresented = true
                }
            }
        }
        .padding(6)
        .background(
            PortixColors.surface,
            in: RoundedRectangle(
                cornerRadius: PortixRadius.popover,
                style: .continuous
            )
        )
        .overlay {
            RoundedRectangle(
                cornerRadius: PortixRadius.popover,
                style: .continuous
            )
            .strokeBorder(PortixColors.elevatedBorder, lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.24), radius: 18, x: 0, y: 8)
    }
}
