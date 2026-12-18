import AppKit

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let source = CommandLine.arguments[1]
let target = CommandLine.arguments[2]
let running = NSRunningApplication.runningApplications(withBundleIdentifier: "app.clipkyu.Clipkyu")
for app in running where !app.isTerminated {
    guard app.terminate() else { fail("Quit Clipkyu and retry.") }
}
let deadline = Date().addingTimeInterval(10)
while running.contains(where: { !$0.isTerminated }) {
    guard Date() < deadline else { fail("Timed out waiting for Clipkyu to quit.") }
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
}

// Swap whole bundles atomically. The old version moves into the staging directory.
let flags = FileManager.default.fileExists(atPath: target) ? RENAME_SWAP : RENAME_EXCL
guard renamex_np(source, target, UInt32(flags)) == 0 else {
    perror("Installing Clipkyu")
    exit(1)
}
