//
//  StatisticsView.swift
//  ADIF to Excel
//
//  Created by factoreal on 7/31/26.
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum CountryBandCoverageScope: String, CaseIterable, Identifiable {
    case worked = "Worked"
    case confirmed = "Confirmed"
    case all = "All DXCC"
    case needed = "Needed"

    var id: String { rawValue }
}

private enum CountryBandContinent: String, CaseIterable, Identifiable {
    case all = "All"
    case africa = "AF"
    case asia = "AS"
    case europe = "EU"
    case northAmerica = "NA"
    case oceania = "OC"
    case southAmerica = "SA"
    case antarctica = "AN"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "All Continents"
        case .africa: return "Africa"
        case .asia: return "Asia"
        case .europe: return "Europe"
        case .northAmerica: return "North America"
        case .oceania: return "Oceania"
        case .southAmerica: return "South America"
        case .antarctica: return "Antarctica"
        }
    }
    var icon: String {
        switch self {
        case .all: return "globe"
        case .africa: return "globe.europe.africa.fill"
        case .asia: return "globe.asia.australia.fill"
        case .europe: return "globe.europe.africa.fill"
        case .northAmerica, .southAmerica: return "globe.americas.fill"
        case .oceania: return "globe.asia.australia.fill"
        case .antarctica: return "snowflake"
        }
    }
}

nonisolated private enum StatisticsCountryGeographyIndex {
    static let continentByCanonicalName: [String: String] = DXCCDatabase.allEntities.reduce(into: [:]) { result, entity in
        let key = CountryNameNormalizer.canonicalKey(entity.entityName)
        if result[key] == nil { result[key] = entity.continent }
    }
}

nonisolated private struct CountryBandMatrixRowSummary: Sendable {
    let confirmed: Int
    let pending: Int
    let needed: Int

    var hasActivity: Bool { confirmed + pending > 0 }
}

nonisolated private struct CountryBandMatrixSummary: Sendable {
    var rowsByCountry: [String: CountryBandMatrixRowSummary] = [:]
    var confirmedByBand: [String: Int] = [:]
    var pendingByBand: [String: Int] = [:]
    var confirmedSlots = 0
    var pendingSlots = 0
    var workedCountries = 0
    var confirmedCountries = 0

    init(coverage: [CountryBandCoverage]) {
        for country in coverage {
            let itemsByBand = Dictionary(uniqueKeysWithValues: country.bands.map { ($0.band, $0) })
            var confirmed = 0
            var pending = 0

            for band in AmateurBandSettings.coreBands {
                guard let item = itemsByBand[band] else { continue }
                switch item.state {
                case .confirmed:
                    confirmed += 1
                    confirmedByBand[band, default: 0] += 1
                case .worked:
                    pending += 1
                    pendingByBand[band, default: 0] += 1
                case .needed:
                    break
                }
            }

            rowsByCountry[country.country] = CountryBandMatrixRowSummary(
                confirmed: confirmed,
                pending: pending,
                needed: AmateurBandSettings.coreBands.count - confirmed - pending
            )
            confirmedSlots += confirmed
            pendingSlots += pending
            if confirmed + pending > 0 { workedCountries += 1 }
            if confirmed > 0 { confirmedCountries += 1 }
        }
    }

    static func summariesByContinent(for coverage: [CountryBandCoverage]) -> [String: CountryBandMatrixSummary] {
        var groups: [String: [CountryBandCoverage]] = ["All": coverage]
        for country in coverage {
            let key = StatisticsCountryGeographyIndex.continentByCanonicalName[
                CountryNameNormalizer.canonicalKey(country.country)
            ] ?? "??"
            groups[key, default: []].append(country)
        }
        return groups.mapValues(CountryBandMatrixSummary.init(coverage:))
    }
}

private struct UnconfirmedCountryBandCard: Identifiable {
    let band: String
    let country: UnconfirmedCountryStatModel

    var id: String { "\(band)|\(country.country)" }
}

