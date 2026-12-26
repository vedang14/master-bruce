import AppKit
import ApplicationServices
import AlfredCore
import Carbon.HIToolbox

/// The menu bar of the app in front, so that everything in it can be asked for by name.
enum Menus {
    struct Item: @unchecked Sendable { let title: String; let element: AXUIElement; let enabled: Bool; let key: String; let modifiers: Int }

    /// Every command, without the Apple menu. Pages in the history or bookmarks are not commands.
    static func all(_ pid: pid_t) async -> [Item] {
        await Task.detached(priority: .userInitiated) {
            let app = AXUIElementCreateApplication(pid), began = Date()
            AXUIElementSetMessagingTimeout(app, 0.6)
            guard let bar = Page.copy(app, kAXMenuBarAttribute) else { return [] }
            var out: [Item] = []
            let names = [kAXTitleAttribute, kAXChildrenAttribute, kAXEnabledAttribute, kAXMenuItemCmdCharAttribute, kAXMenuItemCmdModifiersAttribute] as CFArray
            func visit(_ e: AXUIElement, _ depth: Int) {
                guard out.count < 1200, Date().timeIntervalSince(began) < 1 else { return }
                var v: CFArray?
                guard AXUIElementCopyMultipleAttributeValues(e, names, [], &v) == .success, let x = v as? [Any], x.count == 5 else { return }
                let title = x[0] as? String ?? "", children = x[1] as? [AXUIElement] ?? []
                if children.isEmpty {
                    if !title.isEmpty { out.append(Item(title: title, element: e, enabled: x[2] as? Bool ?? true, key: (x[3] as? String ?? "").lowercased(), modifiers: x[4] as? Int ?? 0)) }
                    return
                }
                if depth == 1, ["History", "Bookmarks"].contains(title) {
                    for c in children { for i in (Page.copy(c, kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(12) { visit(i, 3) } }
                    return
                }
                guard depth < 7 else { return }
                for c in children { visit(c, depth + 1) }
            }
            for m in (Page.copy(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] ?? []).dropFirst() { visit(m, 1) }
            return out
        }.value
    }

    /// The item with this shortcut. `modifiers` as macOS counts them: 0 is ⌘, 1 ⇧⌘, 2 ⌥⌘, 4 ⌃⌘.
    static func item(_ all: [Item], key: String, modifiers: Int) -> Item? { all.first { $0.key == key && $0.modifiers == modifiers } }

    static func named(_ words: [String], _ all: [Item]) -> Item? {
        guard !words.isEmpty else { return nil }
        let fits = all.filter { Picker.words($0.title) == words }
        return fits.first(where: \.enabled) ?? fits.first
    }

    static func press(_ i: Item) -> Bool {
        let r = AXUIElementPerformAction(i.element, kAXPressAction as CFString)
        return r == .success || r == .cannotComplete // it opened a dialog and answers only when that closes
    }

    static let codes: [String: Int] = [
        "return": kVK_Return, "escape": kVK_Escape, "tab": kVK_Tab, "space": kVK_Space, "delete": kVK_Delete, "up": kVK_UpArrow, "down": kVK_DownArrow, "left": kVK_LeftArrow, "right": kVK_RightArrow,
        "page up": kVK_PageUp, "page down": kVK_PageDown, "home": kVK_Home, "end": kVK_End, "`": kVK_ANSI_Grave, "+": kVK_ANSI_Equal, "-": kVK_ANSI_Minus, ",": kVK_ANSI_Comma,
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M,
        "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
        "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9]

    static func flags(_ with: String) -> CGEventFlags {
        var f: CGEventFlags = []
        for w in with.split(separator: "+") { f.insert(["command": .maskCommand, "shift": .maskShift, "option": .maskAlternate, "control": .maskControl][String(w)] ?? []) }
        return f
    }
}
