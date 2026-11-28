# DXCC Coverage Planner Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a fast continent/island and band-specific DXCC worked/needed planner to Statistics, with persistent exact-entity live spot alerts.

**Architecture:** Add a code-keyed projection to the existing background `StatisticsSnapshot` builder. Render it in a new Statistics tab with geographic, band, status, and search filters. Persist alert-target ADIF codes in a focused store and evaluate newly ingested DX Cluster spots in `DXClusterClient`, independently of the Statistics view lifecycle.

**Tech Stack:** Swift 5, SwiftUI, Foundation, AppKit, UserDefaults, UserNotifications, existing DXCC/CTY and DX Cluster services.

**Spec:** `Docs/superpowers/specs/2026-11-28-dxcc-coverage-planner-design.md`

## Global Constraints

- Use active DXCC entities only; match identity by integer ADIF DXCC code.
- All Bands means any eligible QSO; an individual band means a QSO on that band.
- Work status is independent from confirmation status.
- Resolve records and spots through the existing DXCC resolver; do not rewrite QSO data.
- Persist only selected alert codes in ordinary preferences; do not add a database migration or dependency.
- Alerts cover newly received DX Cluster spots while YAAM is open and the cluster is connected; honor `dxClusterDeliverNotifications` and macOS notification authorization.
- Keep continent and Islands groupings as views over the same entity codes, without double-counting.
- Do not change app version or publish a release as part of this feature implementation.

## Review Focus

- **DXCC identity and exclusions:** Invalid, zero, mobile, unresolved, or deleted DXCC values must not mark an active entity worked; preserve the current review/unresolved behavior.
- **Band semantics:** A QSO on another band must leave an entity Needed for 30 m while classifying it as Worked on other bands rather than ATNO.
- **Island and continent overlap:** An island entity must retain its continent and show identical work status in both views while counting once in totals.
- **Fast and stable filtering:** Repeated region/band changes and log refreshes must keep the selected scope usable and not block the main thread.
- **Notification lifecycle:** An unselected or unresolved spot must not notify; a selected new spot must notify promptly; old/current spot history and repeated spots must respect deduplication and cooldown.

---

### Task 1: Build the code-keyed planner projection

**Files:**
- Create: `YAAM/DXCCPlannerCoverage.swift`
- Create: `YAAM/DXCCIslandCatalog.swift`
- Modify: `YAAM/StatisticsView.swift` (`StatisticsSnapshot` and its background builder)

**Interfaces:**
- Produce `nonisolated struct DXCCPlannerEntity: Identifiable, Sendable` with `code: Int`, `name: String`, `continent: String`, `flagEmoji: String`, `isIsland: Bool`, `qsoCountsByBand: [String: Int]`, and `confirmedBands: Set<String>`; `id` is the DXCC code.
- Produce `nonisolated enum DXCCPlannerCoverageBuilder` with `static func make(records: [QSORecordModel]) -> [DXCCPlannerEntity]`.
- Add `dxccPlannerEntities: [DXCCPlannerEntity]` to `StatisticsSnapshot`; populate it from `StatisticsSnapshot.make` so computation stays on the existing statistics worker.

- [ ] **Step 1: Define the planner entity projection and active island-code catalog.** Join `DXCCDatabase.allEntities` to `DXCCEntityCatalog` by canonical DXCC name, retain active codes only, carry CTY continent and flag metadata, and store island classification in one explicit code-based set.
- [ ] **Step 2: Build per-code, per-band counts from the active log.** Resolve each record with `LogDXCCEntity.resolve`; skip unresolved/excluded results, normalize bands with `ConfirmationOpportunityIndex.normalizedBand(for:)`, count QSOs and confirmed QSOs, then emit every active DXCC entity including zero-count entities.
- [ ] **Step 3: Attach the projection to the existing snapshot.** Extend `StatisticsSnapshot.empty` and `StatisticsSnapshot.make` without changing current totals or moving work onto the main actor.
- [ ] **Step 4: Inspect the projection against the five Review Focus cases.** Confirm active/deleted identity handling, same-code island overlap, ATNO vs other-band status inputs, and no duplicate codes.

### Task 2: Add the DXCC Planner Statistics tab

**Files:**
- Create: `YAAM/StatisticsDXCCPlannerView.swift`
- Modify: `YAAM/StatisticsView.swift` (tab picker and selected-tab content)
- Modify: `USER_MANUAL.md` (Statistics and DX Cluster alerts sections)

