import AppKit
import SwiftUI
import RefineCore
import RefineMacSystem

@MainActor
final class PanelController {
    let model: PolishPanelModel
    private let panel: FloatingPanel
    private let toastPanel = MicroToastPanel()
    private let capture: TextCaptureService
    private let tracker = FrontAppTracker()
    private let dismissMonitor: PanelDismissMonitor
    private var isCapturing = false
    private var connectionWarmup: PolishTransport.Warmup?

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
        let controller = UnownedBox(panel: panel, toastPanel: toastPanel, monitor: monitor, model: model)
        monitor.isDraftSession = {
            model.origin == .draft
        }
        monitor.maxStyleShortcutCount = {
            model.isExpanded ? min(8, model.orderedStyles.count) : min(8, model.visibleStyles.count)
        }
        monitor.onDismiss = {
            controller.dismiss()
        }
        monitor.onSelectTone = { index in
            model.selectStyle(atVisibleIndex: index)
        }
        monitor.onCycleTone = { backward in
            model.cycleStyle(backward: backward)
        }
        monitor.onPrimaryAction = {
            model.performPrimaryAction()
        }
        monitor.onSecondaryAction = {
            model.performSecondaryAction()
        }
        monitor.onDraftCommandReturn = {
            model.handleDraftCommandReturn()
        }
        monitor.onCycleDiffMode = {
            model.cycleDiffMode()
        }
        monitor.onToggleExpand = {
            model.toggleExpanded()
        }
        monitor.onForceRewrite = {
            model.forceRewriteSelected()
        }
        model.onAdoptedDismiss = { toast, anchor in
            controller.dismissWithToast(toast, at: anchor)
        }
        model.onLayoutChanged = { isExpanded in
            let visible = model.displayText(for: model.selectedTab)
            let hint = visible.isEmpty ? model.sourceDisplay.text : visible
            panel.configureLayout(isExpanded: isExpanded, anchor: nil, compactTextHint: hint)
        }
        model.onCompactContentChanged = { text, hasExtra in
            panel.updateCompactSize(for: text, hasExtraLine: hasExtra)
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

    func recapture(preferSyntaxFix: Bool = false) async {
        guard !isCapturing else { return }
        if panel.isVisible && model.hasNonEmptyDraft {
            return
        }
        isCapturing = true
        defer { isCapturing = false }
        // Cancel any in-flight streams or adoption immediately before capturing the new selection.
        model.cancelAndDismiss()
        cancelConnectionWarmup()
        if let baseURL = model.warmupBaseURL(preferSyntaxFix: preferSyntaxFix) {
            connectionWarmup = PolishTransport.warm(baseURL: baseURL)
        }
        let target = tracker.refineIsFrontmost ? tracker.lastExternalPID : nil
        let selection = await capture.captureSelection(targeting: target)
        show(selection, preferSyntaxFix: preferSyntaxFix)
    }

    func recaptureForTranslation() async {
        guard !isCapturing else { return }
        isCapturing = true
        defer { isCapturing = false }
        model.cancelAndDismiss()
        cancelConnectionWarmup()
        if let baseURL = model.warmupTranslationBaseURL() {
            connectionWarmup = PolishTransport.warm(baseURL: baseURL)
        }
        let target = tracker.refineIsFrontmost ? tracker.lastExternalPID : nil
        let selection = await capture.captureSelection(targeting: target)
        toastPanel.hideImmediately()
        let mouse = NSEvent.mouseLocation
        model.applyForTranslation(selection, pointerLocation: (Double(mouse.x), Double(mouse.y)))
        panel.configureLayout(
            isExpanded: true,
            anchor: model.anchor,
            compactTextHint: selection.isDraft ? nil : selection.text
        )
        panel.becomesKeyOnlyIfNeeded = !selection.isDraft
        panel.presentWithMotion(orderKey: selection.isDraft)
        dismissMonitor.setEnabled(true)
    }

    private func show(_ selection: CapturedSelection, preferSyntaxFix: Bool = false) {
        toastPanel.hideImmediately()
        let mouse = NSEvent.mouseLocation
        // `apply` cancels the previous session and any adoption still in flight.
        model.apply(selection, pointerLocation: (Double(mouse.x), Double(mouse.y)), preferSyntaxFix: preferSyntaxFix)
        panel.configureLayout(
            isExpanded: model.isExpanded,
            anchor: model.anchor,
            compactTextHint: selection.isDraft ? nil : selection.text
        )
        panel.becomesKeyOnlyIfNeeded = !selection.isDraft
        panel.presentWithMotion(orderKey: selection.isDraft)
        dismissMonitor.setEnabled(true)
    }

    func cancelConnectionWarmup() {
        connectionWarmup?.cancel()
        connectionWarmup = nil
    }
}

/// Holds the panel callbacks without capturing `PanelController` before initialization finishes.
@MainActor
private final class UnownedBox {
    weak var owner: PanelController?
    private let panel: FloatingPanel
    private let toastPanel: MicroToastPanel
    private let monitor: PanelDismissMonitor
    private let model: PolishPanelModel

    init(panel: FloatingPanel, toastPanel: MicroToastPanel, monitor: PanelDismissMonitor, model: PolishPanelModel) {
        self.panel = panel
        self.toastPanel = toastPanel
        self.monitor = monitor
        self.model = model
    }

    /// Esc and the close button end here. The session is cancelled first; no toast is shown.
    func dismiss() {
        HoverTipWindow.shared.dismiss()
        owner?.cancelConnectionWarmup()
        model.cancelAndDismiss()
        panel.orderOut(nil)
        monitor.setEnabled(false)
    }

    /// Successful adoption ends here: hide candidate panel first, then show the 1s micro toast at the anchor.
    func dismissWithToast(_ toast: MicroToastMessage, at anchor: CandidateAnchorKind) {
        HoverTipWindow.shared.dismiss()
        owner?.cancelConnectionWarmup()
        panel.orderOut(nil)
        monitor.setEnabled(false)
        model.cancelAndDismiss()
        toastPanel.show(toast, at: anchor)
    }

    func recapture() {
        Task { await owner?.recapture() }
    }

    func makeKey() {
        panel.becomesKeyOnlyIfNeeded = false
        panel.makeKey()
    }
}