// MARK: - Interactive Log Statistics Window
struct StatisticsView: View {
    var isEmbeddedInTab: Bool = false
    @EnvironmentObject var appState: AppState
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openWindow) private var openWindow
    
    @State private var selectedTab = 7
    @State private var selectedUnconfirmedBand = "All Bands"
    @State private var countryBandSearchText = ""
    @State private var countryBandCoverageScope: CountryBandCoverageScope = .all
    @State private var countryBandContinent: CountryBandContinent = .all
    @State private var selectedCountryBandSKEDBands: Set<String> = []
    @State private var showCountryBandSKEDBandPicker = false
    @State private var snapshot = StatisticsSnapshot.empty
    @State private var snapshotGeneration = 0
    @State private var isRefreshingSnapshot = false
    @State private var showDXCCIssues = false
    @State private var followUpScope: StatisticsFollowUpScope = .creditOpportunities
    @State private var emailLookupRecordID: UUID?
    @State private var selectedCountryBandDetails: StatisticsCountryBandDetailSelection?
    @State private var confirmationReviewRecord: QSORecordModel?
    @State private var dxccEmailBatch: DXCCBulkEmailBatch?
    @State private var dxccEmailRecipients: [DXCCBulkEmailRecipient] = []
    @State private var dxccRecipientsWorker = LatestSnapshotWorker<Int, [QSORecordModel], [DXCCBulkEmailRecipient]>(debounce: .milliseconds(30))
    @ObservedObject private var competitorStore = CompetitorTrackingStore.shared
    @ObservedObject private var qrzEmailBackfillProgress = QRZEmailBackfillProgress.shared

    private var currentSnapshot: StatisticsSnapshot {
        if snapshot.totalQSOCount > 0 {
            return snapshot
        }
        if let cached = appState.cachedStatisticsSnapshot, cached.totalQSOCount > 0 {
            return cached
        }
        return snapshot
    }

    private var activeEmailLookupCallsign: String? {
        if let emailLookupRecordID,
           let record = appState.qsoRecords.first(where: { $0.id == emailLookupRecordID }) {
            return record["CALL"].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        }
        if appState.isBulkQRZEnriching, !appState.bulkQRZCurrentCallsign.isEmpty {
            return appState.bulkQRZCurrentCallsign.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        }
        if !qrzEmailBackfillProgress.currentCallsign.isEmpty {
            return qrzEmailBackfillProgress.currentCallsign.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        }
        return nil
    }

    private var unconfirmedBandOptions: [String] {
        ["All Bands"] + currentSnapshot.unconfirmedBandCountryStatistics.map(\.band)
    }

    private var visibleUnconfirmedBandCountryStatistics: [UnconfirmedBandCountryStatModel] {
        currentSnapshot.unconfirmedBandCountryStatistics
            .filter { selectedUnconfirmedBand == "All Bands" || $0.band == selectedUnconfirmedBand }
    }

    private var dxccEmailAddressCount: Int {
        dxccEmailRecipients.filter { QRZIncomingBulkMail.isUsableEmail($0.email) }.count
    }

    private var countryBandSKEDCountryBands: [String: Set<String>] {
        var result: [String: Set<String>] = [:]
        for coverage in currentSnapshot.countryBandCoverage where coverage.isConfirmed {
            guard countryBandContinent == .all || continentCode(for: coverage.country) == countryBandContinent.rawValue,
                  countryBandSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || coverage.country.localizedCaseInsensitiveContains(countryBandSearchText.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let dxcc = DXCCEntityCatalog.entity(named: coverage.country),
                  let entity = SKEDEntityCatalog.entities.first(where: { $0.code == dxcc.code }) else { continue }
            let bands = Set(coverage.bands.filter {
                selectedCountryBandSKEDBands.contains($0.band) && $0.state != .confirmed
            }.map(\.band))
            if !bands.isEmpty { result[entity.id] = bands }
        }
        return result
    }

    private var dxccRecipientRequestKey: String {
        "\(selectedTab)|\(appState.qsoRecordsRevision)"
    }

    private func refreshDXCCEmailRecipients() async {
        guard selectedTab == 3 else { return }
        let revision = appState.qsoRecordsRevision
        let result = await dxccRecipientsWorker.value(for: revision, input: appState.qsoRecords) { records in
            makeUnconfirmedDXCCRecipients(records: records)
        }
        guard !Task.isCancelled, revision == appState.qsoRecordsRevision, selectedTab == 3 else { return }
        dxccEmailRecipients = result?.value ?? []
    }

    private var progressSummary: ConfirmedProgressSummary {
        currentSnapshot.progressSummary
    }

    private func continentCode(for country: String) -> String {
        StatisticsCountryGeographyIndex.continentByCanonicalName[CountryNameNormalizer.canonicalKey(country)] ?? "??"
    }

    private var visibleFollowUpCandidates: [StatisticsFollowUpCandidate] {
        currentSnapshot.followUpCandidates.filter { candidate in
            switch followUpScope {
            case .creditOpportunities:
                return candidate.opportunity.addsCountryBandCredit || candidate.opportunity.addsGridCredit
            case .countryBand:
                return candidate.opportunity.addsCountryBandCredit
            case .grid:
                return candidate.opportunity.addsGridCredit
            case .allUnconfirmed:
                return true
            }
        }
    }

    var body: some View {
        let stats = currentSnapshot

        return Group {
            if selectedTab == 3 || selectedTab == 4 || selectedTab == 6 || selectedTab == 8 {
                statisticsContent(stats: stats)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    statisticsContent(stats: stats)
                }
            }
        }
        .frame(
            minWidth: isEmbeddedInTab ? 0 : 760,
            idealWidth: 1180,
            maxWidth: .infinity,
            minHeight: isEmbeddedInTab ? 0 : 620,
            idealHeight: 780,
            maxHeight: .infinity
        )
        .sheet(item: $selectedCountryBandDetails) { selection in
            StatisticsCountryBandDetailSheet(
                selection: selection,
                opportunityByRecordID: Dictionary(
                    uniqueKeysWithValues: currentSnapshot.followUpCandidates.map { ($0.record.id, $0.opportunity) }
                ),
                onShowInLog: showRecordInLog,
                onPreviewQSL: previewQSL,
                onOpenQRZ: openQRZ
            )
            .environmentObject(appState)
        }
        .sheet(isPresented: $showDXCCIssues) {
            StatisticsDXCCIssuesView(issues: currentSnapshot.dxccSummary.issues, records: appState.qsoRecords) { record in
                showDXCCIssues = false
                showRecordInLog(record)
            }
        }
        .sheet(item: $confirmationReviewRecord) { record in
            TargetedConfirmationReviewSheet(record: record)
                .environmentObject(appState)
        }
        .sheet(item: $dxccEmailBatch) { batch in
            DXCCBulkEmailView(profileID: batch.profileID, recipients: batch.recipients)
                .environmentObject(appState)
        }
        .onAppear {
            appState.refreshOwnerQRZRankIfNeeded()
            if let cached = appState.cachedStatisticsSnapshot, cached.totalQSOCount > 0 {
                self.snapshot = cached
            }
            refreshSnapshot(force: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: .amateurBandsConfigurationDidChange)) { _ in
            refreshSnapshot(force: true)
        }
        .onReceive(appState.$cachedStatisticsSnapshot) { cached in
            guard let cached else { return }
            applySnapshot(cached)
        }
        .onChange(of: appState.qsoRecordsRevision) { _, _ in
            if appState.qsoRecords.isEmpty { snapshot = .empty }
        }
        .task(id: dxccRecipientRequestKey) {
            await refreshDXCCEmailRecipients()
        }
    }

    @ViewBuilder
    private func statisticsContent(stats: StatisticsSnapshot) -> some View {
        if selectedTab == 8 {
            dxccPlannerStatisticsContent(stats: stats)
        } else {
            standardStatisticsContent(stats: stats)
        }
    }

    private func dxccPlannerStatisticsContent(stats: StatisticsSnapshot) -> some View {
        VStack(spacing: 10) {
            WrappingControlsLayout(spacing: 10) {
                Image(systemName: "globe.americas.fill")
                    .font(.title2)
                    .foregroundStyle(.blue)

                VStack(alignment: .leading, spacing: 2) {
                    Text("DXCC Coverage Planner")
                        .font(.title2.bold())
                    Text(appState.loadedFileName.isEmpty ? "No active log loaded" : appState.loadedFileName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button {
                    refreshSnapshot(force: true)
                } label: {
                    if isRefreshingSnapshot {
                        Label {
                            Text("Refreshing")
                        } icon: {
                            ProgressView().controlSize(.small)
                        }
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(isRefreshingSnapshot)
                .help("Recalculate coverage from the active log")

                if isEmbeddedInTab {
                    Button {
                        openWindow(id: YAAMWindowID.statistics)
                    } label: {
                        Label("Pop Out", systemImage: "arrow.up.right.square")
                    }
                    .help("Open Statistics in a dedicated window")
                }
            }
            .padding(.top, 2)

            Divider()

            ViewThatFits(in: .horizontal) {
                statisticsTabPicker
                    .pickerStyle(.segmented)
                    .fixedSize(horizontal: true, vertical: false)
                statisticsTabPicker
                    .pickerStyle(.menu)
            }

            StatisticsDXCCPlannerView(
                entities: stats.dxccPlannerEntities,
                hasActiveLog: stats.totalQSOCount > 0,
                alertStore: DXCCSpotAlertStore.shared
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(12)
    }

    private func standardStatisticsContent(stats: StatisticsSnapshot) -> some View {
        VStack(spacing: 14) {
            // Header Bar
            WrappingControlsLayout(spacing: 10) {
                Image(systemName: "chart.bar.doc.horizontal.fill")
                    .font(.title)
                    .foregroundColor(.accentColor)
                
                VStack(alignment: .leading, spacing: 2) {
                    Text("Log Statistics & Confirmation Breakdown")
                        .font(.title2)
                        .bold()
                    Text(appState.loadedFileName.isEmpty ? "No active log loaded" : appState.loadedFileName)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Button {
                    refreshSnapshot(force: true)
                } label: {
                    if isRefreshingSnapshot {
                        Label {
                            Text("Refreshing")
                        } icon: {
                            ProgressView().controlSize(.small)
                        }
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(isRefreshingSnapshot)
                .help("Recalculate statistics from the active log")

                Button {
                    appState.syncConfirmations(completion: { _ in
                        refreshSnapshot(force: true)
                    })
                } label: {
                    Label(appState.isSyncingAPI ? "Syncing" : "Sync QSLs", systemImage: "icloud.and.arrow.down")
                }
                .disabled(appState.isSyncingAPI || appState.qsoRecords.isEmpty)
                .help("Download new LoTW and QRZ confirmations")

                Button {
                    appState.selectedTab = 0
                    appState.showConfirmationReconciliationSheet = true
                    dismissWindow(id: YAAMWindowID.statistics)
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Label("Reconcile", systemImage: "arrow.triangle.2.circlepath")
                }
                .help("Compare local, LoTW, and QRZ confirmation totals")

                if isEmbeddedInTab {
                    Button {
                        openWindow(id: YAAMWindowID.statistics)
                    } label: {
                        Label("Pop Out", systemImage: "arrow.up.right.square")
                    }
                    .help("Open Statistics in a separate dedicated window")
                }
            }
            .padding(.top, 4)
            
            Divider()
            
            // Analytics Summary Badges Cards
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                StatBadgeCard(title: "Total QSOs", value: "\(stats.totalQSOCount)", icon: "antenna.radiowaves.left.and.right", color: .blue)
                    .frame(width: 128, height: 60)
                StatBadgeCard(title: "Confirmed (all sources)", value: "\(stats.confirmedCount)", icon: "checkmark.seal.fill", color: .green)
                    .frame(width: 128, height: 60)
                StatBadgeCard(title: "Unconfirmed", value: "\(stats.unconfirmedCount)", icon: "clock.fill", color: .orange)
                    .frame(width: 128, height: 60)
                StatBadgeCard(title: "Confirmation Rate", value: String(format: "%.1f%%", stats.confirmationPercentage), icon: "percent", color: .teal)
                    .frame(width: 128, height: 60)
                StatBadgeCard(title: "Worked DXCC", value: "\(stats.dxccCountryCount)", icon: "globe.americas.fill", color: .purple)
                    .frame(width: 128, height: 60)
                StatBadgeCard(title: "Confirmed DXCC (all)", value: "\(stats.confirmedDxccCountryCount)", icon: "checkmark.circle.fill", color: .mint)
                    .frame(width: 128, height: 60)
                StatBadgeCard(title: "QRZ-confirmed DXCC", value: "\(stats.dxccSummary.qrzConfirmedCodes.count)", icon: "globe.badge.chevron.backward", color: .blue)
                    .frame(width: 128, height: 60)
                    .help("Entities confirmed by QRZ in this local log. QRZ's website uses its own records; use Reconcile to compare confirmation history.")
                StatBadgeCard(title: "Worked 4-char Grids", value: "\(stats.workedGridCount)", icon: "square.grid.3x3.fill", color: .cyan)
                    .frame(width: 128, height: 60)
                StatBadgeCard(title: "Confirmed Grids", value: "\(stats.confirmedGridCount)", icon: "checkmark.square.fill", color: .green)
                    .frame(width: 128, height: 60)
                StatBadgeCard(
                    title: "Grid Confirmation",
                    value: String(format: "%.1f%%", stats.gridConfirmationPercentage),
                    icon: "percent",
                    color: .orange
                )
                .frame(width: 128, height: 60)
                StatBadgeCard(title: "Unique Callsigns", value: "\(stats.uniqueCallsignCount)", icon: "person.2.fill", color: .indigo)
                    .frame(width: 128, height: 60)
                StatBadgeCard(title: "Active Modes", value: "\(stats.uniqueModeCount)", icon: "waveform", color: .pink)
                    .frame(width: 128, height: 60)
                }
            }
            .scrollIndicators(.hidden)
            .help("Scroll horizontally to view all statistics")
            
            VStack(alignment: .leading, spacing: 5) {
                Text("Counts use the active local log. All-source confirmations include LoTW, QRZ, eQSL and paper; QRZ-confirmed DXCC uses only QRZ evidence.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("\(stats.dxccSummary.inferredCount) QSOs identified without a DXCC field · \(stats.dxccSummary.unresolvedCount) unresolved and excluded from DXCC totals")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if !stats.dxccSummary.issues.isEmpty {
                        Button("Review \(stats.dxccSummary.issues.count) DXCC issues…") { showDXCCIssues = true }
                            .font(.caption)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ViewThatFits(in: .horizontal) {
                statisticsTabPicker
                    .pickerStyle(.segmented)
                    .fixedSize(horizontal: true, vertical: false)
                statisticsTabPicker
                    .pickerStyle(.menu)
            }
            .padding(.vertical, 2)

            Group {
            // Tab 0: actionable confirmation workbench
            if selectedTab == 0 {
                actionCenterView
            } else if selectedTab == 1 {
                // Tab 1: Band Breakdown Table
                VStack(alignment: .leading, spacing: 6) {
                    ScrollView {
                        VStack(spacing: 0) {
                            HStack {
                                Text("BAND")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 54, alignment: .leading)
                                Text("QSOs")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 52, alignment: .trailing)
                                Text("CONF")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 52, alignment: .trailing)
                                Text("UNCONF")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 56, alignment: .trailing)
                                Text("DXCC")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 44, alignment: .trailing)
                                Text("CONF DXCC")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 68, alignment: .trailing)
                                Text("SHARE %")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 58, alignment: .trailing)
                                Text("DISTRIBUTION")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.leading, 10)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 7)
                            .background(Color.accentColor)
                            .border(Color.black.opacity(0.3), width: 0.5)
                            
                            ForEach(stats.bandStatistics) { stat in
                                HStack {
                                    Text(stat.band)
                                        .font(.system(.caption, design: .monospaced))
                                        .bold()
                                        .foregroundColor(.accentColor)
                                        .frame(width: 54, alignment: .leading)
                                    Text("\(stat.qsoCount)")
                                        .font(.system(.caption, design: .monospaced))
                                        .frame(width: 52, alignment: .trailing)
                                    Text("\(stat.confirmedCount)")
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundColor(.green)
                                        .bold()
                                        .frame(width: 52, alignment: .trailing)
                                    Text("\(stat.unconfirmedCount)")
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundColor(.orange)
                                        .frame(width: 56, alignment: .trailing)
                                    Text("\(stat.dxccCount)")
                                        .font(.system(.caption, design: .monospaced))
                                        .frame(width: 44, alignment: .trailing)
                                    Text("\(stat.confirmedDxccCount)")
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundColor(.green)
                                        .bold()
                                        .frame(width: 68, alignment: .trailing)
                                    Text(String(format: "%.1f%%", stat.percentage))
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundColor(.secondary)
                                        .frame(width: 58, alignment: .trailing)
                                    
                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            RoundedRectangle(cornerRadius: 3).fill(Color.gray.opacity(0.15)).frame(height: 8)
                                            RoundedRectangle(cornerRadius: 3).fill(LinearGradient(colors: [.blue, .purple], startPoint: .leading, endPoint: .trailing)).frame(width: max(4, geo.size.width * CGFloat(stat.percentage / 100.0)), height: 8)
                                        }
                                    }
                                    .frame(height: 8)
                                    .padding(.leading, 10)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(Color(NSColor.controlBackgroundColor).opacity(0.4))
                                .border(Color.gray.opacity(0.15), width: 0.5)
                            }
                        }
                    }
                    .background(Color(NSColor.textBackgroundColor))
                    .cornerRadius(6)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.3), lineWidth: 1))
                }
            } else if selectedTab == 2 {
                // Tab 2: Country Breakdown Table
                VStack(alignment: .leading, spacing: 6) {
                    ScrollView {
                        VStack(spacing: 0) {
                            HStack {
                                Text("COUNTRY")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text("TOTAL QSOs")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 90, alignment: .trailing)
                                Text("CONFIRMED")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 90, alignment: .trailing)
                                Text("UNCONFIRMED")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 100, alignment: .trailing)
                                Text("UNCONF %")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 90, alignment: .trailing)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Color.accentColor)
                            .border(Color.black.opacity(0.3), width: 0.5)
                            
                            ForEach(stats.countryStatistics) { cStat in
                                HStack {
                                    HStack(spacing: 6) {
                                        Text(cStat.flag)
                                        Text(cStat.country)
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundColor(cStat.confirmedCount == 0 ? Color(red: 0.85, green: 0.2, blue: 0.2) : .primary)
                                            .bold()
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    
                                    Text("\(cStat.qsoCount)")
                                        .font(.system(.caption, design: .monospaced))
                                        .frame(width: 90, alignment: .trailing)
                                    
                                    Text("\(cStat.confirmedCount)")
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundColor(.green)
                                        .bold()
                                        .frame(width: 90, alignment: .trailing)
                                    
                                    Text("\(cStat.unconfirmedCount)")
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundColor(.orange)
                                        .frame(width: 100, alignment: .trailing)
                                    
                                    Text(String(format: "%.1f%%", cStat.unconfirmedPercentage))
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundColor(.orange)
                                        .frame(width: 90, alignment: .trailing)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    cStat.confirmedCount == 0
                                    ? Color(red: 0.45, green: 0.08, blue: 0.08).opacity(0.18)
                                    : Color(NSColor.controlBackgroundColor).opacity(0.4)
                                )
                                .border(Color.gray.opacity(0.15), width: 0.5)
                            }
                        }
                    }
                    .background(Color(NSColor.textBackgroundColor))
                    .cornerRadius(6)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.3), lineWidth: 1))
                }
            } else if selectedTab == 3 {
                // Tab 3: Worked countries that are not confirmed on each band
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Band:")
                            .font(.caption)
                            .foregroundColor(.secondary)

                        Picker("", selection: $selectedUnconfirmedBand) {
                            ForEach(unconfirmedBandOptions, id: \.self) { band in
                                Text(band).tag(band)
                            }
                        }
                        .frame(width: 170)

                        Button {
                            let recipients = dxccEmailRecipients
                            guard !recipients.isEmpty else { return }
                            dxccEmailBatch = DXCCBulkEmailBatch(
                                profileID: appState.activeStationProfileID,
                                recipients: recipients
                            )
                        } label: {
                            Label("Email operators for new DXCC (\(dxccEmailRecipients.count))", systemImage: "envelope.stack.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(dxccEmailRecipients.isEmpty)
                        .help("\(dxccEmailRecipients.count) unique operators with eligible QSOs; \(dxccEmailAddressCount) have a valid saved email. Cards below are country-band summaries, so several cards can share one operator.")

                        Spacer(minLength: 0)
                    }

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            if visibleUnconfirmedBandCountryStatistics.isEmpty {
                                VStack(spacing: 10) {
                                    Image(systemName: "checkmark.seal.fill")
                                        .font(.largeTitle)
                                        .foregroundColor(.green)
                                    Text("All worked countries are confirmed on their bands.")
                                        .font(.headline)
                                        .foregroundColor(.secondary)
                                }
                                .frame(maxWidth: .infinity, minHeight: 220)
                            } else {
                                let totalQSOs = visibleUnconfirmedBandCountryStatistics.flatMap(\.countries).reduce(0) { $0 + $1.qsoCount }
                                let totalCallsigns = Set(visibleUnconfirmedBandCountryStatistics.flatMap(\.countries).flatMap(\.callsigns)).count
                                HStack(spacing: 8) {
                                    Label("\(totalQSOs) QSOs", systemImage: "dot.radiowaves.left.and.right")
                                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(.orange)
                                    Label("\(totalCallsigns) calls", systemImage: "person.2.wave.2.fill")
                                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(.purple)
                                    Text("\(visibleUnconfirmedBandCountryStatistics.reduce(0) { $0 + $1.countries.count }) targets · sorted oldest to newest within each band")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer(minLength: 0)
                                }

                                ForEach(visibleUnconfirmedBandCountryStatistics) { bandStat in
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(spacing: 8) {
                                            Text(bandStat.band.uppercased())
                                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                                .foregroundStyle(.primary)
                                            Text("\(bandStat.countries.count) countries · oldest contact first")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                            Spacer(minLength: 0)
                                        }
                                        .padding(.top, 4)

                                        LazyVGrid(
                                            columns: [GridItem(.adaptive(minimum: 205), spacing: 8)],
                                            alignment: .leading,
                                            spacing: 8
                                        ) {
                                            ForEach(bandStat.countries) { country in
                                                UnconfirmedCountryButton(
                                                    band: bandStat.band,
                                                    countryStat: country,
                                                    emailLookupCallsignInProgress: activeEmailLookupCallsign,
                                                    onOpenContact: showUnconfirmedContactInLog,
                                                    onCheckConfirmation: { contact in
                                                        confirmationReviewRecord = appState.qsoRecords.first { $0.id == contact.id }
                                                    },
                                                    onComposeEmail: { contact in
                                                        guard let record = appState.qsoRecords.first(where: { $0.id == contact.id }) else { return }
                                                        prepareEmail(for: record, qslDelivery: false)
                                                    }
                                                ) {
                                                    showUnconfirmedQSOs(band: bandStat.band, country: country.country)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .padding(8)
                    }
                    .background(Color(NSColor.textBackgroundColor))
                    .cornerRadius(6)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.3), lineWidth: 1))
                }
            } else if selectedTab == 4 {
                countryBandCoverageView
            } else if selectedTab == 5 {
                confirmedProgressView
            } else if selectedTab == 6 {
                LocalActivityMatrixView(
                    records: appState.qsoRecords,
                    revision: appState.qsoRecordsRevision,
                    onShowInLog: showRecordInLog
                )
            } else if selectedTab == 7 {
                VisualAnalyticsView(
                    records: appState.qsoRecords,
                    revision: appState.qsoRecordsRevision,
                    onShowInLog: showRecordInLog
                )
            } else {
                StatisticsDXCCPlannerView(
                    entities: stats.dxccPlannerEntities,
                    hasActiveLog: stats.totalQSOCount > 0,
                    alertStore: DXCCSpotAlertStore.shared
                )
            }
            
            }
            .frame(
                minHeight: selectedTab == 3 || selectedTab == 4 || selectedTab == 6 || selectedTab == 8 ? 0 : 520,
                maxHeight: selectedTab == 3 || selectedTab == 4 || selectedTab == 6 || selectedTab == 8 ? .infinity : nil
            )

            if !isEmbeddedInTab {
                if selectedTab != 3 && selectedTab != 4 && selectedTab != 6 && selectedTab != 8 {
                    Spacer()
                }
                Divider()
                
                HStack {
                    Spacer()
                    Button("Close") { dismissWindow(id: YAAMWindowID.statistics) }
                        .keyboardShortcut(.defaultAction)
                        .frame(width: 90)
                }
            }
        }
        .padding(16)
    }

    private var statisticsTabPicker: some View {
        Picker("Statistics section", selection: $selectedTab) {
            Text("Action Center").tag(0)
            Text("Band Breakdown").tag(1)
            Text("Country Breakdown").tag(2)
            Text("Unconfirmed DXCC").tag(3)
            Text("Country Bands").tag(4)
            Text("Progress").tag(5)
            Text("Activity Matrix").tag(6)
            Text("Visual Analytics").tag(7)
            Text("DXCC Planner").tag(8)
        }
        .labelsHidden()
    }

    private var actionCenterView: some View {
        let stats = currentSnapshot
        let countryBandOpportunityCount = stats.followUpCandidates.filter(\.opportunity.addsCountryBandCredit).count
        let gridOpportunityCount = stats.followUpCandidates.filter(\.opportunity.addsGridCredit).count

        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Confirmation Sources")
                                .font(.headline)
                            Text("Provider counts can overlap when the same QSO is confirmed by more than one service.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }

                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 180, maximum: 280), spacing: 10)],
                        spacing: 10
                    ) {
                        ForEach(stats.providerStatistics) { provider in
                            StatisticsProviderCard(stat: provider)
                        }
                    }
                }

                HStack(spacing: 8) {
                    StatisticsPriorityChip(
                        title: "New country-band",
                        value: countryBandOpportunityCount,
                        icon: "flag.checkered",
                        color: .orange
                    )
                    StatisticsPriorityChip(
                        title: "New 4-char grid",
                        value: gridOpportunityCount,
                        icon: "square.grid.3x3.fill",
                        color: .cyan
                    )
                    StatisticsPriorityChip(
                        title: "Needs confirmation",
                        value: stats.followUpCandidates.count,
                        icon: "envelope.badge",
                        color: .blue
                    )
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Confirmation Follow-up")
                                .font(.headline)
                            Text("Prioritized contacts where a confirmation can add useful award credit.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: $followUpScope) {
                            ForEach(StatisticsFollowUpScope.allCases) { scope in
                                Text(scope.title).tag(scope)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 560)
                    }

                    if visibleFollowUpCandidates.isEmpty {
                        ContentUnavailableView(
                            "No Follow-up Needed",
                            systemImage: "checkmark.seal.fill",
                            description: Text("No unconfirmed QSO matches the selected priority.")
                        )
                        .frame(maxWidth: .infinity, minHeight: 150)
                    } else {
                        LazyVStack(spacing: 6) {
                            ForEach(Array(visibleFollowUpCandidates.prefix(80))) { candidate in
                                StatisticsQSOActionRow(
                                    record: candidate.record,
                                    opportunity: candidate.opportunity,
                                    kind: .confirmationFollowUp,
                                    isLookingUpEmail: emailLookupRecordID == candidate.record.id,
                                    onShowInLog: { showRecordInLog(candidate.record) },
                                    onEmail: { prepareEmail(for: candidate.record, qslDelivery: false) },
                                    onFindEmail: { lookupEmail(for: candidate.record, qslDelivery: false) },
                                    onPreviewQSL: {},
                                    onOpenQRZ: { openQRZ(for: candidate.record) }
                                )
                            }
                        }

                        if visibleFollowUpCandidates.count > 80 {
                            Text("Showing the 80 highest-value contacts of \(visibleFollowUpCandidates.count). Use Show in Log to continue with the active filters.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Recently Confirmed")
                            .font(.headline)
                        Text("Open the QSO, send its QSL card by email, or preview the card before delivery.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if stats.recentConfirmedRecords.isEmpty {
                        Text("No confirmed contacts are available in the active log.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 80)
                    } else {
                        LazyVStack(spacing: 6) {
                            ForEach(stats.recentConfirmedRecords) { record in
                                StatisticsQSOActionRow(
                                    record: record,
                                    opportunity: nil,
                                    kind: .confirmedQSL,
                                    isLookingUpEmail: emailLookupRecordID == record.id,
                                    onShowInLog: { showRecordInLog(record) },
                                    onEmail: { prepareEmail(for: record, qslDelivery: true) },
                                    onFindEmail: { lookupEmail(for: record, qslDelivery: true) },
                                    onPreviewQSL: { previewQSL(for: record) },
                                    onOpenQRZ: { openQRZ(for: record) }
                                )
                            }
                        }
                    }
                }
            }
            .padding(10)
        }
        .background(Color(NSColor.textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.3), lineWidth: 1))
    }

    private func refreshSnapshot(force: Bool = false) {
        if !force,
           let cached = appState.cachedStatisticsSnapshot,
           appState.cachedStatisticsRevision == appState.qsoRecordsRevision,
           cached.totalQSOCount > 0 {
            self.snapshot = cached
            return
        }

        snapshotGeneration += 1
        let generation = snapshotGeneration
        isRefreshingSnapshot = true

        Task {
            let refreshed = await appState.getOrComputeStatisticsSnapshot(force: force)
            guard generation == snapshotGeneration else { return }
            applySnapshot(refreshed)
            isRefreshingSnapshot = false
        }
    }

    private func applySnapshot(_ refreshed: StatisticsSnapshot) {
        snapshot = refreshed
    }

    private func showRecordInLog(_ record: QSORecordModel) {
        let callsign = record["CALL"].trimmingCharacters(in: .whitespacesAndNewlines)
        var criteria = FilterCriteria()
        criteria.useCallsign = !callsign.isEmpty
        criteria.callsign = callsign
        appState.filterCriteria = criteria
        appState.searchText = ""
        appState.selectedRecordIDs = [record.id]
        appState.selectedTab = 0
        appState.appendLog("Showing \(callsign.isEmpty ? "selected QSO" : callsign) in the Log Table from Statistics.")
        selectedCountryBandDetails = nil
        dismissWindow(id: YAAMWindowID.statistics)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func showUnconfirmedContactInLog(_ contact: UnconfirmedQSOContactPreview) {
        var criteria = FilterCriteria()
        criteria.useCallsign = !contact.callsign.isEmpty
        criteria.callsign = contact.callsign
        appState.filterCriteria = criteria
        appState.searchText = ""
        appState.selectedRecordIDs = [contact.id]
        appState.selectedTab = 0
        appState.appendLog("Showing \(contact.callsign.isEmpty ? "selected QSO" : contact.callsign) in the Log Table from Statistics.")
        selectedCountryBandDetails = nil
        dismissWindow(id: YAAMWindowID.statistics)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func prepareEmail(for record: QSORecordModel, qslDelivery: Bool) {
        let email = record["EMAIL"].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !email.isEmpty else {
            lookupEmail(for: record, qslDelivery: qslDelivery)
            return
        }

        if qslDelivery {
            appState.openQSLCardEmailComposer(for: record)
        } else {
            appState.selectedEmailCallsign = record["CALL"].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            appState.selectedEmailAddress = email
            appState.selectedEmailQSO = record
            appState.selectedEmailTemplate = DXCCConfirmationEmail.templateName
            let targetCallsign = appState.selectedEmailCallsign
            let targetCountry = ConfirmationOpportunityIndex.normalizedCountry(for: record)
            let operatorQSOs = appState.qsoRecords.filter {
                !$0.isConfirmed
                    && $0["CALL"].trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == targetCallsign
                    && ConfirmationOpportunityIndex.normalizedCountry(for: $0) == targetCountry
            }
            appState.selectedEmailUnconfirmedQSOs = operatorQSOs.isEmpty ? [record] : operatorQSOs
            appState.selectedEmailIncomingRequest = nil
            appState.showEmailComposer = true
        }
    }

    private func lookupEmail(for record: QSORecordModel, qslDelivery: Bool) {
        let callsign = record["CALL"].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !callsign.isEmpty, emailLookupRecordID == nil else { return }

        Task { @MainActor in
            emailLookupRecordID = record.id
            defer { emailLookupRecordID = nil }
            let foundEmail = await appState.fetchAndStoreQRZEmail(for: callsign) ?? ""
            var enrichedRecord = record
            if !foundEmail.isEmpty {
                enrichedRecord.fields["EMAIL"] = foundEmail
            }
            refreshSnapshot(force: true)
            prepareEmail(for: enrichedRecord, qslDelivery: qslDelivery)
        }
    }

    private func previewQSL(for record: QSORecordModel) {
        appState.selectedQSLCardQSO = record
        appState.showQSLCardComposer = true
    }

    private func openQRZ(for record: QSORecordModel) {
        let callsign = record["CALL"].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let rawURL = record["QRZ_URL"].trimmingCharacters(in: .whitespacesAndNewlines)
        let urlString = rawURL.isEmpty ? "https://www.qrz.com/db/\(callsign)" : rawURL
guard !callsign.isEmpty, let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }

    private var countryBandCoverageView: some View {
        let continentCoverage = countryBandContinent == .all
            ? currentSnapshot.countryBandCoverage
            : currentSnapshot.countryBandCoverage.filter { continentCode(for: $0.country) == countryBandContinent.rawValue }
        let matrixSummary = currentSnapshot.countryBandMatrixSummaries[countryBandContinent.rawValue]
            ?? CountryBandMatrixSummary(coverage: continentCoverage)
        let visibleCoverage = visibleCountryBandCoverage(in: continentCoverage, summary: matrixSummary)

        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("Continent", selection: $countryBandContinent) {
                    ForEach(CountryBandContinent.allCases) { continent in
                        Text(continent.title).tag(continent)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 210)
                .help(countryBandContinent.title)

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Find country…", text: $countryBandSearchText).textFieldStyle(.plain)
                    if !countryBandSearchText.isEmpty {
                        Button { countryBandSearchText = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .frame(width: 180, height: 28)
                .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))

                Spacer(minLength: 6)

                Text("Coverage")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                ViewThatFits(in: .horizontal) {
                    Picker("Coverage", selection: $countryBandCoverageScope) {
                        Text("Worked (\(matrixSummary.workedCountries))").tag(CountryBandCoverageScope.worked)
                        Text("Confirmed (\(matrixSummary.confirmedCountries))").tag(CountryBandCoverageScope.confirmed)
                        Text("All (\(continentCoverage.count))").tag(CountryBandCoverageScope.all)
                        Text("Needed (\(continentCoverage.count - matrixSummary.workedCountries))").tag(CountryBandCoverageScope.needed)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 460)
                    .labelsHidden()

                    Picker("Coverage", selection: $countryBandCoverageScope) {
                        ForEach(CountryBandCoverageScope.allCases) { scope in
                            Text(scope.rawValue).tag(scope)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 120)
                    .labelsHidden()
                }

                Button {
                    exportCountryBandsPDF(coverage: visibleCoverage)
                } label: {
                    Label("PDF", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Export the countries and bands currently shown to PDF")
                .disabled(visibleCoverage.isEmpty)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.45))

            HStack(spacing: 8) {
                CountryBandSummaryChip(title: "Countries worked", value: matrixSummary.workedCountries, icon: "globe", color: .blue)
                CountryBandSummaryChip(title: "Confirmed slots", value: matrixSummary.confirmedSlots, icon: "checkmark.circle.fill", color: .green)
                CountryBandSummaryChip(title: "Pending slots", value: matrixSummary.pendingSlots, icon: "clock.fill", color: .orange)
                let totalSlots = continentCoverage.count * AmateurBandSettings.coreBands.count
                let workedSlots = matrixSummary.confirmedSlots + matrixSummary.pendingSlots
                let workedPercent = totalSlots == 0 ? 0 : Double(workedSlots) / Double(totalSlots) * 100
                HStack(spacing: 5) {
                    Image(systemName: "chart.bar.fill").foregroundStyle(.indigo)
                    Text("\(workedSlots.formatted()) / \(totalSlots.formatted())")
                        .font(.caption.monospacedDigit().weight(.semibold))
                    Text("· \(workedPercent, specifier: "%.1f")% worked")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8).frame(height: 28)
                .background(Color.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
                .help("Worked country-band slots out of \(continentCoverage.count) entities × 11 core bands")
                Spacer(minLength: 0)
                Text("11 core bands · select a worked cell for QSO detail")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)

            HStack(spacing: 8) {
                Label("SKED bands", systemImage: "envelope.badge")
                    .font(.caption.weight(.medium))
                Button {
                    showCountryBandSKEDBandPicker.toggle()
                } label: {
                    Label(selectedCountryBandSKEDBands.isEmpty ? "Choose bands" : "\(selectedCountryBandSKEDBands.count) selected",
                          systemImage: "chevron.down")
                        .lineLimit(1)
                }
                .popover(isPresented: $showCountryBandSKEDBandPicker, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Select SKED bands").font(.headline)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), alignment: .leading)], alignment: .leading, spacing: 8) {
                            ForEach(AmateurBandSettings.coreBands, id: \.self) { band in
                                Toggle(band.uppercased(), isOn: Binding(
                                    get: { selectedCountryBandSKEDBands.contains(band) },
                                    set: { selected in
                                        if selected { selectedCountryBandSKEDBands.insert(band) }
                                        else { selectedCountryBandSKEDBands.remove(band) }
                                    }
                                ))
                                .toggleStyle(.checkbox)
                            }
                        }
                        HStack {
                            Button("Clear") { selectedCountryBandSKEDBands.removeAll() }
                                .disabled(selectedCountryBandSKEDBands.isEmpty)
                            Spacer()
                            Button("Done") { showCountryBandSKEDBandPicker = false }
                                .keyboardShortcut(.defaultAction)
                        }
                    }
                    .padding(14)
                    .frame(width: 250)
                }
                .help("Select one or more bands without a confirmed QSO in each eligible country")

                Text("\(countryBandSKEDCountryBands.count) countries with prior confirmation")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer(minLength: 4)

                Button {
                    guard !countryBandSKEDCountryBands.isEmpty else { return }
                    let continent = countryBandContinent == .all ? "EU" : countryBandContinent.rawValue
                    appState.pendingSKEDDirectoryRequest = SKEDDirectoryRequest(
                        countryBands: countryBandSKEDCountryBands,
                        continent: continent
                    )
                    appState.selectedTab = 7
                } label: {
                    Label("Find operators and prepare emails", systemImage: "paperplane")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(selectedCountryBandSKEDBands.isEmpty || countryBandSKEDCountryBands.isEmpty)
                .help("Find directory operators in countries already confirmed in your log and prepare a personalized SKED invitation for each selected missing band")
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)

            Divider()

            if isRefreshingSnapshot && currentSnapshot.countryBandCoverage.isEmpty {
                ProgressView("Loading country/band coverage…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visibleCoverage.isEmpty {
                ContentUnavailableView(
                    countryBandSearchText.isEmpty ? "No countries in this view" : "No matching countries",
                    systemImage: "globe.desk",
                    description: Text("Choose another continent or coverage filter.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geometry in
                    let countryColumnWidth = min(220, max(150, geometry.size.width * 0.16))
                    let totalsColumnWidth: CGFloat = 68
                    let bandColumnWidth = max(
                        38,
                        (geometry.size.width - countryColumnWidth - totalsColumnWidth - 48) / CGFloat(AmateurBandSettings.coreBands.count)
                    )

                    VStack(spacing: 0) {
                        HStack(spacing: 3) {
                            Text("DXCC ENTITY")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.secondary)
                                .frame(width: countryColumnWidth, alignment: .leading)
                            ForEach(AmateurBandSettings.coreBands, id: \.self) { band in
                                let confirmed = matrixSummary.confirmedByBand[band, default: 0]
                                let pending = matrixSummary.pendingByBand[band, default: 0]
                                VStack(spacing: 2) {
                                    Text(band.uppercased())
                                        .font(.system(size: 10, weight: .bold, design: .rounded))
                                    Text("\(confirmed)✓ · \(pending)◷")
                                        .font(.system(size: 8, weight: .medium, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                }
                                .frame(width: bandColumnWidth, height: 34)
                                .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
                                .help("\(band.uppercased()): \(confirmed) confirmed countries, \(pending) pending countries")
                            }
                            Text("C/P/N")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.secondary)
                                .frame(width: totalsColumnWidth)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 6)
                        .frame(width: geometry.size.width, alignment: .leading)
                        .background(Color(NSColor.controlBackgroundColor).opacity(0.96))
                        .overlay(alignment: .bottom) { Rectangle().fill(Color.secondary.opacity(0.18)).frame(height: 1) }

                        ScrollView(.vertical) {
                            LazyVStack(spacing: 2) {
                                ForEach(visibleCoverage) { coverage in
                                    let rowSummary = matrixSummary.rowsByCountry[coverage.country]
                                        ?? CountryBandMatrixRowSummary(confirmed: 0, pending: 0, needed: AmateurBandSettings.coreBands.count)
                                    HStack(spacing: 3) {
                                        HStack(spacing: 7) {
                                            Text(countryToFlag(coverage.country)).frame(width: 22)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(coverage.country).font(.caption.weight(.semibold)).lineLimit(1)
                                                Text("\(continentLabel(for: coverage.country)) · \(coverage.totalQSOs) QSOs")
                                                    .font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                                            }
                                            Spacer(minLength: 0)
                                        }
                                        .padding(.leading, 5)
                                        .frame(width: countryColumnWidth, height: 38, alignment: .leading)

                                        ForEach(AmateurBandSettings.coreBands, id: \.self) { band in
                                            let item = coverage.bands.first(where: { $0.band == band })
                                                ?? CountryBandCoverageItem(band: band, state: .needed, qsoCount: 0, confirmedCount: 0)
                                            if item.state == .needed {
                                                Button {
                                                    prepareCountryBandSKED(country: coverage.country, band: band)
                                                } label: {
                                                    CountryBandMatrixCell(item: item, width: bandColumnWidth, showsEmail: true)
                                                }
                                                .buttonStyle(.plain)
                                                .help("Find operators in \(coverage.country) and prepare a SKED email for \(band)")
                                                .accessibilityLabel("Find SKED operators for \(coverage.country) on \(band)")
                                            } else {
                                                Button {
                                                    showCountryBandQSOs(country: coverage.country, band: item)
                                                } label: {
                                                    CountryBandMatrixCell(item: item, width: bandColumnWidth)
                                                }
                                                .buttonStyle(.plain)
                                                .help(matrixCellHelp(country: coverage.country, item: item))
                                                .accessibilityLabel("\(coverage.country), \(band), \(matrixCellHelp(country: coverage.country, item: item))")
                                            }
                                        }

                                        HStack(spacing: 3) {
                                            Text("\(rowSummary.confirmed)").foregroundStyle(.green)
                                            Text("\(rowSummary.pending)").foregroundStyle(.orange)
                                            Text("\(rowSummary.needed)").foregroundStyle(.secondary)
                                        }
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                        .frame(width: totalsColumnWidth)
                                    }
                                    .padding(.horizontal, 6)
                                    .frame(width: geometry.size.width, alignment: .leading)
                                    .background(Color(NSColor.textBackgroundColor))
                                    .overlay(alignment: .bottom) { Rectangle().fill(Color.secondary.opacity(0.10)).frame(height: 1) }
                                }
                            }
                            .padding(.bottom, 4)
                        }
                    }
                }
                .background(Color(NSColor.textBackgroundColor))
            }
        }
        .frame(maxHeight: .infinity)
        .background(Color(NSColor.textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.3), lineWidth: 1))
    }

    private func visibleCountryBandCoverage(
        in coverage: [CountryBandCoverage],
        summary: CountryBandMatrixSummary
    ) -> [CountryBandCoverage] {
        let query = countryBandSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return coverage
            .filter { country in
                let matchesQuery = query.isEmpty || CountryNameNormalizer.matchesSearch(country: country.country, query: query)
                guard matchesQuery else { return false }
                let row = summary.rowsByCountry[country.country]
                switch countryBandCoverageScope {
                case .worked: return row?.hasActivity == true
                case .confirmed: return (row?.confirmed ?? 0) > 0
                case .all: return true
                case .needed: return row?.hasActivity != true
                }
            }
            .sorted { lhs, rhs in
                let lhsSummary = summary.rowsByCountry[lhs.country]
                let rhsSummary = summary.rowsByCountry[rhs.country]
                if lhsSummary?.hasActivity != rhsSummary?.hasActivity {
                    return lhsSummary?.hasActivity == true
                }
                if lhsSummary?.confirmed != rhsSummary?.confirmed {
                    return (lhsSummary?.confirmed ?? 0) > (rhsSummary?.confirmed ?? 0)
                }
                if lhsSummary?.pending != rhsSummary?.pending {
                    return (lhsSummary?.pending ?? 0) > (rhsSummary?.pending ?? 0)
                }
                return lhs.country.localizedStandardCompare(rhs.country) == .orderedAscending
            }
    }

    private func exportCountryBandsPDF(coverage: [CountryBandCoverage]) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = suggestedCountryBandPDFFileName
        panel.title = "Export Country Bands"
        panel.prompt = "Export PDF"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try CountryBandPDFExporter.export(
                coverage: coverage,
                continent: countryBandContinent.title,
                scope: countryBandCoverageScope.rawValue,
                search: countryBandSearchText,
                to: url
            )
        } catch {
            appState.alertTitle = "PDF Export Failed"
            appState.alertMessage = error.localizedDescription
            appState.showAlert = true
        }
    }

    private var suggestedCountryBandPDFFileName: String {
        var components = [
            "YAAM",
            "Country_Bands",
            safePDFNameComponent(countryBandContinent.title),
            safePDFNameComponent(countryBandCoverageScope.rawValue)
        ]
        let search = countryBandSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !search.isEmpty {
            components.append("Search-\(safePDFNameComponent(String(search.prefix(36))))")
        }
        return components.joined(separator: "_") + ".pdf"
    }

    private func safePDFNameComponent(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let normalized = value.unicodeScalars
            .map { allowed.contains($0) ? String($0) : "_" }
            .joined()
            .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return normalized.isEmpty ? "Filter" : normalized
    }

    private func prepareCountryBandSKED(country: String, band: String) {
        guard let dxcc = DXCCEntityCatalog.entity(named: country),
              let entity = SKEDEntityCatalog.entities.first(where: { $0.code == dxcc.code }) else {
            appState.alertTitle = "SKED target unavailable"
            appState.alertMessage = "Could not map \(country) to a DXCC entity for operator discovery."
            appState.showAlert = true
            return
        }
        let continent = SKEDContactDiscovery.continents.first { _, name in
            name.localizedCaseInsensitiveCompare(entity.region) == .orderedSame
        }?.0 ?? (entity.region == "South America" ? "SA" : "EU")
        appState.pendingSKEDDirectoryRequest = SKEDDirectoryRequest(
            countryID: entity.id, continent: continent, band: band.lowercased()
        )
        appState.selectedTab = 7
    }

    private func continentLabel(for country: String) -> String {
        CountryBandContinent(rawValue: continentCode(for: country))?.title ?? "Unknown"
    }

    private func matrixCellHelp(country: String, item: CountryBandCoverageItem) -> String {
        switch item.state {
        case .confirmed: return "\(country) · \(item.band): confirmed, \(item.confirmedCount) of \(item.qsoCount) QSOs confirmed"
        case .worked: return "\(country) · \(item.band): pending, \(item.qsoCount) unconfirmed QSOs"
        case .needed: return "\(country) · \(item.band): no QSO logged"
        }
    }

    private var confirmedProgressView: some View {
        let summary = progressSummary
        let ownerCall = appState.currentStationCallsign
        let ownerConfirmedCount = currentSnapshot.confirmedCount

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Top Metric Cards
                HStack(spacing: 10) {
                    ProgressMetricCard(title: "Today", value: "\(summary.todayCount)", icon: "calendar.day.timeline.left", color: .blue)
                    ProgressMetricCard(title: "This Week", value: "\(summary.weekCount)", icon: "calendar", color: .green)
                    ProgressMetricCard(title: "This Month", value: "\(summary.monthCount)", icon: "calendar.badge.clock", color: .orange)
                    ProgressMetricCard(title: "This Year", value: "\(summary.yearCount)", icon: "calendar.circle", color: .purple)
                }

                // Main Multi-Station Confirmed Progress Chart Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Confirmed QSO Progress & Competitor Comparison")
                                .font(.headline)
                            Text("Cumulative confirmed QSOs and growth trajectory vs competitors, with forecast projection.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Text("Your Rate: \(String(format: "%.1f", summary.monthlyRate)) / mo")
                            .font(.system(.caption, design: .monospaced).weight(.bold))
                            .foregroundColor(.green)
                    }

                    if summary.chartPoints.count < 2 {
                        VStack(spacing: 8) {
                            Image(systemName: "chart.line.uptrend.xyaxis")
                                .font(.largeTitle)
                                .foregroundColor(.secondary)
                            Text("Not enough confirmed QSO history to draw a trend.")
                                .font(.headline)
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 240)
                    } else {
                        MultiStationConfirmedProgressChart(
                            ownerCallsign: ownerCall,
                            ownerPoints: summary.chartPoints,
                            ownerCurrentConfirmed: ownerConfirmedCount,
                            ownerMonthlyRate: summary.monthlyRate,
                            competitorStore: competitorStore
                        )
                        .frame(height: 270)
                    }
                }
                .padding(12)
                .background(Color(NSColor.textBackgroundColor))
                .cornerRadius(6)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.3), lineWidth: 1))

                // Competitor Velocity & Overtake Projections Table
                CompetitorVelocityComparisonTable(
                    ownerCallsign: ownerCall,
                    ownerConfirmedCount: ownerConfirmedCount,
                    ownerMonthlyRate: summary.monthlyRate,
                    competitorStore: competitorStore
                )

                // Forecast Cards
                VStack(alignment: .leading, spacing: 2) {
                    Text("Confirmed QSO Forecast")
                        .font(.headline)
                    Text("Projected totals and QRZ rank estimates use confirmed QSO history and the current enriched QRZ rankings.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                HStack(spacing: 10) {
                    ForEach(summary.forecasts) { forecast in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("+\(forecast.months) Months")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text("\(forecast.projectedTotal)")
                                .font(.system(.title3, design: .monospaced))
                                .bold()
                            Text("+\(forecast.projectedGain) confirmed")
                                .font(.caption2)
                                .foregroundColor(.green)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.green.opacity(0.10))
                        .cornerRadius(6)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.green.opacity(0.25), lineWidth: 1))
                    }
                }
                .frame(height: 92)

                QRZRankProjectionTable(forecasts: summary.forecasts)
            }
            .padding(.bottom, 20)
        }
    }

    private func showCountryBandQSOs(country: String, band: CountryBandCoverageItem) {
        guard band.state != .needed else { return }
        let normalizedCountry = canonicalCountryName(country)
        let normalizedBand = band.band.lowercased()
        let records = appState.qsoRecords
            .filter { record in
                ConfirmationOpportunityIndex.normalizedCountry(for: record) == normalizedCountry
                    && ConfirmationOpportunityIndex.normalizedBand(for: record).lowercased() == normalizedBand
                    && (band.state == .confirmed ? record.isConfirmed : !record.isConfirmed)
            }
        let mapped = records.map { (key: StatisticsSnapshot.fastChronologicalSortKey(for: $0), record: $0) }
        let sortedRecords = mapped.sorted { $0.key > $1.key }.map(\.record)

        selectedCountryBandDetails = StatisticsCountryBandDetailSelection(
            country: country,
            band: band.band,
            state: band.state,
            records: sortedRecords
        )
    }

    private func showUnconfirmedQSOs(band: String, country: String) {
        var criteria = FilterCriteria()
        criteria.useBand = true
        criteria.band = band
        criteria.useCountry = true
        criteria.selectedCountries = [country]
        criteria.useConfirmation = true
        criteria.confirmationState = "Unconfirmed (N/Blank)"

        appState.filterCriteria = criteria
        appState.searchText = ""
        appState.clearSelection()
        appState.selectedTab = 0
        appState.appendLog("Showing unconfirmed QSOs for \(country) on \(band).")
        dismissWindow(id: YAAMWindowID.statistics)
        NSApp.activate(ignoringOtherApps: true)
    }
}

