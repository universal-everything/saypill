import Foundation
import NaturalLanguage
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Where the text goes decides how it is laid out.
enum Place: Equatable {
    case email, text
    /// Terminals, code editors and one-line fields: a line break there could run a command or send a form.
    case plain

    static func classify(bundleID: String, role: String?, windowTitle: @autoclosure () -> String?) -> Place {
        let id = bundleID.lowercased()
        if ["AXTextField", "AXComboBox", "AXSearchField"].contains(role) { return .plain }
        if ["terminal", "iterm", "warp", "ghostty", "kitty", "alacritty", "wezterm", "co.zeit.hyper", "vscode", "todesktop", "xcode", "jetbrains", "dev.zed", "sublime", "emacs", "vim"]
            .contains(where: id.contains) { return .plain }
        if ["mail", "outlook", "superhuman", "mimestream", "thunderbird", "sparkdesktop"].contains(where: id.contains) { return .email }
        let browsers = ["com.apple.safari", "com.google.chrome", "company.thebrowser", "org.mozilla", "com.microsoft.edgemac", "com.brave", "com.operasoftware", "com.vivaldi", "org.chromium"]
        if browsers.contains(where: id.hasPrefix), let title = windowTitle(),
           ["Gmail", "Outlook", "Proton Mail", "Fastmail", "Yahoo Mail", "iCloud Mail", "GMX", "WEB.DE"].contains(where: title.contains) { return .email }
        return .text
    }
}

/// Adds line breaks, and nothing else apart from the comma and capital letter around a greeting. Words never change.
enum TextLayout {
    typealias Finder = ([String]) async -> [Int]?

    /// `findBreaks` gets the sentences and names those that start a new paragraph (counted from 0). It is only asked about long stretches.
    static func format(_ text: String, for place: Place, findBreaks: Finder = ParagraphFinder.find) async -> String {
        guard place != .plain else { return text }
        let blocks = spokenBreaks(text)
        var greeting: String?, closing: String?, blocksOut: [String] = []
        for (i, block) in blocks.enumerated() {
            var body = block.text
            if i == 0 { (greeting, body) = splitGreeting(body) }
            if i == blocks.count - 1 { (body, closing) = splitClosing(body) }
            // SayPill can't see whether a browser shows an email or a chat. A short "Hi Anna, are you coming?" stays on one line there.
            if place != .email, !isLong(text), greeting == nil || closing == nil { greeting = nil; closing = nil; body = block.text }
            let paragraphs = await paragraphs(body, findBreaks)
            if !paragraphs.isEmpty { blocksOut.append((blocksOut.isEmpty ? "" : block.separator) + paragraphs) }
        }
        return [greeting, blocksOut.isEmpty ? nil : blocksOut.joined(), closing].compactMap { $0 }.joined(separator: "\n\n")
    }

    // MARK: Paragraphs

    /// More than this in one piece is tiring to read, in any app.
    static let longParagraph = 280, mostSentences = 4
    private static func isLong(_ text: String) -> Bool { text.count > longParagraph || sentences(text).count > mostSentences }

    /// Phrases like "About the…" decide first. Only a long stretch without any is worth asking the language model about.
    private static func paragraphs(_ text: String, _ findBreaks: Finder) async -> String {
        let all = sentences(text)
        guard all.count >= 4 || all.count > 1 && text.count > longParagraph else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        var starts = topicBreaks(all)
        if longStretch(starts, all) != nil {
            let suggested = await findBreaks(all)
            while let (a, b) = longStretch(starts, all) {
                // As even as possible, by length rather than by number of sentences.
                func lopsided(_ i: Int) -> Int { abs(all[a..<i].reduce(0) { $0 + $1.count } - all[i..<b].reduce(0) { $0 + $1.count }) }
                func stands(_ part: ArraySlice<String>) -> Bool { part.count > 1 || part.first!.count >= 80 }  // no tiny paragraphs
                let possible = (a + 1..<b).filter { stands(all[a..<$0]) && stands(all[$0..<b]) }
                let good = possible.filter { (suggested ?? []).contains($0) }
                guard let best = (good.isEmpty ? possible : good).min(by: { lopsided($0) < lopsided($1) }) else { break }
                starts.insert(best)
            }
        }
        var out = all[0]
        for i in 1..<all.count { out += (starts.contains(i) ? "\n\n" : " ") + all[i] }
        return out
    }

