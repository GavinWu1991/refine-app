import AppKit
import SwiftUI

@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private let model: OnboardingWizardModel
    private var host: FrostedWindowHost?

    init(model: OnboardingWizardModel) {
        self.model = model
        super.init()
    }

    func show() {
        let host = ensureHost()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        host.applyAppearance()
        host.window.center()
        host.window.makeKeyAndOrderFront(nil)
        host.window.orderFrontRegardless()
        if model.currentStep == .accessibility {
            model.startPollingAccessibility()
        }
    }

    func close() {
        model.stopPollingAccessibility()
        host?.window.close()
    }

    private func ensureHost() -> FrostedWindowHost {
        if let host {
            host.applyAppearance()
            return host
        }
        let created = FrostedWindowHost(
            title: "欢迎使用 Refine",
            contentSize: NSSize(width: 560, height: 500),
            minSize: NSSize(width: 520, height: 460),
            delegate: self,
            rootView: OnboardingWizardView(model: model)
        )
        self.host = created
        return created
    }

    func windowWillClose(_ notification: Notification) {
        model.dismissForLater()
    }
}
