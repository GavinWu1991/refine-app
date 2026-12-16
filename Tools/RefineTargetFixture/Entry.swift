import AppKit
import Foundation

private enum FixtureMode: String {
    case standard
    case rejectAX = "reject-ax"
    case secure
    case drift
}

private final class RejectAXTextView: NSTextView {
    override func setAccessibilitySelectedText(_ accessibilitySelectedText: String?) {
        // Intentionally ignore AX writes so TextReplacementService falls back to PasteboardGuard.
    }

    override func setAccessibilityValue(_ accessibilityValue: Any?) {
        // Ignore direct value overwrites too.
    }
}

@MainActor
private final class FixtureDelegate: NSObject, NSApplicationDelegate {
    private let mode: FixtureMode
    private let initialText: String
    private var window: NSWindow?
    private var textView: NSTextView?
    private var secureField: NSSecureTextField?
    private var driftSource: DispatchSourceSignal?

    init(mode: FixtureMode, initialText: String) {
        self.mode = mode
        self.initialText = initialText
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        let frame = NSRect(x: 220, y: 260, width: 420, height: 180)
        let win = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "RefineTargetFixture (\(mode.rawValue))"

        if mode == .secure {
            let field = NSSecureTextField(frame: NSRect(x: 20, y: 70, width: 380, height: 28))
            field.stringValue = initialText
            win.contentView?.addSubview(field)
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            win.makeFirstResponder(field)
            field.currentEditor()?.selectAll(nil)
            self.secureField = field
        } else {
            let scroll = NSScrollView(frame: NSRect(x: 16, y: 16, width: 388, height: 148))
            let tv: NSTextView = (mode == .rejectAX)
                ? RejectAXTextView(frame: scroll.bounds)
                : NSTextView(frame: scroll.bounds)
            tv.isEditable = true
            tv.isSelectable = true
            tv.isRichText = false
            tv.string = initialText
            scroll.documentView = tv
            win.contentView?.addSubview(scroll)
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            win.makeFirstResponder(tv)
            tv.setSelectedRange(NSRange(location: 0, length: (initialText as NSString).length))
            self.textView = tv

            if mode == .drift {
                signal(SIGUSR1, SIG_IGN)
                let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
                source.setEventHandler { [weak tv] in
                    guard let tv else { return }
                    tv.setSelectedRange(NSRange(location: 0, length: 0))
                }
                source.resume()
                self.driftSource = source
            }
        }

        self.window = win
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            print("READY pid=\(ProcessInfo.processInfo.processIdentifier)")
            fflush(stdout)
        }
    }
}

@main
@MainActor
enum RefineTargetFixture {
    static func main() {
        let args = CommandLine.arguments
        var mode: FixtureMode = .standard
        var initialText = "hello world"

        var i = 1
        while i < args.count {
            if args[i] == "--mode", i + 1 < args.count, let parsed = FixtureMode(rawValue: args[i + 1]) {
                mode = parsed
                i += 2
            } else if args[i] == "--text", i + 1 < args.count {
                initialText = args[i + 1]
                i += 2
            } else {
                i += 1
            }
        }

        let app = NSApplication.shared
        let delegate = FixtureDelegate(mode: mode, initialText: initialText)
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
