import Foundation
@testable import YAAM

@main
struct ConfirmationOpportunityRegression {
    static func main() {
        let confirmedCameroon = QSORecordModel(fields: [
            "COUNTRY": "Cameroon",
            "BAND": "20M",
            "GRIDSQUARE": "JJ11aa",
            "LOTW_QSL_RCVD": "Y"
        ])
        let newCameroonBandAndGrid = QSORecordModel(fields: [
            "COUNTRY": "Cameroon",
            "BAND": "17M",
            "GRIDSQUARE": "JJ22zz"
        ])
        let existingCameroonBandAndGrid = QSORecordModel(fields: [
            "COUNTRY": "Cameroon",
            "BAND": "20M",
            "GRIDSQUARE": "JJ11bb"
        ])
        let confirmedSouthAfrica = QSORecordModel(fields: [
            "COUNTRY": "Republic of South Africa",
            "FREQ": "14.074",
            "LAT": "-30.0",
            "LON": "25.0",
            "QSL_RCVD": "Y"
        ])
        let pendingSouthAfrica = QSORecordModel(fields: [
            "COUNTRY": "South Africa",
            "BAND": "17m",
            "LAT": "-31.0",
            "LON": "26.0"
        ])

        let index = ConfirmationOpportunityIndex(records: [
            confirmedCameroon,
            newCameroonBandAndGrid,
            existingCameroonBandAndGrid,
            confirmedSouthAfrica,
            pendingSouthAfrica
        ])

        let newCredit = require(index.opportunity(for: newCameroonBandAndGrid.id))
        precondition(newCredit.addsCountryBandCredit)
        precondition(newCredit.addsGridCredit)
        precondition(newCredit.grid == "JJ22")

        let existingCredit = require(index.opportunity(for: existingCameroonBandAndGrid.id))
        precondition(!existingCredit.addsCountryBandCredit)
        precondition(!existingCredit.addsGridCredit)

        let cameroon = require(index.countryBandCoverage.first { $0.country == "Cameroon" })
        precondition(cameroon.bands.first { $0.band == "20m" }?.state == .confirmed)
        precondition(cameroon.bands.first { $0.band == "17m" }?.state == .worked)
        precondition(cameroon.bands.first { $0.band == "15m" }?.state == .needed)

        let southAfrica = require(index.countryBandCoverage.first { $0.country == "South Africa" })
        precondition(southAfrica.bands.first { $0.band == "20m" }?.state == .confirmed)
        precondition(southAfrica.bands.first { $0.band == "17m" }?.state == .worked)
        precondition(index.opportunity(for: pendingSouthAfrica.id)?.grid != nil)

        // A country confirmation on one band must not suppress a new country-band
        // opportunity from the bulk DXCC email recipient list.
        let ti5rrConfirmed = QSORecordModel(fields: [
            "CALL": "TI5RR",
            "COUNTRY": "Costa Rica",
            "BAND": "20M",
            "LOTW_QSL_RCVD": "Y"
        ])
        let ti5rrNewBand = QSORecordModel(fields: [
            "CALL": "TI5RR",
            "COUNTRY": "Costa Rica",
            "BAND": "17M",
            "EMAIL": "ti5rr@example.net"
        ])
        let ti5rrRecipients = makeUnconfirmedDXCCRecipients(records: [ti5rrConfirmed, ti5rrNewBand])
        precondition(ti5rrRecipients.map(\.callsign) == ["TI5RR"])
        precondition(ti5rrRecipients[0].qsos.map { $0["BAND"] } == ["17M"])

        // Kosovo DXCC entity verification
        let kosovo = require(index.countryBandCoverage.first { $0.country == "Kosovo" })
        precondition(!kosovo.isWorked)
        precondition(!kosovo.isConfirmed)
        precondition(kosovo.neededBandCount > 0)

        // Verify Kosovo callsign resolution with empty COUNTRY field
        let kosovoCallsignQSO = QSORecordModel(fields: [
            "CALL": "Z60A",
            "BAND": "20m",
            "LOTW_QSL_RCVD": "Y"
        ])
        let kosovoIndex = ConfirmationOpportunityIndex(records: [kosovoCallsignQSO])
        let workedKosovo = require(kosovoIndex.countryBandCoverage.first { $0.country == "Kosovo" })
        precondition(workedKosovo.isConfirmed)
        precondition(workedKosovo.bands.first { $0.band == "20m" }?.state == .confirmed)

        // Unknown country cards must remain filterable even when the ADIF country is blank,
        // and band filtering must use the same frequency fallback as Statistics.
        let unresolvedContact = QSORecordModel(fields: [
            "CALL": "QQ0UNKNOWN",
            "FREQ": "7.074",
            "MODE": "FT8"
        ])
        precondition(ConfirmationOpportunityIndex.countryFilterLabel(for: unresolvedContact) == "Unknown")
        precondition(ConfirmationOpportunityIndex.matchesCountryFilter(for: unresolvedContact, selectedCountries: ["Unknown"]))
        precondition(ConfirmationOpportunityIndex.matchesBandFilter(for: unresolvedContact, selectedBand: "40M"))

        let placeholderCountryWithKnownCall = QSORecordModel(fields: [
            "CALL": "EA3JIC",
            "COUNTRY": "Unknown",
            "BAND": "20M"
        ])
        precondition(ConfirmationOpportunityIndex.countryFilterLabel(for: placeholderCountryWithKnownCall) != "Unknown")
        precondition(!ConfirmationOpportunityIndex.matchesCountryFilter(for: placeholderCountryWithKnownCall, selectedCountries: ["Unknown"]))

        print("Confirmation opportunity regression tests passed.")
    }

    private static func require<T>(_ value: T?) -> T {
        guard let value else { fatalError("Expected regression fixture value") }
        return value
    }
}
