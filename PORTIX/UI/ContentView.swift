import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
            if #available(macOS 15.0, *) {
                appShell
                    .toolbar(removing: .title)
            } else {
                appShell
            }
        }
    }

    private var appShell: some View {
        NavigationSplitView {
            DeviceSidebar()
                .navigationSplitViewColumnWidth(
                    min: BCMetrics.sidebarMin,
                    ideal: BCMetrics.sidebarIdeal,
                    max: BCMetrics.sidebarMax
                )
        } detail: {
            detailView
                .frame(minWidth: 600, maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationSplitViewStyle(.balanced)
        .sheet(isPresented: $model.isLogSettingsPresented) {
            LogSettingsView()
                .environmentObject(model)
        }
        .sheet(isPresented: $model.isLogHistoryPresented) {
            LogHistoryView()
                .environmentObject(model)
        }
        .sheet(isPresented: $model.isRemoteConnectionPresented) {
            SSHHostEditorView(
                manager: model.sshHostManager,
                context: SSHHostEditorContext(mode: .add)
            )
        }
        .sheet(item: $model.sshOneTimePasswordPrompt) { prompt in
            SSHOneTimePasswordPromptView(prompt: prompt)
                .environmentObject(model)
        }
        .sheet(item: $model.sshHostKeyPrompt) { prompt in
            SSHHostKeyPromptView(prompt: prompt)
                .environmentObject(model)
        }
        .sheet(item: pairingBinding) { request in
            PairingPromptView(request: request, browser: model.browser)
        }
        .alert("PORTIX", isPresented: errorBinding) {
            Button("好", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    @ViewBuilder
    private var detailView: some View {
        if model.sidebarMode == .ssh {
            SSHHostDetailView(
                manager: model.sshHostManager,
                connect: { host in
                    model.requestSSHConnection(to: host)
                }
            )
        } else if let session = model.activeSession {
            TerminalWorkspaceView(session: session)
                .id(session.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle("PORTIX")
        } else {
            ContentUnavailableView(
                "没有终端",
                systemImage: "terminal",
                description: Text("点击左上角“+”选择连接方式。")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("PORTIX")
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )
    }

    private var pairingBinding: Binding<PairingRequest?> {
        Binding(
            get: { model.browser.pairingRequest },
            set: { newValue in
                if newValue == nil, model.browser.pairingRequest != nil {
                    model.browser.cancelPairing()
                }
            }
        )
    }
}
