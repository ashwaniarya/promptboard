import AppKit
import PromptBoardKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var libraryStore: LibraryStore!
    private var appState: AppState!
    private var overlayController: OverlayController!
    private var statusItemController: StatusItemController!
    private var hotKeyManager: HotKeyManager!
    private var quickInsertController: QuickInsertController!
    private var runAlertNotifier: RunAlertNotifier?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        MainMenu.install()

        let dataDirectoryURL = ProcessInfo.processInfo.environment["PROMPTBOARD_DATA_DIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? LibraryStore.defaultDirectoryURL
        libraryStore = LibraryStore(directoryURL: dataDirectoryURL, syncTargets: .systemDefault())
        libraryStore.startWatchingForExternalChanges()
        appState = AppState(store: libraryStore)
        overlayController = OverlayController(appState: appState)
        let runStore = RunStore(library: LibraryRepository(directoryURL: dataDirectoryURL, syncTargets: .systemDefault()))
        if LiveRunsFlag.isEnabled { runStore.startWatching() }
        quickInsertController = QuickInsertController(store: libraryStore, runStore: runStore)

        statusItemController = StatusItemController(
            onOpen: { [weak self] in
                self?.overlayController.show()
            },
            onNewPrompt: { [weak self] in
                self?.overlayController.show()
                self?.appState.beginCreating()
            }
        )

        if LiveRunsFlag.isEnabled {
            let notifier = RunAlertNotifier()
            runAlertNotifier = notifier
            statusItemController.setAlertCount(RunPresentation.alertCount(in: runStore.runs))
            runStore.onReload = { [weak self] runs, alerts in
                self?.statusItemController.setAlertCount(RunPresentation.alertCount(in: runs))
                notifier.post(alerts)
            }
        }

        hotKeyManager = HotKeyManager()
        hotKeyManager.register(
            keyCode: Constants.hotKeyKeyCode, modifiers: Constants.hotKeyModifiers, id: 1
        ) { [weak self] in
            self?.overlayController.toggle()
        }
        hotKeyManager.register(
            keyCode: Constants.quickInsertKeyCode, modifiers: Constants.quickInsertModifiers, id: 2
        ) { [weak self] in
            self?.quickInsertController.trigger()
        }

        DebugHooks.install(
            overlayController: overlayController, appState: appState, quickInsertController: quickInsertController
        )

        if ProcessInfo.processInfo.environment["PROMPTBOARD_SHOW_ON_LAUNCH"] == "1" {
            overlayController.show()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeyManager?.teardown()
    }
}
