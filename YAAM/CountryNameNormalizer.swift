//
//  CountryNameNormalizer.swift
//  YAAM
//

import Foundation

/// Produces one stable display name for spelling, casing, punctuation, and
/// formal-name variants that represent the same country or DXCC entity.
/// Distinct DXCC entities are intentionally not collapsed into a parent state.
nonisolated enum CountryNameNormalizer {
    private final class LookupCache: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String: String] = [:]

        func value(for key: String, compute: () -> String) -> String {
            lock.lock()
            if let cached = values[key] {
                lock.unlock()
                return cached
            }
            lock.unlock()

            let result = compute()

            lock.lock()
            if values.count < 2_048 {
                values[key] = result
            }
            lock.unlock()
            return result
        }
    }

    private static let canonicalNameCache = LookupCache()
    private static let canonicalKeyCache = LookupCache()

    private static let aliasGroups: [(canonical: String, aliases: [String])] = [
        ("Germany", [
            "Federal Republic of Germany", "Federal Rep of Germany",
            "Fed. Rep. of Germany", "Fed Rep of Germany", "Deutschland"
        ]),
        ("Italy", ["Italian Republic", "Republic of Italy", "Italia"]),
        ("Bosnia and Herzegovina", [
            "Bosnia-Herzegovina", "Bosnia Herzegovina", "Bosnia & Herzegovina",
            "Bosnia-Herzegovin", "Bosnia and Herzegovin",
            "Republic of Bosnia and Herzegovina"
        ]),
        ("South Africa", ["Republic of South Africa", "RSA"]),
        ("Mount Athos", ["Mt Athos", "Mt. Athos"]),
        ("Rodrigues Island", [
            "Rodrigues Is.", "Rodrigues Is", "Rodrigues Isl.",
            "Rodriguez Island", "Rodriguez Is.",
            "Rodrigez Island", "Rodrigez Is.", "Rodrigez Is"
        ]),
        ("Balearic Islands", ["Balearic Is.", "Balearic Is", "Balearic Island"]),
        ("United States", [
            "USA", "United States of America", "U.S.A.", "U.S.",
            "US", "America"
        ]),
        ("South Korea", [
            "Republic of Korea", "Korea, Republic of", "Korea (Republic of)",
            "ROK"
        ]),
        ("North Korea", [
            "Democratic People's Republic of Korea", "Korea, D.P.R. of",
            "Korea DPR", "DPRK", "DPR of Korea"
        ]),
        ("Bouvet Island", ["Bouvet", "Bouvet Is."]),
        ("South Sudan", ["Republic of South Sudan"]),
        ("Kosovo", [
            "Republic of Kosovo", "Kosova", "Republic of Kosova",
            "Republic of Kosovë", "Kosovë", "Z6", "Z60", "Z61"
        ]),
        ("Slovakia", ["Slovak Republic", "Republic of Slovakia"]),
        ("Vietnam", ["Viet Nam", "Socialist Republic of Vietnam"]),
        ("Fiji", ["Fiji Islands", "Republic of Fiji"]),
        ("Czech Republic", ["Czechia", "Czech Rep.", "Czech Rep"]),
        ("Moldova", ["Republic of Moldova"]),
        ("Ireland", ["Republic of Ireland", "Eire"]),
        ("Iran", ["Islamic Republic of Iran", "Iran, Islamic Republic of"]),
        ("Pakistan", ["Pakistan (Islamic Rep of)"]),
        ("Taiwan", ["Republic of China", "ROC", "Chinese Taipei", "Formosa", "Taiwan, Province of China"]),
        ("Turkey", ["Turkiye", "Türkiye", "Republic of Turkiye", "Republic of Türkiye"]),
        ("Syria", ["Syrian Arab Republic"]),
        ("Laos", ["Lao PDR", "Lao People's Democratic Republic"]),
        ("Myanmar", ["Burma", "Myanmar / Burma", "Republic of the Union of Myanmar"]),
        ("Brunei", ["Brunei Darussalam"]),
        ("Cote d'Ivoire", ["Côte d’Ivoire", "Côte d'Ivoire", "Ivory Coast"]),
        ("Tanzania", ["United Republic of Tanzania", "Tanzania, United Republic of"]),
        ("Cape Verde", ["Cabo Verde", "Republic of Cabo Verde"]),
        ("Eswatini", ["Swaziland", "Kingdom of Eswatini"]),
        ("Gambia", ["The Gambia", "Gambia, The", "Republic of the Gambia"]),
        ("Bahamas", ["The Bahamas", "Bahamas, The", "Commonwealth of the Bahamas"]),
        ("Netherlands", ["The Netherlands", "Netherlands, The", "Kingdom of the Netherlands"]),
        ("Vatican", ["Vatican City", "Vatican City State", "Holy See"]),
        ("Macao", ["Macau", "Macao SAR", "Macao Special Administrative Region"]),
        ("Timor-Leste", ["East Timor", "Democratic Republic of Timor-Leste"]),
        ("Micronesia", ["Federated States of Micronesia", "Micronesia, Federated States of"]),
        ("Bolivia", ["Plurinational State of Bolivia", "Bolivia, Plurinational State of"]),
        ("Venezuela", ["Bolivarian Republic of Venezuela", "Venezuela, Bolivarian Republic of"]),
        ("Palestine", ["State of Palestine", "Palestinian Territory", "Palestinian Territories"]),
        ("North Macedonia", [
            "Macedonia", "Republic of North Macedonia",
            "North Macedonia (Republic of)",
            "The Former Yugoslav Republic of Macedonia", "FYROM"
        ]),
        ("Uzbekistan", ["UJ-UM Uzbekistan"]),
        ("Republic of the Congo", [
            "Republic of Congo", "Congo Republic", "Congo (Republic of the)",
            "Congo, Republic of the"
        ]),
        ("Democratic Republic of the Congo", [
            "Democratic Republic of Congo", "Congo, Democratic Republic of the",
            "Congo (Democratic Republic of the)", "DR Congo", "DRC", "Zaire"
        ]),
        ("Revillagigedo", ["Revillagigedo Islands"]),
        ("Saba & St. Eustatius", ["Saba, St Eustatius", "Saba and St Eustatius"]),
        ("Sint Maarten", ["St. Maarten", "Saint Maarten"]),
        ("Andaman & Nicobar Is.", ["Andaman and Nicobar Islands"]),
        ("Amsterdam & St. Paul Is.", ["Amsterdam and St Paul Islands"]),
        ("Republic of the Congo", ["Congo"]),
        ("Dem. Rep. of the Congo", ["Congo, Dem. Republic of"]),
        ("Heard Island", ["Heard Islands"]),
        ("Juan de Nova, Europa", ["Juan de Nova Island"]),
        ("Madeira Islands", ["Madeira Island"]),
        ("Pr. Edward & Marion Is.", ["Prince Edward and Marion Island"]),
        ("St. Helena", ["St Helena Island"]),
        ("Tristan da Cunha & Gough", ["Tristan da Cunha and Gough Island"]),
        ("Eastern Kiribati", ["East Kiribati"]),
        ("Kure Island", ["Kure Atoll"]),
        ("Midway Island", ["Midway Islands"]),
        ("Pitcairn Island", ["Pitcairn Islands"]),
        ("Rotuma Island", ["Rotuma"]),
        ("Western Kiribati", ["West Kiribati"]),
        ("Curacao", ["Curaçao"]),
        ("Reunion", ["Réunion", "Reunion Island", "Réunion Island", "Reunion Is.", "Reunion I."]),
        ("Aland Islands", ["Åland Islands", "Aland Is.", "Åland Is.", "Aland"]),
        ("Sao Tome and Principe", ["São Tomé and Príncipe", "Sao Tome & Principe"]),
        ("Trinidad and Tobago", ["Trinidad & Tobago"]),
        ("San Felix & San Ambrosio", ["San Felix"]),
        ("South Georgia Island", ["South Georgia Islands"]),
        ("St. Peter & St. Paul", ["St Peter & St Paul Rocks", "St. Peter & St. Paul Rocks"]),
        ("Trindade & Martim Vaz", ["Trindade and Martim Vaz Island"]),
        ("United Arab Emirates", ["UAE", "U.A.E."]),
        ("United Nations HQ", ["United Nations Hq", "UN HQ", "United Nations Headquarters"]),
        ("ITU HQ", ["Itu Hq", "International Telecommunication Union HQ"]),
        ("Isle of Man", ["Isle Of Man"]),
        ("Franz Josef Land", ["Franz Joseph Land", "Franz-Josef Land", "Franz Josef Lnd"]),
        ("San Andres and Providencia", [
            "San Andres Island", "San Andrés Island", "San Andres Is.", "San Andres",
            "San Andrés", "San Andres & Providencia", "San Andres and Providencia"
        ]),
        ("Antarctica", ["Antarctic", "South Pole"]),
        ("Mozambique", ["Republic of Mozambique", "Mocambique", "Moçambique"]),
        ("Saint Helena", ["St. Helena", "St Helena", "St Helena Island"]),
        ("Ascension Island", ["Ascension", "Ascension Is."]),
        ("Tristan da Cunha", ["Tristan Da Cunha"]),
        ("Svalbard", ["Spitsbergen", "Svalbard and Jan Mayen", "Svalbard & Jan Mayen"]),
        ("Jan Mayen", ["Jan Mayen Island"]),
        ("Bonaire", ["Bonaire, Sint Eustatius and Saba", "Bonaire, Saba & St. Eustatius"]),
        ("Saint Barthelemy", ["St. Barthelemy", "St Barthelemy", "Saint Barthélemy", "St. Barts", "St Barts"]),
        ("Saint Kitts and Nevis", ["St. Kitts and Nevis", "St Kitts and Nevis", "St. Kitts & Nevis", "St Kitts & Nevis"]),
        ("Saint Lucia", ["St. Lucia", "St Lucia"]),
        ("Saint Vincent and the Grenadines", ["St. Vincent and the Grenadines", "St. Vincent & Grenadines", "St. Vincent", "St Vincent"]),
        ("Saint Pierre and Miquelon", ["St. Pierre and Miquelon", "St. Pierre & Miquelon", "St Pierre & Miquelon"]),
        ("Papua New Guinea", ["PNG", "Papua N.G."]),
        ("Dominican Republic", ["Dom. Rep.", "Dominican Rep."]),
        ("Equatorial Guinea", ["Eq. Guinea", "Republic of Equatorial Guinea"]),
        ("Central African Republic", ["CAR", "C.A.R.", "Central Africa", "Central African Rep."]),
        ("Seychelles", ["Seychelles Is.", "Seychelles Islands"])
    ]

    private static let aliasMap: [String: String] = {
        var result: [String: String] = [:]
        for group in aliasGroups {
            for value in [group.canonical] + group.aliases {
                result[rawComparisonKey(value)] = group.canonical
            }
        }
        return result
    }()

    static func canonicalName(_ rawValue: String) -> String {
        canonicalNameCache.value(for: rawValue) {
            let cleaned = cleanedDisplayValue(rawValue)
            guard !cleaned.isEmpty else { return "" }
            if let canonical = aliasMap[rawComparisonKey(cleaned)] {
                return canonical
            }
            return normalizedFallbackCase(cleaned)
        }
    }

    /// Stable key for grouping, filtering, and lookups after alias resolution.
    static func canonicalKey(_ rawValue: String) -> String {
        canonicalKeyCache.value(for: rawValue) {
            rawComparisonKey(canonicalName(rawValue))
        }
    }

    /// All known aliases for a country (including canonical name)
    static func aliases(for country: String) -> [String] {
        let canonical = canonicalName(country)
        guard let group = aliasGroups.first(where: { $0.canonical == canonical }) else {
            return [country]
        }
        return [group.canonical] + group.aliases
    }

    /// Returns true if either the country name or any of its known aliases/variants match the search query
    static func matchesSearch(country: String, query: String) -> Bool {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return true }
        if country.localizedCaseInsensitiveContains(trimmedQuery) {
            return true
        }
        for alias in aliases(for: country) {
            if alias.localizedCaseInsensitiveContains(trimmedQuery) {
                return true
            }
        }
        return false
    }

    static func normalizedFields(_ fields: [String: String]) -> (fields: [String: String], changed: Bool) {
        var result = fields
        var changed = false
        for key in Array(fields.keys) where ["COUNTRY", "MY_COUNTRY"].contains(key.uppercased()) {
            guard let value = fields[key], !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let canonical = canonicalName(value)
            if canonical != value {
                result[key] = canonical
                changed = true
            }
        }
        return (result, changed)
    }

    private static func cleanedDisplayValue(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\u{2010}", with: "-")
            .replacingOccurrences(of: "\u{2011}", with: "-")
            .replacingOccurrences(of: "\u{2012}", with: "-")
            .replacingOccurrences(of: "\u{2013}", with: "-")
            .replacingOccurrences(of: "\u{2014}", with: "-")
            .replacingOccurrences(of: "\u{2018}", with: "'")
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func rawComparisonKey(_ value: String) -> String {
        let folded = cleanedDisplayValue(value)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
            .replacingOccurrences(of: "&", with: " and ")

        let scalars = folded.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) ? Character(String(scalar)) : " "
        }
        return String(scalars)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    private static func normalizedFallbackCase(_ value: String) -> String {
        let letters = value.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        let hasUppercase = letters.contains { CharacterSet.uppercaseLetters.contains($0) }
        let hasLowercase = letters.contains { CharacterSet.lowercaseLetters.contains($0) }
        guard !(hasUppercase && hasLowercase) else { return value }

        var titled = value.lowercased().capitalized(with: Locale(identifier: "en_US_POSIX"))
        for word in ["And", "Of", "The", "In"] {
            titled = titled.replacingOccurrences(of: " \(word) ", with: " \(word.lowercased()) ")
        }
        return titled
    }
}

nonisolated func canonicalCountryName(_ country: String) -> String {
    CountryNameNormalizer.canonicalName(country)
}
