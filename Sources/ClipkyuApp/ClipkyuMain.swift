import AppKit
import ClipkyuCore

/// Retains the delegate. `NSApplication.delegate` is weak.
private final class AppBox {
    static var delegate: AppDelegate?
}

@main
struct ClipkyuMain {
    static func main() {
        if CommandLine.arguments.dropFirst().elementsEqual(["--check-accessibility"]) {
            print(AXIsProcessTrusted() ? "allowed" : "denied")
            return
        }
        if CommandLine.arguments.dropFirst().elementsEqual(["--check-history-key"]) {
            // Preflight a signed install without polling the clipboard or rewriting user files.
            do {
                let url = ClipboardFileStore.defaultDirectory.appendingPathComponent("history.enc")
                let bytes: Data?
                do { bytes = try Data(contentsOf: url) }
                catch CocoaError.fileReadNoSuchFile { bytes = nil }
                let cipher = try HistoryKey.cipher(allowCreation: bytes == nil)
                let sample = try bytes ?? cipher.seal(Data())
                _ = try HistoryKey.cipher(allowCreation: false).open(sample)
                print("ok")
            } catch {
                FileHandle.standardError.write(Data("Clipkyu: history key verification failed.\n".utf8))
                exit(1)
            }
            return
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = AppDelegate()
        AppBox.delegate = delegate
        app.delegate = delegate
        app.run()
    }
}
