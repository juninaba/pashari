import AppKit
import Carbon.HIToolbox

/// Which letter a key stands for, for shortcuts of a single letter.
enum KeyLetter {
    /// Usually simply what the key types. Kana typing and keyboard layouts
    /// such as Russian give no Latin letter; then it is the letter the key
    /// has on the user's Latin layout.
    static func letter(of event: NSEvent) -> Character? {
        let typed = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if typed.allSatisfy(\.isASCII), let first = typed.first {
            return first.isLetter && typed.count == 1 ? first : nil
        }
        return onLatinLayout(keyCode: event.keyCode)
    }

    static func onLatinLayout(keyCode: UInt16) -> Character? {
        guard
            let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
            let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data

        var deadKeyState: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes in
            UCKeyTranslate(
                bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self),
                keyCode,
                UInt16(kUCKeyActionDown),
                0,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask),
                &deadKeyState,
                characters.count,
                &length,
                &characters
            )
        }
        guard status == noErr, length == 1, let scalar = Unicode.Scalar(characters[0]) else { return nil }
        let letter = Character(scalar)
        return letter.isASCII && letter.isLetter ? letter : nil
    }
}
