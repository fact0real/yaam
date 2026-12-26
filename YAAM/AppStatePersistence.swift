//
//  AppStatePersistence.swift
//  YAAM
//

import Combine
import Foundation

enum YAAMPersistenceError: LocalizedError {
    case databaseUnavailable
    case noActiveStation
    case workspaceNotLoaded
    case cannotDeleteActiveStation
    case importUnavailable

    var errorDescription: String? {
        switch self {
        case .databaseUnavailable: return "The protected YAAM database is unavailable."
        case .noActiveStation: return "Choose an active station profile first."
        case .workspaceNotLoaded: return "The active logbook has not finished loading, so YAAM refused to overwrite its saved QSOs."
        case .cannotDeleteActiveStation: return "Activate another profile before deleting this station."
        case .importUnavailable: return "The selected file could not be read as an ADIF or SmartSDR log."
        }
    }
}

extension AppState {
    func isSelfContact(_ fields: [String: String]) -> Bool {
        SelfContactPolicy.isSelfContact(fields: fields, profileCallsign: activeStationProfile?.normalizedCallsign ?? "")
    }

    func excludingSelfContacts(_ records: [QSORecordModel], profileCallsign: String? = nil) -> [QSORecordModel] {
        let station = profileCallsign ?? activeStationProfile?.normalizedCallsign ?? ""
        return records.filter { !SelfContactPolicy.isSelfContact(fields: $0.fields, profileCallsign: station) }
    }

    var activeStationProfile: StationProfile? {
        guard let activeStationProfileID else { return nil }
        return stationProfiles.first { $0.id == activeStationProfileID }
    }

    var effectiveStationGrid: String {
        let home = activeStationProfile?.grid ?? ""
        return RoverModeEngine.shared.effectiveGrid(homeGrid: home)
    }

    var effectiveStationCoordinate: GeoCoordinate {
        let homeCoord: GeoCoordinate
        if let prof = activeStationProfile {
            if !prof.grid.isEmpty, let box = MaidenheadGridEngine.boundingBox(for: prof.grid) {
                homeCoord = box.center
            } else if let lat = Double(prof.latitude), let lon = Double(prof.longitude) {
                homeCoord = GeoCoordinate(latitude: lat, longitude: lon)
            } else {
                homeCoord = GeoCoordinate(latitude: 0, longitude: 0)
            }
        } else {
            homeCoord = GeoCoordinate(latitude: 0, longitude: 0)
        }
        return RoverModeEngine.shared.effectiveCoordinate(homeCoordinate: homeCoord)
    }

    var isRoverActive: Bool {
        RoverModeEngine.shared.isRoverActive
    }

    func handleRoverModeChanged() {
        let effGrid = effectiveStationGrid
        let effCoord = effectiveStationCoordinate

        // 1. Refresh Weather Safety Radar for rover location
        Task { @MainActor in
            await StationWeatherSafetyEngine.shared.refresh(forcedGrid: effGrid)
        }

        // 2. Refresh 6m Magic Band telemetry
        SixMeterPropagationEngine.shared.setHomeLocation(
            grid: effGrid,
            latitude: String(effCoord.latitude),
            longitude: String(effCoord.longitude)
        )

        // 3. Update DX Cluster spotter distance calculation
        dxClusterClient.updateHomeGrid(effGrid)

        // 4. Force UI change notification
        objectWillChange.send()
    }

    var activeQRZAPIKey: String {
        if let profileID = activeStationProfileID {
            let profileKey = CredentialVault.stationQRZAPIKey(profileID: profileID)
            if !profileKey.isEmpty { return profileKey }
        }
        return CredentialVault.value(for: .qrzAPIKey)
    }

    var protectedDatabaseURL: URL? {
        logbookDatabase?.databaseURL
    }

