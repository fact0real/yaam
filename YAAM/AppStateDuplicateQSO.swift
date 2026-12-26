import Foundation

extension AppState {
    @MainActor
    func duplicateQSOForUpload(sourceID: UUID, date: String, time: String, band: String) async -> (Bool, String) {
        guard isOwnStationLogOpen, activeStationProfileID != nil else {
            return (false, "Open the active station's own log before duplicating a QSO.")
        }
        guard !isIncomingRecoveryBusy else {
            return (false, "Wait for the current sync or upload to finish, then try again.")
        }
        guard let source = qsoRecords.first(where: { $0.id == sourceID }),
              UploadStationPolicy.matches(source.fields, stationCallsign: currentStationCallsign) else {
            return (false, "The source QSO is no longer available in this station log.")
        }

        let normalizedDate = QSOIdentity.normalizedDate(date)
        let dateFormatter = DateFormatter()
        dateFormatter.calendar = Calendar(identifier: .gregorian)
        dateFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyyMMdd"
        dateFormatter.isLenient = false
        guard normalizedDate.count == 8,
              let parsedDate = dateFormatter.date(from: normalizedDate),
              dateFormatter.string(from: parsedDate) == normalizedDate else {
            return (false, "Enter a valid QSO date.")
        }
        let normalizedBand = band.uppercased().filter { !$0.isWhitespace }
        let normalizedTime = time.filter(\.isNumber)
        guard FT8StandardFrequency.frequencyMHz(for: normalizedBand) != nil else {
            return (false, "Choose a band with a standard FT8 frequency.")
        }
        guard normalizedTime.count == 4,
              let hour = Int(normalizedTime.prefix(2)), let minute = Int(normalizedTime.suffix(2)),
              (0...23).contains(hour), (0...59).contains(minute) else {
            return (false, "Enter a valid UTC time in hours and minutes.")
        }
        guard !source["CALL"].isEmpty, !isSelfContact(source.fields) else {
            return (false, "The source QSO needs a valid callsign before it can be duplicated.")
        }

        var fields = source.fields
        fields["QSO_DATE"] = normalizedDate
        fields.removeValue(forKey: "QSO_DATE_OFF")
        fields["TIME_ON"] = normalizedTime + "00"
        fields.removeValue(forKey: "TIME_OFF")
        fields["BAND"] = normalizedBand
        fields["FREQ"] = FT8StandardFrequency.frequencyMHz(for: normalizedBand)!
        fields["MODE"] = "FT8"
        fields["SUBMODE"] = "FT8"
        if !fields["BAND_RX", default: ""].isEmpty {
            fields["BAND_RX"] = normalizedBand
            fields["FREQ_RX"] = fields["FREQ"]
        }
        fields["STATION_CALLSIGN"] = currentStationCallsign

        let fieldsToReset: Set<String> = [
            "QSL_SENT", "QSL_RCVD", "QSLSDATE", "QSLRDATE", "LOTW_QSL_SENT", "LOTW_QSL_RCVD",
            "LOTW_QSLSDATE", "LOTW_QSLRDATE", "EQSL_QSL_SENT", "EQSL_QSL_RCVD", "EQSL_QSLSDATE",
            "EQSL_QSLRDATE", "DCL_QSL_SENT", "DCL_QSL_RCVD", "DCL_QSLSDATE", "DCL_QSLRDATE",
            "QRZLOG_QSL_RCVD", "QRZCOM_QSL_RCVD", "QRZ_QSL_RCVD", "QRZCOM_QSO_UPLOAD_STATUS",
            "QRZCOM_QSO_UPLOAD_DATE", "QRZCOM_QSO_DOWNLOAD_STATUS", "QRZCOM_QSO_DOWNLOAD_DATE",
            "CLUBLOG_QSO_UPLOAD_STATUS", "CLUBLOG_QSO_UPLOAD_DATE", "HAMQTH_QSO_UPLOAD_STATUS",
            "HAMQTH_QSO_UPLOAD_DATE", "HRDLOG_QSO_UPLOAD_STATUS", "HRDLOG_QSO_UPLOAD_DATE",
            "HAMLOGEU_QSO_UPLOAD_STATUS", "HAMLOGEU_QSO_UPLOAD_DATE"
        ]
        for key in Array(fields.keys) where fieldsToReset.contains(key.uppercased()) || key.uppercased().hasPrefix("APP_YAAM_") {
            fields.removeValue(forKey: key)
        }
        fields["APP_YAAM_DUPLICATED_FROM"] = source.id.uuidString
        fields["APP_YAAM_DUPLICATED_AT"] = ISO8601DateFormatter().string(from: Date())

        let newRecord = QSORecordModel(index: qsoRecords.count + 1, fields: fields)
        guard !qsoRecords.contains(where: {
            QSOIdentity.exactKey(fields: $0.fields) == QSOIdentity.exactKey(fields: newRecord.fields) ||
            QSOIdentity.isRoundedMinuteDuplicate($0.fields, newRecord.fields)
        }) else {
            return (false, "A QSO with the same callsign, date, time, band, and mode already exists. Nothing was saved or uploaded.")
        }

        let oldRecords = qsoRecords
        let oldHeaders = tableHeaders
        qsoRecords.append(newRecord)
        tableHeaders.append(contentsOf: fields.keys.filter { !tableHeaders.contains($0) }.sorted())
        do {
            try persistCurrentWorkspace(reason: "Duplicated QSO for upload")
        } catch {
            qsoRecords = oldRecords
            tableHeaders = oldHeaders
            return (false, "The duplicate could not be saved. Nothing was uploaded. \(error.localizedDescription)")
        }

        selectedRecordIDs = [newRecord.id]
        await syncSelectedQSOs()
        return (true, "Saved a new FT8 QSO for \(newRecord["CALL"]) on \(normalizedDate) at \(normalizedTime) UTC, \(normalizedBand), \(newRecord["FREQ"]) MHz. \(qslHubStatus)")
    }
}
