import AppKit
import Carbon.HIToolbox

/// The Mac itself: lock, screens off, sleep, volume. Each says it worked only if it can be seen to have.
@MainActor
enum Machine {
    typealias Result = (text: String, worked: Bool)

    static var locked: Bool { (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true }

    /// ⌃⌘Q, as you would press it. With `off`, the screens go dark at once instead of showing the lock screen.
    static func lock(off: Bool) async -> Result {
        // Its own task: locking also ends the listening that asked for it.
        await Task { () -> Result in
            if !locked {
                Windows.press(kVK_ANSI_Q, [.maskControl, .maskCommand])
                if !(await wait(1.5) { locked }) { lockDirectly(); _ = await wait(1.5) { locked } }
            }
            guard locked else { return ("The screen did not lock", false) }
            if off { return await run("/usr/bin/pmset", "displaysleepnow") ? ("Screen off", true) : ("Locked, but the screen stayed on", false) }
            return ("Locked", true)
        }.value
    }

    /// What the lock item in the Apple menu calls. Used only if the shortcut does nothing, for example because it was changed.
    private static func lockDirectly() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_NOW), let f = dlsym(h, "SACLockScreenImmediate") else { return }
        typealias Lock = @convention(c) () -> Int32
        _ = unsafeBitCast(f, to: Lock.self)()
    }
    static var canLockDirectly: Bool { dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_NOW).flatMap { dlsym($0, "SACLockScreenImmediate") } != nil }

    static func sleep() async -> Result { await run("/usr/bin/pmset", "sleepnow") ? ("Sleeping", true) : ("It did not go to sleep", false) }

    static func volume(_ n: Int) -> Result {
        var error: NSDictionary?
        let now = NSAppleScript(source: "set volume output volume \(n)\noutput volume of (get volume settings)")?.executeAndReturnError(&error).int32Value
        // Steps are coarse, and some monitors have no volume of their own.
        guard error == nil, let now, abs(Int(now) - n) <= 4 else { return ("This sound output has no volume control", false) }
        return ("Volume \(n)%", true)
    }

    /// 1 shows the desktop, nothing shows every window.
    static func missionControl(_ what: String...) async -> Bool { await run("/System/Applications/Mission Control.app/Contents/MacOS/Mission Control", what) }

    private static func run(_ path: String, _ arguments: String...) async -> Bool { await run(path, arguments) }
    private static func run(_ path: String, _ arguments: [String]) async -> Bool {
        await withCheckedContinuation { c in
            let p = Process()
            p.executableURL = URL(filePath: path)
            p.arguments = arguments
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            p.terminationHandler = { c.resume(returning: $0.terminationStatus == 0) }
            do { try p.run() } catch { p.terminationHandler = nil; c.resume(returning: false) }
        }
    }

    static func wait(_ seconds: Double, _ done: () -> Bool) async -> Bool {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        while ProcessInfo.processInfo.systemUptime < end { if done() { return true }; try? await Task.sleep(for: .milliseconds(50)) }
        return done()
    }
}