    func configurePersistentStorage() {
        do {
            let database = try LogbookDatabase()
            logbookDatabase = database

            var profiles = try database.loadStationProfiles()
            if profiles.isEmpty {
                let profile = legacyStationProfile()
                try database.saveStationProfile(profile)
                profiles = [profile]
            }

            stationProfiles = profiles
            let savedID = UserDefaults.standard.string(forKey: "activeStationProfileID").flatMap(UUID.init(uuidString:))
            let legacyCall = legacyCallsign()
            activeStationProfileID = profiles.first(where: { $0.id == savedID })?.id
                ?? profiles.first(where: { $0.normalizedCallsign == legacyCall })?.id
                ?? profiles.first?.id

            if let profile = activeStationProfile {
                UserDefaults.standard.set(profile.id.uuidString, forKey: "activeStationProfileID")
                syncLegacyStationDefaults(with: profile)
            }

            try migrateLegacyMasterLogsIfNeeded(using: database)
            try migrateCountryNamesIfNeeded(using: database)
            let recoveredLegacyQSOCount = recoverLegacyNearDuplicateCleanupIfNeeded(using: database)
            let removedSelfContacts = try database.removeSelfContacts()
            if removedSelfContacts > 0 {
                appendLog("Removed \(removedSelfContacts) impossible self-contact QSO(s) from all station profiles after creating a database backup.")
            }
            stationProfiles = try database.loadStationProfiles()
            if !stationProfiles.contains(where: { $0.id == activeStationProfileID }) {
                activeStationProfileID = stationProfiles.first?.id
            }
            if activeStationProfile?.normalizedCallsign == "NOCALL",
               let activeID = activeStationProfileID,
               (try? database.qsoCount(profileID: activeID)) == 0,
               let populatedProfile = stationProfiles.first(where: {
                   ((try? database.qsoCount(profileID: $0.id)) ?? 0) > 0
               }) {
                activeStationProfileID = populatedProfile.id
                UserDefaults.standard.set(populatedProfile.id.uuidString, forKey: "activeStationProfileID")
            }
            if let profile = activeStationProfile {
                UserDefaults.standard.set(profile.id.uuidString, forKey: "activeStationProfileID")
                syncLegacyStationDefaults(with: profile)
            }
            if convertDatabaseProfileID == nil {
                convertDatabaseProfileID = activeStationProfileID
            }

            createDailyBackupIfNeeded(using: database)
            refreshDatabaseSafetyState()
            databaseStatus = recoveredLegacyQSOCount > 0
                ? "Recovered \(recoveredLegacyQSOCount) QSOs safely"
                : "Protected database ready"
        } catch {
            databaseStatus = error.localizedDescription
            appendLog("Protected database setup failed: \(error.localizedDescription)")
        }
    }

    func persistCurrentWorkspace(reason: String, replaceMissingRecords: Bool = false) throws {
        guard let database = logbookDatabase else { throw YAAMPersistenceError.databaseUnavailable }
        guard let profileID = activeStationProfileID else { throw YAAMPersistenceError.noActiveStation }
        guard loadedWorkspaceProfileID == profileID else { throw YAAMPersistenceError.workspaceNotLoaded }
        let records = qsoRecords.map { PersistedQSO(id: $0.id, index: $0.index, fields: $0.fields) }
        try workspaceSaveQueue.sync {
            try database.saveWorkspace(
                profileID: profileID,
                headers: tableHeaders,
                records: records,
                replaceMissingRecords: replaceMissingRecords
            )
        }
        try database.recordAudit(action: "workspace-saved", detail: "\(reason): \(records.count) QSOs", profileID: profileID)
        databaseStatus = "Saved \(records.count) QSOs"
    }

    /// Commit the canonical local log and its upload intents together; a crash cannot split them.
    func persistIncomingRecovery(jobs: [QSLQueueJob]) throws {
        guard let database = logbookDatabase else { throw YAAMPersistenceError.databaseUnavailable }
        guard let profileID = activeStationProfileID else { throw YAAMPersistenceError.noActiveStation }
        guard loadedWorkspaceProfileID == profileID else { throw YAAMPersistenceError.workspaceNotLoaded }
        let records = qsoRecords.map { PersistedQSO(id: $0.id, index: $0.index, fields: $0.fields) }
        try workspaceSaveQueue.sync {
            _ = try database.createBackup(reason: "Before verified Incoming recovery")
            try database.saveWorkspace(
                profileID: profileID, headers: tableHeaders, records: records,
                replaceMissingRecords: false, pendingQSLJobs: jobs,
                auditDetail: "Verified contact saved with \(jobs.count) upload intent(s)"
            )
        }
        databaseStatus = "Saved \(records.count) QSOs"
    }

