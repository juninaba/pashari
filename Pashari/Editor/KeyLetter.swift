import AppKit
import Carbon.HIToolbox

enum KeyLetter {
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
