import AppKit
import SwiftUI

struct LogSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var selectedFolderURL: URL?
    @State private var saveError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: PortixSpacing.x3) {
                Image(systemName: "record.circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(PortixColors.accentForeground)
                    .frame(width: 38, height: 38)
                    .background(
                        PortixColors.activeBackground,
                        in: RoundedRectangle(
                            cornerRadius: PortixRadius.control,
                            style: .continuous
                        )
                    )
                VStack(alignment: .leading, spacing: 3) {
                    Text("会话日志设置")
                        .font(PortixTypography.sheetTitle)
                        .foregroundStyle(PortixColors.textPrimary)
                    Text("设置会话日志的保存位置")
                        .font(PortixTypography.caption)
                        .foregroundStyle(PortixColors.textSecondary)
                }
            }

            PortixDivider()

            pathSection

            Text("默认文件名：设备名称_年月日_时分秒.log")
                .font(PortixTypography.caption)
                .foregroundStyle(PortixColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if let saveError {
                Label(saveError, systemImage: "exclamationmark.triangle.fill")
                    .font(PortixTypography.caption)
                    .foregroundStyle(PortixColors.errorForeground)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            HStack(spacing: PortixSpacing.x2) {
                Spacer()
                PortixLogSecondaryButton(title: "取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                PortixPrimaryButton(
                    title: "确定",
                    systemImage: "checkmark"
                ) {
                    save()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520, height: 330, alignment: .topLeading)
        .background(PortixColors.canvas)
        .onAppear {
            selectedFolderURL = model.logFolderURL
        }
    }

    private var pathSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("保存位置")
            Text(currentFolderURL.path)
                .font(PortixTypography.monospacedMetadata)
                .foregroundStyle(PortixColors.textSecondary)
                .textSelection(.enabled)
                .lineLimit(3)
                .truncationMode(.middle)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    PortixColors.surface,
                    in: RoundedRectangle(
                        cornerRadius: PortixRadius.control,
                        style: .continuous
                    )
                )
                .overlay {
                    RoundedRectangle(
                        cornerRadius: PortixRadius.control,
                        style: .continuous
                    )
                    .strokeBorder(PortixColors.border, lineWidth: 1)
                }
            HStack(spacing: PortixSpacing.x2) {
                PortixToolbarButton(
                    systemImage: "folder",
                    title: "选择文件夹…"
                ) {
                    if let selected = model.pickLogFolder(startingAt: currentFolderURL) {
                        selectedFolderURL = selected
                        saveError = nil
                    }
                }
                PortixToolbarButton(
                    systemImage: "arrow.counterclockwise",
                    title: "恢复默认"
                ) {
                    selectedFolderURL = model.defaultLogFolderURL
                    saveError = nil
                }
            }
        }
    }

    private var currentFolderURL: URL {
        selectedFolderURL ?? model.logFolderURL
    }

    private func save() {
        do {
            try model.applyLogFolder(currentFolderURL)
            dismiss()
        } catch {
            saveError = "无法保存日志位置：\(error.localizedDescription)"
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(PortixTypography.sectionHeader)
            .foregroundStyle(PortixColors.textSecondary)
    }
}

