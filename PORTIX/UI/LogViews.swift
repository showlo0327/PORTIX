import AppKit
import SwiftUI

struct LogCenterView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: TerminalSession
    @ObservedObject var logger: SessionLogger

    init(session: TerminalSession) {
        self.session = session
        self.logger = session.logger
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: BCSpace.x4) {
                    deviceSection
                    formatSection
                    pathSection
                    if logger.currentFileURL != nil {
                        currentFileSection
                    }
                    if let lastError = logger.lastError {
                        Label(lastError, systemImage: "exclamationmark.triangle.fill")
                            .font(BCFont.status)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(BCSpace.x4)
            }
            Divider()
            actionBar
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: BCSpace.x2) {
            HStack(spacing: BCSpace.x2) {
                Label("会话日志", systemImage: "record.circle")
                    .font(BCFont.primaryMedium)
                Spacer()
                statusBadge
            }
            Text("在 RFCOMM 原始数据层记录 RX/TX，不依赖终端渲染。")
                .font(BCFont.caption)
                .foregroundStyle(BCColor.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(BCSpace.x4)
    }

    private var deviceSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            sectionTitle("设备")
            let identity = session.currentLogIdentity()
            Text(identity.name)
                .font(BCFont.primaryMedium)
            Text(identity.address)
                .font(BCFont.monospacedMetadata)
                .foregroundStyle(BCColor.secondaryText)
        }
    }

    private var formatSection: some View {
        VStack(alignment: .leading, spacing: BCSpace.x2) {
            sectionTitle("格式")
            Picker("格式", selection: $model.logFormat) {
                ForEach(LogFormat.allCases) { format in
                    Text(format.rawValue).tag(format)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .disabled(logger.isLogging)
            Text(model.logFormat.explanation)
                .font(BCFont.caption)
                .foregroundStyle(BCColor.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var pathSection: some View {
        VStack(alignment: .leading, spacing: BCSpace.x2) {
            sectionTitle("保存位置")
            Text(model.logFolderURL.path)
                .font(BCFont.monospacedMetadata)
                .foregroundStyle(BCColor.secondaryText)
                .textSelection(.enabled)
                .lineLimit(3)
                .truncationMode(.middle)
            HStack(spacing: BCSpace.x2) {
                Button("选择文件夹…") {
                    model.chooseLogFolder()
                }
                .disabled(logger.isLogging)
                Button("恢复默认") {
                    model.resetLogFolderToDefault()
                }
                .disabled(logger.isLogging)
            }
            .controlSize(.small)
        }
    }

    private var currentFileSection: some View {
        VStack(alignment: .leading, spacing: BCSpace.x2) {
            sectionTitle("当前文件")
            if let currentFileURL = logger.currentFileURL {
                Text(currentFileURL.lastPathComponent)
                    .font(BCFont.primaryMedium)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(currentFileURL.path)
                    .font(BCFont.monospacedMetadata)
                    .foregroundStyle(BCColor.secondaryText)
                    .textSelection(.enabled)
                    .lineLimit(3)
                    .truncationMode(.middle)
                HStack {
                    Text("\(logger.writtenBytes) B · \(logger.recordCount) 条")
                        .font(BCFont.monospacedCounter)
                        .foregroundStyle(BCColor.secondaryText)
                    Spacer()
                    Button("在 Finder 中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([currentFileURL])
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(BCSpace.x3)
        .background(BCColor.control, in: RoundedRectangle(cornerRadius: BCRadius.panel))
        .overlay {
            RoundedRectangle(cornerRadius: BCRadius.panel)
                .strokeBorder(BCColor.separator.opacity(0.55), lineWidth: 0.5)
        }
    }

    private var actionBar: some View {
        HStack(spacing: BCSpace.x2) {
            if logger.isLogging {
                Button {
                    logger.togglePause()
                } label: {
                    Label(
                        logger.isPaused ? "继续记录" : "暂停记录",
                        systemImage: logger.isPaused ? "play.fill" : "pause.fill"
                    )
                }
                .controlSize(.small)
            }
            Spacer()
            Button(logger.isLogging ? "停止日志" : "开始日志") {
                model.toggleLoggingForActiveSession()
            }
            .buttonStyle(.borderedProminent)
            .tint(logger.isLogging ? .red : .accentColor)
            .controlSize(.regular)
        }
        .padding(.horizontal, BCSpace.x4)
        .padding(.vertical, BCSpace.x3)
    }

    private var statusBadge: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(logger.isLogging ? (logger.isPaused ? Color.orange : Color.red) : BCColor.secondaryText)
                .frame(width: 6, height: 6)
            Text(logger.isLogging ? (logger.isPaused ? "已暂停" : "记录中") : "未记录")
                .font(BCFont.caption)
                .foregroundStyle(BCColor.secondaryText)
        }
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(BCColor.control, in: Capsule())
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(BCFont.sectionHeader)
            .foregroundStyle(BCColor.secondaryText)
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
