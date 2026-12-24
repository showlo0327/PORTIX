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
            HStack(spacing: BCSpace.x2) {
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
            Divider()

            if model.logHistory.isEmpty {
                ContentUnavailableView(
                    "还没有历史日志",
                    systemImage: "doc.text.magnifyingglass",
                    description: Text("开始一次会话日志后，文件会记录在这里。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    historyList
                        .frame(minWidth: 240, idealWidth: 270)
                    previewPane
                        .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(minHeight: 430)
            }
        }
        .frame(
            minWidth: 720,
            idealWidth: 850,
            maxWidth: .infinity,
            minHeight: 480,
            idealHeight: 560,
            maxHeight: .infinity
        )
        .onAppear {
            model.refreshLogHistory()
        }
    }

    private var header: some View {
        HStack(spacing: BCSpace.x2) {
            Text("历史日志")
                .font(BCFont.sheetTitle)
            Spacer()
            Button("刷新") {
                model.refreshLogHistory()
            }
            Button("关闭") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, BCSpace.x4)
        .frame(minHeight: 46)
        .background(BCColor.window)
    }

    private var historyList: some View {
        List(model.logHistory, selection: $selectedID) { entry in
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(entry.deviceName)
                        .font(BCFont.primaryMedium)
                        .lineLimit(1)
                    if !FileManager.default.fileExists(atPath: entry.path) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .help("文件已被移动或删除")
                    }
                }
                Text(entry.startedAt.formatted(date: .abbreviated, time: .standard))
                    .font(BCFont.caption)
                    .foregroundStyle(BCColor.secondaryText)
                Text(entry.url.lastPathComponent)
                    .font(BCFont.monospacedMetadata)
                    .foregroundStyle(BCColor.secondaryText)
                    .lineLimit(1)
            }
            .padding(.vertical, 3)
            .tag(entry.id)
            .contentShape(Rectangle())
            .onTapGesture {
                select(entry)
            }
        }
    }

    private var previewPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let entry = selectedEntry {
                HStack(spacing: BCSpace.x2) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.url.lastPathComponent)
                            .font(BCFont.primaryMedium)
                            .lineLimit(1)
                        Text(entry.path)
                            .font(BCFont.monospacedMetadata)
                            .foregroundStyle(BCColor.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    Button("打开") {
                        NSWorkspace.shared.open(entry.url)
                    }
                    Button("显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([entry.url])
                    }
                }
                .padding(.horizontal, BCSpace.x3)
                .frame(minHeight: 48)
                .background(BCColor.control)
                Divider()
            }

            ScrollView {
                Text(previewError ?? preview)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(previewError == nil ? Color(nsColor: TerminalTheme.foreground) : Color.red)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(BCSpace.x4)
            }
            .background(Color(nsColor: TerminalTheme.background))
        }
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
