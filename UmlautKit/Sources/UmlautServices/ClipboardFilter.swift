import Foundation

/// What was copied but should not be kept: passwords, codes and keys, as far as they can be told
/// from what people copy every day.
public enum ClipboardFilter {

    /// Set by password managers (nspasteboard.org).
    private static let marks: Set<String> = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
                                             "de.petermaurer.TransientPasteboardType", "com.agilebits.onepassword"]

    /// Can be asked without reading the clip.
    public static func isConcealed(_ types: [String]) -> Bool { !marks.isDisjoint(with: types) }

    /// Private keys, and those of well-known services, on their own or within other text. No guess.
    public static func containsKey(_ text: String) -> Bool {
        matches(text, #"-----BEGIN [A-Z ]*PRIVATE KEY|AGE-SECRET-KEY-1|otpauth(-migration)?://|://[^/\s:@]+:[^/\s@]+@"#)
            || matches(text, #"(?<![A-Za-z0-9])(sk-|[srp]k_live_|[srp]k_test_|AIza|gh[pousr]_|github_pat_|glpat-|xox[a-z]-|AKIA|ASIA|ya29\.|eyJ|hf_|npm_|SG\.)[A-Za-z0-9_.-]{16,}"#)
    }

    /// Also what a code or a password looks like, when it is all there is.
    public static func looksLikeSecret(_ text: String) -> Bool {
        if containsKey(text) { return true }
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if matches(token, #"^((G-)?\d{6,8}|\d{3}[ -]\d{3})$"#) { return true }
        return !token.contains(where: \.isWhitespace) && !isName(token) && looksGenerated(token)
    }

    private static func isName(_ token: String) -> Bool {
        // Links, with or without their scheme, and e-mail addresses.
        matches(token, #"^[A-Za-z][A-Za-z0-9+.-]*://|^(mailto|tel):|^(\w[\w-]*\.)+[a-z]{2,}([:/?#].*)?$|^[^@\s]+@([\w-]+\.)+[A-Za-z]{2,}$"#)
            // "@name", "#tag", paths, files.
            || matches(token, #"^[@#][\w.]+$|^(~|\.{0,2})/|^[A-Za-z]:\\|^[\w()+,&.-]*\.([a-z][a-z0-9]{0,9}|[A-Z][A-Z0-9]{0,5})$"#)
    }

    /// In what a generator makes, small letters, capitals, digits and symbols take turns all the time;
    /// in "iPhone15ProMax" they do so less often. Of the 23,000 long words with a digit, a symbol or a
    /// capital inside in our German and English texts, about 20 are taken for one; of random passwords
    /// with 10 to 20 characters of three kinds, 84 to 98 % are found, of those with two kinds about
    /// half. "sommer2024" can't be told from "Windows11".
    private static func looksGenerated(_ token: String) -> Bool {
        enum Kind { case small, capital, digit, symbol, mark }
        // Other scripts do without spaces.
        guard token.count >= 8, token.unicodeScalars.allSatisfy({ $0.value < 0x250 || !$0.properties.isAlphabetic }) else { return false }
        // What iOS suggests.
        if matches(token, #"^(?=.*\d)(?=.*[a-z])(?=.*[A-Z])[A-Za-z0-9]{6}(-[A-Za-z0-9]{6}){2}$"#) { return true }
        let kinds = token.map { c -> Kind in
            if c.isNumber { return .digit }
            if c.isLetter { return c.isUppercase ? .capital : .small }
            return "@#$%^~|\\§=".contains(c) ? .symbol : .mark
        }
        // Without the number at the end of a word.
        guard let last = kinds.lastIndex(where: { $0 == .small || $0 == .capital }), let first = kinds.firstIndex(where: { $0 != .symbol && $0 != .mark }),
              first < last else { return false }
        let turns = zip(kinds[first..<last], kinds[(first + 1)...last]).filter { a, b in
            a != b && a != .mark && b != .mark && !(a == .capital && b == .small)
        }.count
        let share = Double(turns) / Double(kinds.filter { $0 != .mark }.count)
        if kinds.count >= 20, share >= 0.25 { return true }
        // Two kinds are enough where they keep alternating, but not for sizes (1920x1080).
        if kinds.count >= 10, share >= 0.35, !matches(token, #"^\d+(x\d+)+[a-z]*$"#) { return true }
        return Set(kinds).subtracting([.mark]).count > 2 && share >= (kinds[first...last].contains(.symbol) ? 0.25 : 0.3)
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
}
