/// Keeps two dictations in a row from sticking together. Chinese and Japanese are written without spaces.
public enum Spacing {
    public static func needsSpace(after last: Character?, before next: Character?) -> Bool {
        guard let last, let next, !last.isWhitespace else { return false }
        return !"([{\"'“„‘‚/@#".contains(last) && !isUnspaced(last) && !isUnspaced(next)
    }
    private static func isUnspaced(_ c: Character) -> Bool {
        c.unicodeScalars.contains { (0x3000...0x30FF).contains($0.value) || (0x3400...0x9FFF).contains($0.value) || (0xFF00...0xFF65).contains($0.value) }
    }
}