private struct PortixLogSecondaryButton: View {
    let title: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(PortixTypography.primaryButton)
                .foregroundStyle(PortixColors.textPrimary)
                .padding(.horizontal, 14)
                .frame(height: PortixMetrics.primaryButtonHeight)
                .background(
                    isHovered
                        ? PortixColors.textPrimary.opacity(0.07)
                        : PortixColors.surface,
                    in: RoundedRectangle(
                        cornerRadius: PortixRadius.control,
                        style: .continuous
                    )
                )
                .overlay {
                    RoundedRectangle(
                        cornerRadius: PortixRadius.control,
                        style: .continuous
                    )
                    .strokeBorder(PortixColors.border, lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

struct LogHistoryView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: Int64?
    @State private var preview = "选择左侧日志查看内容。"
    @State private var previewError: String?

    var body: some View {
        VStack(spacing: 0) {
            header
            PortixDivider()

            if model.logHistory.isEmpty {
                LogHistoryEmptyState(
                    title: "还没有历史日志",
                    systemImage: "doc.text.magnifyingglass",
                    description: "开始一次会话日志后，文件会记录在这里。"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    historyList
                        .frame(minWidth: 250, idealWidth: 280)
                    previewPane
                        .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(minHeight: 420)
            }
        }
        .frame(
            minWidth: 760,
            idealWidth: 900,
            maxWidth: .infinity,
            minHeight: 500,
            idealHeight: 580,
            maxHeight: .infinity
        )
        .background(PortixColors.canvas)
        .onAppear {
            model.refreshLogHistory()
        }
    }

    private var header: some View {
        HStack(spacing: PortixSpacing.x3) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 17, weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(PortixColors.accentForeground)
                .frame(width: 36, height: 36)
                .background(
                    PortixColors.activeBackground,
                    in: RoundedRectangle(
                        cornerRadius: PortixRadius.control,
                        style: .continuous
                    )
                )

            VStack(alignment: .leading, spacing: 2) {
                Text("历史日志")
                    .font(PortixTypography.sheetTitle)
                    .foregroundStyle(PortixColors.textPrimary)
                Text(
                    model.logHistory.isEmpty
                        ? "查看由 PORTIX 保存的会话记录"
                        : "共 \(model.logHistory.count) 条会话日志"
                )
                .font(PortixTypography.caption)
                .foregroundStyle(PortixColors.textSecondary)
            }

            Spacer()

            PortixToolbarButton(
                systemImage: "arrow.clockwise",
                title: "刷新",
                help: "重新读取历史日志"
            ) {
                model.refreshLogHistory()
            }

            PortixToolbarButton(
                systemImage: "xmark",
                title: nil,
                help: "关闭历史日志"
            ) {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, PortixSpacing.x4)
        .frame(height: 64)
        .background(PortixColors.chrome)
    }

    private var historyList: some View {
        ScrollView {
            LazyVStack(spacing: 3) {
                ForEach(model.logHistory) { entry in
                    LogHistoryEntryRow(
                        entry: entry,
                        isSelected: selectedID == entry.id,
                        isMissing: !FileManager.default.fileExists(atPath: entry.path)
                    ) {
                        select(entry)
                    }
                }
            }
            .padding(PortixSpacing.x2)
        }
        .background(PortixColors.chrome)
    }

    private var previewPane: some View {
        Group {
            if let entry = selectedEntry {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: PortixSpacing.x2) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 14, weight: .medium))
                            .symbolRenderingMode(.monochrome)
                            .foregroundStyle(PortixColors.accentForeground)
                            .frame(width: 30, height: 30)
                            .background(
                                PortixColors.activeBackground,
                                in: RoundedRectangle(
                                    cornerRadius: PortixRadius.toolbarButton,
                                    style: .continuous
                                )
                            )

                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.url.lastPathComponent)
                                .font(PortixTypography.primaryMedium)
                                .foregroundStyle(PortixColors.textPrimary)
                                .lineLimit(1)
                            Text(entry.path)
                                .font(PortixTypography.monospacedMetadata)
                                .foregroundStyle(PortixColors.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer()

                        PortixToolbarButton(
                            systemImage: "arrow.up.forward.app",
                            title: "打开",
                            help: "使用默认应用打开日志"
                        ) {
                            NSWorkspace.shared.open(entry.url)
                        }

                        PortixToolbarButton(
                            systemImage: "folder",
                            title: "显示",
                            help: "在访达中显示日志"
                        ) {
                            NSWorkspace.shared.activateFileViewerSelecting([entry.url])
                        }
                    }
                    .padding(.horizontal, PortixSpacing.x3)
                    .frame(height: 52)
                    .background(PortixColors.chrome)
                    PortixDivider()

                    ScrollView {
                        Text(previewError ?? preview)
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(
                                previewError == nil
                                    ? PortixColors.textPrimary
                                    : PortixColors.errorForeground
                            )
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .padding(PortixSpacing.x4)
                    }
                    .background(PortixColors.canvas)
                }
            } else {
                VStack(spacing: PortixSpacing.x2) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 22, weight: .medium))
                        .symbolRenderingMode(.monochrome)
                        .foregroundStyle(PortixColors.textSecondary)
                    Text("选择左侧日志查看内容")
                        .font(PortixTypography.primaryMedium)
                        .foregroundStyle(PortixColors.textPrimary)
                    Text("预览会读取文件前 512 KB 的内容。")
                        .font(PortixTypography.caption)
                        .foregroundStyle(PortixColors.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(PortixColors.canvas)
    }

    private var selectedEntry: LogHistoryEntry? {
        guard let selectedID else { return nil }
        return model.logHistory.first(where: { $0.id == selectedID })
    }

    private func select(_ entry: LogHistoryEntry) {
        selectedID = entry.id
        previewError = nil
        guard FileManager.default.fileExists(atPath: entry.path) else {
            preview = ""
            previewError = "文件不存在：\(entry.path)"
            return
        }
        do {
            let handle = try FileHandle(forReadingFrom: entry.url)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: 512 * 1024) ?? Data()
            let suffix = data.count == 512 * 1024 ? "\n\n… 仅预览前 512 KB，请“打开”查看完整日志。" : ""
            preview = String(decoding: data, as: UTF8.self) + suffix
        } catch {
            preview = ""
            previewError = "无法读取日志：\(error.localizedDescription)"
        }
    }
}

