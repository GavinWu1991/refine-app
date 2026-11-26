import AppKit
import SwiftUI
import RefineCore
import RefineMacSystem

@MainActor
final class PanelController {
    let model: PolishPanelModel
    private let panel: FloatingPanel
    private let capture: TextCaptureService
    private let tracker = FrontAppTracker()
    private let dismissMonitor: PanelDismissMonitor
    private var isCapturing = false

    init(
        model: PolishPanelModel,
        capture: TextCaptureService = TextCaptureService(),
        onOpenSettings: @escaping () -> Void
    ) {
        self.model = model
        self.capture = capture
        let panel = FloatingPanel()
        self.panel = panel
        let monitor = PanelDismissMonitor(panel: panel)
        dismissMonitor = monitor
        let controller = UnownedBox(panel: panel, monitor: monitor, model: model)
        monitor.onDismiss = {
            controller.dismiss()
        }
        monitor.onAdopt = { index in
            controller.adopt(index)
        }
        model.onFinished = {
            controller.dismiss()
        }
        panel.embed(PolishPanelView(
            model: model,
            onRecapture: { controller.recapture() },
            onClose: { controller.dismiss() },
            onNeedsKeyWindow: { controller.makeKey() },
            onOpenSettings: onOpenSettings
        ))
        controller.owner = self
    }

    func recapture() async {
        guard !isCapturing else { return }
        isCapturing = true
        defer { isCapturing = false }
        // Cancel any in-flight streams or adoption immediately before capturing the new selection.
        model.cancelAndDismiss()
        let target = tracker.refineIsFrontmost ? tracker.lastExternalPID : nil
        let selection = await capture.captureSelection(targeting: target)
        show(selection)
    }

    private func show(_ selection: CapturedSelection) {
        // `apply` cancels the previous session and any adoption still in flight.
        model.apply(selection)
        if let frame = selection.frame {
            panel.place(near: frame)
        } else {
            panel.placeNearPointer()
        }
        if selection.isDraft {
            panel.becomesKeyOnlyIfNeeded = false
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.becomesKeyOnlyIfNeeded = true
            panel.orderFrontRegardless()
        }
        dismissMonitor.setEnabled(true)
    }
}

/// Holds the panel callbacks without capturing `PanelController` before initialization finishes.
@MainActor
private final class UnownedBox {
    weak var owner: PanelController?
    private let panel: FloatingPanel
    private let monitor: PanelDismissMonitor
    private let model: PolishPanelModel

    init(panel: FloatingPanel, monitor: PanelDismissMonitor, model: PolishPanelModel) {
        self.panel = panel
        self.monitor = monitor
        self.model = model
    }

    /// Esc, the close button, and a successful adoption all end here. The session is cancelled first,
    /// so nothing is written after the panel hides.
    func dismiss() {
        model.cancelAndDismiss()
        panel.orderOut(nil)
        monitor.setEnabled(false)
    }

    func adopt(_ index: Int) {
        let tones = TonePreset.allCases
        guard tones.indices.contains(index) else { return }
        model.adopt(tones[index])
    }

    func recapture() {
        Task { await owner?.recapture() }
    }

    func makeKey() {
        panel.becomesKeyOnlyIfNeeded = false
        panel.makeKey()
    }
}