enum StatisticsFollowUpScope: String, CaseIterable, Identifiable {
    case creditOpportunities
    case countryBand
    case grid
    case allUnconfirmed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .creditOpportunities: return "Best Opportunities"
        case .countryBand: return "Country-Band"
        case .grid: return "New Grid"
        case .allUnconfirmed: return "All Unconfirmed"
        }
    }
}

nonisolated enum StatisticsConfirmationProvider: String, CaseIterable, Identifiable, Sendable {
    case lotw
    case qrz
    case eqsl
    case direct

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lotw: return "LoTW"
        case .qrz: return "QRZ Logbook"
        case .eqsl: return "eQSL"
        case .direct: return "Paper / Direct"
        }
    }

    var icon: String {
        switch self {
        case .lotw: return "checkmark.icloud.fill"
        case .qrz: return "globe.badge.chevron.backward"
        case .eqsl: return "envelope.badge.fill"
        case .direct: return "mail.stack.fill"
        }
    }

    var color: Color {
        switch self {
        case .lotw: return .blue
        case .qrz: return .green
        case .eqsl: return .purple
        case .direct: return .orange
        }
    }
}

nonisolated enum StatisticsConfirmationSourceClassifier {
    static func isPaperOrDirectConfirmed(_ record: QSORecordModel) -> Bool {
        guard isAffirmative(record["QSL_RCVD"]) else { return false }

        let receivedVia = normalized(record["QSL_RCVD_VIA"])
        if ["B", "D", "BUREAU", "BURO", "DIRECT"].contains(receivedVia) {
            return true
        }

        let explicitSources = [
            record["APP_YAAM_QSL_SOURCE"],
            record["APP_YAAM_CONFIRMATION_SOURCE"],
            record["APP_QSL_SOURCE"]
        ].map(normalized)
        let paperLabels = ["PAPER", "DIRECT", "CARD", "BUREAU", "BURO"]
        return explicitSources.contains { source in
            paperLabels.contains { source.contains($0) }
        }
    }

    private static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: "_", with: " ")
    }

    private static func isAffirmative(_ rawValue: String) -> Bool {
        ["Y", "V", "C", "CONFIRMED", "VERIFIED"].contains(normalized(rawValue))
    }
}

