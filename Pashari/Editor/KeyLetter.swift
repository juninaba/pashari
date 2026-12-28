import AppKit
import Carbon.HIToolbox

/// Which letter or character a key stands for, for shortcuts.
enum KeyLetter {
    static func letter(of event: NSEvent) -> Character? {
        let typed = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if typed.allSatisfy(\.isASCII), let first = typed.first {
            return first.isLetter && typed.count == 1 ? first : nil
        }
        return onLatinLayout(keyCode: event.keyCode).flatMap { $0.isLetter ? $0 : nil }
    }

    /// Whether the key types `character`, with or without Shift.
    static func types(_ character: Character, _ event: NSEvent) -> Bool {
        [false, true].contains { shift in
            let typed = event.characters(byApplyingModifiers: shift ? .shift : []) ?? ""
            guard typed.allSatisfy(\.isASCII) else {
                return onLatinLayout(keyCode: event.keyCode, shift: shift) == character
            }
            return typed == String(character)
        }
    }

    static func onLatinLayout(keyCode: UInt16, shift: Bool = false) -> Character? {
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
                shift ? UInt32(shiftKey >> 8) : 0,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask),
                &deadKeyState,
                characters.count,
                &length,
                &characters
            )
        }
        guard status == noErr, length == 1, let scalar = Unicode.Scalar(characters[0]) else { return nil }
        let character = Character(scalar)
        return character.isASCII ? character : nil
    }
}
