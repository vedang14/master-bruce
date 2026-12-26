import Foundation

/// Which desktop a screen shows, and how many it has. macOS offers no public way to ask, so this looks the functions up
/// while running: should they ever go away, slides still work, only unchecked.
enum Spaces {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Copy = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private static let calls: (Connection, Copy)? = {
        guard let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let a = dlsym(lib, "CGSMainConnectionID"), let b = dlsym(lib, "CGSCopyManagedDisplaySpaces") else { return nil }
        return (unsafeBitCast(a, to: Connection.self), unsafeBitCast(b, to: Copy.self))
    }()

    static func position(on display: Display) -> (index: Int, count: Int)? {
        guard let calls, let all = calls.1(calls.0())?.takeRetainedValue() as? [[String: Any]],
              // All screens share their desktops if you turned that off in System Settings.
              let mine = all.first(where: { $0["Display Identifier"] as? String == display.id }) ?? all.first(where: { $0["Display Identifier"] as? String == "Main" }),
              let spaces = mine["Spaces"] as? [[String: Any]],
              let now = (mine["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? Int,
              let index = spaces.firstIndex(where: { $0["ManagedSpaceID"] as? Int == now }) else { return nil }
        return (index, spaces.count)
    }
}