**Interfaces:**
- `StatisticsDXCCPlannerView` consumes `[DXCCPlannerEntity]` and `DXCCSpotAlertStore`.
- Add internal filters for geographic scope (`All`, each CTY continent, `Islands`), band (`All Bands` plus configured bands), and status (`Worked`, `Needed`, `All`).
- A row's status is computed from `qsoCountsByBand`: selected-band count for a specific band, any nonzero band count for All Bands; `ATNO` means no QSO on any band.

- [ ] **Step 1: Add a new tab at internal tag 8 named `DXCC Planner`.** Preserve existing Statistics tags 0–7, route the new tag to the planner view, and include tag 8 in the non-embedded outer scroll handling used by list-focused tabs.
- [ ] **Step 2: Implement compact region and band filters.** Include Antarctica only if present in active CTY metadata. Include Islands as a second grouping lens; do not remove an entity from its continent.
- [ ] **Step 3: Implement Worked / Needed / All lists with counts and search.** For `Europe` + `30 m`, classify entities by their 30 m QSO count and label needed entities as `ATNO` or `Worked on other bands`; sort names alphabetically and show selected-band QSO counts for worked rows.
- [ ] **Step 4: Add a per-row accessible alert toggle.** Read and update the exact DXCC code in the shared watchlist store; preserve each entity's watch state as the operator changes filters.
- [ ] **Step 5: Update the user manual.** Explain 30 m scope semantics, ATNO/other-band labels, island grouping, and the connected-cluster requirement for live alerts.
- [ ] **Step 6: Inspect compact and normal Statistics layouts.** Confirm the filters and list remain usable in embedded and separate-window modes and that empty/no-log states explain what to do.

### Task 3: Persist targets and notify from live spot ingestion

**Files:**
- Create: `YAAM/DXCCSpotAlertStore.swift`
- Modify: `YAAM/DXClusterClient.swift` (new spot batch ingestion)
- Modify: `YAAM/OperatorDeskView.swift` only if existing notification-delivery helpers need a narrow shared extraction

**Interfaces:**
- `@MainActor final class DXCCSpotAlertStore: ObservableObject` exposes `static let shared`, `@Published private(set) var watchedEntityCodes: Set<Int>`, `func contains(code: Int) -> Bool`, and `func setWatching(_ code: Int, isWatching: Bool)`.
- Persist `watchedEntityCodes` using UserDefaults key `dxccSpotAlertEntityCodes`.
- Add a single live-spot entry point `func processIncoming(_ spot: DXSpot)` that resolves the callsign to an ADIF code, checks the watchlist and `dxClusterDeliverNotifications`, deduplicates spots, applies a 10-minute per-entity cooldown, and requests an immediate banner containing callsign, entity, band, mode, and frequency.

- [ ] **Step 1: Add the exact-code watchlist store.** Load and save the `Set<Int>` without modifying logbook storage; publish changes on the main actor.
- [ ] **Step 2: Implement live alert evaluation.** Resolve spot callsigns through `LogDXCCEntity` and use the same ADIF code key as the Statistics planner; ignore unknown/excluded identities and unselected codes.
- [ ] **Step 3: Call the alert entry point for newly received spots in `DXClusterClient.apply(_:)`.** Process each new incoming batch item, not the full visible `spots` array, so opening/reopening a view does not replay historical alerts.
- [ ] **Step 4: Reuse existing notification behavior.** Honor `dxClusterDeliverNotifications`, macOS authorization, and existing native-banner behavior; limit repeats to once per entity per ten minutes while allowing the first matching spot immediately.
- [ ] **Step 5: Inspect failure and lifecycle paths.** Confirm disconnects, deduplicated spot updates, unresolved callsigns, expired/persisted targets, and display pause handling do not create stale or duplicate banners.

### Task 4: Build and review the integrated feature

**Files:**
- No additional source files.

- [ ] **Step 1: Build the YAAM Debug scheme.** Run `xcodebuild -project YAAM.xcodeproj -scheme YAAM -configuration Debug -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO build`; require exit code 0.
- [ ] **Step 2: Review the final source diff.** Check only the planner, statistics, DX Cluster alert, and matching manual changes are present; ensure no app version, build number, release site, or publishing changes were introduced.
- [ ] **Step 3: Record any visual or live-notification state not inspected.** Do not claim a live cluster delivery was validated unless a connected live cluster and macOS notification permission were actually available.
