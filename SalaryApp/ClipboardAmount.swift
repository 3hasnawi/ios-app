import Foundation

/// Match Money.format precision while leaving out grouping and currency symbols.
nonisolated enum ClipboardAmount {
    static func text(_ amount: Double) -> String? {
        guard amount.isFinite else { return nil }
        return amount.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never).precision(.fractionLength(0...2)))
    }
}
