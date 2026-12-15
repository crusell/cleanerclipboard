import ClipCore
import Testing

/// Repeatable random numbers.
private struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite struct PlaceholderTests {
    @Test func startsAsAHeadline() {
        #expect(PlaceholderRequest() == PlaceholderRequest(headline: true, paragraphs: 0))
        #expect(PlaceholderRequest().label == "Headline")
    }

    @Test func aDigitIsAHeadlineAndParagraphs() {
        var r = PlaceholderRequest()
        r.type(3)
        #expect(r == PlaceholderRequest(headline: true, paragraphs: 3))
        #expect(r.label == "Headline and 3 paragraphs")
    }

    @Test func theSameDigitTwiceDropsTheHeadline() {
        var r = PlaceholderRequest()
        r.type(1)
        r.type(1)
        #expect(r == PlaceholderRequest(headline: false, paragraphs: 1))
        #expect(r.label == "1 paragraph")
        r.type(1)
        #expect(r == PlaceholderRequest(headline: true, paragraphs: 1))
    }

    @Test func anotherDigitStartsAgainAndZeroIsTheHeadline() {
        var r = PlaceholderRequest()
        r.type(2)
        r.type(2)
        r.type(4)
        #expect(r == PlaceholderRequest(headline: true, paragraphs: 4))
        r.type(0)
        #expect(r == PlaceholderRequest())
    }

    @Test(arguments: PlaceholderStyle.allCases)
    func writesWhatWasAskedFor(style: PlaceholderStyle) {
        var rng = SplitMix(state: 7)
        for request in [PlaceholderRequest(), PlaceholderRequest(paragraphs: 2), PlaceholderRequest(headline: false, paragraphs: 9)] {
            let text = PlaceholderWriter.write(request, style: style, using: &rng)
            #expect((text.headline != nil) == request.headline)
            #expect(text.paragraphs.count == request.paragraphs)
            if let headline = text.headline {
                #expect(!headline.hasSuffix("."))
                #expect(headline.first?.isUppercase == true)
            }
            for paragraph in text.paragraphs {
                #expect(paragraph.hasSuffix("."))
                #expect(paragraph.first?.isUppercase == true)
            }
        }
    }

    @Test func classicStartsWithLoremIpsum() {
        var rng = SplitMix(state: 1)
        let text = PlaceholderWriter.write(PlaceholderRequest(headline: false, paragraphs: 2), style: .classic, using: &rng)
        #expect(text.paragraphs[0].hasPrefix("Lorem ipsum dolor sit amet, consectetur adipiscing elit. "))
        #expect(!text.paragraphs[1].hasPrefix("Lorem ipsum dolor sit amet"))
    }

    @Test func plainHasBlankLinesBetween() {
        let text = PlaceholderText(headline: "A", paragraphs: ["B.", "C."])
        #expect(text.plain == "A\n\nB.\n\nC.")
        #expect(PlaceholderText(headline: nil, paragraphs: ["B."]).plain == "B.")
    }

    @Test func stylesCycle() {
        #expect(PlaceholderStyle.fika.next == .appleIntelligence)
        #expect(PlaceholderStyle.appleIntelligence.next == .classic)
    }

    @Test func readsAModelAnswer() {
        let answer = "**Headline: Morning light.**\n\nFirst paragraph here.\n\nSecond one.\n\nA third, not asked for."
        let text = PlaceholderText(answer: answer, request: PlaceholderRequest(paragraphs: 2))
        #expect(text == PlaceholderText(headline: "Morning light", paragraphs: ["First paragraph here.", "Second one."]))
    }

    @Test func singleLineBreaksWhenBlocksAreTooFew() {
        let answer = "# A title\nOne.\nTwo."
        let text = PlaceholderText(answer: answer, request: PlaceholderRequest(paragraphs: 2))
        #expect(text == PlaceholderText(headline: "A title", paragraphs: ["One.", "Two."]))
        let none = PlaceholderText(answer: "1. One.\n\n2. Two.", request: PlaceholderRequest(headline: false, paragraphs: 2))
        #expect(none.paragraphs == ["One.", "Two."])
    }

    /// The model often writes Title Case despite being asked not to.
    @Test func titleCaseBecomesSentenceCase() {
        let answer = "The Quiet Joy Of Morning Tea in the UK\n\nThe Kettle Sings Softly. Steam Rises From The Cup, And I Wait!\n\nPeople in London drink a lot of tea. Most of them take milk."
        let text = PlaceholderText(answer: answer, request: PlaceholderRequest(paragraphs: 2))
        #expect(text.headline == "The quiet joy of morning tea in the UK")
        #expect(text.paragraphs == ["The kettle sings softly. Steam rises from the cup, and I wait!",
                                    "People in London drink a lot of tea. Most of them take milk."])
    }

    /// The model sometimes starts the headline, or a sentence, in lower case.
    @Test func startsWithACapital() {
        let answer = "morning tea in the garden\n\nthe kettle sings. steam rises from the cup."
        let text = PlaceholderText(answer: answer, request: PlaceholderRequest(paragraphs: 1))
        #expect(text.headline == "Morning tea in the garden")
        #expect(text.paragraphs == ["The kettle sings. Steam rises from the cup."])
    }
}
