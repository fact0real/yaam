import Foundation

@main struct QRZIncomingArchiveRegression {
    static func main() throws {
        func request(_ summary: String, key: String = "42") -> QRZIncomingConfirmation {
            QRZIncomingConfirmation(callsign: "W1AW", qsoDate: "20261020", requestedAt: "", rawSummary: summary, qsoID: key)
        }
        var archive = QRZIncomingRecoveryArchive()
        archive.refresh([request("First page summary")])
        archive.refresh([request("Updated summary")])
        precondition(archive.requests.count == 1 && archive.requests[0].rawSummary == "Updated summary")
        let sameDate = QRZIncomingConfirmation(callsign: "K1ABC", qsoDate: "20261020", requestedAt: "2026-10-20 12:34:56", rawSummary: "Current", qsoID: "43")
        let differentDate = QRZIncomingConfirmation(callsign: "N0OLD", qsoDate: "20261019", requestedAt: "2026-10-20 12:34:56", rawSummary: "Current but not time-eligible", qsoID: "44")
        archive.refresh([request("Updated summary"), sameDate, differentDate])
        precondition(Set(archive.currentRequests.map(\.recoveryKey)) == ["42", "43", "44"], "Only requests returned by the latest refresh are current")
        archive.refresh([])
        precondition(archive.requests.count == 3 && archive.lastReturnedKeys.isEmpty, "QRZ disappearance must not discard recovery cases")
        precondition(archive.currentRequests.isEmpty, "Archived cases must not be automatically checked after QRZ removes them")
        archive.refresh([sameDate])
        precondition(archive.currentRequests.map(\.recoveryKey) == ["43"], "Incoming must contain only the latest returned requests")
        precondition(archive.requests.count == 3, "Historical cases remain available separately")
        let manual = QRZIncomingConfirmation(callsign: "N0MAN", qsoDate: "", requestedAt: "", rawSummary: "Manual recovery", qsoID: "manual:test")
        archive.retain(manual)
        precondition(!archive.currentRequests.contains(manual), "Manual recovery must never appear as a QRZ Incoming request")
        let restored = try JSONDecoder().decode(QRZIncomingRecoveryArchive.self, from: JSONEncoder().encode(archive))
        precondition(restored == archive, "Cases survive restart without claiming QRZ presence")
        var otherStation = QRZIncomingRecoveryArchive()
        otherStation.refresh([request("Different station", key: "99")])
        precondition(!otherStation.requests.contains { $0.recoveryKey == "42" })
        for saved in archive.requests { archive.remove(saved) }
        precondition(archive.requests.isEmpty)
        let legacy = #"{"callsign":"W1AW","qsoDate":"20261020","requestedAt":"","rawSummary":"Legacy"}"#.data(using: .utf8)!
        let old = try JSONDecoder().decode(QRZIncomingConfirmation.self, from: legacy)
        precondition(old.recoveryKey == old.id && old.qsoID.isEmpty)
        print("QRZ Incoming archive regression passed: stable IDs, disappearing requests, restart and legacy requests")
    }
}
