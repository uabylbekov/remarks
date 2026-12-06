import Foundation

/// Comparing a note's text with what the editor holds, which the editor does on every keystroke.
///
/// Swift's `==` on `String` is the wrong tool for that. It treats two spellings of one letter (`é` and `e` plus an accent) as
/// equal, so a change between them would count as no change, and on text that came from a `UITextView` or `NSTextView`
/// (bridged from `NSString`) it falls back to comparing character by character with normalization, which takes a
/// microsecond per character. Comparing the UTF-8 bytes is exact and runs at memory speed.
public enum ExactText {
    /// The same text as a native Swift string, which Swift reads at memory speed. A string bridged from `NSString` is read
    /// one character at a time, and `makeContiguousUTF8()` converts it the same way, which costs about 20 ns a character.
    /// Asking the `NSString` for its UTF-8 bytes in one call is many times faster.
    public static func native(_ text: String) -> String {
        if text.isContiguousUTF8 { return text }
        let source = text as NSString
        let length = source.lengthOfBytes(using: String.Encoding.utf8.rawValue)
        // Zero bytes also means "cannot be written as UTF-8" (an unpaired surrogate): the slow conversion handles that.
        guard length > 0 else { return slowNative(text) }
        var used = 0
        var remaining = NSRange()
        let bytes = [UInt8](unsafeUninitializedCapacity: length) { buffer, initialized in
            let converted = source.getBytes(buffer.baseAddress, maxLength: length, usedLength: &used,
                                            encoding: String.Encoding.utf8.rawValue, options: [],
                                            range: NSRange(location: 0, length: source.length), remaining: &remaining)
            initialized = converted && remaining.length == 0 ? used : 0
        }
        guard bytes.count == length else { return slowNative(text) }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func slowNative(_ text: String) -> String {
        var copy = text
        copy.makeContiguousUTF8()
        return copy
    }

    /// Whether the two strings contain exactly the same text: the same characters written the same way.
    public static func areEqual(_ lhs: String, _ rhs: String) -> Bool {
        // A string that is not contiguous UTF-8 (a bridged NSString) is converted once here; native strings are untouched.
        let left = native(lhs)
        let right = native(rhs)
        guard left.utf8.count == right.utf8.count else { return false }
        let result = left.utf8.withContiguousStorageIfAvailable { leftBytes in
            right.utf8.withContiguousStorageIfAvailable { rightBytes in
                guard let leftBase = leftBytes.baseAddress, let rightBase = rightBytes.baseAddress else { return true }
                return memcmp(leftBase, rightBase, leftBytes.count) == 0
            }
        }
        return result.flatMap { $0 } ?? left.utf8.elementsEqual(right.utf8)
    }
}
