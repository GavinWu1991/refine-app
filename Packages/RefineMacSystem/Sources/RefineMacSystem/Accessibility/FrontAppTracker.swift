import AppKit
import RefineCore

@MainActor
public final class FrontAppTracker {
    public private(set) var lastExternalPID: pid_t?

    public init() {
        remember(NSWorkspace.shared.frontmostApplication)
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(applicationActivated(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
    }

    public var refineIsFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == AppIdentity.bundleIdentifier
    }

    @objc
    private func applicationActivated(_ notification: Notification) {
        let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        remember(application)
    }

    private func remember(_ application: NSRunningApplication?) {
        guard let application, application.bundleIdentifier != AppIdentity.bundleIdentifier else { return }
        lastExternalPID = application.processIdentifier
    }
}