nonisolated struct StatisticsConfirmationProviderStat: Identifiable, Sendable {
    var id: String { provider.id }
    let provider: StatisticsConfirmationProvider
    let count: Int
    let percentage: Double
}

nonisolated struct StatisticsFollowUpCandidate: Identifiable, Sendable {
    var id: UUID { record.id }
    let record: QSORecordModel
    let opportunity: QSOConfirmationOpportunity
    let priorityScore: Int
}

private enum StatisticsQSOActionKind {
    case confirmationFollowUp
    case confirmedQSL
}

private struct StatisticsCountryBandDetailSelection: Identifiable {
    var id: String { "\(country)|\(band)|\(state.rawValue)" }
    let country: String
    let band: String
    let state: CountryBandCoverageState
    let records: [QSORecordModel]
}

private struct StatisticsCountryBandDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState

    let selection: StatisticsCountryBandDetailSelection
    let opportunityByRecordID: [UUID: QSOConfirmationOpportunity]
    let onShowInLog: (QSORecordModel) -> Void
    let onPreviewQSL: (QSORecordModel) -> Void
    let onOpenQRZ: (QSORecordModel) -> Void

    @State private var emailLookupRecordID: UUID?
    @State private var isShowingEmailComposer = false

    private var isConfirmed: Bool {
        selection.state == .confirmed
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: isConfirmed ? "checkmark.seal.fill" : "clock.badge.exclamationmark.fill")
                    .font(.title2)
                    .foregroundStyle(isConfirmed ? Color.green : Color.orange)

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(selection.country) · \(selection.band.uppercased())")
                        .font(.headline)
                    Text(
                        isConfirmed
                            ? "Confirmed contacts on this country-band"
                            : "Pending contacts that can complete this country-band"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Spacer()

                Text("\(selection.records.count) QSO\(selection.records.count == 1 ? "" : "s")")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(isConfirmed ? Color.green : Color.orange)
            }

            Divider()

            if selection.records.isEmpty {
                ContentUnavailableView(
                    "No Matching QSO",
                    systemImage: "waveform.path.ecg.rectangle",
                    description: Text("Refresh Statistics after the latest import or confirmation sync.")
                )
                .frame(maxWidth: .infinity, minHeight: 240)
            } else {
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(selection.records) { record in
                            StatisticsQSOActionRow(
                                record: record,
                                opportunity: opportunityByRecordID[record.id],
                                kind: isConfirmed ? .confirmedQSL : .confirmationFollowUp,
                                isLookingUpEmail: emailLookupRecordID == record.id,
                                onShowInLog: { onShowInLog(record) },
                                onEmail: { handleEmail(for: record) },
                                onFindEmail: { handleFindEmail(for: record) },
                                onPreviewQSL: { onPreviewQSL(record) },
                                onOpenQRZ: { onOpenQRZ(record) }
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            Divider()

            HStack {
                if !isConfirmed {
                    Label(
                        "Open a QSO in Log Table or compose a confirmation request from its email action.",
                        systemImage: "info.circle"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(minWidth: 720, idealWidth: 840, minHeight: 380, idealHeight: 520)
        .sheet(isPresented: $isShowingEmailComposer) {
            EmailComposerView()
                .environmentObject(appState)
        }
    }

    private func handleEmail(for record: QSORecordModel) {
        let email = record["EMAIL"].trimmingCharacters(in: .whitespacesAndNewlines)
        if email.isEmpty {
            handleFindEmail(for: record)
            return
        }
        setupEmailContext(for: record, email: email)
        isShowingEmailComposer = true
    }

    private func handleFindEmail(for record: QSORecordModel) {
        let callsign = record["CALL"].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !callsign.isEmpty, emailLookupRecordID == nil else { return }

        Task { @MainActor in
            emailLookupRecordID = record.id
            defer { emailLookupRecordID = nil }
            let foundEmail = await appState.fetchAndStoreQRZEmail(for: callsign) ?? ""
            var enrichedRecord = record
            if !foundEmail.isEmpty {
                enrichedRecord.fields["EMAIL"] = foundEmail
            }
            setupEmailContext(for: enrichedRecord, email: foundEmail)
            isShowingEmailComposer = true
        }
    }

    private func setupEmailContext(for record: QSORecordModel, email: String) {
        let callsign = record["CALL"].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        appState.selectedEmailCallsign = callsign
        appState.selectedEmailAddress = email
        appState.selectedEmailQSO = record
        appState.selectedEmailTemplate = isConfirmed ? "QSL Card Delivery" : "LoTW/QRZ Confirmation"
        appState.selectedEmailUnconfirmedQSOs = isConfirmed ? [] : [record]
        appState.selectedEmailIncomingRequest = nil
    }
}

private struct StatisticsProviderCard: View {
    let stat: StatisticsConfirmationProviderStat

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: stat.provider.icon)
                    .foregroundStyle(stat.provider.color)
                Text(stat.provider.title)
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(String(format: "%.1f%%", stat.percentage))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Text(stat.count.formatted())
                .font(.title3.monospacedDigit().bold())

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.14))
                    Capsule()
                        .fill(stat.provider.color)
                        .frame(width: max(3, geometry.size.width * min(1, stat.percentage / 100)))
                }
            }
            .frame(height: 6)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
        .background(stat.provider.color.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(stat.provider.color.opacity(0.24)))
    }
}

