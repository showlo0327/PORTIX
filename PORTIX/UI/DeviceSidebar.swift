import SwiftUI

struct DeviceSidebar: View {
    @EnvironmentObject private var model: AppModel
    @Binding var addConnectionMenuPresented: Bool

    var body: some View {
        UnifiedDeviceSidebarContent(
            model: model,
            sshManager: model.sshHostManager,
            addConnectionMenuPresented: $addConnectionMenuPresented
        )
    }
}
