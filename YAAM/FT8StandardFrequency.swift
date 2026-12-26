import Foundation

nonisolated enum FT8StandardFrequency {
    static let bands = ["160M", "80M", "60M", "40M", "30M", "20M", "17M", "15M", "12M", "10M", "6M"]

    /// Standard digital calling frequencies used by YAAM's band advisor, in hertz.
    static let hertzByBand: [String: UInt64] = [
        "160M": 1_840_000,
        "80M": 3_573_000,
        "60M": 5_357_000,
        "40M": 7_074_000,
        "30M": 10_136_000,
        "20M": 14_074_000,
        "17M": 18_100_000,
        "15M": 21_074_000,
        "12M": 24_915_000,
        "10M": 28_074_000,
        "6M": 50_313_000
    ]

    static func frequencyMHz(for band: String) -> String? {
        guard let hertz = hertzByBand[band.uppercased()] else { return nil }
        return String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), Double(hertz) / 1_000_000)
    }
}
