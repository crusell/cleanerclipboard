/// The styles of placeholder text. Apple Intelligence is written by the app; here it falls back to classic.
public enum PlaceholderStyle: String, CaseIterable, Codable, Sendable {
    case classic, tidy, office, fika, appleIntelligence

    public var label: String {
        switch self {
        case .classic: "Lorem ipsum"
        case .tidy: "Tidy"
        case .office: "Office"
        case .fika: "Fika"
        case .appleIntelligence: "Apple Intelligence"
        }
    }

    public var next: PlaceholderStyle {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
}

/// What to write, from the digits typed: a digit is a headline and that many paragraphs, the same digit
/// again is the paragraphs alone, and 0 is the headline alone.
public struct PlaceholderRequest: Equatable, Sendable {
    public var headline = true
    public var paragraphs = 0

    public init(headline: Bool = true, paragraphs: Int = 0) {
        self.headline = headline
        self.paragraphs = paragraphs
    }

    public mutating func type(_ digit: Int) {
        guard (0...9).contains(digit) else { return }
        if digit == 0 {
            self = PlaceholderRequest()
        } else if headline, paragraphs == digit {
            headline = false
        } else {
            self = PlaceholderRequest(paragraphs: digit)
        }
    }

    public var label: String {
        let count = paragraphs == 1 ? "1 paragraph" : "\(paragraphs) paragraphs"
        if paragraphs == 0 { return "Headline" }
        return headline ? "Headline and \(count)" : count.prefix(1).uppercased() + count.dropFirst()
    }
}

public struct PlaceholderText: Equatable, Sendable {
    public var headline: String?
    public var paragraphs: [String]

    public init(headline: String?, paragraphs: [String]) {
        self.headline = headline
        self.paragraphs = paragraphs
    }

    /// The headline and each paragraph, a blank line between them.
    public var plain: String {
        ([headline].compactMap { $0 } + paragraphs).joined(separator: "\n\n")
    }
}

/// Writes placeholder text from word lists.
public enum PlaceholderWriter {
    public static func write(_ request: PlaceholderRequest, style: PlaceholderStyle) -> PlaceholderText {
        var rng = SystemRandomNumberGenerator()
        return write(request, style: style, using: &rng)
    }

    public static func write(_ request: PlaceholderRequest, style: PlaceholderStyle, using rng: inout some RandomNumberGenerator) -> PlaceholderText {
        let book = Phrasebook.of(style)
        let headline = request.headline ? book.headline(using: &rng) : nil
        let paragraphs = (0..<request.paragraphs).map { book.paragraph(first: $0 == 0, using: &rng) }
        return PlaceholderText(headline: headline, paragraphs: paragraphs)
    }
}

private extension String {
    var capitalisedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// Classic is Latin words in any order; the others are sentences made of a subject, a verb, an object and a tail.
private enum Phrasebook {
    case latin
    case phrases(Phrases)

    struct Phrases {
        let subjects: [String], verbs: [String], objects: [String], tails: [String], openers: [String]
    }

    static func of(_ style: PlaceholderStyle) -> Phrasebook {
        switch style {
        case .classic, .appleIntelligence: .latin
        case .tidy: .phrases(tidy)
        case .office: .phrases(office)
        case .fika: .phrases(fika)
        }
    }

    func headline(using rng: inout some RandomNumberGenerator) -> String {
        switch self {
        case .latin:
            return words(Int.random(in: 3...6, using: &rng), using: &rng).joined(separator: " ").capitalisedFirst
        case .phrases(let p):
            var parts = [p.verbs.randomElement(using: &rng)!, p.objects.randomElement(using: &rng)!]
            if Bool.random(using: &rng) { parts.append(p.tails.randomElement(using: &rng)!) }
            return parts.joined(separator: " ").capitalisedFirst
        }
    }

    func paragraph(first: Bool, using rng: inout some RandomNumberGenerator) -> String {
        var sentences = (0..<Int.random(in: 3...5, using: &rng)).map { _ in sentence(using: &rng) }
        if first, case .latin = self { sentences[0] = "Lorem ipsum dolor sit amet, consectetur adipiscing elit." }
        return sentences.joined(separator: " ")
    }

