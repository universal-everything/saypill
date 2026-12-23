import Foundation

/// Writes numbers the way the Mac's region does: 1.500,75 in Germany, 1,500.75 in the US, 1'500.75 in Switzerland.
/// The speech models follow the spoken language instead, so an English email from Germany would mix both.
enum RegionNumbers {
    /// How the numbers in a text are written before the change.
    enum Source { case english, german
        var group: String { self == .english ? "," : "." }
        var decimal: String { self == .english ? "." : "," }
    }

    static func apply(to text: String, from source: Source, locale: Locale, skip: [Range<String.Index>] = []) -> String {
        guard let decimal = locale.decimalSeparator else { return text }
        let g = NSRegularExpression.escapedPattern(for: source.group), d = NSRegularExpression.escapedPattern(for: source.decimal)
        // 1: whole part, with or without groups. 2: what follows the decimal sign. Never a part of something longer, like 1.2.3 or 24.12.2026.
        let pattern = try! NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}.,:/_@-])(\\d{1,3}(?:\(g)\\d{3})+|\\d+)(?:\(d)(\\d+))?(?![\\p{L}\\p{N}_@/:]|[.,:-]\\d)")
        var out = text
        for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            let range = Range(match.range, in: text)!, whole = String(text[Range(match.range(at: 1), in: text)!]), tail = Range(match.range(at: 2), in: text).map { String(text[$0]) }
            if skip.contains(where: { $0.overlaps(range) }) { continue }
            let grouped = whole.contains(source.group), digits = whole.replacingOccurrences(of: source.group, with: "")
            if grouped, whole.components(separatedBy: source.group).count == 4, tail == nil, whole.components(separatedBy: source.group).allSatisfy({ Int($0)! < 256 }) { continue }  // an address like 192.168.100.200
            let amount = isAmount(text, range)
            if tail != nil, !amount, isName(text[..<range.lowerBound]) { continue }
            var new = whole
            // Without groups it may be a year, a postcode or a code. Only an amount gets them.
            if grouped || (amount && digits.count >= 4 && !digits.hasPrefix("0")) { new = format(digits, locale) ?? whole }
            if let tail { new += decimal + tail }
            if new != text[range] { out.replaceSubrange(range, with: new) }
        }
        return out
    }

    /// Money or a measure, but not a time: "in 2000 years" is fine as it is.
    private static func isAmount(_ text: String, _ range: Range<String.Index>) -> Bool {
        let before = text[..<range.lowerBound].last, after = text[range.upperBound...]
        if let before, "$€£¥".contains(before) { return true }
        if let next = after.first(where: { $0 != " " && $0 != "\u{a0}" }), "$€£¥%".contains(next) { return true }
        let word = after.drop { $0 == " " || $0 == "\u{a0}" }.prefix { $0.isLetter }.lowercased()
        return after.first?.isWhitespace == true && amounts.contains(word)
    }
    private static let amounts: Set = ["dollar", "dollars", "euro", "euros", "cent", "cents", "pounds", "francs", "franken", "percent", "prozent", "million", "billion", "millionen", "milliarden", "milliarde",
                                       "kilo", "kilos", "kilometer", "kilometers", "kilometres", "km", "miles", "meilen", "meter", "meters", "metres", "cm", "mm", "kg", "grad", "degrees", "gigabyte", "gigabytes", "gb", "megabyte", "megabytes", "mb"]

    /// "macOS 27.3", "version 0.2" and "at 10.30" are not decimals.
    private static func isName(_ before: Substring) -> Bool {
        guard before.last?.isWhitespace == true else { return false }
        var words = before.suffix(120).split(whereSeparator: \.isWhitespace)
        // "versions 1.5, 1.6 and 2.0": the word before the whole list counts.
        while let last = words.last, words.count > 1, last.first?.isNumber == true && last.contains(".") || (["and", "or", "to", "und", "oder", "bis"].contains(last) && words[words.count - 2].first?.isNumber == true) { words.removeLast() }
        guard let last = words.last else { return false }
        if last.hasPrefix("-") { return true }  // an option in Terminal
        let word = last.trimmingCharacters(in: .punctuationCharacters)
        if names.contains(word.lowercased()) { return true }
        // A capital letter inside a sentence is a name in English. In German every noun has one, but names of software rarely stand alone there either.
        let starts = words.count == 1 || words[words.count - 2].last.map { ".!?:".contains($0) } == true
        return word.dropFirst().contains(where: \.isUppercase) || (!starts && word.first?.isUppercase == true)
    }
    private static let names: Set = ["version", "versions", "versionen", "v", "release", "update", "chapter", "section", "figure", "step", "kapitel", "abschnitt", "abbildung", "schritt", "at", "um"]

    private static func format(_ digits: String, _ locale: Locale) -> String? {
        guard let n = Int(digits) else { return nil }
        let f = NumberFormatter(); f.locale = locale; f.numberStyle = .decimal
        guard let s = f.string(from: n as NSNumber), s.allSatisfy({ !$0.isNumber || $0.isASCII }) else { return nil }
        return s
    }
}
