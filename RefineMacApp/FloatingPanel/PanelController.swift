import AppKit
import SwiftUI
import RefineCore
import RefineMacSystem

@MainActor
final class PanelController {
    let model: PolishPanelModel
    private let panel: FloatingPanel
    private let capture: TextCaptureService
    private var escapeMonitor: Any?

    init(model: PolishPanelModel, capture: TextCaptureService = TextCaptureService()) {
        self.model = model
        self.capture = capture
        panel = FloatingPanel()
        escapeMonitor = nil
        let controller = self
        panel.contentView = NSHostingView(rootView: PolishPanelView(
            model: model,
            onRecapture: { controller.recaptureFromView() },
            onNeedsKeyWindow: { controller.makeKeyForCancel() }
        ))
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak panel, weak model] event in
            guard event.keyCode == 53, panel?.isVisible == true else { return event }
            Task { @MainActor in
                model?.cancel()
            }
            return nil
        }
    }

    func recapture() async {
        let selection = await capture.captureSelection()
        show(selection)
    }

    private func recaptureFromView() {
        Task { await recapture() }
    }

    private func makeKeyForCancel() {
        panel.becomesKeyOnlyIfNeeded = false
        panel.makeKey()
    }

    private func show(_ selection: CapturedSelection) {
        model.apply(selection)
        if let frame = selection.frame {
            panel.place(near: frame)
        } else {
            panel.center()
        }
        if selection.isDraft {
            panel.becomesKeyOnlyIfNeeded = false
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.becomesKeyOnlyIfNeeded = true
            panel.orderFrontRegardless()
        }
    }
}
