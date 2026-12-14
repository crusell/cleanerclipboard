import ClipCore
import Foundation
import Testing

@Suite struct HasherTests {
    /// Stands in for the store's HMAC: the message itself, with a key byte in front.
    func hasher(key: UInt8 = 1) -> ItemHasher { ItemHasher { Data([key]) + $0 } }

    let text = Representation(type: TypeFilter.plainText, data: Data("hello".utf8))
    let rtf = Representation(type: TypeFilter.rtf, data: Data("{\\rtf1 hello}".utf8))

    @Test func orderOfRepresentationsDoesNotMatter() {
        #expect(hasher().hash([text, rtf]) == hasher().hash([rtf, text]))
    }

    @Test func differentContentDiffers() {
        let other = Representation(type: TypeFilter.plainText, data: Data("hellO".utf8))
        #expect(hasher().hash([text]) != hasher().hash([other]))
        #expect(hasher().hash([text]) != hasher().hash([text, rtf]))
    }

    @Test func theKeyChangesTheHash() {
        #expect(hasher(key: 1).hash([text]) != hasher(key: 2).hash([text]))
    }

    /// Lengths are part of the message, so moving bytes between type and data cannot collide.
    @Test func boundariesAreUnambiguous() {
        let a = Representation(type: "ab", data: Data("c".utf8))
        let b = Representation(type: "a", data: Data("bc".utf8))
        #expect(ItemHasher.message([a]) != ItemHasher.message([b]))
        let split = [Representation(type: "t", data: Data("xy".utf8)), Representation(type: "u", data: Data())]
        let joined = [Representation(type: "t", data: Data("x".utf8)), Representation(type: "u", data: Data("y".utf8))]
        #expect(ItemHasher.message(split) != ItemHasher.message(joined))
    }

    @Test func keptOrderThenUnknownByName() {
        let z = Representation(type: "z.unknown", data: Data())
        let y = Representation(type: "y.unknown", data: Data())
        #expect(ItemHasher.message([z, text, y, rtf]) == ItemHasher.message([rtf, text, y, z]))
    }

    @Test func fileNameIsLowerHex() {
        #expect(ItemHasher.fileName(Data([0x00, 0xAB, 0x0F])) == "00ab0f")
    }
}