    /// The first paragraph that is too long and can be split, as start and end.
    private static func longStretch(_ starts: Set<Int>, _ all: [String]) -> (Int, Int)? {
        let edges = [0] + starts.sorted() + [all.count]
        return zip(edges, edges.dropFirst()).first { a, b in
            b - a > mostSentences || b - a > 1 && all[a..<b].reduce(0, { $0 + $1.count + 1 }) > longParagraph && (b - a > 2 || all[a..<b].allSatisfy { $0.count >= 80 })
        }
    }

    static func sentences(_ text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex).map { text[$0].trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private static let englishTopics = ["about the", "about your", "about our", "regarding", "as for", "concerning", "on another", "another thing", "another question", "another topic", "one more",
                                        "also,", "i also", "we also", "by the way", "finally,", "apart from that", "besides,", "separately,", "moving on", "let me know", "please let me know", "looking forward", "i look forward"]
    private static let germanTopics = ["außerdem", "übrigens", "noch etwas", "noch eine", "noch was", "zum thema", "zum projekt", "zur frage", "zum schluss", "zu deiner", "zu ihrer", "was die", "was das", "was den", "bezüglich",
                                       "ein weiterer punkt", "ein weiteres thema", "abgesehen davon", "ich wollte auch", "ich wollte noch", "melde dich", "melden sie sich", "gib mir", "geben sie mir", "sag mir", "ich freue mich"]
    /// Where a sentence announces a new subject.
    static func topicBreaks(_ sentences: [String]) -> Set<Int> {
        // "Also," starts a new thought in English but is a filler word in German.
        let isGerman = NLLanguageRecognizer.dominantLanguage(for: sentences.joined(separator: " ")) == .german
        let phrases = isGerman ? germanTopics : englishTopics, anywhere = isGerman ? "übrigens" : "by the way"
        return Set(sentences.indices.dropFirst().filter { i in
            let sentence = sentences[i].lowercased()
            return sentence.contains(anywhere) || phrases.contains { sentence.hasPrefix($0) }
        })
    }

    // MARK: Spoken breaks

    /// "New paragraph." and "Neue Zeile." only count when they stand alone, so "a new line of shoes" stays.
    private static func spokenBreaks(_ text: String) -> [(separator: String, text: String)] {
        let regex = try! NSRegularExpression(pattern: "(?:^|(?<=[.,!?;:]))\\s*(new paragraph|neuer absatz|new line|neue zeile)\\s*(?:[.,!?;:]+\\s*|$)", options: .caseInsensitive)
        var out: [(String, String)] = [], start = text.startIndex, separator = ""
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            let whole = Range(match.range, in: text)!, command = text[Range(match.range(at: 1), in: text)!].lowercased()
            let before = text[start..<whole.lowerBound].trimmingCharacters(in: .whitespaces)
            if !before.isEmpty { out.append((separator, before)) }
            separator = command.hasSuffix("paragraph") || command.hasSuffix("absatz") ? "\n\n" : "\n"
            start = whole.upperBound
        }
        let rest = text[start...].trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty || out.isEmpty { out.append((separator, out.isEmpty ? rest : capitalized(rest))) }
        return out
    }

    // MARK: Greeting and sign-off

    private static let english = "hi|hello|hey|dear|good morning|good afternoon|good evening"
    private static let german = "hallo|liebe|lieber|liebes|sehr geehrte|sehr geehrter|guten tag|guten morgen|guten abend|moin|servus|grüezi"

