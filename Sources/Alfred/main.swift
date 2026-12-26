import AppKit
import AlfredCore

signal(SIGPIPE, SIG_IGN) // a helper program that quits early must not take Alfred with it

if CommandLine.arguments.contains("--speak"), #available(macOS 15, *) {
    Task.detached { await LiveVoice.serve(); exit(0) }
    RunLoop.main.run()
}

MainActor.assumeIsolated {
    #if TOOLS
    runTools() // for development only, see build.sh
    #endif
    // Two copies would each act on every gesture.
    let me = NSRunningApplication.current
    if let id = me.bundleIdentifier, NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != me.processIdentifier && !$0.isTerminated }) { exit(0) }
    // What Alfred keeps is for you only.
    let kept = URL.applicationSupportDirectory.appending(path: "Alfred")
    try? FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
    try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: kept.path)
    let app = NSApplication.shared
    let controller = AppController()
    app.delegate = controller
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(controller) { app.run() }
}
