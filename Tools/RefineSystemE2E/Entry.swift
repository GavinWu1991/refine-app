import AppKit
import ApplicationServices
import CryptoKit
import Foundation
import RefineCore
import RefineMacSystem

private func fail(_ message: String) -> Never {
    fputs("FAIL \(message)\n", stderr)
    exit(1)
}

private func expect(_ condition: Bool, _ message: String) {
    if !condition { fail(message) }
}

private func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

private func fixtureBinaryURL() -> URL {
    let exeURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    let candidate = exeURL.deletingLastPathComponent().appendingPathComponent("RefineTargetFixture")
    if FileManager.default.isExecutableFile(atPath: candidate.path) {
        return candidate
    }
    fail("RefineTargetFixture binary not found next to \(exeURL.path). Build it with `swift build --product RefineTargetFixture`.")
}

private func launchFixture(mode: String, text: String) -> Process {
    let process = Process()
    process.executableURL = fixtureBinaryURL()
    process.arguments = ["--mode", mode, "--text", text]
    let pipe = Pipe()
    process.standardOutput = pipe
    try! process.run()

    let handle = pipe.fileHandleForReading
    let deadline = Date().addingTimeInterval(5.0)
    var buffer = Data()
    while Date() < deadline {
        let chunk = handle.availableData
        if !chunk.isEmpty {
            buffer.append(chunk)
            if let str = String(data: buffer, encoding: .utf8), str.contains("READY pid=") {
                return process
            }
        }
        Thread.sleep(forTimeInterval: 0.03)
    }
    process.terminate()
    fail("RefineTargetFixture (\(mode)) did not become READY within 5s")
}

private func terminateFixture(_ process: Process) {
    let pid = process.processIdentifier
    kill(pid, SIGCONT)
    if process.isRunning {
        process.terminate()
        process.waitUntilExit()
    }
}

private func readFixtureWindowText(pid: pid_t) -> String? {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.4)
    var focused: CFTypeRef?
    guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
          let focused
    else { return nil }
    let elem = focused as! AXUIElement
    AXUIElementSetMessagingTimeout(elem, 0.4)
    var val: CFTypeRef?
    guard AXUIElementCopyAttributeValue(elem, kAXValueAttribute as CFString, &val) == .success else { return nil }
    return val as? String
}

private func makeSamplePNGData() -> Data {
    // Minimal 1x1 PNG bytes.
    Data([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
        0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
        0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
        0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
        0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
        0x42, 0x60, 0x82,
    ])
}

