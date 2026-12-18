import AppKit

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
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = AppDelegate()
        AppBox.delegate = delegate
        app.delegate = delegate
        app.run()
    }
}