private struct StatisticsPriorityChip: View {
    let title: String
    let value: Int
    let icon: String
    let color: Color

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .foregroundStyle(color)
            Text(value.formatted())
                .font(.caption.monospacedDigit().bold())
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(color.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(color.opacity(0.22)))
    }
}

private struct StatisticsQSOActionRow: View {
    private static let qsoDateParser = GregorianDate.formatter(
        "yyyyMMdd",
        timeZone: TimeZone(secondsFromGMT: 0)
    )
    private static let qsoDateDisplayFormatter = GregorianDate.formatter(
        "d MMM yyyy",
        timeZone: TimeZone(secondsFromGMT: 0)
    )

    let record: QSORecordModel
    let opportunity: QSOConfirmationOpportunity?
    let kind: StatisticsQSOActionKind
    let isLookingUpEmail: Bool
    let onShowInLog: () -> Void
    let onEmail: () -> Void
    let onFindEmail: () -> Void
    let onPreviewQSL: () -> Void
    let onOpenQRZ: () -> Void

    private var callsign: String {
        record["CALL"].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private var email: String {
        record["EMAIL"].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var country: String {
        let value = record["COUNTRY"].trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? "Unknown country" : value
    }

    private var detail: String {
        let rawDate = record["QSO_DATE"].trimmingCharacters(in: .whitespacesAndNewlines)
        let date = Self.qsoDateParser.date(from: rawDate)
            .flatMap { Self.qsoDateParser.string(from: $0) == rawDate ? $0 : nil }
            .map { Self.qsoDateDisplayFormatter.string(from: $0) }
            ?? rawDate
        let time = String(record["TIME_ON"].filter(\.isNumber).prefix(4))
        let band = ConfirmationOpportunityIndex.normalizedBand(for: record).uppercased()
        let mode = record["SUBMODE"].isEmpty ? record["MODE"] : record["SUBMODE"]
        return [date, time.isEmpty ? "" : "\(time) UTC", band, mode.uppercased()]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(countryToFlag(country))
                    Text(callsign.isEmpty ? "Unknown callsign" : callsign)
                        .font(.system(.body, design: .monospaced).weight(.bold))
                    Text(country)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(detail)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(minWidth: 260, maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                onShowInLog()
            }

            HStack(spacing: 5) {
                if opportunity?.addsCountryBandCredit == true {
                    StatisticsCreditBadge(title: "New country-band", icon: "flag.checkered", color: .orange)
                }
                if opportunity?.addsGridCredit == true {
                    StatisticsCreditBadge(title: "New grid", icon: "square.grid.3x3.fill", color: .cyan)
                }
                if kind == .confirmedQSL {
                    StatisticsCreditBadge(title: "Confirmed", icon: "checkmark.seal.fill", color: .green)
                }
            }

            HStack(spacing: 5) {
                Button(action: onShowInLog) {
                    Image(systemName: "tablecells")
                        .frame(width: 22)
                }
                .help("Show this callsign in the Log Table")

                if email.isEmpty {
                    Button(action: onFindEmail) {
                        if isLookingUpEmail {
                            ProgressView().controlSize(.small).frame(width: 22)
                        } else {
                            Image(systemName: "magnifyingglass").frame(width: 22)
                        }
                    }
                    .disabled(isLookingUpEmail)
                    .help("Find the operator email using QRZ and HAMQTH, then prepare the message")
                } else {
                    Button(action: onEmail) {
                        Image(systemName: kind == .confirmedQSL ? "envelope.badge.fill" : "envelope.fill")
                            .frame(width: 22)
                    }
                    .help(kind == .confirmedQSL ? "Compose an email with this QSL card" : "Compose a confirmation request")
                }

                if kind == .confirmedQSL {
                    Button(action: onPreviewQSL) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .frame(width: 22)
                    }
                    .help("Preview or export the QSL card")
                }

                Button(action: onOpenQRZ) {
                    Image(systemName: "safari")
                        .frame(width: 22)
                }
                .help("Open the callsign on QRZ.com")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 58)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.14)))
    }
}

private struct StatisticsCreditBadge: View {
    let title: String
    let icon: String
    let color: Color

    var body: some View {
        Label(title, systemImage: icon)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .frame(height: 24)
            .background(color.opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}

struct CountryBandSummaryChip: View {
    let title: String
    let value: Int
    let icon: String
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .foregroundStyle(color)
            Text(value.formatted())
                .font(.caption.monospacedDigit().bold())
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(color.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}

struct CountryBandCoverageTile: View {
    let item: CountryBandCoverageItem
    let action: () -> Void

    private var color: Color {
        switch item.state {
        case .confirmed: return .green
        case .worked: return .orange
        case .needed: return .secondary
        }
    }

    private var icon: String {
        switch item.state {
        case .confirmed: return "checkmark.circle.fill"
        case .worked: return "clock.fill"
        case .needed: return "scope"
        }
    }

    private var status: String {
        switch item.state {
        case .confirmed: return "Confirmed"
        case .worked: return "Pending"
        case .needed: return "Needed"
        }
    }

    private var detail: String {
        switch item.state {
        case .confirmed:
            return "\(item.confirmedCount) of \(item.qsoCount) QSO(s) confirmed"
        case .worked:
            return "\(item.qsoCount) QSO(s), none confirmed"
        case .needed:
            return "No QSO"
        }
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(item.band.uppercased())
                        .font(.system(.headline, design: .monospaced))
                    Spacer(minLength: 4)
                    Image(systemName: icon)
                        .foregroundStyle(color)
                }
                Text(status)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color)
                Text(detail)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(9)
            .frame(maxWidth: .infinity, minHeight: 82, alignment: .topLeading)
            .background(color.opacity(item.state == .needed ? 0.04 : 0.10))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(color.opacity(0.24), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(item.state == .needed)
        .help(item.state == .needed ? "No QSO is recorded on this band." : "Show \(status.lowercased()) QSOs on \(item.band).")
    }
}

private struct CountryBandMatrixCell: View {
    let item: CountryBandCoverageItem
    let width: CGFloat
    var showsEmail = false

    private var tint: Color {
        switch item.state {
        case .confirmed: return .green
        case .worked: return .orange
        case .needed: return .secondary
        }
    }

    private var symbol: String {
        switch item.state {
        case .confirmed: return "checkmark"
        case .worked: return "clock.fill"
        case .needed: return showsEmail ? "envelope" : "minus"
        }
    }

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: symbol)
                .font(.system(size: showsEmail ? 9 : 8, weight: .bold))
            Text(item.qsoCount == 0 ? "·" : "\(item.qsoCount)")
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .frame(width: width, height: 32)
        .background(tint.opacity(item.state == .needed ? 0.06 : 0.12), in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(tint.opacity(0.18), lineWidth: 0.7))
        .contentShape(RoundedRectangle(cornerRadius: 5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.band): \(statusLabel), \(item.qsoCount) QSOs")
    }

    private var statusLabel: String {
        switch item.state {
        case .confirmed: return "confirmed"
        case .worked: return "pending confirmation"
        case .needed: return "no QSO"
        }
    }
}

struct UnconfirmedCountryButton: View {
    let band: String
    let countryStat: UnconfirmedCountryStatModel
    let emailLookupCallsignInProgress: String?
    let onOpenContact: (UnconfirmedQSOContactPreview) -> Void
    let onCheckConfirmation: (UnconfirmedQSOContactPreview) -> Void
    let onComposeEmail: (UnconfirmedQSOContactPreview) -> Void
    let action: () -> Void

    @State private var isShowingHoverDetails = false
    @State private var hoverShowTask: Task<Void, Never>?
    @State private var hoverDismissTask: Task<Void, Never>?

    // Age-based Chroma: Bright green (fresh) -> Amber -> Brown (oldest)
    private var ageColor: Color {
        guard let daysAgo = countryStat.earliestDaysAgo else {
            return Color(red: 0.85, green: 0.45, blue: 0.15)
        }
        switch daysAgo {
        case 0...7:   return Color(red: 0.10, green: 0.76, blue: 0.42)  // Emerald Green
        case 8...30:  return Color(red: 0.45, green: 0.78, blue: 0.20)  // Lime Green
        case 31...90: return Color(red: 0.95, green: 0.65, blue: 0.12)  // Golden Amber
        case 91...240:return Color(red: 0.85, green: 0.42, blue: 0.12)  // Terracotta
        default:      return Color(red: 0.58, green: 0.28, blue: 0.14)  // Mahogany Brown
        }
    }

    private var relativeAgeText: String {
        guard let days = countryStat.earliestDaysAgo else { return "Age unknown" }
        if days == 0 { return "Today" }
        if days == 1 { return "1 day ago" }
        return "\(days) days ago"
    }

    private var contactWithEmail: UnconfirmedQSOContactPreview? {
        countryStat.contactPreviews.first { QRZIncomingBulkMail.isUsableEmail($0.emailAddress) }
    }

    private var contactNeedingEmailLookup: UnconfirmedQSOContactPreview? {
        countryStat.contactPreviews.first {
            !QRZIncomingBulkMail.isUsableEmail($0.emailAddress) && !$0.emailLookupChecked
        }
    }

    private var emailActionContact: UnconfirmedQSOContactPreview? {
        contactWithEmail ?? contactNeedingEmailLookup
    }

    private func isEmailLookupRunning(for contact: UnconfirmedQSOContactPreview) -> Bool {
        guard let activeCallsign = emailLookupCallsignInProgress, !activeCallsign.isEmpty else { return false }
        return contact.callsign.caseInsensitiveCompare(activeCallsign) == .orderedSame
    }

