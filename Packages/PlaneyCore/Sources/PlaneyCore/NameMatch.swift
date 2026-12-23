import Foundation

public enum NameMatch {
    /// ¿Puede ser la misma persona? Tolera orden, tildes, mayúsculas y nombres pegados ("GARCIALOPEZ/ANAMARIA").
    public static func plausible(_ passenger: String, profile: String) -> Bool {
        let a = tokens(passenger), b = tokens(profile)
        guard !a.isEmpty, !b.isEmpty else { return true }
        return b.contains { t in a.contains { $0 == t || (t.count >= 3 && $0.contains(t)) || ($0.count >= 3 && t.contains($0)) } }
    }

    private static func tokens(_ s: String) -> [String] {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
            .split { !$0.isLetter }.map(String.init)
            .filter { $0.count > 1 && !["mr", "mrs", "ms", "de", "da", "do", "del", "la"].contains($0) }
    }
}
