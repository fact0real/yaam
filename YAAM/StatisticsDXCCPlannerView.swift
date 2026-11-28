import SwiftUI

struct StatisticsDXCCPlannerView: View {
    enum StatusScope: String, CaseIterable, Identifiable {
        case worked = "Worked"
        case needed = "Needed"
        case all = "All"
        var id: String { rawValue }
    }

    let entities: [DXCCPlannerEntity]
    let hasActiveLog: Bool
    @ObservedObject var alertStore: DXCCSpotAlertStore

    @State private var selectedRegion = "All entities"
    @State private var selectedBand = "All Bands"
    @State private var selectedStatus: StatusScope = .needed
    @State private var searchText = ""

    private var regionOptions: [String] {
        ["All entities"] + Array(Set(entities.map(\.continent).filter { $0 != "??" })).sorted() + ["Islands"]
    }

    private var bandOptions: [String] {
        ["All Bands"] + AmateurBandSettings.allBands.map(\.id)
    }

    private var scopedEntities: [DXCCPlannerEntity] {
        entities.filter { entity in
            switch selectedRegion {
            case "All entities": return true
            case "Islands": return entity.isIsland
            default: return entity.continent == selectedRegion
            }
        }
    }

    private var workedEntities: [DXCCPlannerEntity] {
        scopedEntities.filter { $0.isWorked(on: selectedBand == "All Bands" ? nil : selectedBand) }
    }

    private var neededEntities: [DXCCPlannerEntity] {
        scopedEntities.filter { !$0.isWorked(on: selectedBand == "All Bands" ? nil : selectedBand) }
    }

    private var visibleEntities: [DXCCPlannerEntity] {
        let search = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let base: [DXCCPlannerEntity]
        switch selectedStatus {
        case .worked: base = workedEntities
        case .needed: base = neededEntities
        case .all: base = scopedEntities
        }
        return base.filter { entity in
            search.isEmpty || CountryNameNormalizer.matchesSearch(country: entity.name, query: search)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                filters
                summary
                if !hasActiveLog {
                    Label("No active log loaded. Entities will appear as ATNO until you load a logbook.", systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.blue.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                }
                if entities.isEmpty {
                    ContentUnavailableView(
                        "No DXCC data yet",
                        systemImage: "globe",
                        description: Text("Load a logbook to see which entities are worked or still needed.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 240)
                } else if visibleEntities.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(visibleEntities) { entity in entityRow(entity) }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: 1050, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Color(NSColor.controlBackgroundColor).opacity(0.35))
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "globe.americas.fill")
                .font(.title2)
                .foregroundStyle(.blue)
                .frame(width: 42, height: 42)
                .background(.blue.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text("DXCC Coverage Planner").font(.title3.bold())
                Text("Find worked and needed entities by continent, island group, and band.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
        }
    }

    private var filters: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { regionPicker; bandPicker; statusPicker; searchField }
            VStack(alignment: .leading, spacing: 8) {
                HStack { regionPicker; bandPicker }
                HStack { statusPicker; searchField }
            }
        }
        .padding(10)
        .background(Color(NSColor.textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.14)))
    }

    private var regionPicker: some View {
        Picker("Region", selection: $selectedRegion) {
            ForEach(regionOptions, id: \.self) { option in
                Text(regionTitle(option)).tag(option)
            }
        }
        .pickerStyle(.menu)
        .frame(minWidth: 145, alignment: .leading)
    }

    private var bandPicker: some View {
        Picker("Band", selection: $selectedBand) {
            ForEach(bandOptions, id: \.self) { option in
                Text(option == "All Bands" ? option : option.uppercased()).tag(option)
            }
        }
        .pickerStyle(.menu)
        .frame(minWidth: 105, alignment: .leading)
    }

    private var statusPicker: some View {
        Picker("Status", selection: $selectedStatus) {
            ForEach(StatusScope.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .frame(width: 210)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Find entity", text: $searchText)
                .textFieldStyle(.plain)
                .frame(minWidth: 90)
            if !searchText.isEmpty {
                Button { searchText = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 9).padding(.vertical, 7)
        .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
    }

    private var summary: some View {
        HStack(spacing: 12) {
            Label("\(workedEntities.count) worked", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Label("\(neededEntities.count) needed", systemImage: "circle.dashed")
                .foregroundStyle(.orange)
            Spacer()
            Text("\(visibleEntities.count) shown")
                .foregroundStyle(.secondary)
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
    }

    private func entityRow(_ entity: DXCCPlannerEntity) -> some View {
        let band = selectedBand == "All Bands" ? nil : selectedBand
        let count = entity.qsoCount(on: band)
        let worked = count > 0
        let isWatched = alertStore.contains(code: entity.code)
        return HStack(spacing: 10) {
            Text(entity.flagEmoji.isEmpty ? "🌐" : entity.flagEmoji)
                .font(.title3).frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(entity.name).font(.body.weight(.semibold))
                    Text("#\(entity.code)").font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
                }
                Text(detail(for: entity, worked: worked, bandCount: count))
                    .font(.caption).foregroundStyle(worked ? Color.green : Color.orange)
            }
            Spacer(minLength: 8)
            if worked {
                Text("\(count) QSO\(count == 1 ? "" : "s")")
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Button {
                alertStore.setWatching(entity.code, isWatching: !isWatched)
            } label: {
                Image(systemName: isWatched ? "bell.badge.fill" : "bell")
                    .foregroundStyle(isWatched ? Color.orange : Color.secondary)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isWatched ? "Remove spot alert for \(entity.name)" : "Alert me when \(entity.name) is spotted")
            .accessibilityLabel(isWatched ? "Remove spot alert for \(entity.name)" : "Add spot alert for \(entity.name)")
            .accessibilityAddTraits(isWatched ? .isSelected : [])
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(Color(NSColor.textBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.secondary.opacity(0.12)))
    }

    private func detail(for entity: DXCCPlannerEntity, worked: Bool, bandCount: Int) -> String {
        if worked {
            let confirmed = selectedBand == "All Bands"
                ? entity.confirmedBands.count
                : (entity.confirmedBands.contains(selectedBand) ? 1 : 0)
            return confirmed > 0 ? "Worked · \(confirmed) confirmed band\(confirmed == 1 ? "" : "s")" : "Worked"
        }
        return entity.totalQSOCount == 0 ? "ATNO" : "Worked on other bands"
    }

    private func regionTitle(_ option: String) -> String {
        switch option {
        case "All entities": return "All entities"
        case "NA": return "North America"
        case "SA": return "South America"
        case "EU": return "Europe"
        case "AF": return "Africa"
        case "AS": return "Asia"
        case "OC": return "Oceania"
        case "AN": return "Antarctica"
        case "Islands": return "Islands"
        default: return option
        }
    }
}