    var body: some View {
        Button {
            hoverShowTask?.cancel()
            hoverDismissTask?.cancel()
            isShowingHoverDetails = false
            action()
        } label: {
            VStack(alignment: .leading, spacing: 5) {

                // ── Row 1: Flag and Country Name ──────────────────────
                HStack(spacing: 5) {
                    Text(countryToFlag(countryStat.country))
                        .font(.system(size: 14))
                    Text(countryStat.country)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }

                // ── Row 2: Age · Email · Stats ────────────────────────
                HStack(spacing: 4) {
                    Text(relativeAgeText)
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    .foregroundColor(ageColor)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(ageColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                    .help("Oldest unconfirmed contact is \(relativeAgeText); cards are sorted from oldest to newest within this band.")

                    Spacer(minLength: 2)

                    // Email badge
                    if countryStat.emailsSentCount > 0 {
                        HStack(spacing: 2) {
                            Image(systemName: "envelope.fill")
                                .font(.system(size: 9, weight: .semibold))
                            Text("\(countryStat.emailsSentCount)")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .foregroundColor(Color(red: 0.35, green: 0.65, blue: 1.0))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(red: 0.35, green: 0.65, blue: 1.0).opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                        .help("\(countryStat.emailsSentCount) emails sent to operators in this country on this band")
                    }

                    // QSO count (radio waves icon = contacts on the air)
                    HStack(spacing: 2) {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 7, weight: .semibold))
                        Text("\(countryStat.qsoCount)")
                            .font(.system(size: 8.5, weight: .heavy, design: .monospaced))
                    }
                    .foregroundColor(ageColor)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(ageColor.opacity(0.20), in: RoundedRectangle(cornerRadius: 4))

                    // Callsign count (person icon = unique operators)
                    if !countryStat.callsigns.isEmpty {
                        HStack(spacing: 2) {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                                .font(.system(size: 7, weight: .semibold))
                            Text("\(countryStat.callsigns.count)")
                                .font(.system(size: 8.5, weight: .heavy, design: .monospaced))
                        }
                        .foregroundColor(.purple)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(Color.purple.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, minHeight: 66)
        .background(ageColor.opacity(0.08))
        .cornerRadius(7)
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(ageColor.opacity(0.30), lineWidth: 1)
        )
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if let contact = emailActionContact {
                if !QRZIncomingBulkMail.isUsableEmail(contact.emailAddress) && isEmailLookupRunning(for: contact) {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 23, height: 23)
                        .padding(4)
                        .help("Looking up an email address for \(contact.callsign)")
                } else {
                    Button {
                        hoverShowTask?.cancel()
                        hoverDismissTask?.cancel()
                        isShowingHoverDetails = false
                        onComposeEmail(contact)
                    } label: {
                        Image(systemName: QRZIncomingBulkMail.isUsableEmail(contact.emailAddress) ? "envelope.fill" : "magnifyingglass")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color(red: 0.22, green: 0.52, blue: 0.88))
                            .frame(width: 23, height: 23)
                            .background(.regularMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(4)
                    .help(QRZIncomingBulkMail.isUsableEmail(contact.emailAddress) ? "Compose an email to \(contact.callsign)" : "Check QRZ/HAMQTH for an email address for \(contact.callsign)")
                    .accessibilityLabel(QRZIncomingBulkMail.isUsableEmail(contact.emailAddress) ? "Email \(contact.callsign)" : "Look up an email address for \(contact.callsign)")
                }
            }
        }
        .accessibilityHint(tooltipText)
        .onHover(perform: updateHoverDetails)
        .onDisappear {
            hoverShowTask?.cancel()
            hoverDismissTask?.cancel()
        }
        .popover(isPresented: $isShowingHoverDetails, arrowEdge: .bottom) {
            UnconfirmedCountryHoverPreview(
                band: band,
                countryStat: countryStat,
                emailLookupCallsignInProgress: emailLookupCallsignInProgress,
                onHover: updateHoverDetails,
                onComposeEmail: { contact in
                    hoverShowTask?.cancel()
                    hoverDismissTask?.cancel()
                    isShowingHoverDetails = false
                    onComposeEmail(contact)
                },
                onOpenContact: { contact in
                    hoverShowTask?.cancel()
                    hoverDismissTask?.cancel()
                    isShowingHoverDetails = false
                    onOpenContact(contact)
                },
                onCheckConfirmation: { contact in
                    hoverShowTask?.cancel()
                    hoverDismissTask?.cancel()
                    isShowingHoverDetails = false
                    onCheckConfirmation(contact)
                }
            )
        }
    }

    private func updateHoverDetails(_ isHovering: Bool) {
        hoverShowTask?.cancel()
        hoverDismissTask?.cancel()
        if isHovering {
            guard !isShowingHoverDetails else { return }
            hoverShowTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled else { return }
                isShowingHoverDetails = true
            }
            return
        }

        guard isShowingHoverDetails else { return }
        hoverDismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            isShowingHoverDetails = false
        }
    }

    private var tooltipText: String {
        var lines = ["Show unconfirmed \(countryStat.country) QSOs on \(band)"]
        if !countryStat.earliestQSODateString.isEmpty {
            lines.append("📅 Earliest unconfirmed contact: \(countryStat.earliestQSODateString)")
        }
        if !countryStat.latestQSODateString.isEmpty {
            let desc = countryStat.daysAgo.map { " (\($0) days ago)" } ?? ""
            lines.append("📅 Latest: \(countryStat.latestQSODateString)\(desc)")
        }
        if !countryStat.callsigns.isEmpty {
            let preview = countryStat.callsigns.prefix(5).joined(separator: ", ")
            let more = countryStat.callsigns.count > 5 ? " +\(countryStat.callsigns.count - 5) more" : ""
            lines.append("📡 \(preview)\(more)")
        }
        if countryStat.emailsSentCount > 0 {
            lines.append("✉️ \(countryStat.emailsSentCount) email(s) sent")
        }
        return lines.joined(separator: "\n")
    }
}

private struct UnconfirmedCountryHoverPreview: View {
    let band: String
    let countryStat: UnconfirmedCountryStatModel
    let emailLookupCallsignInProgress: String?
    let onHover: (Bool) -> Void
    let onComposeEmail: (UnconfirmedQSOContactPreview) -> Void
    let onOpenContact: (UnconfirmedQSOContactPreview) -> Void
    let onCheckConfirmation: (UnconfirmedQSOContactPreview) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(countryToFlag(countryStat.country)) \(countryStat.country)")
                    .font(.headline)
                Spacer(minLength: 8)
                Text(band.uppercased())
                    .font(.system(.caption, design: .monospaced).bold())
                    .foregroundStyle(.secondary)
            }
            Text("\(countryStat.qsoCount) unconfirmed QSO\(countryStat.qsoCount == 1 ? "" : "s") · \(countryStat.callsigns.count) operator call\(countryStat.callsigns.count == 1 ? "" : "s")")
                .font(.caption)
                .foregroundStyle(.secondary)

            Divider()

