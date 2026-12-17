//
//  CallsignEntityRegression.swift
//  YAAM
//
//  Which DXCC entity a callsign written with "/" belongs to.
//  Run from the repository root:
//    swiftc -parse-as-library Tests/CallsignEntityRegression.swift YAAM/DXCCDatabase.swift YAAM/CountryFlagEngine.swift \
//      YAAM/CountryNameNormalizer.swift -o cer && ./cer
//  It checks the shared rule, the built-in resolver (DXCCDatabase.resolve) case by case, and that the CTY file
//  resolver (CTYDatabaseManager.lookup) uses the same rule; that one reads its data from Application Support, so
//  here it is checked in its source. Nothing opens a file outside the repository, a port or a device.
//  The operators in the checks are EA3JIC and EP2AES. A prefix before the callsign is the visited country (CEPT
//  T/R 61-01, 2.3); indicators after it (/P, /M, /QRP ...) say how the station operates; /MM (maritime mobile) and /AM
//  (aeronautical mobile) count for no DXCC entity (ARRL DXCC rules; ADIF DXCC code 0, None).
//

import Foundation

@main
struct CallsignEntityRegression {
    static var failures = 0
    static var passes = 0

    static func check(_ label: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
        if condition {
            passes += 1
            print("PASS \(label)")
        } else {
            failures += 1
            let extra = detail()
            print("FAIL \(label)" + (extra.isEmpty ? "" : "   [\(extra)]"))
        }
    }

