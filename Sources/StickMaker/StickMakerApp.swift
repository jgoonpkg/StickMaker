import SwiftUI

@main
struct StickMakerApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = StickModel()

    var body: some Scene {
        Window("StickMaker", id: "main") {
            ContentView(model: model)
                .onAppear { delegate.model = model }
        }
        .windowResizability(.contentSize)

        Settings { SettingsView() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: StickModel?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model?.isWorking == true else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "A stick is still being made"
        alert.informativeText = "If you quit now, the stick will be incomplete and won't be usable."
        alert.addButton(withTitle: "Keep Working")
        alert.addButton(withTitle: "Quit Anyway")
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
}
