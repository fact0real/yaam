//
//  DuplicateReview.swift
//  YAAM
//

import Foundation

nonisolated struct DuplicateQSOGroup: Identifiable, Sendable {
    let id: String
    let recordIDs: [UUID]
    let keeperID: UUID
    let keeperRow: Int
    let callsign: String
    let date: String
    let time: String
    let band: String
    let mode: String
    let matchDescription: String
    let mergedFieldCount: Int
    let isAutomaticCleanupSafe: Bool

    var copyCount: Int { recordIDs.count }
    var removableCount: Int { max(0, copyCount - 1) }
}

nonisolated struct DuplicateReview: Identifiable, Sendable {
    let id = UUID()
    let stationProfileID: UUID?
    let groups: [DuplicateQSOGroup]
    var selectedGroupIDs: Set<String>

    var selectedGroups: [DuplicateQSOGroup] {
        groups.filter { selectedGroupIDs.contains($0.id) }
    }

    var selectedRemovalCount: Int {
        selectedGroups.reduce(0) { $0 + $1.removableCount }
    }

    var totalRemovalCount: Int {
        groups.reduce(0) { $0 + $1.removableCount }
    }
}

nonisolated struct DuplicateCleanupResult: Sendable {
    let records: [QSORecordModel]
    let removedCount: Int
    let mergedGroupCount: Int
}

