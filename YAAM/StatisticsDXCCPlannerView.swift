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
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                filters
                summary

                if !hasActiveLog {
                    Label("No active log loaded. Entities will appear as ATNO until you load a logbook.", systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.blue.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                }

                if entities.isEmpty {
                    ContentUnavailableView(
                        "No DXCC data yet",
                        systemImage: "globe",
                        description: Text("Load a logbook to see which entities are worked or still needed.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 220)
                } else if visibleEntities.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(visibleEntities) { entity in
                            entityRow(entity)
                            if entity.id != visibleEntities.last?.id {
                                Divider().padding(.leading, 46)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .background(Color(NSColor.textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.12)))
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 16)
            .frame(maxWidth: 1400, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Color(NSColor.controlBackgroundColor).opacity(0.28))
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    regionPicker
                    bandPicker
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 8) {
                    regionPicker
                    bandPicker
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    statusLabel
                    statusPicker
                    searchField
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        statusLabel
                        statusPicker
                    }
                    searchField
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(NSColor.textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.12)))
    }

    private var regionPicker: some View {
        Picker("Region", selection: $selectedRegion) {
            ForEach(regionOptions, id: \.self) { option in
                Text(regionTitle(option)).tag(option)
            }
        }
        .pickerStyle(.menu)
        .frame(minWidth: 165, alignment: .leading)
    }

    private var bandPicker: some View {
        Picker("Band", selection: $selectedBand) {
            ForEach(bandOptions, id: \.self) { option in
                Text(option == "All Bands" ? option : option.uppercased()).tag(option)
            }
        }
        .pickerStyle(.menu)
        .frame(minWidth: 120, alignment: .leading)
    }

    private var statusLabel: some View {
        Text("Show")
            .font(.callout.weight(.medium))
            .foregroundStyle(.secondary)
            .fixedSize()
    }

    private var statusPicker: some View {
        Picker("Entity status", selection: $selectedStatus) {
            Text("Worked \(workedEntities.count)").tag(StatusScope.worked)
            Text("Needed \(neededEntities.count)").tag(StatusScope.needed)
            Text("All \(scopedEntities.count)").tag(StatusScope.all)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel("Entity status filter")
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Find entity", text: $searchText)
                .textFieldStyle(.plain)
                .frame(minWidth: 120)
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minWidth: 160, maxWidth: .infinity, alignment: .leading)
        .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
    }

    private var summary: some View {
        HStack(spacing: 14) {
            Label("\(workedEntities.count) worked", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .fixedSize()
            Label("\(neededEntities.count) needed", systemImage: "circle.dashed")
                .foregroundStyle(.orange)
                .fixedSize()
            Spacer(minLength: 8)
            Text("\(visibleEntities.count) shown")
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .fixedSize()
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
    }

    private func entityRow(_ entity: DXCCPlannerEntity) -> some View {
        let band = selectedBand == "All Bands" ? nil : selectedBand
        let qsoCount = entity.qsoCount(on: band)
        let isWorked = qsoCount > 0
        let isWatched = alertStore.contains(code: entity.code)

        return HStack(spacing: 10) {
            Text(entity.flagEmoji.isEmpty ? "🌐" : entity.flagEmoji)
                .font(.title3)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(entity.name)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                    Text("#\(entity.code)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                }

                Label(statusText(for: entity, isWorked: isWorked), systemImage: statusSymbol(for: entity, isWorked: isWorked))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(isWorked ? Color.green : Color.orange)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if isWorked {
                Text("\(qsoCount) QSO\(qsoCount == 1 ? "" : "s")")
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 62, alignment: .trailing)
            }

            Button {
                alertStore.setWatching(entity.code, isWatching: !isWatched)
            } label: {
                Image(systemName: isWatched ? "bell.badge.fill" : "bell")
                    .foregroundStyle(isWatched ? Color.orange : Color.secondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isWatched ? "Remove spot alert for \(entity.name)" : "Alert me when \(entity.name) is spotted")
            .accessibilityLabel(isWatched ? "Remove spot alert for \(entity.name)" : "Add spot alert for \(entity.name)")
            .accessibilityAddTraits(isWatched ? .isSelected : [])
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
    }

    private func statusText(for entity: DXCCPlannerEntity, isWorked: Bool) -> String {
        guard isWorked else {
            return entity.totalQSOCount == 0 ? "ATNO" : "Worked on other bands"
        }

        let confirmedBandCount = selectedBand == "All Bands"
            ? entity.confirmedBands.count
            : (entity.confirmedBands.contains(selectedBand) ? 1 : 0)
        return confirmedBandCount > 0
            ? "Worked · \(confirmedBandCount) confirmed band\(confirmedBandCount == 1 ? "" : "s")"
            : "Worked"
    }

    private func statusSymbol(for entity: DXCCPlannerEntity, isWorked: Bool) -> String {
        if isWorked { return "checkmark.circle.fill" }
        return entity.totalQSOCount == 0 ? "circle.dashed" : "arrow.triangle.2.circlepath"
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