    func saveStationProfile(_ proposedProfile: StationProfile, qrzAPIKey: String? = nil) throws {
        guard let database = logbookDatabase else { throw YAAMPersistenceError.databaseUnavailable }
        var profile = proposedProfile
        profile.normalize()
        if let message = profile.validationMessage() {
            throw LogbookDatabaseError.unavailable(message)
        }

        try database.saveStationProfile(profile)
        if let qrzAPIKey {
            _ = CredentialVault.setStationQRZAPIKey(qrzAPIKey, profileID: profile.id)
        }
        stationProfiles = try database.loadStationProfiles()

        if activeStationProfileID == profile.id {
            syncLegacyStationDefaults(with: profile)
        }
        refreshDatabaseSafetyState()
    }

    func makeNewStationProfile() -> StationProfile {
        StationProfile(
            name: "New Station",
            callsign: activeStationProfile?.normalizedCallsign ?? "",
            country: activeStationProfile?.country ?? "",
            radioModel: activeStationProfile?.radioModel ?? "",
            powerWatts: activeStationProfile?.powerWatts ?? 100,
            antennaDescription: activeStationProfile?.antennaDescription ?? "",
            antennaHeightMeters: activeStationProfile?.antennaHeightMeters ?? 10
        )
    }

    func duplicateStationProfile(_ source: StationProfile) throws -> StationProfile {
        var copy = source
        copy.id = UUID()
        copy.name = "\(source.name) Copy"
        copy.createdAt = Date()
        copy.updatedAt = Date()
        try saveStationProfile(copy)
        return copy
    }

    func activateStationProfile(_ profile: StationProfile) throws {
        guard stationProfiles.contains(where: { $0.id == profile.id }) else {
            throw YAAMPersistenceError.noActiveStation
        }
        if activeStationProfileID == profile.id { return }

        if logbookDatabase != nil, activeStationProfileID != nil {
            try persistCurrentWorkspace(reason: "Station switch")
        }
        activeStationProfileID = profile.id
        UserDefaults.standard.set(profile.id.uuidString, forKey: "activeStationProfileID")
        syncLegacyStationDefaults(with: profile)
        try logbookDatabase?.recordAudit(action: "station-profile-activated", detail: profile.displayTitle, profileID: profile.id)
        loadMasterLogbook()
        loadQSLHubState()
        loadQRZIncomingCache()
        updateMobileCompanionSnapshot()
        refreshDatabaseSafetyState()
    }

    func deleteStationProfile(_ profile: StationProfile) throws {
        guard activeStationProfileID != profile.id else {
            throw YAAMPersistenceError.cannotDeleteActiveStation
        }
        guard let database = logbookDatabase else { throw YAAMPersistenceError.databaseUnavailable }
        try database.deleteStationProfile(id: profile.id)
        _ = CredentialVault.deleteStationCredentials(profileID: profile.id)
        stationProfiles = try database.loadStationProfiles()
        refreshDatabaseSafetyState()
    }

    func setActiveStationQRZAPIKey(_ value: String) {
        guard let profileID = activeStationProfileID else {
            _ = CredentialVault.set(value, for: .qrzAPIKey)
            return
        }
        _ = CredentialVault.setStationQRZAPIKey(value, profileID: profileID)
    }