nonisolated enum DuplicateQSOAnalyzer {
    private static let nearDuplicateWindowSeconds = 300

    static func analyze(records: [QSORecordModel], stationProfileID: UUID?) -> DuplicateReview {
        let validRecords = records.filter { !identityKey($0.fields).isEmpty || !QSOIdentity.baseKey(fields: $0.fields).isEmpty }
        let grouped = Dictionary(grouping: validRecords, by: { QSOIdentity.callDateBandKey(fields: $0.fields) })
        let groups = grouped.flatMap { _, copies in
            duplicateClusters(from: copies).compactMap(makeGroup)
        }.sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            if $0.time != $1.time { return $0.time > $1.time }
            return $0.callsign < $1.callsign
        }

        return DuplicateReview(
            stationProfileID: stationProfileID,
            groups: groups,
            selectedGroupIDs: Set(groups.filter(\.isAutomaticCleanupSafe).map(\.id))
        )
    }

    static func clean(records: [QSORecordModel], review: DuplicateReview) -> DuplicateCleanupResult {
        let selected = review.selectedGroups
        guard !selected.isEmpty else {
            return DuplicateCleanupResult(records: records, removedCount: 0, mergedGroupCount: 0)
        }

        var output = records
        var indexByID = Dictionary(uniqueKeysWithValues: output.indices.map { (output[$0].id, $0) })
        var removalIDs = Set<UUID>()
        var mergedGroupCount = 0

        for group in selected {
            guard let keeperIndex = indexByID[group.keeperID] else { continue }
            var mergedFields = output[keeperIndex].fields
            var didFindDuplicate = false

            for duplicateID in group.recordIDs where duplicateID != group.keeperID {
                guard let duplicateIndex = indexByID[duplicateID] else { continue }
                mergedFields = ImportReviewAnalyzer.mergeUpdate(
                    incoming: output[duplicateIndex].fields,
                    into: mergedFields
                )
                removalIDs.insert(duplicateID)
                didFindDuplicate = true
            }

            if didFindDuplicate {
                output[keeperIndex].fields = mergedFields
                mergedGroupCount += 1
            }
        }

        output.removeAll { removalIDs.contains($0.id) }
        for index in output.indices { output[index].index = index + 1 }
        indexByID.removeAll(keepingCapacity: false)
        return DuplicateCleanupResult(
            records: output,
            removedCount: removalIDs.count,
            mergedGroupCount: mergedGroupCount
        )
    }

    private static func duplicateClusters(from records: [QSORecordModel]) -> [[QSORecordModel]] {
        let sorted = records.sorted {
            let left = seconds($0.fields) ?? 0
            let right = seconds($1.fields) ?? 0
            if left != right { return left < right }
            return $0.index < $1.index
        }

        var clusters: [[QSORecordModel]] = []
        var visited = Set<UUID>()

        for i in 0..<sorted.count {
            let r1 = sorted[i]
            if visited.contains(r1.id) { continue }
            guard let s1 = seconds(r1.fields) else { continue }
            var cluster = [r1]

            for j in (i + 1)..<sorted.count {
                let r2 = sorted[j]
                if visited.contains(r2.id) { continue }
                guard let s2 = seconds(r2.fields) else { continue }
                if abs(s2 - s1) > nearDuplicateWindowSeconds {
                    break
                }
                if QSOIdentity.areModesCompatible(effectiveMode(r1.fields), effectiveMode(r2.fields)) {
                    cluster.append(r2)
                    visited.insert(r2.id)
                }
            }

            if cluster.count > 1 {
                visited.insert(r1.id)
                clusters.append(cluster)
            }
        }
        return clusters
    }

    private static func makeGroup(_ copies: [QSORecordModel]) -> DuplicateQSOGroup? {
        guard copies.count > 1, let keeper = copies.max(by: { keeperScore($0) < keeperScore($1) }) else {
            return nil
        }

        let times = copies.compactMap { seconds($0.fields) }
        let spread = (times.max() ?? 0) - (times.min() ?? 0)
        let mergedFields = copies
            .filter { $0.id != keeper.id }
            .reduce(keeper.fields) { merged, duplicate in
                ImportReviewAnalyzer.mergeUpdate(incoming: duplicate.fields, into: merged)
            }
        let mergedFieldCount = mergedFields.filter { key, value in
            let oldValue = keeper.fields[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return oldValue.isEmpty && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.count

        let groupMode = copies.map { effectiveMode($0.fields) }.first(where: { !$0.isEmpty }) ?? effectiveMode(keeper.fields)
        let automaticCleanupSafe = spread == 0 || (
            copies.count == 2 && QSOIdentity.isRoundedMinuteDuplicate(copies[0].fields, copies[1].fields)
        )

        return DuplicateQSOGroup(
            id: "\(QSOIdentity.callDateBandKey(fields: keeper.fields))|\(times.min() ?? 0)-\(times.max() ?? 0)",
            recordIDs: copies.map(\.id),
            keeperID: keeper.id,
            keeperRow: keeper.index,
            callsign: clean(keeper["CALL"]),
            date: cleanDigits(keeper["QSO_DATE"]),
            time: normalizeTime(keeper["TIME_ON"].isEmpty ? keeper["TIME_OFF"] : keeper["TIME_ON"]),
            band: resolvedBand(keeper.fields),
            mode: groupMode,
            matchDescription: spread == 0 ? "Exact UTC match" : "Within \(spread) seconds",
            mergedFieldCount: mergedFieldCount,
            isAutomaticCleanupSafe: automaticCleanupSafe
        )
    }

    private static func identityKey(_ fields: [String: String]) -> String {
        QSOIdentity.exactKey(fields: fields)
    }

    private static func relaxedIdentityKey(_ fields: [String: String]) -> String {
        QSOIdentity.callDateBandKey(fields: fields)
    }

    private static func keeperScore(_ record: QSORecordModel) -> Int {
        let populatedFields = record.fields.values.reduce(0) {
            $0 + ($1.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0 : 1)
        }
        return (record.isConfirmed ? 100_000 : 0) + populatedFields * 100 - record.index
    }

    private static func resolvedBand(_ fields: [String: String]) -> String {
        QSOIdentity.resolvedBand(fields)
    }

    private static func effectiveMode(_ fields: [String: String]) -> String {
        QSOIdentity.effectiveMode(fields)
    }

    private static func clean(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private static func cleanDigits(_ value: String) -> String {
        String(value.filter(\.isNumber))
    }

    private static func seconds(_ fields: [String: String]) -> Int? {
        let time = normalizeTime(fields["TIME_ON"] ?? fields["TIME_OFF"] ?? "")
        guard time.count == 6,
              let hour = Int(time.prefix(2)),
              let minute = Int(time.dropFirst(2).prefix(2)),
              let second = Int(time.dropFirst(4).prefix(2)),
              hour < 24,
              minute < 60,
              second < 60 else {
            return nil
        }
        return hour * 3600 + minute * 60 + second
    }
}

extension AppState {
    private var automaticDuplicateCleanupInterval: TimeInterval { 6 * 60 * 60 }

    func configureAutomaticDuplicateCleanup() {
        automaticDuplicateCleanupTimer?.invalidate()
        automaticDuplicateCleanupTimer = Timer.scheduledTimer(withTimeInterval: automaticDuplicateCleanupInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.runAutomaticDuplicateCleanupIfNeeded()
            }
        }
    }

    func scheduleAutomaticDuplicateCleanup(after delay: TimeInterval) {
        automaticDuplicateCleanupWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.automaticDuplicateCleanupWorkItem = nil
            self?.runAutomaticDuplicateCleanupIfNeeded()
        }
        automaticDuplicateCleanupWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func runAutomaticDuplicateCleanupIfNeeded() {
        guard isMasterMode,
              let profileID = activeStationProfileID,
              loadedWorkspaceProfileID == profileID,
              !qsoRecords.isEmpty else { return }
        guard !isLoading, !isSyncingAPI, !isAnalyzingDuplicates else {
            // Startup and sync can temporarily make the workspace unsafe to snapshot.
            // Retry soon instead of waiting for the six-hour maintenance timer.
            scheduleAutomaticDuplicateCleanup(after: 30)
            return
        }

        let records = qsoRecords
        let revision = qsoRecordsRevision
        isAnalyzingDuplicates = true
        Task { @MainActor [weak self] in
            let review = await Task.detached(priority: .utility) {
                DuplicateQSOAnalyzer.analyze(records: records, stationProfileID: profileID)
            }.value
            guard let self else { return }
            self.isAnalyzingDuplicates = false
            guard self.activeStationProfileID == profileID,
                  self.loadedWorkspaceProfileID == profileID,
                  self.qsoRecordsRevision == revision,
                  self.isMasterMode else {
                if self.activeStationProfileID == profileID,
                   self.loadedWorkspaceProfileID == profileID,
                   self.isMasterMode {
                    self.scheduleAutomaticDuplicateCleanup(after: 30)
                }
                return
            }

            let preferenceKey = "lastAutomaticDuplicateCleanup.\(profileID.uuidString.lowercased())"
            guard !review.groups.isEmpty else {
                UserDefaults.standard.set(Date(), forKey: preferenceKey)
                return
            }

            var fullReview = review
            fullReview.selectedGroupIDs = Set(review.groups.filter(\.isAutomaticCleanupSafe).map(\.id))
            guard fullReview.selectedRemovalCount > 0,
                  self.createDestructiveCheckpointIfNeeded(reason: "Before scheduled duplicate QSO consolidation") else { return }

            let result = DuplicateQSOAnalyzer.clean(records: records, review: fullReview)
            guard result.removedCount > 0 else {
                UserDefaults.standard.set(Date(), forKey: preferenceKey)
                return
            }
            self.qsoRecords = self.excludingSelfContacts(result.records)
            self.selectedRecordIDs.subtract(Set(fullReview.selectedGroups.flatMap(\.recordIDs)))
            self.autoSaveActiveWorkspace(replaceMissingRecords: true)
            self.refreshAwardProgress()
            self.updateMobileCompanionSnapshot()
            self.refreshDatabaseSafetyState()
            UserDefaults.standard.set(Date(), forKey: preferenceKey)
            self.appendLog("Scheduled duplicate cleanup consolidated \(result.mergedGroupCount) group(s) and removed \(result.removedCount) redundant QSO row(s). A recovery point was created first.")
        }
    }

    func prepareDuplicateReview() {
        guard !qsoRecords.isEmpty, !isAnalyzingDuplicates else { return }
        let records = qsoRecords
        let profileID = activeStationProfileID
        isAnalyzingDuplicates = true
        appendLog("Scanning the active station log for duplicate and near-duplicate QSOs...")

        Task { @MainActor [weak self] in
            let review = await Task.detached(priority: .userInitiated) {
                DuplicateQSOAnalyzer.analyze(records: records, stationProfileID: profileID)
            }.value
            guard let self else { return }
            self.isAnalyzingDuplicates = false
            guard self.activeStationProfileID == profileID else { return }

            if review.groups.isEmpty {
                self.alertTitle = "No Duplicates Found"
                self.alertMessage = "The active station log has no duplicate or near-duplicate QSOs in the five-minute match window."
                self.showAlert = true
                self.playActivitySound(.success)
            } else {
                self.duplicateReview = review
                self.showDuplicateReviewSheet = true
                self.appendLog("Duplicate review found \(review.groups.count) group(s) containing \(review.totalRemovalCount) extra QSO row(s).")
            }
        }
    }

    func setDuplicateGroupSelection(groupID: String, selected: Bool) {
        guard var review = duplicateReview else { return }
        if selected {
            review.selectedGroupIDs.insert(groupID)
        } else {
            review.selectedGroupIDs.remove(groupID)
        }
        duplicateReview = review
    }

    func selectAllDuplicateGroups(_ selected: Bool) {
        guard var review = duplicateReview else { return }
        review.selectedGroupIDs = selected ? Set(review.groups.map(\.id)) : []
        duplicateReview = review
    }

    func cancelDuplicateReview() {
        duplicateReview = nil
        showDuplicateReviewSheet = false
    }

    func commitDuplicateCleanup() {
        guard let review = duplicateReview,
              review.stationProfileID == activeStationProfileID,
              review.selectedRemovalCount > 0 else { return }
        guard createDestructiveCheckpointIfNeeded(reason: "Before removing duplicate QSOs") else { return }

        let result = DuplicateQSOAnalyzer.clean(records: qsoRecords, review: review)
        guard result.removedCount > 0 else { return }
        qsoRecords = excludingSelfContacts(result.records)
        selectedRecordIDs.subtract(Set(review.selectedGroups.flatMap(\.recordIDs)))
        autoSaveActiveWorkspace(replaceMissingRecords: true)
        refreshAwardProgress()
        updateMobileCompanionSnapshot()
        duplicateReview = nil
        showDuplicateReviewSheet = false
        refreshDatabaseSafetyState()
        alertTitle = "Duplicates Removed"
        alertMessage = "Removed \(result.removedCount) extra QSO row(s) from \(result.mergedGroupCount) duplicate group(s). Missing and confirmation fields were merged into the retained records, and a restore point was created first."
        showAlert = true
        appendLog("Duplicate cleanup removed \(result.removedCount) extra QSO row(s) after merging the retained records.")
        playActivitySound(.success)
    }

    @discardableResult
    func consolidateDuplicatesNow(showFeedback: Bool = true) -> Int {
        guard !qsoRecords.isEmpty else { return 0 }
        let review = DuplicateQSOAnalyzer.analyze(records: qsoRecords, stationProfileID: activeStationProfileID)
        guard !review.groups.isEmpty else {
            if showFeedback {
                alertTitle = "No Duplicates Found"
                alertMessage = "The active station log has no duplicate or near-duplicate QSOs."
                showAlert = true
            }
            return 0
        }
        var fullReview = review
        fullReview.selectedGroupIDs = Set(review.groups.map(\.id))
        guard createDestructiveCheckpointIfNeeded(reason: "Before consolidating duplicate QSOs") else { return 0 }
        let result = DuplicateQSOAnalyzer.clean(records: qsoRecords, review: fullReview)
        guard result.removedCount > 0 else { return 0 }
        qsoRecords = excludingSelfContacts(result.records)
        selectedRecordIDs.subtract(Set(fullReview.selectedGroups.flatMap(\.recordIDs)))
        autoSaveActiveWorkspace(replaceMissingRecords: true)
        refreshAwardProgress()
        updateMobileCompanionSnapshot()
        duplicateReview = nil
        showDuplicateReviewSheet = false
        refreshDatabaseSafetyState()
        if showFeedback {
            alertTitle = "Consolidation Complete"
            alertMessage = "Successfully consolidated \(result.mergedGroupCount) duplicate group(s) and removed \(result.removedCount) redundant row(s). Missing fields and confirmation statuses were merged into the retained records."
            showAlert = true
            playActivitySound(.success)
        }
        appendLog("Consolidated \(result.mergedGroupCount) duplicate group(s), removed \(result.removedCount) extra QSO row(s).")
        return result.removedCount
    }
}