            if countryStat.contactPreviews.isEmpty {
                Text("No contact details are available.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 9) {
                        ForEach(countryStat.contactPreviews) { contact in
                            contactRow(contact)
                            if contact.id != countryStat.contactPreviews.last?.id {
                                Divider()
                            }
                        }
                    }
                }
                .frame(maxHeight: 320)
            }
        }
        .padding(12)
        .frame(width: 360, alignment: .leading)
        .onHover(perform: onHover)
    }

    @ViewBuilder
    private func contactRow(_ contact: UnconfirmedQSOContactPreview) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Button {
                    onOpenContact(contact)
                } label: {
                    Text(contact.callsign.isEmpty ? "Unknown callsign" : contact.callsign)
                        .font(.system(.body, design: .monospaced).weight(.bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
                .textSelection(.disabled)
                .help("Open this QSO in the Log Table")
                Button {
                    onCheckConfirmation(contact)
                } label: {
                    Image(systemName: "checkmark.icloud")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .help("Check live QRZ and LoTW confirmation status for this QSO")
                Spacer(minLength: 4)
                if QRZIncomingBulkMail.isUsableEmail(contact.emailAddress) {
                    Button {
                        onComposeEmail(contact)
                    } label: {
                        Image(systemName: "envelope")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .help("Compose an email to \(contact.callsign)")
                } else if !contact.emailLookupChecked {
                    if contact.callsign.caseInsensitiveCompare(emailLookupCallsignInProgress ?? "") == .orderedSame {
                        ProgressView()
                            .controlSize(.small)
                            .help("Looking up an email address for \(contact.callsign)")
                    } else {
                        Button {
                            onComposeEmail(contact)
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Check QRZ/HAMQTH for an email address for \(contact.callsign)")
                    }
                } else {
                    Text("No email found")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                if !contact.operatorCallsign.isEmpty {
                    Text("OP \(contact.operatorCallsign)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            if !contact.name.isEmpty {
                Text(contact.name)
                    .font(.caption.weight(.medium))
            }

            let place = [contact.qth, contact.grid.isEmpty ? "" : "Grid \(contact.grid)"]
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
            if !place.isEmpty {
                Text(place)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            let dateTime = [formattedDate(contact.date), formattedTime(contact.time)]
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            let signal = [contact.rstSent.isEmpty ? "" : "Sent \(contact.rstSent)", contact.rstReceived.isEmpty ? "" : "Rcvd \(contact.rstReceived)"]
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
            let radio = [contact.band.uppercased(), contact.mode, contact.frequency.isEmpty ? "" : "\(contact.frequency) MHz", signal]
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
            Text([dateTime, radio].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)

            if !contact.emailHistory.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Sent email history", systemImage: "envelope.badge")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(contact.emailHistory.prefix(5)) { email in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(email.subject.isEmpty ? "(No subject)" : email.subject)
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                            Text([email.date.formatted(date: .abbreviated, time: .shortened), email.email]
                                .filter { !$0.isEmpty }
                                .joined(separator: " · "))
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                    if contact.emailHistory.count > 5 {
                        Text("and \(contact.emailHistory.count - 5) earlier message(s)")
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.top, 3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func formattedDate(_ rawValue: String) -> String {
        let digits = rawValue.filter(\.isNumber)
        guard digits.count == 8 else { return rawValue }
        return "\(digits.prefix(4))-\(digits.dropFirst(4).prefix(2))-\(digits.suffix(2))"
    }

    private func formattedTime(_ rawValue: String) -> String {
        let digits = rawValue.filter(\.isNumber)
        guard digits.count >= 4 else { return rawValue }
        let time = "\(digits.prefix(2)):\(digits.dropFirst(2).prefix(2))"
        return digits.count >= 6 ? "\(time):\(digits.dropFirst(4).prefix(2)) UTC" : "\(time) UTC"
    }
}

private struct TargetedConfirmationReviewSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    let record: QSORecordModel

    @State private var result: TargetedQSOConfirmationCheck?
    @State private var isChecking = false
    @State private var sendingProvider: QSLProvider?
    @State private var actionMessage: String?

    private var call: String { record["CALL"].trimmingCharacters(in: .whitespacesAndNewlines) }
    private var subtitle: String {
        [record["QSO_DATE"], record["TIME_ON"].isEmpty ? "" : "\(record["TIME_ON"]) UTC",
         QSOIdentity.resolvedBand(record.fields), QSOIdentity.effectiveMode(record.fields)]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Live confirmation check")
                    .font(.title2.weight(.semibold))
                Text("\(call.isEmpty ? "Selected QSO" : call) · \(subtitle)")
                    .font(.subheadline.monospaced())
                    .foregroundStyle(.secondary)
            }

            Group {
                providerRow(.qrz, state: result?.qrz)
                providerRow(.lotw, state: result?.lotw)
            }
            .padding(12)
            .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))

            if isChecking {
                Label("Checking the live service records…", systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let actionMessage {
                Text(actionMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            HStack {
                Button("Check again") { Task { await check() } }
                    .disabled(isChecking || sendingProvider != nil)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 470, idealWidth: 520, minHeight: 285)
        .task { await check() }
    }

    @ViewBuilder
    private func providerRow(_ provider: QSLProvider, state: TargetedProviderCheckState?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: provider.icon)
                .frame(width: 20)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(provider.title).font(.headline)
                if let state {
                    Text(state.statusDescription)
                        .font(.caption)
                        .foregroundStyle(stateColor(state))
                        .textSelection(.enabled)
                } else {
                    Text("Waiting to check")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 10)
            if state == .absent {
                Button {
                    Task { await resend(provider) }
                } label: {
                    if sendingProvider == provider {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Send ADIF")
                    }
                }
                .disabled(isChecking || sendingProvider != nil)
                .help("Recheck the live service, then queue this QSO only if it is still absent")
            }
        }
        .padding(.vertical, 4)
    }

    private func stateColor(_ state: TargetedProviderCheckState) -> Color {
        switch state {
        case .confirmed: return .green
        case .uploadedPending: return .orange
        case .absent: return .secondary
        case .unavailable: return .red
        }
    }

    @MainActor
    private func check(preservingActionMessage: Bool = false) async {
        isChecking = true
        if !preservingActionMessage { actionMessage = nil }
        defer { isChecking = false }
        result = await appState.checkSelectedQSOConfirmation(id: record.id)
    }

    @MainActor
    private func resend(_ provider: QSLProvider) async {
        sendingProvider = provider
        defer { sendingProvider = nil }
        actionMessage = await appState.resendSelectedQSOIfAbsent(id: record.id, provider: provider)
        await check(preservingActionMessage: true)
    }
}

// MARK: - Stat Badge Card Component
struct StatBadgeCard: View {
    let title: String
    let value: String
    let icon: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .foregroundColor(color)
                    .font(.caption)
                Text(value)
                    .font(.system(.title3, design: .monospaced))
                    .bold()
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            Text(title)
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .help(title)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 60, alignment: .leading)
        .background(Color(NSColor.controlBackgroundColor))
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(color.opacity(0.3), lineWidth: 1)
        )
    }
}

nonisolated struct ConfirmedProgressSummary: Sendable {
    let todayCount: Int
    let weekCount: Int
    let monthCount: Int
    let yearCount: Int
    let monthlyRate: Double
    let chartPoints: [ConfirmedProgressPoint]
    let forecasts: [ConfirmedForecast]
}

nonisolated struct ConfirmedProgressPoint: Identifiable, Sendable {
    let id = UUID()
    let label: String
    let cumulativeCount: Int
    let isForecast: Bool
}

nonisolated struct ConfirmedForecast: Identifiable, Sendable {
    let id = UUID()
    let months: Int
    let projectedGain: Int
    let projectedTotal: Int
    let currentQsoRank: Int?
    let currentBandRank: Int?
    let currentDxccRank: Int?
    let projectedQsoScore: Int?
    let projectedBandScore: Int?
    let projectedDxccScore: Int?
    let projectedQsoRank: Int?
    let projectedBandRank: Int?
    let projectedDxccRank: Int?
}

nonisolated struct StatisticsSnapshot: Sendable {
    let totalQSOCount: Int
    let confirmedCount: Int
    let unconfirmedCount: Int
    let confirmationPercentage: Double
    let dxccCountryCount: Int
    let dxccSummary: DXCCStatisticsSummary
    let confirmedDxccCountryCount: Int
    let workedGridCount: Int
    let confirmedGridCount: Int
    let gridConfirmationPercentage: Double
    let uniqueCallsignCount: Int
    let uniqueModeCount: Int
    let providerStatistics: [StatisticsConfirmationProviderStat]
    let followUpCandidates: [StatisticsFollowUpCandidate]
    let recentConfirmedRecords: [QSORecordModel]
    let bandStatistics: [BandStatModel]
    let countryStatistics: [CountryStatModel]
    let unconfirmedBandCountryStatistics: [UnconfirmedBandCountryStatModel]
    let countryBandCoverage: [CountryBandCoverage]
    fileprivate let countryBandMatrixSummaries: [String: CountryBandMatrixSummary]
    let dxccPlannerEntities: [DXCCPlannerEntity]
    let progressSummary: ConfirmedProgressSummary

    static let empty = StatisticsSnapshot(
        totalQSOCount: 0,
        confirmedCount: 0,
        unconfirmedCount: 0,
        confirmationPercentage: 0,
        dxccCountryCount: 0,
        dxccSummary: DXCCStatisticsSummary(records: []),
        confirmedDxccCountryCount: 0,
        workedGridCount: 0,
        confirmedGridCount: 0,
        gridConfirmationPercentage: 0,
        uniqueCallsignCount: 0,
        uniqueModeCount: 0,
        providerStatistics: [],
        followUpCandidates: [],
        recentConfirmedRecords: [],
        bandStatistics: [],
        countryStatistics: [],
        unconfirmedBandCountryStatistics: [],
        countryBandCoverage: [],
        countryBandMatrixSummaries: ["All": CountryBandMatrixSummary(coverage: [])],
        dxccPlannerEntities: DXCCPlannerCoverageBuilder.make(records: []),
        progressSummary: ConfirmedProgressSummary(
            todayCount: 0,
            weekCount: 0,
            monthCount: 0,
            yearCount: 0,
            monthlyRate: 0,
            chartPoints: [],
            forecasts: []
        )
    )

    static func make(
        records: [QSORecordModel],
        ownerRankData: QRZRankResponse?,
        emailHistory: [EmailHistoryEntry] = []
    ) -> StatisticsSnapshot {
        guard !Task.isCancelled else { return .empty }
        let dxccSummary = DXCCStatisticsSummary(records: records)

        guard !Task.isCancelled else { return .empty }
        let workedGrids = Set(records.compactMap { fourCharacterGrid(for: $0) })
        let confirmedGrids = Set(
            records.compactMap { record -> String? in
                guard record.isConfirmed else { return nil }
                return fourCharacterGrid(for: record)
            }
        )
        let gridConfirmationPercentage = workedGrids.isEmpty
            ? 0
            : Double(confirmedGrids.count) / Double(workedGrids.count) * 100
        let totalCount = records.count
        let confirmedCount = records.reduce(into: 0) { count, record in
            if record.isConfirmed { count += 1 }
        }
        let confirmationPercentage = totalCount == 0
            ? 0
            : Double(confirmedCount) / Double(totalCount) * 100
        guard !Task.isCancelled else { return .empty }
        let providerStatistics = makeProviderStatistics(records: records)
        guard !Task.isCancelled else { return .empty }
        let opportunityIndex = ConfirmationOpportunityIndex(records: records)
        guard !Task.isCancelled else { return .empty }
        let followUpCandidates = records.compactMap { record -> StatisticsFollowUpCandidate? in
            guard !record.isConfirmed,
                  let opportunity = opportunityIndex.opportunity(for: record.id) else { return nil }

            var score = 0
            if opportunity.addsCountryBandCredit { score += 100 }
            if opportunity.addsGridCredit { score += 80 }
            if !record["EMAIL"].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { score += 20 }
            if !record["QRZ_URL"].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { score += 5 }
            return StatisticsFollowUpCandidate(record: record, opportunity: opportunity, priorityScore: score)
        }
        let mappedFollowUps = followUpCandidates.map { candidate in
            (score: candidate.priorityScore, key: fastChronologicalSortKey(for: candidate.record), candidate: candidate)
        }
        let sortedFollowUps = mappedFollowUps
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.key > rhs.key
            }
            .map(\.candidate)

        let confirmedRecords = records.filter(\.isConfirmed)
        let mappedConfirmed = confirmedRecords.map { record in
            (key: fastChronologicalSortKey(for: record), record: record)
        }
        let recentConfirmedRecords = mappedConfirmed
            .sorted { $0.key > $1.key }
            .prefix(20)
            .map(\.record)

        guard !Task.isCancelled else { return .empty }
        let bandStatistics = makeBandStatistics(records: records)
        guard !Task.isCancelled else { return .empty }
        let countryStatistics = makeCountryStatistics(records: records)
        guard !Task.isCancelled else { return .empty }
        let unconfirmedStatistics = makeUnconfirmedBandCountryStatistics(records: records, emailHistory: emailHistory)
        guard !Task.isCancelled else { return .empty }
        let progressSummary = ConfirmedProgressAnalyzer.makeSummary(records: records, ownerRankData: ownerRankData)
        guard !Task.isCancelled else { return .empty }
        let dxccPlannerEntities = DXCCPlannerCoverageBuilder.make(records: records)
        guard !Task.isCancelled else { return .empty }
        return StatisticsSnapshot(
            totalQSOCount: totalCount,
            confirmedCount: confirmedCount,
            unconfirmedCount: totalCount - confirmedCount,
            confirmationPercentage: confirmationPercentage,
            dxccCountryCount: dxccSummary.workedCodes.count,
            dxccSummary: dxccSummary,
            confirmedDxccCountryCount: dxccSummary.confirmedCodes.count,
            workedGridCount: workedGrids.count,
            confirmedGridCount: confirmedGrids.count,
            gridConfirmationPercentage: gridConfirmationPercentage,
            uniqueCallsignCount: Set(records.compactMap {
                let callsign = $0["CALL"].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                return callsign.isEmpty ? nil : callsign
            }).count,
            uniqueModeCount: Set(records.compactMap {
                let mode = $0["MODE"].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                return mode.isEmpty ? nil : mode
            }).count,
            providerStatistics: providerStatistics,
            followUpCandidates: sortedFollowUps,
            recentConfirmedRecords: Array(recentConfirmedRecords),
            bandStatistics: bandStatistics,
            countryStatistics: countryStatistics,
            unconfirmedBandCountryStatistics: unconfirmedStatistics,
            countryBandCoverage: opportunityIndex.countryBandCoverage,
            countryBandMatrixSummaries: CountryBandMatrixSummary.summariesByContinent(for: opportunityIndex.countryBandCoverage),
            dxccPlannerEntities: dxccPlannerEntities,
            progressSummary: progressSummary
        )
    }

    private static func makeBandStatistics(records: [QSORecordModel]) -> [BandStatModel] {
        guard !records.isEmpty else { return [] }
        var values: [String: (total: Int, confirmed: Int, countries: Set<String>, confirmedCountries: Set<String>)] = [:]

        for record in records {
            guard !Task.isCancelled else { return [] }
            let normalizedBand = ConfirmationOpportunityIndex.normalizedBand(for: record)
            let band = normalizedBand.isEmpty ? "UNKNOWN" : normalizedBand.uppercased()
            let country = ConfirmationOpportunityIndex.normalizedCountry(for: record)
            var value = values[band] ?? (
                total: 0,
                confirmed: 0,
                countries: Set<String>(),
                confirmedCountries: Set<String>()
            )
            value.total += 1
            if record.isConfirmed { value.confirmed += 1 }
            if !country.isEmpty { value.countries.insert(country) }
            if record.isConfirmed, !country.isEmpty { value.confirmedCountries.insert(country) }
            values[band] = value
        }

        let total = Double(records.count)
        return values.map { band, value in
            BandStatModel(
                band: band,
                qsoCount: value.total,
                confirmedCount: value.confirmed,
                unconfirmedCount: value.total - value.confirmed,
                dxccCount: value.countries.count,
                confirmedDxccCount: value.confirmedCountries.count,
                percentage: Double(value.total) / total * 100
            )
        }
        .sorted { lhs, rhs in
            if lhs.qsoCount != rhs.qsoCount { return lhs.qsoCount > rhs.qsoCount }
            return lhs.band.localizedStandardCompare(rhs.band) == .orderedAscending
        }
    }

    private static func makeCountryStatistics(records: [QSORecordModel]) -> [CountryStatModel] {
        var values: [String: (total: Int, confirmed: Int)] = [:]
        for record in records {
            guard !Task.isCancelled else { return [] }
            let canonical = ConfirmationOpportunityIndex.normalizedCountry(for: record)
            let country = canonical.isEmpty ? "Unknown" : canonical
            var value = values[country] ?? (0, 0)
            value.total += 1
            if record.isConfirmed { value.confirmed += 1 }
            values[country] = value
        }

        return values.map { country, value in
            CountryStatModel(
                country: country,
                flag: countryToFlag(country),
                qsoCount: value.total,
                confirmedCount: value.confirmed,
                unconfirmedCount: value.total - value.confirmed
            )
        }
        .sorted { lhs, rhs in
            if lhs.qsoCount != rhs.qsoCount { return lhs.qsoCount > rhs.qsoCount }
            return lhs.country.localizedStandardCompare(rhs.country) == .orderedAscending
        }
    }

    private static func makeUnconfirmedBandCountryStatistics(
        records: [QSORecordModel],
        emailHistory: [EmailHistoryEntry] = []
    ) -> [UnconfirmedBandCountryStatModel] {
        // Keep each group's growing arrays in one accumulator. Copying a tuple out of
        // nested dictionaries on every QSO duplicates all earlier contact previews.
        final class Accumulator {
            var total = 0
            var confirmed = 0
            var dates: [Date] = []
            var dateStrings: [String] = []
            var callsigns = Set<String>()
            var contacts: [UnconfirmedQSOContactPreview] = []
        }
        var values: [String: [String: Accumulator]] = [:]

        // Match the app's outgoing QSL history policy; internal and failed mail is not a sent contact email.
        var emailCountsByCall: [String: (count: Int, lastDate: Date)] = [:]
        var emailHistoryByCall: [String: [UnconfirmedEmailHistoryPreview]] = [:]
        for entry in emailHistory {
            guard entry.countsAsQSL else { continue }
            let call = entry.callsign.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !call.isEmpty else { continue }
            let existing = emailCountsByCall[call]?.count ?? 0
            let lastDate = emailCountsByCall[call]?.lastDate ?? entry.date
            emailCountsByCall[call] = (existing + 1, max(lastDate, entry.date))
            emailHistoryByCall[call, default: []].append(UnconfirmedEmailHistoryPreview(entry: entry))
        }
        for call in emailHistoryByCall.keys {
            emailHistoryByCall[call]?.sort { $0.date > $1.date }
        }

        for record in records {
            guard !Task.isCancelled else { return [] }
            let normalizedBand = ConfirmationOpportunityIndex.normalizedBand(for: record)
            let band = normalizedBand.isEmpty ? "UNKNOWN" : normalizedBand.uppercased()
            let canonical = ConfirmationOpportunityIndex.normalizedCountry(for: record)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let country = canonical.isEmpty ? "Unknown" : canonical
            let value: Accumulator
            if let existing = values[band]?[country] {
                value = existing
            } else {
                value = Accumulator()
                values[band, default: [:]][country] = value
            }
            value.total += 1
            if record.isConfirmed { value.confirmed += 1 }

            let call = record["CALL"].uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if !call.isEmpty { value.callsigns.insert(call) }
            value.contacts.append(UnconfirmedQSOContactPreview(
                record: record,
                band: band,
                emailHistory: emailHistoryByCall[call] ?? []
            ))

            let dateRaw = record["QSO_DATE"].filter(\.isNumber)
            if !dateRaw.isEmpty {
                value.dateStrings.append(dateRaw)
                if let parsedDate = parseADIFDate(dateRaw) {
                    value.dates.append(parsedDate)
                }
            }

        }

        let now = Date()
        let calendar = Calendar(identifier: .gregorian)

        return values.compactMap { band, countryValues in
            let countries = countryValues.compactMap { country, value -> UnconfirmedCountryStatModel? in
                guard value.total > 0, value.confirmed == 0 else { return nil }

                // Find latest QSO date
                let sortedDates = value.dates.sorted(by: >)
                let latestDate = sortedDates.first

                let latestDateString: String
                if let latest = latestDate {
                    let year = calendar.component(.year, from: latest)
                    let month = calendar.component(.month, from: latest)
                    let day = calendar.component(.day, from: latest)
                    latestDateString = String(format: "%04d-%02d-%02d", year, month, day)
                } else if let rawString = value.dateStrings.sorted(by: >).first, rawString.count == 8 {
                    latestDateString = "\(rawString.prefix(4))-\(rawString.dropFirst(4).prefix(2))-\(rawString.suffix(2))"
                } else {
                    latestDateString = value.dateStrings.sorted(by: >).first ?? ""
                }

                let sortedContacts = value.contacts.sorted {
                    let lhsKey = unconfirmedContactOrderKey($0)
                    let rhsKey = unconfirmedContactOrderKey($1)
                    if lhsKey != rhsKey {
                        if let lhsKey { return rhsKey.map { lhsKey < $0 } ?? true }
                        return false
                    }
                    return $0.callsign.localizedStandardCompare($1.callsign) == .orderedAscending
                }
                let oldestContact = sortedContacts.first
                let earliestDate = oldestContact.flatMap { parseADIFDate($0.date) }
                let earliestQSODateString: String
                let oldestContactDate = oldestContact?.date.filter(\.isNumber) ?? ""
                if oldestContactDate.count == 8 {
                    earliestQSODateString = "\(oldestContactDate.prefix(4))-\(oldestContactDate.dropFirst(4).prefix(2))-\(oldestContactDate.suffix(2))"
                } else if !oldestContactDate.isEmpty {
                    earliestQSODateString = oldestContactDate
                } else if let rawString = value.dateStrings.filter({ $0.count == 8 }).sorted().first {
                    earliestQSODateString = "\(rawString.prefix(4))-\(rawString.dropFirst(4).prefix(2))-\(rawString.suffix(2))"
                } else {
                    earliestQSODateString = value.dateStrings.sorted().first ?? ""
                }

                let daysAgo: Int?
                if let latest = latestDate {
                    let diff = calendar.dateComponents([.day], from: calendar.startOfDay(for: latest), to: calendar.startOfDay(for: now)).day
                    daysAgo = max(0, diff ?? 0)
                } else {
                    daysAgo = nil
                }

                let earliestDaysAgo: Int?
                if let earliest = earliestDate {
                    let diff = calendar.dateComponents([.day], from: calendar.startOfDay(for: earliest), to: calendar.startOfDay(for: now)).day
                    earliestDaysAgo = max(0, diff ?? 0)
                } else {
                    earliestDaysAgo = nil
                }

                // Check emails sent to any callsign for this unconfirmed country/band
                var sentEmails = 0
                var latestEmailDate: Date? = nil
                for call in value.callsigns {
                    if let stat = emailCountsByCall[call] {
                        sentEmails += stat.count
                        if let currentLatest = latestEmailDate {
                            latestEmailDate = max(currentLatest, stat.lastDate)
                        } else {
                            latestEmailDate = stat.lastDate
                        }
                    }
                }

                return UnconfirmedCountryStatModel(
                    country: country,
                    qsoCount: value.total,
                    latestQSODate: latestDate,
                    latestQSODateString: latestDateString,
                    daysAgo: daysAgo,
                    earliestQSODateString: earliestQSODateString,
                    earliestDaysAgo: earliestDaysAgo,
                    callsigns: Array(value.callsigns).sorted(),
                    contactPreviews: sortedContacts,
                    emailsSentCount: sentEmails,
                    lastEmailDate: latestEmailDate,
                    earliestContactOrderKey: sortedContacts.first?.chronologicalOrderKey
                )
            }
            .sorted { lhs, rhs in
                let lhsDate = lhs.earliestContactOrderKey
                let rhsDate = rhs.earliestContactOrderKey
                if lhsDate != rhsDate {
                    if let lhsDate { return rhsDate.map { lhsDate < $0 } ?? true }
                    return false
                }
                return lhs.country.localizedStandardCompare(rhs.country) == .orderedAscending
            }
            return countries.isEmpty ? nil : UnconfirmedBandCountryStatModel(band: band, countries: countries)
        }
        .sorted { $0.band.localizedStandardCompare($1.band) == .orderedAscending }
    }

    private static func unconfirmedContactOrderKey(_ contact: UnconfirmedQSOContactPreview) -> String? {
        contact.chronologicalOrderKey
    }

    private static func fourCharacterGrid(for record: QSORecordModel) -> String? {
        ConfirmationOpportunityIndex.fourCharacterGrid(for: record)
    }

    private static func makeProviderStatistics(records: [QSORecordModel]) -> [StatisticsConfirmationProviderStat] {
        let total = records.count
        return StatisticsConfirmationProvider.allCases.map { provider in
            let fields: [String]
            switch provider {
            case .lotw:
                fields = ["LOTW_QSL_RCVD", "APP_LOTW_QSL_RCVD"]
            case .qrz:
                fields = ["QRZLOG_QSL_RCVD", "QRZCOM_QSL_RCVD", "APP_QRZLOG_STATUS"]
            case .eqsl:
                fields = ["EQSL_QSL_RCVD", "APP_EQSL_QSL_RCVD"]
            case .direct:
                fields = []
            }

            let count = records.filter { record in
                switch provider {
                case .direct:
                    return StatisticsConfirmationSourceClassifier.isPaperOrDirectConfirmed(record)
                default:
                    return fields.contains { field in
                        isAffirmative(record[field])
                    }
                }
            }.count
            let percentage = total == 0 ? 0 : Double(count) / Double(total) * 100
            return StatisticsConfirmationProviderStat(
                provider: provider,
                count: count,
                percentage: percentage
            )
        }
    }

    private static func isAffirmative(_ rawValue: String) -> Bool {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return ["Y", "V", "C", "CONFIRMED", "VERIFIED"].contains(value)
    }

    struct ChronologicalSortKey: Comparable, Sendable {
        let dateTime: UInt64
        let index: Int

        static func < (lhs: ChronologicalSortKey, rhs: ChronologicalSortKey) -> Bool {
            if lhs.dateTime != rhs.dateTime {
                return lhs.dateTime < rhs.dateTime
            }
            return lhs.index < rhs.index
        }
    }

    static func fastChronologicalSortKey(for record: QSORecordModel) -> ChronologicalSortKey {
        var dateNum: UInt64 = 0
        if let dateStr = record.fields["QSO_DATE"] {
            for byte in dateStr.utf8 {
                if byte >= 48 && byte <= 57 {
                    dateNum = dateNum * 10 + UInt64(byte - 48)
                }
            }
        }
        var timeNum: UInt64 = 0
        var timeDigits = 0
        if let timeStr = record.fields["TIME_ON"] {
            for byte in timeStr.utf8 {
                if byte >= 48 && byte <= 57 {
                    timeNum = timeNum * 10 + UInt64(byte - 48)
                    timeDigits += 1
                    if timeDigits == 6 { break }
                }
            }
        }
        while timeDigits < 6 {
            timeNum *= 10
            timeDigits += 1
        }
        let dateTime = dateNum * 1_000_000 + (timeNum % 1_000_000)
        return ChronologicalSortKey(dateTime: dateTime, index: record.index)
    }

    static func chronologicalKey(for record: QSORecordModel) -> String {
        let date = record["QSO_DATE"].filter(\.isNumber)
        let time = record["TIME_ON"].filter(\.isNumber)
        let paddedTime = time.count < 6 ? time.padding(toLength: 6, withPad: "0", startingAt: 0) : String(time.prefix(6))
        return "\(date)\(paddedTime)\(record.index)"
    }

    private static let gmtCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? Calendar.current.timeZone
        return cal
    }()

    // Reusable ADIF date parser (yyyyMMdd -> Date)
    private static func parseADIFDate(_ raw: String) -> Date? {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count == 8 else { return nil }
        var components = DateComponents()
        components.calendar = gmtCalendar
        components.year = Int(clean.prefix(4))
        components.month = Int(clean.dropFirst(4).prefix(2))
        components.day = Int(clean.suffix(2))
        return components.date
    }
}

nonisolated enum ConfirmedProgressAnalyzer {
    static func makeSummary(records: [QSORecordModel], ownerRankData: QRZRankResponse?) -> ConfirmedProgressSummary {
        let calendar = Calendar(identifier: .gregorian)
        let now = Date()
        let confirmedDates = records.compactMap { record -> Date? in
            guard record.isConfirmed else { return nil }
            return confirmationDate(for: record) ?? parseADIFDate(record["QSO_DATE"])
        }

        let todayStart = calendar.startOfDay(for: now)
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? todayStart
        let monthStart = calendar.dateInterval(of: .month, for: now)?.start ?? todayStart
        let yearStart = calendar.dateInterval(of: .year, for: now)?.start ?? todayStart

        let todayCount = confirmedDates.filter { calendar.isDate($0, inSameDayAs: now) }.count
        let weekCount = confirmedDates.filter { $0 >= weekStart }.count
        let monthCount = confirmedDates.filter { $0 >= monthStart }.count
        let yearCount = confirmedDates.filter { $0 >= yearStart }.count

        let monthlyCounts = monthlyConfirmedCounts(from: confirmedDates)
        let monthlyRate = recentMonthlyRate(monthlyCounts: monthlyCounts)
        let currentTotal = confirmedDates.count
        let historicalPoints = cumulativePoints(monthlyCounts: monthlyCounts)
        let currentQsoRank = parseRank(ownerRankData?.rank_qso ?? "")
        let currentBandRank = parseRank(ownerRankData?.rank_band ?? "")
        let currentDxccRank = parseRank(ownerRankData?.rank_countries ?? "")
        let currentQsoScore = parseRank(ownerRankData?.score_qso ?? "")
        let currentBandScore = parseRank(ownerRankData?.score_band ?? "")
        let currentDxccScore = parseRank(ownerRankData?.score_countries ?? "")

        let forecasts = [3, 6, 12].map { months in
            let gain = max(0, Int((monthlyRate * Double(months)).rounded()))
            let projectedQsoScore = projectedScore(from: currentQsoScore, qsoGain: gain, currentQsoScore: currentQsoScore, weight: 1.0)
            let projectedBandScore = projectedScore(from: currentBandScore, qsoGain: gain, currentQsoScore: currentQsoScore, weight: 1.0)
            let projectedDxccScore = projectedScore(from: currentDxccScore, qsoGain: gain, currentQsoScore: currentQsoScore, weight: 0.45)

            return ConfirmedForecast(
                months: months,
                projectedGain: gain,
                projectedTotal: currentTotal + gain,
                currentQsoRank: currentQsoRank,
                currentBandRank: currentBandRank,
                currentDxccRank: currentDxccRank,
                projectedQsoScore: projectedQsoScore,
                projectedBandScore: projectedBandScore,
                projectedDxccScore: projectedDxccScore,
                projectedQsoRank: projectedRank(from: currentQsoRank, currentScore: currentQsoScore, projectedScore: projectedQsoScore),
                projectedBandRank: projectedRank(from: currentBandRank, currentScore: currentBandScore, projectedScore: projectedBandScore),
                projectedDxccRank: projectedRank(from: currentDxccRank, currentScore: currentDxccScore, projectedScore: projectedDxccScore)
            )
        }

        let forecastPoints = forecasts.map {
            ConfirmedProgressPoint(label: "+\($0.months)m", cumulativeCount: $0.projectedTotal, isForecast: true)
        }

        return ConfirmedProgressSummary(
            todayCount: todayCount,
            weekCount: weekCount,
            monthCount: monthCount,
            yearCount: yearCount,
            monthlyRate: monthlyRate,
            chartPoints: historicalPoints + forecastPoints,
            forecasts: forecasts
        )
    }

    private static func confirmationDate(for record: QSORecordModel) -> Date? {
        let dateFields = [
            "APP_QRZLOG_QSLDATE",
            "QRZLOG_QSLRDATE",
            "APP_QRZLOG_QSLRDATE",
            "LOTW_QSLRDATE",
            "APP_LOTW_QSLRDATE",
            "EQSL_QSLRDATE",
            "APP_EQSL_QSLRDATE",
            "QSLRDATE"
        ]

        for field in dateFields {
            if let date = parseADIFDate(record[field]) {
                return date
            }
        }

        return nil
    }

    private static let gmtCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? Calendar.current.timeZone
        return cal
    }()

    private static func parseADIFDate(_ raw: String) -> Date? {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count == 8 else { return nil }

        var components = DateComponents()
        components.calendar = gmtCalendar
        components.year = Int(clean.prefix(4))
        components.month = Int(clean.dropFirst(4).prefix(2))
        components.day = Int(clean.suffix(2))
        return components.date
    }

    private static func monthlyConfirmedCounts(from dates: [Date]) -> [(key: String, count: Int)] {
        let calendar = Calendar(identifier: .gregorian)
        var buckets: [String: Int] = [:]

        for date in dates {
            let year = calendar.component(.year, from: date)
            let month = calendar.component(.month, from: date)
            let key = String(format: "%04d-%02d", year, month)
            buckets[key, default: 0] += 1
        }

        return buckets.keys.sorted().map { ($0, buckets[$0] ?? 0) }
    }

    private static func recentMonthlyRate(monthlyCounts: [(key: String, count: Int)]) -> Double {
        let activeCounts = monthlyCounts.map(\.count).filter { $0 > 0 }
        guard !activeCounts.isEmpty else { return 0 }

        let recent = activeCounts.suffix(12)
        return Double(recent.reduce(0, +)) / Double(recent.count)
    }

    private static func cumulativePoints(monthlyCounts: [(key: String, count: Int)]) -> [ConfirmedProgressPoint] {
        let visibleCounts = Array(monthlyCounts.suffix(24))
        let hiddenCounts = monthlyCounts.dropLast(visibleCounts.count)
        var runningTotal = hiddenCounts.reduce(0) { $0 + $1.count }

        return visibleCounts.map { item in
            runningTotal += item.count
            return ConfirmedProgressPoint(label: shortMonthLabel(item.key), cumulativeCount: runningTotal, isForecast: false)
        }
    }

    private static func shortMonthLabel(_ key: String) -> String {
        let parts = key.split(separator: "-")
        guard parts.count == 2 else { return key }
        return "\(parts[1])/\(parts[0].suffix(2))"
    }

    private static func parseRank(_ raw: String) -> Int? {
        let digits = raw.filter { $0.isNumber }
        guard !digits.isEmpty else { return nil }
        return Int(digits)
    }

    private static func projectedScore(from currentScore: Int?, qsoGain: Int, currentQsoScore: Int?, weight: Double) -> Int? {
        guard let currentScore, currentScore > 0 else { return nil }
        guard let currentQsoScore, currentQsoScore > 0, qsoGain > 0 else { return currentScore }

        let scoreShare = Double(currentScore) / Double(currentQsoScore)
        let scoreGain = Int((Double(qsoGain) * scoreShare * weight).rounded())
        return currentScore + max(0, scoreGain)
    }

    private static func projectedRank(from currentRank: Int?, currentScore: Int?, projectedScore: Int?) -> Int? {
        guard let currentRank else { return nil }
        guard let currentScore, let projectedScore, currentScore > 0, projectedScore > currentScore else { return currentRank }

        let growthRatio = Double(projectedScore) / Double(currentScore)
        return max(1, Int((Double(currentRank) / growthRatio).rounded()))
    }
}

struct QRZRankProjectionTable: View {
    let forecasts: [ConfirmedForecast]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("QRZ Rank Projection")
                .font(.headline)

            VStack(spacing: 0) {
                rankHeader
                rankRow(title: "QSO Rank", currentRank: forecasts.first?.currentQsoRank ?? nil, ranks: forecasts.map(\.projectedQsoRank))
                rankRow(title: "Band Rank", currentRank: forecasts.first?.currentBandRank ?? nil, ranks: forecasts.map(\.projectedBandRank))
                rankRow(title: "DXCC Rank", currentRank: forecasts.first?.currentDxccRank ?? nil, ranks: forecasts.map(\.projectedDxccRank))
            }
            .background(Color(NSColor.textBackgroundColor))
            .cornerRadius(6)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.25), lineWidth: 1))
        }
    }

    private var rankHeader: some View {
        HStack {
            Text("Ranking")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("Now")
                .frame(width: 90, alignment: .trailing)
            ForEach(forecasts) { forecast in
                Text("+\(forecast.months)m")
                    .frame(width: 90, alignment: .trailing)
            }
        }
        .font(.caption.bold())
        .foregroundColor(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.7))
    }

    private func rankRow(title: String, currentRank: Int?, ranks: [Int?]) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .bold()
                .frame(maxWidth: .infinity, alignment: .leading)
            rankText(currentRank)
            ForEach(Array(ranks.enumerated()), id: \.offset) { _, rank in
                rankText(rank)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .border(Color.gray.opacity(0.12), width: 0.5)
    }

    private func rankText(_ rank: Int?) -> some View {
        Text(rank.map { "#\(formattedNumber($0))" } ?? "N/A")
            .font(.system(.caption, design: .monospaced))
            .foregroundColor(rank == nil ? .secondary : .accentColor)
            .frame(width: 90, alignment: .trailing)
    }

    private func formattedNumber(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}