    static func splitGreeting(_ text: String) -> (greeting: String?, rest: String) {
        let regex = try! NSRegularExpression(pattern: "^\\s*((?:\(english)|\(german))(?:\\s+[\\p{L}.'’-]+){0,4}?)([,.!])\\s+(?=\\S)", options: .caseInsensitive)
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let whole = Range(match.range, in: text) else { return (nil, text) }
        let name = capitalized(String(text[Range(match.range(at: 1), in: text)!])), mark = text[Range(match.range(at: 2), in: text)!]
        let rest = String(text[whole.upperBound...])
        // English starts a new sentence after the greeting. German carries on in lower case.
        let isEnglish = name.range(of: "^(?:\(english))\\b", options: [.regularExpression, .caseInsensitive]) != nil
        return (name + (mark == "!" ? "!" : ","), isEnglish ? capitalized(rest) : rest)
    }

    static func splitClosing(_ text: String) -> (rest: String, closing: String?) {
        let sure = "best regards|kind regards|warm regards|many regards|best wishes|yours sincerely|sincerely|regards|viele grüße|liebe grüße|beste grüße|schöne grüße|herzliche grüße|freundliche grüße|mit freundlichen grüßen|mit besten grüßen|viele liebe grüße|gruß"
        let maybe = "thanks|thank you|many thanks|best|cheers|talk soon|danke|vielen dank|bis bald|bis dann"  // only with a comma and a name
        let name = "((?-i:\\p{Lu})[\\p{L}.'’-]*(?:\\s+(?-i:\\p{Lu})[\\p{L}.'’-]*){0,2})"
        let regex = try! NSRegularExpression(pattern: "(?:^|(?<=[.!?,]))\\s*(?:(\(sure))(?:[,.]?\\s+\(name))?|(\(maybe)),\\s+\(name))\\s*[.!]?\\s*$", options: .caseInsensitive)
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let whole = Range(match.range, in: text) else { return (text, nil) }
        func group(_ i: Int) -> String? { Range(match.range(at: i), in: text).map { String(text[$0]) } }
        let phrase = capitalized(group(1) ?? group(3)!)
        var signer = group(2) ?? group(4)
        while signer?.last == "." { signer!.removeLast() }
        let isGerman = phrase.lowercased().range(of: "grüße|gruß|dank|^bis ", options: .regularExpression) != nil
        var rest = text[..<whole.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        if rest.last == "," { rest.removeLast(); rest += "." }
        return (rest, phrase + (isGerman ? "" : ",") + (signer.map { "\n" + $0 } ?? ""))
    }

    private static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
}

/// Asks the language model that is part of macOS. It runs on this Mac and only answers with sentence numbers. With more than 15 sentences it would take too long.
enum ParagraphFinder {
    static func find(_ sentences: [String]) async -> [Int]? {
        #if canImport(FoundationModels)
        guard #available(macOS 26, *), SystemLanguageModel.default.isAvailable, sentences.count <= 15 else { return nil }
        return await withTaskGroup(of: [Int]?.self) { group in
            group.addTask { await ask(sentences) }
            group.addTask { try? await Task.sleep(for: .seconds(1.5)); return nil }  // never keep anyone waiting
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
        #else
        return nil
        #endif
    }

    private static let instructions = "You split dictated text into paragraphs. A paragraph holds sentences about one topic, usually two to four. Answer only with the numbers of the sentences that start a new paragraph."

    #if canImport(FoundationModels)
    @available(macOS 26, *) @Generable struct Breaks {
        @Guide(description: "Numbers of the sentences that start a new paragraph, in rising order") var starts: [Int]
    }
    @available(macOS 26, *)
    private static func ask(_ sentences: [String]) async -> [Int]? {
        let session = LanguageModelSession(instructions: instructions)
        let list = sentences.enumerated().map { "\($0 + 1). \($1)" }.joined(separator: "\n")
        return try? await session.respond(to: list, generating: Breaks.self, options: GenerationOptions(sampling: .greedy)).content.starts.map { $0 - 1 }
    }
    #endif
}
