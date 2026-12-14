import ClipCore
import Testing

@Suite struct TypeFilterTests {
    @Test(arguments: TypeFilter.privateMarkers)
    func privateMarkersSkipTheCopy(marker: String) {
        #expect(TypeFilter.decision(for: [TypeFilter.plainText, marker]) == .skip(.marked))
    }

    @Test func ownWritesAreSkipped() {
        #expect(TypeFilter.decision(for: [TypeFilter.plainText, TypeFilter.ownMarker]) == .skip(.own))
    }

    @Test func onlyUnknownTypesAreSkipped() {
        #expect(TypeFilter.decision(for: ["com.example.private-format", "dyn.ah62d4rv4gu8y"]) == .skip(.unknown))
        #expect(TypeFilter.decision(for: []) == .skip(.unknown))
    }

    @Test func keptTypesComeRichestFirstAndUnknownOnesAreDropped() {
        let types = [TypeFilter.plainText, "com.example.x", TypeFilter.html, TypeFilter.rtf]
        #expect(TypeFilter.decision(for: types) == .keep([TypeFilter.rtf, TypeFilter.html, TypeFilter.plainText]))
    }

    @Test func oneImageIsEnough() {
        #expect(TypeFilter.decision(for: [TypeFilter.tiff, TypeFilter.png]) == .keep([TypeFilter.png]))
        #expect(TypeFilter.decision(for: [TypeFilter.tiff]) == .keep([TypeFilter.tiff]))
        // GIF first, as it may move; JPEG and HEIC before TIFF.
        #expect(TypeFilter.decision(for: [TypeFilter.png, TypeFilter.gif]) == .keep([TypeFilter.gif]))
        #expect(TypeFilter.decision(for: [TypeFilter.tiff, TypeFilter.jpeg]) == .keep([TypeFilter.jpeg]))
        #expect(TypeFilter.decision(for: [TypeFilter.heic, TypeFilter.fileURL]) == .keep([TypeFilter.fileURL, TypeFilter.heic]))
    }

    @Test func kinds() {
        #expect(TypeFilter.kind(of: [TypeFilter.fileURL, TypeFilter.plainText]) == .file)
        #expect(TypeFilter.kind(of: [TypeFilter.url, TypeFilter.plainText]) == .link)
        #expect(TypeFilter.kind(of: [TypeFilter.png]) == .image)
        #expect(TypeFilter.kind(of: [TypeFilter.tiff]) == .image)
        // An image with its address (browser "Copy image") or with a file reference (some apps) is an image.
        #expect(TypeFilter.kind(of: [TypeFilter.url, TypeFilter.tiff, TypeFilter.html]) == .image)
        #expect(TypeFilter.kind(of: [TypeFilter.fileURL, TypeFilter.png]) == .image)
        #expect(TypeFilter.kind(of: [TypeFilter.fileURL, TypeFilter.gif]) == .image)
        #expect(TypeFilter.kind(of: [TypeFilter.jpeg]) == .image)
        #expect(TypeFilter.kind(of: [TypeFilter.heic]) == .image)
        // Finder's file copy carries the file's icon as TIFF: still a file.
        #expect(TypeFilter.kind(of: [TypeFilter.fileURL, TypeFilter.tiff, TypeFilter.plainText]) == .file)
        #expect(TypeFilter.kind(of: [TypeFilter.rtf, TypeFilter.plainText]) == .richText)
        #expect(TypeFilter.kind(of: [TypeFilter.html]) == .richText)
        #expect(TypeFilter.kind(of: [TypeFilter.colour]) == .colour)
        #expect(TypeFilter.kind(of: [TypeFilter.plainText], text: "hello") == .text)
    }

    @Test func plainTextThatIsAColourIsAColour() {
        #expect(TypeFilter.kind(of: [TypeFilter.plainText], text: " #C8F53C\n") == .colour)
        #expect(TypeFilter.kind(of: [TypeFilter.plainText], text: "rgb(200, 245, 60)") == .colour)
        #expect(TypeFilter.kind(of: [TypeFilter.plainText], text: "beaded") == .text)
    }
}

@Suite struct ColourTests {
    @Test(arguments: [
        ("#C8F53C", "#C8F53C"), ("#c8f53c", "#C8F53C"), ("#fff", "#FFFFFF"), ("#BE156580", "#BE156580"),
        ("rgb(190, 21, 101)", "#BE1565"), ("rgb(190 21 101)", "#BE1565"), ("RGBA(0,0,0,0.5)", "#00000080"),
        ("rgb(0 0 0 / 1)", "#000000"),
    ])
    func parses(text: String, hex: String) {
        #expect(Colour(parsing: text)?.hex == hex)
    }

    @Test(arguments: ["", "#", "#12", "#12345", "#GGGGGG", "C8F53C", "rgb(256, 0, 0)", "rgb(1, 2)", "rgba(1, 2, 3)",
                      "rgba(1, 2, 3, 2)", "rgb(1, 2, 3", "#C8F53C is lime"])
    func rejects(text: String) {
        #expect(Colour(parsing: text) == nil)
    }
}