struct ProgressMetricCard: View {
    let title: String
    let value: String
    let icon: String
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundColor(color)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Text(value)
                    .font(.system(.headline, design: .monospaced))
                    .bold()
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(Color(NSColor.controlBackgroundColor))
        .cornerRadius(6)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(color.opacity(0.25), lineWidth: 1))
    }
}

struct ConfirmedProgressChart: View {
    let points: [ConfirmedProgressPoint]

    private var maxValue: Int {
        max(points.map(\.cumulativeCount).max() ?? 1, 1)
    }

    var body: some View {
        GeometryReader { geometry in
            let plotHeight = max(1, geometry.size.height - 28)
            let plotWidth = max(1, geometry.size.width - 42)
            let origin = CGPoint(x: 34, y: plotHeight)
            let step = points.count > 1 ? plotWidth / CGFloat(points.count - 1) : plotWidth
            let coordinates = points.enumerated().map { index, point in
                CGPoint(
                    x: origin.x + CGFloat(index) * step,
                    y: plotHeight - (CGFloat(point.cumulativeCount) / CGFloat(maxValue)) * (plotHeight - 12)
                )
            }

            ZStack(alignment: .topLeading) {
                Path { path in
                    path.move(to: CGPoint(x: origin.x, y: 0))
                    path.addLine(to: origin)
                    path.addLine(to: CGPoint(x: geometry.size.width, y: origin.y))
                }
                .stroke(Color.gray.opacity(0.35), lineWidth: 1)

                Path { path in
                    for row in 0...4 {
                        let y = CGFloat(row) * plotHeight / 4
                        path.move(to: CGPoint(x: origin.x, y: y))
                        path.addLine(to: CGPoint(x: geometry.size.width, y: y))
                    }
                }
                .stroke(Color.gray.opacity(0.12), lineWidth: 1)

                Path { path in
                    guard let first = coordinates.first else { return }
                    path.move(to: first)
                    for point in coordinates.dropFirst() {
                        path.addLine(to: point)
                    }
                }
                .stroke(LinearGradient(colors: [.green, .blue], startPoint: .leading, endPoint: .trailing), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))

                ForEach(Array(points.enumerated()), id: \.element.id) { index, point in
                    let coordinate = coordinates[index]
                    Circle()
                        .fill(point.isForecast ? Color.orange : Color.green)
                        .frame(width: point.isForecast ? 7 : 5, height: point.isForecast ? 7 : 5)
                        .position(coordinate)
                        .help("\(point.label): \(point.cumulativeCount) confirmed")
                }

                Text("\(maxValue)")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .position(x: 16, y: 8)

                Text(points.first?.label ?? "")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .position(x: origin.x + 12, y: geometry.size.height - 10)

                Text(points.last?.label ?? "")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .position(x: geometry.size.width - 22, y: geometry.size.height - 10)
            }
        }
    }
}