    private func sentence(using rng: inout some RandomNumberGenerator) -> String {
        switch self {
        case .latin:
            var words = words(Int.random(in: 6...14, using: &rng), using: &rng)
            if Int.random(in: 0..<10, using: &rng) < 4 {
                let at = Int.random(in: 2...4, using: &rng)
                words[at] += ","
            }
            return words.joined(separator: " ").capitalisedFirst + "."
        case .phrases(let p):
            var parts: [String] = []
            if Int.random(in: 0..<4, using: &rng) == 0 { parts.append(p.openers.randomElement(using: &rng)!) }
            let subject = p.subjects.randomElement(using: &rng)!
            parts.append(parts.isEmpty || subject == "I" ? subject : subject.lowercasedFirstIfCommon)
            parts += [p.verbs.randomElement(using: &rng)!, p.objects.randomElement(using: &rng)!]
            if Int.random(in: 0..<10, using: &rng) < 3 {
                parts[parts.count - 1] += ", and"
                parts += [p.verbs.randomElement(using: &rng)!, p.objects.randomElement(using: &rng)!]
            }
            if Bool.random(using: &rng) { parts.append(p.tails.randomElement(using: &rng)!) }
            return parts.joined(separator: " ").capitalisedFirst + "."
        }
    }

    private func words(_ count: Int, using rng: inout some RandomNumberGenerator) -> [String] {
        (0..<count).map { _ in Self.latinWords.randomElement(using: &rng)! }
    }

    static let latinWords = """
        lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod tempor incididunt ut labore et dolore magna \
        aliqua enim ad minim veniam quis nostrud exercitation ullamco laboris nisi aliquip ex ea commodo consequat duis aute \
        irure in reprehenderit voluptate velit esse cillum fugiat nulla pariatur excepteur sint occaecat cupidatat non \
        proident sunt culpa qui officia deserunt mollit anim id est laborum curabitur pretium tincidunt lacus nunc vitae \
        augue integer mauris porta nibh vel turpis viverra finibus sapien aliquam erat volutpat
        """.split(separator: " ").map(String.init)

    static let tidy = Phrases(
        subjects: ["We", "You", "Neat people", "The children", "Our neighbours", "Early risers", "Tidy friends", "The flatmates"],
        verbs: ["fold", "sort", "dust", "label", "stack", "sweep", "polish", "wipe", "air out", "rinse", "straighten",
                "put away", "line up", "hang up"],
        objects: ["the tea towels", "every drawer", "the crumbs", "the spice rack", "the bookshelf", "yesterday's mugs",
                  "the sock basket", "the hallway", "the window sills", "the cutlery", "the coat hooks", "the junk drawer",
                  "the cushions", "the bathroom tiles"],
        tails: ["until it gleams", "before guests arrive", "one shelf at a time", "with a quiet smile", "on a Sunday morning",
                "in neat little rows", "while the kettle boils", "and feel lighter", "without a fuss", "by the open window",
                "the way it should be", "in under ten minutes"],
        openers: ["Then", "First,", "Afterwards,", "Naturally,", "Every week,"])

    static let office = Phrases(
        subjects: ["We", "You", "The stakeholders", "Our partners", "The squads", "Senior leaders", "The working groups", "All teams"],
        verbs: ["align on", "circle back on", "leverage", "unpack", "socialise", "deprioritise", "double-click on",
                "take offline", "sense-check", "operationalise", "streamline", "future-proof", "park", "action"],
        objects: ["the roadmap", "the deliverables", "our north star", "the low-hanging fruit", "the key learnings",
                  "the bandwidth question", "the synergies", "next quarter's priorities", "the deck", "the value proposition",
                  "the action items", "the pain points", "the big picture", "the quick wins"],
        tails: ["going forward", "before the deep dive", "at the end of the day", "in the next sprint", "across the piece",
                "by close of play", "for maximum impact", "in a holistic way", "as a matter of urgency",
                "ahead of the all-hands", "at a high level"],
        openers: ["Moving on,", "To be clear,", "Per my last email,", "Quick one:", "Just to flag,"])

