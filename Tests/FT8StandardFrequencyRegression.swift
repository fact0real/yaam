// Run with: swiftc -parse-as-library Tests/FT8StandardFrequencyRegression.swift YAAM/FT8StandardFrequency.swift -o /tmp/yaam-ft8-standard-frequency && /tmp/yaam-ft8-standard-frequency
import Foundation

@main
struct FT8StandardFrequencyRegression {
    static func main() {
        let expected: [String: String] = [
            "160M": "1.840000", "80M": "3.573000", "60M": "5.357000",
            "40M": "7.074000", "30M": "10.136000", "20M": "14.074000",
            "17M": "18.100000", "15M": "21.074000", "12M": "24.915000",
            "10M": "28.074000", "6M": "50.313000"
        ]
        precondition(FT8StandardFrequency.bands.count == expected.count)
        for band in FT8StandardFrequency.bands {
            precondition(FT8StandardFrequency.frequencyMHz(for: band) == expected[band], "Unexpected FT8 frequency for \(band)")
        }
        precondition(FT8StandardFrequency.frequencyMHz(for: "40m") == "7.074000", "Band matching is case-insensitive")
        precondition(FT8StandardFrequency.frequencyMHz(for: "2M") == nil, "Unsupported bands must not get an invented frequency")
        print("FT8 standard-frequency regression passed")
    }
}
