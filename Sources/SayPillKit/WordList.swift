import AppKit
import NaturalLanguage

/// The user's own words, such as names. Where the text has something that sounds like one of them, the user's spelling wins.
/// Real words are left alone unless they sound exactly the same and are names too, so "cloud" never becomes "Claude".
enum WordList {
    enum Kind { case unknown, name, common }
    typealias Judge = (String) -> Kind

    static func apply(_ words: [String], to text: String, judge: Judge) -> String {
        let entries = words.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.map(Entry.init).filter { $0.sound.count >= 2 }
        guard !entries.isEmpty else { return text }
        let tokens = tokens(text), widest = entries.map(\.parts).max()! + 2
        var kinds: [String: Kind] = [:], found: [Match] = []
        func kind(_ word: String) -> Kind { if let known = kinds[word] { return known }; let k = judge(word); kinds[word] = k; return k }
        for start in tokens.indices {
            var sound: [Character] = [], letters = ""
            for end in start..<min(start + widest, tokens.count) {
                if end > start, !tokens[end].joined { break }
                sound = squeezed(sound + tokens[end].sound); letters += tokens[end].letters
                for entry in entries where end - start < entry.parts + 2 {
                    if letters == entry.letters {  // only capitals or a space differ. "max" and "ben" can be ordinary words
                        if letters.count >= 5 || kind(tokens[start].word) != .common { found.append(Match(range: start...end, entry: entry.text, score: 2)) }
                        continue
                    }
                    guard abs(sound.count - entry.sound.count) <= max(1, entry.sound.count / 3), let a = sound.first, let b = entry.sound.first, swap(a, b) <= 0.5 else { continue }
                    let score = 1 - distance(sound, entry.sound) / Double(max(sound.count, entry.sound.count))
                    guard score >= 0.8, score >= needed(tokens[start...end].map { kind($0.word) }, tokens[start...end].map(\.word), entry) else { continue }
                    found.append(Match(range: start...end, entry: entry.text, score: score))
                }
            }
        }
        // The best match first; at a tie the one with fewer words. Each word is replaced once.
        var used = Set<Int>(), out = text
        var chosen: [Match] = []
        for match in found.sorted(by: { ($0.score, -$0.range.count) > ($1.score, -$1.range.count) }) where used.isDisjoint(with: match.range) { used.formUnion(match.range); chosen.append(match) }
        for match in chosen.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            let last = tokens[match.range.upperBound]
            out.replaceSubrange(tokens[match.range.lowerBound].range.lowerBound..<last.range.upperBound, with: match.entry + last.ending)
        }
        return out
    }

    /// How sure it has to be. 1 means: sounds exactly the same.
    private static func needed(_ kinds: [Kind], _ words: [String], _ entry: Entry) -> Double {
        let length = entry.sound.count
        if kinds.contains(.unknown) { return length >= 7 ? 0.8 : length >= 5 ? 0.84 : length == 4 ? 0.92 : 1 }
        if length >= 8, kinds.count > 1 || !kinds.contains(.common) { return 0.88 }  // too long to be a coincidence
        if kinds.count == 1 { return kinds[0] == .name && length >= 3 ? 1 : 9 }
        return length >= 5 && !words.contains(where: isSmallWord) ? 1 : 9  // "say pill", but not "look so"
    }
    private static func isSmallWord(_ word: String) -> Bool { word.count <= 2 || smallWords.contains(word.lowercased()) }
    private static let smallWords: Set<String> = ["the", "and", "but", "for", "you", "she", "her", "his", "him", "not", "are", "was", "has", "had", "who", "how", "why", "all", "out", "too", "our", "they", "this", "that", "with", "from", "have",
                                                  "der", "die", "das", "den", "dem", "des", "ein", "eine", "und", "ist", "sie", "wir", "ihr", "ich", "mit", "von", "vor", "für", "auf", "aus", "bei", "nur", "noch", "auch", "aber", "oder", "wie", "was", "wer"]

    /// Asks the spelling checker of macOS, in the languages people here are likely to speak. Main thread only.
    @MainActor static func spelling(for text: String) -> Judge {
        let checker = NSSpellChecker.shared, here = NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue
        let languages = Set(["en", here, Locale.current.language.languageCode?.identifier].compactMap { $0 }).filter { l in checker.availableLanguages.contains { $0 == l || $0.hasPrefix(l + "_") } }
        func isWord(_ word: String) -> Bool { languages.contains { checker.checkSpelling(of: word, startingAt: 0, language: $0, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound } }
        // "john" and "mark" are ordinary words too, so look at how they are used here.
        var names = Set<String>()
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: [.omitPunctuation, .omitWhitespace]) { tag, range in
            if tag == .personalName || tag == .placeName || tag == .organizationName { names.insert(String(text[range])) }
            return true
        }
        return { word in
            if names.contains(word), word.first?.isUppercase == true { return isWord(word) ? .name : .unknown }
            if isWord(word.lowercased()) { return .common }
            return isWord(word.prefix(1).uppercased() + word.dropFirst().lowercased()) ? .name : .unknown
        }
    }

    // MARK: Words

    private struct Entry {
        let text: String, sound: [Character], letters: String, parts: Int
        init(_ text: String) {
            let tokens = WordList.tokens(text)
            self.text = text; parts = max(1, tokens.count)
            sound = tokens.reduce([]) { squeezed($0 + $1.sound) }
            letters = tokens.map { $0.letters }.joined()
        }
    }
    private struct Match { let range: ClosedRange<Int>, entry: String, score: Double }
    private struct Token {
        let word: String, range: Range<String.Index>
        /// Only a space or a hyphen lies between this word and the one before.
        let joined: Bool
        /// 's stays.
        let ending: String
        var letters: String { word.lowercased() }
        let sound: [Character]
    }
    private static let pattern = try! NSRegularExpression(pattern: "[\\p{L}\\p{N}]+(?:['’](?!s\\b)\\p{L}+)*(['’]s\\b)?")
    private static func tokens(_ text: String) -> [Token] {
        var end = text.startIndex
        return pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            let range = Range(match.range, in: text)!, ending = Range(match.range(at: 1), in: text).map { String(text[$0]) } ?? "", word = String(text[range].dropLast(ending.count))
            defer { end = range.upperBound }
            return Token(word: word, range: range, joined: text[end..<range.lowerBound].allSatisfy { $0 == " " || $0 == "-" }, ending: ending, sound: sound(word))
        }
    }

    // MARK: Sound

    /// A rough spelling of how a word sounds, good enough for English and German. A group of vowels counts as its first one.
    static func sound(_ word: String) -> [Character] {
        var s = word.lowercased().replacingOccurrences(of: "ß", with: "ss").replacingOccurrences(of: "ä", with: "e").folding(options: .diacriticInsensitive, locale: nil)
        for (a, b) in [("tsch", "C"), ("sch", "S"), ("tch", "C"), ("sh", "S"), ("ch", "C"), ("ph", "f"), ("ck", "k"), ("qu", "kv"), ("x", "ks"), ("th", "t"), ("dt", "t"), ("wh", "w"), ("tz", "s"), ("ts", "s"), ("dg", "j")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        let c = Array(s); var out: [Character] = []
        for (i, letter) in c.enumerated() {
            let before = i > 0 ? c[i - 1] : " ", after = i + 1 < c.count ? c[i + 1] : " "
            switch letter {
            case "c": out.append("eiy".contains(after) ? "s" : "k")
            case "z": out.append("s")
            case "v": out.append("f")
            case "w": if !(isVowel(before) && !isVowel(after)) { out.append("v") }  // silent in "flow"
            case "h", "g": if letter == "h" ? isVowel(before) && !isVowel(after) : after == "h" { continue }; out.append(letter)
            case "y": out.append(isVowel(after) && !isVowel(before) ? "j" : "i")
            case "e" where i == c.count - 1 && i > 3 && !isVowel(before): break  // silent in "Claude"
            default: out.append(letter)
            }
        }
        return squeezed(out)
    }
    private static func isVowel(_ c: Character) -> Bool { "aeiouy".contains(c) }
    /// Double letters count once, and vowels in a row as the first one.
    private static func squeezed(_ s: [Character]) -> [Character] {
        s.reduce(into: []) { out, c in if let last = out.last, last == c || isVowel(last) && isVowel(c) { return }; out.append(c) }
    }

    private static func swap(_ a: Character, _ b: Character) -> Double {
        if a == b { return 0 }
        if isVowel(a), isVowel(b) { return 0.35 }
        return ["pb", "td", "kg", "fv", "sS", "SC", "mn", "kC", "jg", "ji", "jC"].contains { $0.contains(a) && $0.contains(b) } ? 0.4 : 1
    }
    private static func gap(_ c: Character) -> Double { isVowel(c) ? 0.5 : c == "h" ? 0.25 : c == "r" ? 0.7 : 1 }
    private static func distance(_ a: [Character], _ b: [Character]) -> Double {
        var row = b.reduce(into: [0.0]) { $0.append($0.last! + gap($1)) }
        for x in a {
            var next = [row[0] + gap(x)]
            for (j, y) in b.enumerated() { next.append(min(row[j] + swap(x, y), row[j + 1] + gap(x), next[j] + gap(y))) }
            row = next
        }
        return row.last!
    }
}