private struct LogHistoryEntryRow: View {
    let entry: LogHistoryEntry
    let isSelected: Bool
    let isMissing: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: PortixSpacing.x2) {
                Image(systemName: isMissing ? "exclamationmark.triangle.fill" : "doc.text")
                    .font(.system(size: 13, weight: .medium))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(
                        isMissing
                            ? PortixColors.warning
                            : (isSelected
                                ? PortixColors.accentForeground
                                : PortixColors.textSecondary)
                    )
                    .frame(width: 18)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(entry.deviceName)
                            .font(PortixTypography.primaryMedium)
                            .foregroundStyle(PortixColors.textPrimary)
                            .lineLimit(1)
                        if isMissing {
                            Text("文件缺失")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(PortixColors.warning)
                        }
                    }

                    Text(entry.startedAt.formatted(date: .abbreviated, time: .standard))
                        .font(PortixTypography.caption)
                        .foregroundStyle(PortixColors.textSecondary)

                    Text(entry.url.lastPathComponent)
                        .font(PortixTypography.monospacedMetadata)
                        .foregroundStyle(PortixColors.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, PortixSpacing.x3)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected
                    ? PortixColors.activeBackground
                    : (isHovered ? PortixColors.textPrimary.opacity(0.05) : Color.clear),
                in: RoundedRectangle(
                    cornerRadius: PortixRadius.control,
                    style: .continuous
                )
            )
            .overlay {
                if isSelected {
                    RoundedRectangle(
                        cornerRadius: PortixRadius.control,
                        style: .continuous
                    )
                    .strokeBorder(
                        PortixColors.accentForeground.opacity(0.34),
                        lineWidth: 1
                    )
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(isMissing ? "文件已被移动或删除" : entry.path)
        .accessibilityLabel(
            "\(entry.deviceName)，\(entry.startedAt.formatted(date: .abbreviated, time: .standard))"
        )
        .accessibilityValue(isSelected ? "已选择" : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct LogHistoryEmptyState: View {
    let title: String
    let systemImage: String
    let description: String

    var body: some View {
        VStack(spacing: PortixSpacing.x3) {
            Image(systemName: systemImage)
                .font(.system(size: 28, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(PortixColors.textSecondary)
                .frame(width: 56, height: 56)
                .background(
                    PortixColors.surface,
                    in: RoundedRectangle(
                        cornerRadius: 12,
                        style: .continuous
                    )
                )
                .overlay {
                    RoundedRectangle(
                        cornerRadius: 12,
                        style: .continuous
                    )
                    .strokeBorder(PortixColors.border, lineWidth: 1)
                }

            Text(title)
                .font(PortixTypography.primaryMedium)
                .foregroundStyle(PortixColors.textPrimary)
            Text(description)
                .font(PortixTypography.caption)
                .foregroundStyle(PortixColors.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(PortixSpacing.x6)
    }
}
