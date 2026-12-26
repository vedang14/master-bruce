import Carbon.HIToolbox
import Foundation

/// Where a letter is on the keyboard in use. Shortcuts are sent as key positions, and the position of A on an American
/// keyboard is Q on a French one: "select all" would quit the app.
public enum Keyboard {
    /// Names as on an American keyboard.
    static let american: [Int: String] = [
        kVK_ANSI_A: "a", kVK_ANSI_B: "b", kVK_ANSI_C: "c", kVK_ANSI_D: "d", kVK_ANSI_E: "e", kVK_ANSI_F: "f", kVK_ANSI_G: "g", kVK_ANSI_H: "h", kVK_ANSI_I: "i", kVK_ANSI_J: "j", kVK_ANSI_K: "k", kVK_ANSI_L: "l", kVK_ANSI_M: "m",
        kVK_ANSI_N: "n", kVK_ANSI_O: "o", kVK_ANSI_P: "p", kVK_ANSI_Q: "q", kVK_ANSI_R: "r", kVK_ANSI_S: "s", kVK_ANSI_T: "t", kVK_ANSI_U: "u", kVK_ANSI_V: "v", kVK_ANSI_W: "w", kVK_ANSI_X: "x", kVK_ANSI_Y: "y", kVK_ANSI_Z: "z",
        kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]", kVK_ANSI_Grave: "`", kVK_ANSI_Equal: "=", kVK_ANSI_Minus: "-", kVK_ANSI_Comma: ","]

    /// The key that means the same here. Nil: this keyboard has no such key without holding another one.
    /// Digits, arrows, Return and the like are where they always are.
    public static func code(_ key: Int, layout: Data?) -> Int? {
        guard let name = american[key], let layout else { return key }
        // As apps see it with ⌘ held: some layouts change then.
        for held in [UInt32(cmdKey >> 8), 0] {
            if letter(key, held, layout) == name { return key }
            if let k = (0..<51).first(where: { letter($0, held, layout) == name }) { return k }
        }
        return nil
    }

    private static func letter(_ key: Int, _ held: UInt32, _ layout: Data) -> String {
        var dead: UInt32 = 0, n = 0, out = [UniChar](repeating: 0, count: 4)
        let r = layout.withUnsafeBytes { b in
            UCKeyTranslate(b.baseAddress!.assumingMemoryBound(to: UCKeyboardLayout.self), UInt16(key), UInt16(kUCKeyActionDown), held, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &n, &out)
        }
        return r == noErr ? String(utf16CodeUnits: out, count: n).lowercased() : ""
    }

    /// The layout in use; for Chinese, Japanese and the like, the Latin one behind it. On the main thread only.
    public static func current() -> Data? { TISCopyCurrentASCIICapableKeyboardLayoutInputSource().flatMap { layout($0.takeRetainedValue()) } }
    /// One by its name, such as "com.apple.keylayout.French".
    public static func named(_ id: String) -> Data? {
        let all = TISCreateInputSourceList([kTISPropertyInputSourceID as String: id] as CFDictionary, true)?.takeRetainedValue() as? [TISInputSource]
        return all?.first.flatMap(layout)
    }
    private static func layout(_ s: TISInputSource) -> Data? {
        TISGetInputSourceProperty(s, kTISPropertyUnicodeKeyLayoutData).map { Unmanaged<CFData>.fromOpaque($0).takeUnretainedValue() as Data }
    }
}