    static func main() {
        let catalog = DXCCDatabase.allEntities
        check("all 340 active DXCC entities appear in the catalog", catalog.count == 340, "\(catalog.count)")
        check("entity names are unique", Set(catalog.map(\.entityName)).count == catalog.count)
        check("every active DXCC entity has a specific flag", catalog.allSatisfy { $0.flagEmoji != "🌐" },
              catalog.filter { $0.flagEmoji == "🌐" }.map(\.entityName).joined(separator: ", "))
        for (name, flag) in [
            ("Chagos Islands", "🇮🇴"),
            ("Chesterfield Islands", "🇫🇷"),
            ("Swains Island", "🇦🇸"),
            ("Tokelau Islands", "🇹🇰")
        ] {
            check("\(name) has its territory flag in the Station entity catalog",
                  catalog.first { $0.entityName == name }?.flagEmoji == flag)
            check("\(name) country label resolves to its flag",
                  countryToFlag(name, allowCallsignFallback: false) == flag)
            check("\(name) explicit QSO country preserves its flag",
                  DXCCDatabase.resolve(callsign: "TEST1", country: name).flagEmoji == flag)
        }
        for name in ["Banaba Island", "Temotu Province", "South Cook Islands", "ITU HQ", "United Nations HQ", "Antarctica"] {
            check("\(name) appears in the complete catalog", catalog.contains { $0.entityName == name })
        }
        check("Antarctica has its own continent", catalog.first { $0.entityName == "Antarctica" }?.continent == "AN")
        check("deleted Kingman Reef stays out of the active catalog", !catalog.contains { $0.entityName == "Kingman Reef" })
        for name in ["Austria", "Italy", "Scotland", "Svalbard", "Turkey"] {
            check("\(name) is not replaced by a CTY subdivision", catalog.contains { $0.entityName == name })
        }
        for name in ["North Korea", "Bouvet Island", "South Sudan", "San Felix & San Ambrosio", "Peter 1 Island"] {
            check("\(name) keeps its DXCC display name", catalog.contains { $0.entityName == name })
        }
        check("Turkey uses its Asian DXCC listing", catalog.first { $0.entityName == "Turkey" }?.continent == "AS")
        check("Italy uses its own DXCC continent", catalog.first { $0.entityName == "Italy" }?.continent == "EU")

        // 1. The shared rule
        for call in ["EA3JIC/MM", "EP2AES/AM", "GM/EA3JIC/MM", "ea3jic/mm "] {
            check("\(call) is maritime or aeronautical mobile: in no DXCC entity", CallsignEntityRule.isOutsideAnyEntity(call))
        }
        for call in ["EA3JIC", "EA3JIC/P", "EA3JIC/M", "MM/EA3JIC", "", "MM"] {
            check("\"\(call)\" is not maritime or aeronautical mobile", !CallsignEntityRule.isOutsideAnyEntity(call))
        }
        let stripped: [(String, String)] = [
            ("F/EA3JIC/P", "F/EA3JIC"), ("EA3JIC/EA6/P", "EA3JIC/EA6"), ("W4/EP2AES/P/QRP", "W4/EP2AES"),
            ("EA3JIC/P", "EA3JIC/P"), ("EA3JIC", "EA3JIC"), ("EA8/EA3JIC", "EA8/EA3JIC")
        ]
        for (call, expected) in stripped {
            let got = CallsignEntityRule.withoutTrailingIndicators(call)
            check("\(call) is read as \(expected)", got == expected, got)
        }

        // 2. The built-in resolver, case by case
        let entities: [(String, String)] = [
            ("EA3JIC", "Spain"), ("EA3JIC/P", "Spain"), ("EA3JIC/QRP", "Spain"), ("EA3JIC/M", "Spain"),
            ("EA3JIC/MM", "Unknown"), ("EA3JIC/AM", "Unknown"), ("EP2AES/MM", "Unknown"), ("GM/EA3JIC/MM", "Unknown"),
            ("EA3JIC/EA6", "Balearic Islands"), ("EA3JIC/EA6/P", "Balearic Islands"),
            ("F/EA3JIC", "France"), ("F/EA3JIC/P", "France"),
            ("W4/EP2AES/P", "United States"), ("W4/EP2AES/P/QRP", "United States"),
            ("EA8/EA3JIC/P", "Canary Islands"), ("KH6/EA3JIC", "Hawaii"),
            ("MM/EA3JIC", "Scotland"), ("M/EA3JIC", "England"), ("FF/EA3JIC", "France"),
            ("SV/A", "Mount Athos"), ("DR800WE", "Germany"), ("DA1ABC", "Germany"),
            ("DB1ABC", "Germany"), ("DC1ABC", "Germany"), ("DD1ABC", "Germany"),
            ("DE1ABC", "Germany"), ("DI1ABC", "Germany"), ("DN1ABC", "Germany"),
            ("DQ1ABC", "Germany"), ("DR800WE", "Germany"), ("JJ8DEN", "Japan"), ("JL4DJM", "Japan"),
            ("JO4CFV", "Japan"), ("JO1QNO", "Japan"), ("JP1ABC", "Japan"),
            ("JS1ABC", "Japan")
        ]
        for (call, expected) in entities {
            let entity = DXCCDatabase.resolve(callsign: call)
            check("\(call) resolves to \(expected)", entity.entityName == expected, entity.entityName)
        }
        for (call, country, expectedName, expectedFlag) in [
            ("DR800WE", "Germany", "Germany", "🇩🇪"),
            ("SV9ABC", "Greece", "Greece", "🇬🇷"),
            ("GI5RPG", "Northern Ireland", "Northern Ireland", "🇬🇧")
        ] {
            let entity = DXCCDatabase.resolve(callsign: call, country: country)
            check("\(call) with \(country) resolves to \(expectedName) and displays its supported flag",
                  entity.entityName == expectedName && entity.flagEmoji == expectedFlag,
                  "\(entity.entityName) / \(entity.flagEmoji)")
        }
        for (call, country) in [("7Q5MP", "Malawi"), ("TK5AE", "Corsica"), ("V640FSM", "Micronesia"), ("4U1A", "United Nations HQ")] {
            let result = DXCCDatabase.resolve(callsign: call, country: country)
            check("\(call) uses the known \(country) flag when its prefix is missing", result.flagEmoji == countryToFlag(country), result.flagEmoji)
        }
        let countryFlags: [(String, String)] = [
            ("Central Africa", "🇨🇫"), ("North Macedonia (Republic of)", "🇲🇰"),
            ("Northern Cyprus", "🇨🇾"), ("Pakistan (Islamic Rep of)", "🇵🇰"),
            ("Reunion I.", "🇷🇪"), ("Seychelles Is.", "🇸🇨"),
            ("UJ-UM Uzbekistan", "🇺🇿"), ("UK Sov. Base Areas on Cyprus", "🇬🇧")
        ]
        for (country, expected) in countryFlags {
            check("\(country) country name resolves to its flag", countryToFlag(country) == expected, countryToFlag(country))
            let result = DXCCDatabase.resolve(callsign: "", country: country)
            check("\(country) stays correct without a callsign prefix", result.flagEmoji == expected, result.flagEmoji)
        }
        for (call, country, expected) in [
            ("1B/TA1HZ", "Northern Cyprus", "🇨🇾"),
            ("FR1GZ", "Reunion Is.", "🇷🇪"),
            ("FM5GB", "Martinique", "🇲🇶"),
            ("FS4WBS", "Saint Martin", "🇲🇫")
        ] {
            let result = DXCCDatabase.resolve(callsign: call, country: country)
            check("\(call) respects its explicit \(country) location", result.flagEmoji == expected, result.flagEmoji)
        }
        check("Non-DXCC country data does not become a callsign-prefix flag", countryToFlag("Non-Dxcc") == "🌐", countryToFlag("Non-Dxcc"))
        check("Unknown country data does not become a callsign-prefix flag", DXCCDatabase.resolve(callsign: "", country: "Unknown State").flagEmoji == "🌐")
        for call in ["EA3JIC/MM", "EP2AES/AM"] {
            let entity = DXCCDatabase.resolve(callsign: call)
            check("\(call) gets no country code and no zones", entity.countryCode == "--" && entity.cqZone == 0 && entity.ituZone == 0,
                  "\(entity.countryCode) CQ \(entity.cqZone) ITU \(entity.ituZone)")
        }

        // 3. The CTY file resolver uses the same rule (checked in its source)
        let root = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath
        let ctyPath = URL(fileURLWithPath: root).appendingPathComponent("YAAM/CTYDatabaseManager.swift").path
        guard let cty = try? String(contentsOfFile: ctyPath, encoding: .utf8),
              let start = cty.range(of: "public func lookup(callsign: String)"),
              let end = cty.range(of: "public func lookup(grid: String)", range: start.upperBound..<cty.endIndex) else {
            check("CTYDatabaseManager.swift is readable and has lookup(callsign:)", false, ctyPath)
            finish()
            return
        }
        let lookup = String(cty[start.lowerBound..<end.lowerBound])
        check("CTY lookup: maritime or aeronautical mobile gives no entity",
              lookup.contains("CallsignEntityRule.isOutsideAnyEntity(clean)") && lookup.contains("return nil"))
        check("CTY lookup: trailing indicators are dropped before the prefix is chosen",
              lookup.contains("CallsignEntityRule.withoutTrailingIndicators(clean)"))
        check("CTY lookup: one list of indicators, shared with the built-in resolver",
              lookup.contains("CallsignEntityRule.operatingIndicators") && !lookup.contains("Set<String> = [\"P\""))
        check("CTY lookup: a part before the callsign is always read as a prefix (MM/EA3JIC is Scotland)",
              !lookup.contains("!portableSuffixes.contains(firstPart)"))
        finish()
    }

    static func finish() {
        print("CallsignEntityRegression: \(passes) checks pass, \(failures) fail")
        if failures > 0 { exit(1) }
        print("Callsign entity regression passed")
    }
}