    static let fika = Phrases(
        subjects: ["We", "You", "Grandma's friends", "The neighbours", "Our colleagues", "Sleepy cyclists", "The bakers", "Old friends"],
        verbs: ["share", "bake", "dunk", "slice", "savour", "pour", "warm up", "sprinkle", "pass round", "save", "brew",
                "enjoy", "split", "nibble"],
        objects: ["a kanelbulle", "the last kardemummabulle", "strong coffee", "a slice of prinsesstårta", "warm cinnamon buns",
                  "a dammsugare", "the pearl sugar", "a cosy cup of tea", "oat biscuits", "a plate of chokladbollar",
                  "the blueberry pie", "crisp pepparkakor", "a thermos of coffee"],
        tails: ["in the sunshine", "before three o'clock", "lagom style", "by the window", "under a woolly blanket",
                "after a long walk", "with no rush at all", "as the rain falls", "on the jetty", "in good company",
                "the Swedish way", "until the pot is empty"],
        openers: ["Then", "Of course,", "Every afternoon,", "Slowly,", "Without a word,"])
}

private extension String {
    /// "The neighbours" after an opener is "the neighbours"; "You" is "you". Names would stay, but there are none.
    var lowercasedFirstIfCommon: String { prefix(1).lowercased() + dropFirst() }
}

extension PlaceholderText {
    /// From a language model's answer: the first block is the headline (when one was asked for), then a
    /// paragraph per block. Markdown marks and labels such as "Headline:" are dropped. Extra paragraphs are
    /// dropped too; with too few blocks, single line breaks also separate paragraphs.
    public init(answer: String, request: PlaceholderRequest) {
        func clean(_ s: Substring) -> String {
            var line = s.trimmingCharacters(in: .whitespacesAndNewlines)
            while let first = line.first, "#*_>".contains(first) { line.removeFirst() }
            while let last = line.last, "*_".contains(last) { line.removeLast() }
            for label in ["Headline:", "Title:", "Paragraph:"] where line.lowercased().hasPrefix(label.lowercased()) {
                line = String(line.dropFirst(label.count))
            }
            if let dot = line.firstIndex(of: "."), line[..<dot].allSatisfy(\.isNumber), line.startIndex != dot {
                line = String(line[line.index(after: dot)...])  // "1. Text"
            }
            return line.trimmingCharacters(in: .whitespaces)
        }
        let wanted = request.paragraphs + (request.headline ? 1 : 0)
        var blocks = answer.components(separatedBy: "\n\n").map { clean(Substring($0)) }.filter { !$0.isEmpty }
        if blocks.count < wanted {
            blocks = answer.split(separator: "\n").map(clean).filter { !$0.isEmpty }
        }
        var headline: String?
        if request.headline, !blocks.isEmpty {
            headline = String(blocks.removeFirst().split(separator: "\n").first ?? "")
            while headline?.last == "." { headline?.removeLast() }
        }
        self.init(headline: headline.map(Self.sentenceCase), paragraphs: blocks.prefix(request.paragraphs).map(Self.sentenceCase))
    }

    /// Sentence starts capitalised, and Title Case made sentence case, as the model often capitalises every word despite being asked not to.
    /// Left alone unless most longer words inside sentences are capitalised, so names in ordinary prose stay.
    /// Acronyms and "I" are kept; a name in Title Case text is lowered with the rest.
    static func sentenceCase(_ text: String) -> String {
        var words = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        var starts = Set<Int>()
        var atStart = true
        for (i, word) in words.enumerated() {
            if atStart, word.contains(where: \.isLetter) { starts.insert(i); atStart = false }
            if let last = word.last(where: { !"\"')”’".contains($0) }), ".!?".contains(last) { atStart = true }
        }
        func isAcronym(_ word: String) -> Bool {
            let letters = word.filter(\.isLetter)
            return letters.count >= 2 && letters.allSatisfy(\.isUppercase)
        }
        // Every sentence starts with a capital, whatever the model wrote.
        for i in starts {
            if let first = words[i].firstIndex(where: \.isLetter) {
                words[i].replaceSubrange(first...first, with: words[i][first].uppercased())
            }
        }
        let inner = words.indices.filter { !starts.contains($0) && words[$0].filter(\.isLetter).count >= 4 && !isAcronym(words[$0]) }
        let capitalised = inner.filter { words[$0].first(where: \.isLetter)?.isUppercase == true }
        guard capitalised.count >= 2, capitalised.count * 2 > inner.count else { return words.joined(separator: " ") }
        for i in words.indices where !starts.contains(i) && !isAcronym(words[i]) {
            let letters = words[i].filter(\.isLetter)
            if letters == "I" || words[i].hasPrefix("I'") || words[i].hasPrefix("I’") { continue }
            words[i] = words[i].lowercased()
        }
        return words.joined(separator: " ")
    }
}