private func makeSampleRTFData() -> Data {
    Data(#"{\rtf1\ansi{\fonttbl\f0 Helvetica;}\f0\fs24 Refine E2E}"#.utf8)
}

@MainActor
private func setRichClipboard(png: Data, rtf: Data) {
    let pb = NSPasteboard.general
    pb.clearContents()
    let item = NSPasteboardItem()
    item.setData(png, forType: .png)
    item.setData(rtf, forType: .rtf)
    pb.writeObjects([item])
}

@main
@MainActor
enum RefineSystemE2E {
    static func main() async {
        guard AccessibilityPermission.isTrusted() else {
            fputs("ERROR: Terminal/runner lacks macOS Accessibility (TCC) permission. Enable it in System Settings -> Privacy & Security -> Accessibility.\n", stderr)
            exit(2)
        }

        let capturer = TextCaptureService()
        let replacer = TextReplacementService()

        // 1. Direct AX replacement leaves clipboard untouched.
        do {
            let proc = launchFixture(mode: "standard", text: "old draft")
            defer { terminateFixture(proc) }
            let initialCount = NSPasteboard.general.changeCount
            let captured = await capturer.captureSelection(targeting: proc.processIdentifier)
            expect(captured.text == "old draft", "standard capture mismatch: \(captured.text)")
            let outcome = await replacer.replaceSelection(
                text: "new polished",
                original: captured.text,
                anchorID: captured.anchorID,
                bundleIdentifier: captured.bundleIdentifier,
                route: captured.route
            )
            expect(outcome == .replaced(method: .accessibility), "standard replace should use AX: \(outcome)")
            expect(NSPasteboard.general.changeCount == initialCount, "direct AX must not touch clipboard")
            expect(readFixtureWindowText(pid: proc.processIdentifier) == "new polished", "standard text updated")
        }

        // 2. Reject-AX falls back to paste and restores PNG + RTF within 1s.
        do {
            let png = makeSamplePNGData()
            let rtf = makeSampleRTFData()
            setRichClipboard(png: png, rtf: rtf)
            let pngHash = sha256(png)
            let rtfHash = sha256(rtf)

            let proc = launchFixture(mode: "reject-ax", text: "  line1\nline2  ")
            defer { terminateFixture(proc) }
            let captured = await capturer.captureSelection(targeting: proc.processIdentifier)
            expect(captured.text == "  line1\nline2  ", "reject-ax capture mismatch")

            let start = Date()
            let outcome = await replacer.replaceSelection(
                text: "  Polished 1\nPolished 2  ",
                original: captured.text,
                anchorID: captured.anchorID,
                bundleIdentifier: captured.bundleIdentifier,
                route: captured.route
            )
            let elapsed = Date().timeIntervalSince(start)
            expect(outcome == .replaced(method: .paste), "reject-ax should fall back to paste: \(outcome)")
            expect(elapsed <= 1.2, "paste & restore exceeded budget: \(elapsed)s")
            let restoredPNG = NSPasteboard.general.data(forType: .png)
            let restoredRTF = NSPasteboard.general.data(forType: .rtf)
            expect(restoredPNG.map(sha256) == pngHash, "PNG clipboard must restore byte-for-byte")
            expect(restoredRTF.map(sha256) == rtfHash, "RTF clipboard must restore byte-for-byte")
        }

        // 3. Concurrent user copy during paste is preserved.
        do {
            let proc = launchFixture(mode: "reject-ax", text: "copy race")
            defer { terminateFixture(proc) }
            let captured = await capturer.captureSelection(targeting: proc.processIdentifier)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(100))
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString("user-new-copy", forType: .string)
            }
            _ = await replacer.replaceSelection(
                text: "replaced",
                original: captured.text,
                anchorID: captured.anchorID,
                bundleIdentifier: captured.bundleIdentifier,
                route: captured.route
            )
            expect(NSPasteboard.general.string(forType: .string) == "user-new-copy", "concurrent user copy must not be overwritten")
        }

        // 4. Secure field blocked.
        do {
            let proc = launchFixture(mode: "secure", text: "secret-pass")
            defer { terminateFixture(proc) }
            let captured = await capturer.captureSelection(targeting: proc.processIdentifier)
            expect(captured.isDraft && captured.text.isEmpty, "secure field must return empty draft")
        }

        // 5. Selection drift returns `.unconfirmed` and leaves target untouched.
        do {
            let proc = launchFixture(mode: "drift", text: "stay unchanged")
            defer { terminateFixture(proc) }
            let captured = await capturer.captureSelection(targeting: proc.processIdentifier)
            kill(proc.processIdentifier, SIGUSR1)
            try? await Task.sleep(for: .milliseconds(80))
            let outcome = await replacer.replaceSelection(
                text: "should abort",
                original: captured.text,
                anchorID: captured.anchorID,
                bundleIdentifier: captured.bundleIdentifier,
                route: captured.route
            )
            expect(outcome == .unconfirmed, "selection drift must return .unconfirmed, got \(outcome)")
            expect(readFixtureWindowText(pid: proc.processIdentifier) == "stay unchanged", "drifted target text untouched")
        }

        // 6. SIGSTOP hang times out within <= 2.2s.
        do {
            let proc = launchFixture(mode: "standard", text: "hang test")
            defer { terminateFixture(proc) }
            let captured = await capturer.captureSelection(targeting: proc.processIdentifier)
            kill(proc.processIdentifier, SIGSTOP)
            let start = Date()
            let outcome = await replacer.replaceSelection(
                text: "timeout",
                original: captured.text,
                anchorID: captured.anchorID,
                bundleIdentifier: captured.bundleIdentifier,
                route: captured.route
            )
            let elapsed = Date().timeIntervalSince(start)
            kill(proc.processIdentifier, SIGCONT)
            expect(outcome == .failed(.timedOut), "SIGSTOP must return .failed(.timedOut), got \(outcome)")
            expect(elapsed <= 2.2, "SIGSTOP timeout exceeded 2.2s: \(elapsed)s")
        }

        print("RefineSystemE2E passed (6/6 scenarios)")
    }
}
