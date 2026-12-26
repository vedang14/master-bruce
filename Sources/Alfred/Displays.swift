import AppKit

/// A connected screen, identified by UUID because display IDs change across reconnects.
struct Display: Equatable {
    let id: String
    let name: String
    let bounds: CGRect   // global coordinates, origin top-left, same space as the cursor
    let screen: NSScreen

    static func connected() -> [Display] {
        NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue(),
                  let id = CFUUIDCreateString(nil, uuid) as String? else { return nil }
            let name = CGDisplayIsBuiltin(number) != 0 ? "Laptop" : screen.localizedName
            return Display(id: id, name: name, bounds: CGDisplayBounds(number), screen: screen)
        }
    }
}