    func prepareImportReview(from url: URL) {
        guard !isAutoPi8LogbookSyncRunning else {
            presentPersistenceError(LogbookDatabaseError.unavailable("AutoPi8 Hub sync is updating the log. Try the import again when it finishes."))
            return
        }
        if !isMasterMode {
            loadMasterLogbook()
        }
        let destinationProfileID = activeStationProfileID
        let existingRecords = qsoRecords
        isLoading = true
        appendLog("Reading \(url.lastPathComponent) for import review...")

        Task { @MainActor in
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    let parsed = try LogFileReader.loadWithSecurityScopedAccess(from: url)
                    let review = ImportReviewAnalyzer.analyze(
                        sourceName: url.lastPathComponent,
                        sourceURL: url,
                        sourceFormat: parsed.format,
                        destinationProfileID: destinationProfileID,
                        headers: parsed.headers,
                        incoming: parsed.records,
                        existing: existingRecords
                    )
                    return (parsed, review)
                }.value

                guard activeStationProfileID == destinationProfileID else {
                    throw LogbookDatabaseError.unavailable(
                        "The active station changed while the source log was being read. Choose the file again for the current station."
                    )
                }

                pendingImportReview = result.1
                showImportReviewSheet = true
                isLoading = false
                var details = "Import review prepared for \(result.0.records.count) \(result.0.format.title) record(s)"
                if result.0.ignoredDeletedRecordCount > 0 {
                    details += "; \(result.0.ignoredDeletedRecordCount) deleted record(s) ignored"
                }
                if result.0.validationIssueCount > 0 {
                    details += "; \(result.0.validationIssueCount) record(s) need validation"
                }
                appendLog(details + ".")
            } catch {
                isLoading = false
                presentPersistenceError(error)
            }
        }
    }

    func setImportReviewSelection(itemID: UUID, selected: Bool) {
        guard var review = pendingImportReview,
              let index = review.items.firstIndex(where: { $0.id == itemID }) else { return }
        review.items[index].isSelected = selected
        pendingImportReview = review
    }

    func selectImportReviewItems(kind: ImportReviewKind, selected: Bool) {
        guard var review = pendingImportReview else { return }
        for index in review.items.indices where review.items[index].kind == kind {
            if kind != .duplicate && kind != .invalid {
                review.items[index].isSelected = selected
            }
        }
        pendingImportReview = review
    }

    func cancelPendingImport() {
        pendingImportReview = nil
        showImportReviewSheet = false
    }

    func commitPendingImport() {
        guard !isLoading else { return }
        guard !isAutoPi8LogbookSyncRunning else {
            presentPersistenceError(LogbookDatabaseError.unavailable("AutoPi8 Hub sync is updating the log. Try the import again when it finishes."))
            return
        }
        guard let review = pendingImportReview else { return }
        guard let destinationProfileID = review.destinationProfileID,
              destinationProfileID == activeStationProfileID else {
            presentPersistenceError(LogbookDatabaseError.unavailable("The active station changed after this review was prepared. Reopen the source log for the current station."))
            return
        }
        let selected = review.items.filter(\.isSelected)
        guard !selected.isEmpty else {
            presentPersistenceError(LogbookDatabaseError.unavailable("Select at least one new or updated QSO."))
            return
        }

        do {
            if let database = logbookDatabase {
                _ = try database.createBackup(reason: "Before importing \(review.sourceName)")
            }

            var updated = 0
            // Prepare the entire import before publishing it. Mutating each element of
            // qsoRecords triggers its observer, which compares the whole workspace.
            let originalRecords = qsoRecords
            let originalHeaders = tableHeaders
            let startingRevision = qsoRecordsRevision
            var importedRecords = originalRecords
            var addedRecordIDs = Set<UUID>()
            for item in selected {
                switch item.kind {
                case .newQSO, .potentialConflict:
                    let fields = stationTaggedFields(item.incomingFields)
                    guard !isSelfContact(fields) else { continue }
                    let record = QSORecordModel(index: importedRecords.count + 1, fields: fields)
                    importedRecords.append(record)
                    addedRecordIDs.insert(record.id)
                case .confirmationUpdate:
                    guard let targetID = item.matchingRecordID,
                          let index = importedRecords.firstIndex(where: { $0.id == targetID }) else { continue }
                    let mergedFields = ImportReviewAnalyzer.mergeUpdate(
                        incoming: item.incomingFields,
                        into: importedRecords[index].fields
                    )
                    guard !isSelfContact(mergedFields) else { continue }
                    importedRecords[index].fields = mergedFields
                    updated += 1
                case .duplicate, .invalid:
                    continue
                }
            }

            for index in importedRecords.indices { importedRecords[index].index = index + 1 }
            isLoading = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                let merged = await Task.detached(priority: .userInitiated) {
                    SDRControlMergeEngine.merge(
                        localRecords: importedRecords,
                        incomingFields: [],
                        allowRoundedMinuteMatches: true
                    )
                }.value

                guard self.activeStationProfileID == destinationProfileID,
                      self.loadedWorkspaceProfileID == destinationProfileID else {
                    self.isLoading = false
                    return
                }
                guard self.qsoRecordsRevision == startingRevision else {
                    self.isLoading = false
                    self.presentPersistenceError(LogbookDatabaseError.unavailable(
                        "The log changed during import. YAAM kept the newer contacts; reopen the source log and retry."
                    ))
                    return
                }

                let survivingAdded = merged.records.filter { addedRecordIDs.contains($0.id) }.count
                let consolidated = merged.removedDuplicates
                var importedHeaders = review.headers + selected.flatMap { Array($0.incomingFields.keys) }
                importedHeaders.append(contentsOf: merged.records.flatMap { Array($0.fields.keys) })
                var nextHeaders = originalHeaders
                for header in importedHeaders where !nextHeaders.contains(header) { nextHeaders.append(header) }

                do {
                    self.qsoRecords = merged.records
                    self.tableHeaders = nextHeaders
                    try self.persistCurrentWorkspace(
                        reason: "Imported \(review.sourceName)",
                        replaceMissingRecords: consolidated > 0
                    )
                    if survivingAdded > 0 {
                        ConfirmationSyncCheckpointStore.invalidate(profileID: destinationProfileID)
                        self.appendLog("Confirmation baseline will be rebuilt because the import added \(survivingAdded) QSO(s).")
                    }
                    self.refreshAwardProgress()
                    self.updateMobileCompanionSnapshot()
                    try self.logbookDatabase?.recordAudit(
                        action: "log-imported",
                        detail: "\(review.sourceName): \(survivingAdded) added, \(updated) updated, \(consolidated) duplicates consolidated",
                        profileID: self.activeStationProfileID
                    )
                    self.pendingImportReview = nil
                    self.showImportReviewSheet = false
                    self.isLoading = false
                    self.refreshDatabaseSafetyState()
                    self.alertTitle = "Import Complete"
                    self.alertMessage = "Added \(survivingAdded) new QSO(s), updated \(updated) existing QSO(s), and consolidated \(consolidated) duplicate row(s). A restore point was created first."
                    self.showAlert = true
                    self.playActivitySound(.success)
                } catch {
                    self.qsoRecords = originalRecords
                    self.tableHeaders = originalHeaders
                    self.isLoading = false
                    self.presentPersistenceError(error)
                }
            }
        } catch {
            presentPersistenceError(error)
        }
    }

    func refreshDatabaseSafetyState() {
        guard let database = logbookDatabase else { return }
        backupSnapshots = database.listBackups()
        recentDatabaseAuditEvents = (try? database.recentAuditEvents(limit: 40)) ?? []
    }

    func createManualDatabaseBackup() {
        guard let database = logbookDatabase else {
            presentPersistenceError(YAAMPersistenceError.databaseUnavailable)
            return
        }
        do {
            try persistCurrentWorkspace(reason: "Before manual backup")
            _ = try database.createBackup(reason: "Manual restore point")
            refreshDatabaseSafetyState()
            databaseStatus = "Restore point created"
            playActivitySound(.success)
        } catch {
            presentPersistenceError(error)
        }
    }

    func restoreDatabaseBackup(_ snapshot: BackupSnapshot) {
        guard let database = logbookDatabase else {
            presentPersistenceError(YAAMPersistenceError.databaseUnavailable)
            return
        }
        do {
            try persistCurrentWorkspace(reason: "Before restore")
            _ = try database.createBackup(reason: "Automatic rollback before restore")
            try database.restoreBackup(snapshot)
            stationProfiles = try database.loadStationProfiles()
            if !stationProfiles.contains(where: { $0.id == activeStationProfileID }) {
                activeStationProfileID = stationProfiles.first?.id
            }
            if let profile = activeStationProfile {
                UserDefaults.standard.set(profile.id.uuidString, forKey: "activeStationProfileID")
                syncLegacyStationDefaults(with: profile)
                ConfirmationSyncCheckpointStore.invalidate(profileID: profile.id)
            }
            loadMasterLogbook()
            loadQSLHubState()
            loadQRZIncomingCache()
            updateMobileCompanionSnapshot()
            refreshDatabaseSafetyState()
            databaseStatus = "Restored \(snapshot.reason)"
            alertTitle = "Restore Complete"
            alertMessage = "The protected logbook was restored to \(snapshot.createdAt.formatted(date: .abbreviated, time: .shortened))."
            showAlert = true
            playActivitySound(.success)
        } catch {
            presentPersistenceError(error)
        }
    }

    func checkDatabaseIntegrity() {
        guard let database = logbookDatabase else {
            presentPersistenceError(YAAMPersistenceError.databaseUnavailable)
            return
        }
        do {
            let result = try database.integrityCheck()
            databaseStatus = result.lowercased() == "ok" ? "Integrity check passed" : result
            playActivitySound(result.lowercased() == "ok" ? .success : .failure)
        } catch {
            presentPersistenceError(error)
        }
    }

    func createDestructiveCheckpointIfNeeded(reason: String) -> Bool {
        guard isMasterMode else { return true }
        guard let database = logbookDatabase else {
            presentPersistenceError(YAAMPersistenceError.databaseUnavailable)
            return false
        }
        if let lastDestructiveCheckpointDate,
           Date().timeIntervalSince(lastDestructiveCheckpointDate) < 60 {
            return true
        }
        do {
            try persistCurrentWorkspace(reason: reason)
            _ = try database.createBackup(reason: reason)
            lastDestructiveCheckpointDate = Date()
            refreshDatabaseSafetyState()
            return true
        } catch {
            presentPersistenceError(error)
            return false
        }
    }

    private func legacyStationProfile() -> StationProfile {
        let defaults = UserDefaults.standard
        return StationProfile(
            name: "Primary Station",
            callsign: legacyCallsign(),
            grid: defaults.string(forKey: "stationGrid") ?? "",
            radioModel: defaults.string(forKey: "radioModel") ?? "",
            powerWatts: max(defaults.integer(forKey: "radioPowerWatts"), 1),
            antennaDescription: defaults.string(forKey: "antennaDescription") ?? "",
            antennaHeightMeters: max(defaults.integer(forKey: "antennaHeightMeters"), 0)
        )
    }

    private func legacyCallsign() -> String {
        let defaults = UserDefaults.standard
        let candidates = [
            defaults.string(forKey: "operatorCallsign"),
            defaults.string(forKey: "stationCallsign"),
            defaults.string(forKey: "qrzUsername")
        ]
        return candidates.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
            .first(where: { !$0.isEmpty }) ?? "NOCALL"
    }

    private func syncLegacyStationDefaults(with profile: StationProfile) {
        let defaults = UserDefaults.standard
        defaults.set(profile.normalizedCallsign, forKey: "operatorCallsign")
        defaults.set(profile.normalizedCallsign, forKey: "stationCallsign")
        defaults.set(profile.normalizedGrid, forKey: "stationGrid")
        defaults.set(profile.radioModel, forKey: "radioModel")
        defaults.set(profile.powerWatts, forKey: "radioPowerWatts")
        defaults.set(profile.antennaDescription, forKey: "antennaDescription")
        defaults.set(profile.antennaHeightMeters, forKey: "antennaHeightMeters")
        defaults.set(profile.lotwStationLocation, forKey: "lotwStationLocation")
        defaults.set(profile.eqslQTHNickname, forKey: "eqslQTHNickname")

        OnTheAirMonitorService.shared.setStation(
            callsign: profile.normalizedCallsign,
            grid: profile.normalizedGrid,
            latitude: Double(profile.latitude),
            longitude: Double(profile.longitude)
        )

        SignalFootprintEngine.shared.setStation(
            callsign: profile.normalizedCallsign,
            grid: profile.normalizedGrid,
            latitude: Double(profile.latitude),
            longitude: Double(profile.longitude)
        )

        // A refusal that a screen shows for the previous callsign no longer applies. The quick-log status line
        // is shared with other messages, so only a refusal is taken off it.
        if TransmitIdentity.isIdentityRefusal(quickLogStatus) { quickLogStatus = "Ready" }
        NotificationCenter.default.post(name: TransmitIdentity.identityChanged, object: nil)
    }

    private func migrateLegacyMasterLogsIfNeeded(using database: LogbookDatabase) throws {
        let fm = FileManager.default
        guard let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let directory = appSupport.appendingPathComponent("YAAM/MasterLogs", isDirectory: true)
        let files = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let legacyLogs = files.filter {
            $0.lastPathComponent.hasPrefix("MasterLogbook_") && ["adi", "adif"].contains($0.pathExtension.lowercased())
        }
        guard !legacyLogs.isEmpty else { return }

        var createdPreMigrationBackup = false
        for url in legacyLogs {
            let migrationKey = "migration.legacy-adif.\(url.lastPathComponent.lowercased())"

            let stem = url.deletingPathExtension().lastPathComponent
            let rawCallsign = String(stem.dropFirst("MasterLogbook_".count)).uppercased()
            let profile: StationProfile
            if let existing = stationProfiles.first(where: { $0.normalizedCallsign == rawCallsign }) {
                profile = existing
            } else {
                let imported = StationProfile(name: "Imported Station", callsign: rawCallsign.isEmpty ? "NOCALL" : rawCallsign)
                try database.saveStationProfile(imported)
                stationProfiles.append(imported)
                profile = imported
            }

            let existingCount = try database.qsoCount(profileID: profile.id)
            if existingCount > 0 {
                try database.setMetadata("1", for: migrationKey)
                continue
            }
            guard let content = (try? String(contentsOf: url, encoding: .utf8))
                ?? (try? String(contentsOf: url, encoding: .isoLatin1)) else { continue }
            let parsed = parseADIF(content: content)
            guard !parsed.records.isEmpty else {
                try database.setMetadata("1", for: migrationKey)
                continue
            }

            if !createdPreMigrationBackup {
                _ = try database.createBackup(reason: "Before legacy ADIF migration")
                createdPreMigrationBackup = true
            }
            let records = parsed.records.enumerated().map { offset, fields in
                PersistedQSO(id: UUID(), index: offset + 1, fields: stationTaggedFields(fields, profile: profile))
            }
            try database.saveWorkspace(profileID: profile.id, headers: parsed.headers, records: records)
            try database.setMetadata("1", for: migrationKey)
            try database.recordAudit(
                action: "legacy-adif-migrated",
                detail: "\(url.lastPathComponent): \(records.count) QSOs",
                profileID: profile.id
            )
        }

        if createdPreMigrationBackup {
            _ = try database.createBackup(reason: "After legacy ADIF migration")
        }
    }

    private func migrateCountryNamesIfNeeded(using database: LogbookDatabase) throws {
        let migrationKey = "migration.country-name-normalization.v2"
        guard try database.metadata(for: migrationKey) != "1" else { return }

        var normalizedWorkspaces: [(profileID: UUID, headers: [String], records: [PersistedQSO])] = []
        var normalizedProfiles: [StationProfile] = []
        var changedQSOCount = 0

        for profile in stationProfiles {
            let workspace = try database.loadWorkspace(profileID: profile.id)
            var profileChangedQSOCount = 0
            let records = workspace.records.map { record -> PersistedQSO in
                let normalized = CountryNameNormalizer.normalizedFields(record.fields)
                if normalized.changed { profileChangedQSOCount += 1 }
                return PersistedQSO(id: record.id, index: record.index, fields: normalized.fields)
            }
            if profileChangedQSOCount > 0 {
                changedQSOCount += profileChangedQSOCount
                normalizedWorkspaces.append((profile.id, workspace.headers, records))
            }

            let canonicalProfileCountry = canonicalCountryName(profile.country)
            if canonicalProfileCountry != profile.country {
                var normalizedProfile = profile
                normalizedProfile.country = canonicalProfileCountry
                normalizedProfile.updatedAt = Date()
                normalizedProfiles.append(normalizedProfile)
            }
        }

        guard !normalizedWorkspaces.isEmpty || !normalizedProfiles.isEmpty else {
            try database.setMetadata("1", for: migrationKey)
            return
        }

        _ = try database.createBackup(reason: "Before country name normalization")
        for workspace in normalizedWorkspaces {
            try database.saveWorkspace(
                profileID: workspace.profileID,
                headers: workspace.headers,
                records: workspace.records
            )
        }
        for profile in normalizedProfiles {
            try database.saveStationProfile(profile)
        }
        try database.setMetadata("1", for: migrationKey)
        try database.recordAudit(
            action: "country-names-normalized",
            detail: "Normalized \(changedQSOCount) QSO country value(s) and \(normalizedProfiles.count) station profile(s).",
            profileID: nil
        )
        appendLog("Country names normalized safely in \(changedQSOCount) saved QSO(s). A restore point was created first.")
    }

    private func recoverLegacyNearDuplicateCleanupIfNeeded(using database: LogbookDatabase) -> Int {
        let repairKey = "repair.legacy-near-duplicate-cleanup.v1"
        guard (try? database.metadata(for: repairKey)) == nil else { return 0 }
        guard let source = database.listBackups().first(where: {
            $0.reason.localizedCaseInsensitiveContains("before automatic duplicate cleanup")
        }) else {
            return 0
        }

        do {
            let retainedBackupCount = max(60, database.listBackups().count + 2)
            _ = try database.createBackup(
                reason: "Before recovering QSOs removed by legacy duplicate cleanup",
                retainCount: retainedBackupCount
            )
            let report = try database.recoverQSOsRemovedByLegacyNearDuplicateCleanup(from: source)
            try database.setMetadata(
                "completed|\(source.id)|\(report.recoveredCount)",
                for: repairKey
            )
            appendLog(
                "Legacy duplicate-cleanup repair checked \(source.id): recovered \(report.recoveredCount) QSO(s) with distinct UTC times; current and exact-duplicate records were preserved."
            )
            guard report.recoveredCount > 0 else { return 0 }

            alertTitle = "Logbook Recovered"
            alertMessage = "YAAM safely restored \(report.recoveredCount) contacts with distinct UTC times that an older five-minute duplicate cleanup had removed. Your current contacts were preserved, exact duplicates were not restored, and a fresh restore point was created first."
            showAlert = true
            return report.recoveredCount
        } catch {
            appendLog("Legacy duplicate-cleanup repair was skipped safely: \(error.localizedDescription)")
            try? database.recordAudit(
                action: "legacy-near-duplicate-cleanup-recovery-failed",
                detail: error.localizedDescription,
                profileID: nil
            )
            return 0
        }
    }

    private func createDailyBackupIfNeeded(using database: LogbookDatabase) {
        guard (try? database.qsoCount()) ?? 0 > 0 else { return }
        let latest = database.listBackups().first?.createdAt ?? .distantPast
        guard Date().timeIntervalSince(latest) >= 86_400 else { return }
        _ = try? database.createBackup(reason: "Automatic daily restore point")
    }

    func stationTaggedFields(_ fields: [String: String], profile explicitProfile: StationProfile? = nil) -> [String: String] {
        guard let profile = explicitProfile ?? activeStationProfile else { return fields }
        var tagged = fields
        tagged["APP_YAAM_STATION_PROFILE_ID"] = profile.id.uuidString
        if (tagged["STATION_CALLSIGN"] ?? "").isEmpty { tagged["STATION_CALLSIGN"] = profile.normalizedCallsign }

        // Rover Mode override for outgoing QSOs if active and configured
        if let session = RoverModeEngine.shared.activeSession,
           !session.isExpired,
           session.stampInOutgoingQSOs,
           !session.targetGrid.isEmpty {
            tagged["MY_GRIDSQUARE"] = session.targetGrid
            if let box = MaidenheadGridEngine.boundingBox(for: session.targetGrid) {
                tagged["MY_LAT"] = String(format: "%.4f", box.center.latitude)
                tagged["MY_LON"] = String(format: "%.4f", box.center.longitude)
            }
        } else {
            if (tagged["MY_GRIDSQUARE"] ?? "").isEmpty, !profile.normalizedGrid.isEmpty { tagged["MY_GRIDSQUARE"] = profile.normalizedGrid }
            if (tagged["MY_LAT"] ?? "").isEmpty, !profile.latitude.isEmpty { tagged["MY_LAT"] = profile.latitude }
            if (tagged["MY_LON"] ?? "").isEmpty, !profile.longitude.isEmpty { tagged["MY_LON"] = profile.longitude }
        }
        if (tagged["MY_DXCC"] ?? "").isEmpty, !profile.dxccCode.isEmpty { tagged["MY_DXCC"] = profile.dxccCode }
        if (tagged["MY_CQ_ZONE"] ?? "").isEmpty, !profile.cqZone.isEmpty { tagged["MY_CQ_ZONE"] = profile.cqZone }
        if (tagged["MY_ITU_ZONE"] ?? "").isEmpty, !profile.ituZone.isEmpty { tagged["MY_ITU_ZONE"] = profile.ituZone }
        return CountryNameNormalizer.normalizedFields(tagged).fields
    }

    private func presentPersistenceError(_ error: Error) {
        databaseStatus = error.localizedDescription
        alertTitle = "Logbook Safety"
        alertMessage = error.localizedDescription
        showAlert = true
        appendLog("Logbook safety operation failed: \(error.localizedDescription)")
        playActivitySound(.failure)
    }

    func loadDatabaseQSOsForExport(profileID: UUID?) throws -> (headers: [String], records: [[String: String]]) {
        guard let database = logbookDatabase else { throw YAAMPersistenceError.databaseUnavailable }
        let (headers, records) = try database.loadWorkspaceQSOs(profileID: profileID)
        let dicts = records.map { $0.fields }
        return (headers, dicts)
    }

    func fetchDatabaseQSOStats(profileID: UUID?) -> (count: Int, firstDate: String?, lastDate: String?) {
        guard let database = logbookDatabase else { return (0, nil, nil) }
        return (try? database.databaseQSOStats(profileID: profileID)) ?? (0, nil, nil)
    }

    func totalDatabaseQSOCount(profileID: UUID? = nil) -> Int {
        guard let database = logbookDatabase else { return 0 }
        return (try? database.qsoCount(profileID: profileID)) ?? 0
    }
}
