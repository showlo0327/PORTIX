import SwiftUI

struct DeviceSidebar: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        UnifiedDeviceSidebarContent(
            model: model,
            sshManager: model.sshHostManager
        )
    }
}
