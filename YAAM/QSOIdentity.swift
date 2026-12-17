//
//  QSOIdentity.swift
//  YAAM
//

import Foundation

/// One canonical, lossless identity for matching the same QSO across imports,
/// persistence, and confirmation services.
nonisolated enum QSOIdentity {
    static func exactKey(fields: [String: String]) -> String {
        let call = clean(fields["CALL"] ?? "")
        let date = normalizedDate(fields["QSO_DATE"] ?? "")
        let time = normalizedTime(fields["TIME_ON"] ?? fields["TIME_OFF"] ?? "")
        let band = resolvedBand(fields)
        let mode = effectiveMode(fields)

        guard !call.isEmpty, date.count == 8, time.count == 6 else { return "" }
        return "\(call)|\(date)|\(time)|\(band)|\(mode)"
    }

    static func relaxedKey(fields: [String: String]) -> String {
        let call = clean(fields["CALL"] ?? "")
        let date = normalizedDate(fields["QSO_DATE"] ?? "")
        guard !call.isEmpty, date.count == 8 else { return "" }
        return "\(call)|\(date)|\(resolvedBand(fields))|\(effectiveMode(fields))"
    }

    /// Key based on CALL|DATE|TIME|BAND (independent of MODE)
    static func baseKey(fields: [String: String]) -> String {
        let call = clean(fields["CALL"] ?? "")
        let date = normalizedDate(fields["QSO_DATE"] ?? "")
        let time = normalizedTime(fields["TIME_ON"] ?? fields["TIME_OFF"] ?? "")
        let band = resolvedBand(fields)
        guard !call.isEmpty, date.count == 8, time.count == 6 else { return "" }
        return "\(call)|\(date)|\(time)|\(band)"
    }

    /// Key based on CALL|DATE|BAND for grouping duplicate clusters regardless of time/mode
    static func callDateBandKey(fields: [String: String]) -> String {
        let call = clean(fields["CALL"] ?? "")
        let date = normalizedDate(fields["QSO_DATE"] ?? "")
        let band = resolvedBand(fields)
        guard !call.isEmpty, date.count == 8 else { return "" }
        return "\(call)|\(date)|\(band)"
    }

    /// eQSL matches two logs when the QSO times are within one hour (eQSL FAQ, topic 1058).
    static let eqslTimeToleranceSeconds = 3_600

    /// Index of the closest unclaimed candidate for `incoming`: same CALL, compatible band and mode,
    /// TIME_ON within `toleranceSeconds` (nearest first, lowest index on ties). A missing time or band on either
    /// side still matches, as before, but only after every timed candidate. Without CALL and an 8-digit date
    /// nothing matches.
    static func bestToleranceMatch(
        incoming: [String: String],
        candidates: [[String: String]],
        claimed: Set<Int> = [],
        toleranceSeconds: Int
    ) -> Int? {
        let call = clean(incoming["CALL"] ?? "")
        let date = normalizedDate(incoming["QSO_DATE"] ?? "")
        guard !call.isEmpty, date.count == 8 else { return nil }
        let band = resolvedBand(incoming)
        let mode = effectiveMode(incoming)
        let instant = utcInstant(incoming)
        var best: (index: Int, delta: Int)?
        for (index, candidate) in candidates.enumerated() where !claimed.contains(index) {
            guard clean(candidate["CALL"] ?? "") == call else { continue }
            let candidateDate = normalizedDate(candidate["QSO_DATE"] ?? "")
            let candidateBand = resolvedBand(candidate)
            guard band.isEmpty || candidateBand.isEmpty || band == candidateBand,
                  areModesCompatible(mode, effectiveMode(candidate)) else { continue }
            let delta: Int
            if let a = instant, let b = utcInstant(candidate) {
                let elapsed = abs(a.timeIntervalSince(b))
                guard elapsed <= Double(toleranceSeconds) else { continue }
                delta = Int(elapsed)
            } else {
                // Missing or invalid timestamps must never create a match across different dates.
                guard candidateDate == date else { continue }
                delta = Int.max
            }
            if best == nil || delta < best!.delta { best = (index, delta) }
        }
        return best?.index
    }

    /// Returns true if two modes are equal, or if either mode is missing/empty, or if they represent compatible digital modes.
    static func areModesCompatible(_ mode1: String, _ mode2: String) -> Bool {
        let m1 = clean(mode1)
        let m2 = clean(mode2)
        if m1.isEmpty || m2.isEmpty { return true }
        if m1 == m2 { return true }
        let digitalModes: Set<String> = ["FT8", "FT4", "JT65", "JT9", "MSK144", "Q65", "JS8", "DATA", "DIGI"]
        if digitalModes.contains(m1) && (m2 == "DATA" || m2 == "DIGI") { return true }
        if digitalModes.contains(m2) && (m1 == "DATA" || m1 == "DIGI") { return true }
        return false
    }

    /// Matches a minute-rounded copy to a second-precision copy of the same contact.
    /// This deliberately requires the same UTC minute, compatible mode, and frequency
    /// within 1 kHz so nearby valid contacts are not collapsed by a broad time window.
    static func isRoundedMinuteDuplicate(_ lhs: [String: String], _ rhs: [String: String]) -> Bool {
        let lhsKey = callDateBandKey(fields: lhs)
        guard !lhsKey.isEmpty, lhsKey == callDateBandKey(fields: rhs),
              areModesCompatible(effectiveMode(lhs), effectiveMode(rhs)),
              let lhsTime = secondsFromMidnight(lhs),
              let rhsTime = secondsFromMidnight(rhs),
              lhsTime / 60 == rhsTime / 60 else {
            return false
        }

        let lhsSecond = lhsTime % 60
        let rhsSecond = rhsTime % 60
        guard (lhsSecond == 0) != (rhsSecond == 0),
              let lhsFrequency = frequencyMHz(lhs["FREQ"] ?? ""),
              let rhsFrequency = frequencyMHz(rhs["FREQ"] ?? "") else {
            return false
        }
        return abs(lhsFrequency - rhsFrequency) <= 0.001
    }

    /// Returns true if two records describe the same underlying QSO, accounting for missing mode or slight timestamp variations.
    static func isSameQSO(lhs: [String: String], rhs: [String: String], timeToleranceSeconds: Int = 0) -> Bool {
        let sdrId1 = lhs["APP_SDR_CONTROL_ID"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let sdrId2 = rhs["APP_SDR_CONTROL_ID"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !sdrId1.isEmpty && !sdrId2.isEmpty && sdrId1.caseInsensitiveCompare(sdrId2) == .orderedSame {
            return true
        }

        let call1 = clean(lhs["CALL"] ?? "")
        let call2 = clean(rhs["CALL"] ?? "")
        guard !call1.isEmpty, call1 == call2 else { return false }

        let date1 = normalizedDate(lhs["QSO_DATE"] ?? "")
        let date2 = normalizedDate(rhs["QSO_DATE"] ?? "")
        guard date1.count == 8, date2.count == 8 else { return false }

        let band1 = resolvedBand(lhs)
        let band2 = resolvedBand(rhs)
        guard !band1.isEmpty, band1 == band2 else { return false }

        let mode1 = effectiveMode(lhs)
        let mode2 = effectiveMode(rhs)
        guard areModesCompatible(mode1, mode2) else { return false }

        guard let first = utcInstant(lhs), let second = utcInstant(rhs) else { return false }
        return abs(first.timeIntervalSince(second)) <= Double(timeToleranceSeconds)
    }

    /// Incoming records that are not already in `existing`: same CALL, DATE and BAND, compatible mode and
    /// TIME_ON within `toleranceSeconds` count as the same QSO (a missing time counts as a match, as before).
    /// Accepted records join the comparison set, so two different QSOs in one download are both kept.
    static func newRecords(_ incoming: [[String: String]], existing: [[String: String]], toleranceSeconds: Int) -> [[String: String]] {
        var buckets: [String: [[String: String]]] = [:]
        func bucket(_ fields: [String: String]) -> String {
            let call = clean(fields["CALL"] ?? "")
            guard !call.isEmpty, normalizedDate(fields["QSO_DATE"] ?? "").count == 8 else { return "" }
            return "\(call)|\(resolvedBand(fields))"
        }
        for record in existing { buckets[bucket(record), default: []].append(record) }
        var result: [[String: String]] = []
        for record in incoming {
            let key = bucket(record)
            guard !key.isEmpty else { continue }
            let known = (buckets[key] ?? []).contains { other in
                guard areModesCompatible(effectiveMode(record), effectiveMode(other)) else { return false }
                if let a = utcInstant(record), let b = utcInstant(other) {
                    return abs(a.timeIntervalSince(b)) <= Double(toleranceSeconds)
                }
                return normalizedDate(record["QSO_DATE"] ?? "") == normalizedDate(other["QSO_DATE"] ?? "")
            }
            if !known {
                buckets[key, default: []].append(record)
                result.append(record)
            }
        }
        return result
    }

    /// Validated UTC instant: comparing seconds-of-day alone loses contacts spanning midnight.
    private static func utcInstant(_ fields: [String: String]) -> Date? {
        var stamp = fields
        if normalizedTime(fields["TIME_ON"] ?? "").isEmpty,
           !normalizedTime(fields["TIME_OFF"] ?? "").isEmpty {
            stamp["TIME_ON"] = fields["TIME_OFF"]
            if let offDate = fields["QSO_DATE_OFF"], !offDate.isEmpty { stamp["QSO_DATE"] = offDate }
        }
        let day = normalizedDate(stamp["QSO_DATE"] ?? "")
        guard day.count == 8, let seconds = secondsFromMidnight(stamp),
              let year = Int(day.prefix(4)), let month = Int(day.dropFirst(4).prefix(2)),
              let date = Int(day.suffix(2)) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = DateComponents(year: year, month: month, day: date)
        guard let midnight = calendar.date(from: parts),
              calendar.dateComponents([.year, .month, .day], from: midnight) == parts else { return nil }
        return midnight.addingTimeInterval(Double(seconds))
    }

    static func normalizedTime(_ value: String) -> String {
        let digits = String(value.filter(\.isNumber))
        if digits.count == 4 { return digits + "00" }
        if digits.count >= 6 { return String(digits.prefix(6)) }
        return ""
    }

    static func secondsFromMidnight(_ fields: [String: String]) -> Int? {
        let time = normalizedTime(fields["TIME_ON"] ?? fields["TIME_OFF"] ?? "")
        guard time.count == 6,
              let hour = Int(time.prefix(2)),
              let minute = Int(time.dropFirst(2).prefix(2)),
              let second = Int(time.dropFirst(4).prefix(2)),
              hour < 24,
              minute < 60,
              second < 60 else {
            return nil
        }
        return hour * 3_600 + minute * 60 + second
    }

    static func resolvedBand(_ fields: [String: String]) -> String {
        let explicit = normalizedBand(fields["BAND"] ?? "")
        if !explicit.isEmpty { return explicit }
        return inferredBand(from: fields["FREQ"] ?? "") ?? ""
    }

    static func effectiveMode(_ fields: [String: String]) -> String {
        let submode = clean(fields["SUBMODE"] ?? "")
        return submode.isEmpty ? clean(fields["MODE"] ?? "") : submode
    }

    static func normalizedDate(_ value: String) -> String {
        String(value.filter(\.isNumber).prefix(8))
    }

    private static func normalizedBand(_ value: String) -> String {
        value
            .uppercased()
            .replacingOccurrences(of: "METERS", with: "M")
            .replacingOccurrences(of: "METER", with: "M")
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func clean(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private static func inferredBand(from rawValue: String) -> String? {
        let upper = rawValue.uppercased()
        let isKilohertz = upper.contains("KHZ")
        let isHertz = !isKilohertz && upper.contains("HZ") && !upper.contains("MHZ")
        let cleanValue = rawValue
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "MHz", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "kHz", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "Hz", with: "", options: .caseInsensitive)
        guard var frequency = Double(cleanValue), frequency > 0 else { return nil }
        if isHertz || (!isKilohertz && frequency >= 1_000_000) {
            frequency /= 1_000_000
        } else if isKilohertz {
            frequency /= 1_000
        }

        return frequencyBandRanges.first(where: { $0.0.contains(frequency) })?.1
    }

    private static func frequencyMHz(_ rawValue: String) -> Double? {
        let upper = rawValue.uppercased()
        let numeric = rawValue
            .replacingOccurrences(of: ",", with: ".")
            .filter { $0.isNumber || $0 == "." }
        guard var value = Double(numeric), value > 0 else { return nil }
        if upper.contains("GHZ") {
            value *= 1_000
        } else if upper.contains("KHZ") {
            value /= 1_000
        } else if (upper.contains("HZ") && !upper.contains("MHZ")) || value >= 1_000_000 {
            value /= 1_000_000
        }
        return value
    }

    private static let frequencyBandRanges: [(ClosedRange<Double>, String)] = [
        (0.1357...0.1378, "2190M"), (0.472...0.479, "630M"), (1.8...2.0, "160M"),
        (3.5...4.0, "80M"), (5.0...5.5, "60M"), (7.0...7.3, "40M"),
        (10.1...10.15, "30M"), (14.0...14.35, "20M"), (18.068...18.168, "17M"),
        (21.0...21.45, "15M"), (24.89...24.99, "12M"), (28.0...29.7, "10M"),
        (50.0...54.0, "6M"), (69.9...71.0, "4M"), (144.0...148.0, "2M"),
        (219.0...225.0, "1.25M"), (420.0...450.0, "70CM"), (902.0...928.0, "33CM"),
        (1_240.0...1_300.0, "23CM"), (2_300.0...2_450.0, "13CM"),
        (3_300.0...3_500.0, "9CM"), (5_650.0...5_925.0, "6CM"),
        (10_000.0...10_500.0, "3CM"), (24_000.0...24_250.0, "1.25CM")
    ]
}
