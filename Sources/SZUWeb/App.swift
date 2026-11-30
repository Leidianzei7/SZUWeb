import AppKit
import SwiftUI
import SZUWebCore
import UserNotifications

struct SZUWebApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuPanel()
                .environmentObject(model)
        } label: {
            Image(nsImage: MenuBarIcon.image(for: model.phase))
                .accessibilityLabel("SZUWeb：\(model.phase.title)")
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // 已有实例在运行（例如从不同路径启动）：通知它打开主窗口后退出。
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: AppPaths.bundleID)
            .filter { $0.processIdentifier != getpid() }
        if let other = others.first {
            DistributedNotificationCenter.default().postNotificationName(
                Self.showWindowNotification, object: nil, userInfo: nil, deliverImmediately: true)
            other.activate()
            NSApp.terminate(nil)
            return
        }
        NSApp.setActivationPolicy(.accessory)
        UNUserNotificationCenter.current().delegate = Notifier.shared
        DistributedNotificationCenter.default().addObserver(
            forName: Self.showWindowNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in MainWindowController.shared.show() }
        }
        Task { @MainActor in AppModel.shared.start() }
    }

    /// 菜单栏应用（LSUIElement）收不到 applicationShouldHandleReopen，
    /// 直接接管系统的“重新打开”Apple 事件：在 Finder / 启动台再次打开应用时显示主窗口。
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleReopen(_:withReply:)),
            forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEReopenApplication))
    }

    @objc private func handleReopen(_ event: NSAppleEventDescriptor, withReply reply: NSAppleEventDescriptor) {
        Task { @MainActor in MainWindowController.shared.show() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Task { @MainActor in MainWindowController.shared.show() }
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    static let showWindowNotification = Notification.Name("com.szuweb.SZUWeb.showWindow")
}

/// 主窗口：使用 AppKit 管理，避免登录启动时自动弹出；打开时显示 Dock 图标，关闭后回到纯菜单栏模式。
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    static let shared = MainWindowController()
    private var window: NSWindow?

    func show(page: Page? = nil) {
        let model = AppModel.shared
        if let page { model.page = page }
        model.refreshSystemState()
        model.reloadLogs()
        closeMenuBarPanel()

        if window == nil {
            // 先配置窗口，再挂载分栏。这样系统的侧栏工具栏在每个页面都会保留。
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 560),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "SZUWeb"
            window.titlebarAppearsTransparent = false
            window.toolbarStyle = .unified
            let hosting = NSHostingController(rootView: MainView().environmentObject(model)
                .frame(minWidth: 720, minHeight: 480))
            hosting.sizingOptions = [.minSize]
            window.contentViewController = hosting
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.setFrameAutosaveName("SZUWebMainWindow")
            if !window.setFrameUsingName("SZUWebMainWindow") { window.center() }
            self.window = window
        }
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        // 延迟切换，避免窗口关闭动画期间 Dock 图标闪烁。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            if !(self.window?.isVisible ?? false) {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    func closeMenuBarPanel() {
        for w in NSApp.windows where w.className.contains("MenuBarExtra") && w.isVisible {
            w.orderOut(nil)
        }
    }
}

/// 系统通知。
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    static func requestAuthorization(_ completion: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            completion(granted)
        }
    }

    static func checkAuthorization(_ completion: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            completion(settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
                       || settings.authorizationStatus == .notDetermined)
        }
    }

    static func post(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = nil
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { @MainActor in MainWindowController.shared.show(page: .overview) }
        completionHandler()
    }
}
