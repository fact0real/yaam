# DXCC Coverage Planner and Spot Alerts

## Intent

Add a Statistics workspace that answers, quickly, which DXCC entities are worked and still needed by continent, island group, and amateur band. Let the operator mark exact DXCC entities as spot-alert targets and receive a macOS notification when a matching live DX Cluster spot arrives.

## Goals

- Provide a fast view such as Europe + 30 m, with separate worked and needed lists and counts.
- Show whether a needed entity is an all-time new entity (ATNO) or is already worked on another band.
- Group entities by their DXCC continent and provide a separate Islands view.
- Allow alert targets to be selected from the entity list and keep them selected across restarts.
- Trigger an immediate notification for a newly received spot whose resolved DXCC code is selected.
- Keep identity and QSO status consistent with the existing ADIF/DXCC resolver.

## Non-goals

- No changes to logbook records, QSO matching, or confirmation state.
- No scheduled reminders, email alerts, or alerts from non-DX-Cluster data sources.
- No requirement to make a QSO for a target that is already selected; an operator may watch an entity for another band or mode.
- No DXCC totals based on sovereign-country names when the log identifies a separate DXCC entity.

## Current behavior and constraints

- `StatisticsView` already hosts the statistics tabs and `StatisticsSnapshot` is assembled off the UI path.
- `DXCCStatisticsSummary` identifies worked entities using resolved ADIF DXCC codes. The full active DXCC catalog and CTY continent metadata are bundled with the app.
- Existing country-band coverage is keyed by display name and includes active entities, but the new planner and spot watchlist need exact code identity to avoid name aliases or cross-continent duplicate labels.
- The DX Cluster view already evaluates live spots and supports native banners, sounds, alert cooldowns, and five editable text-based alert rules. The five rules are too limited for an arbitrary entity watchlist; the new watchlist will be a separate exact-code collection and will reuse the current notification preference and delivery path.
- Live alerts must be evaluated as spots arrive, not only while the Statistics screen is visible. Notifications are available while YAAM is open and the DX Cluster is connected; macOS notification authorization and the existing native-banner preference still apply.

## Approaches

1. **Independent DXCC-code watchlist (selected).** Store selected ADIF entity codes, show a per-row bell in the planner, and match spot resolutions by code. This supports an arbitrary number of targets and is stable across aliases and display-name changes.
2. **Reuse the five existing alert slots.** This needs no separate watchlist, but each slot uses text matching and the fixed slot limit does not fit continent-sized target lists.

The operator chose the independent exact-code watchlist and live spot notifications. The planner itself is a new Statistics tab, leaving existing statistics navigation and its saved route values unchanged.

## Proposed experience

- Add a `DXCC Planner` tab to Statistics.
- Provide a geographic selector for All, each continent (including Antarctica where present in the active DXCC data), and Islands; provide an All Bands / individual band selector.
- Provide Worked, Needed, and All views with result counts, search, and alphabetic ordering. Selecting Europe and 30 m immediately lists entities with a 30 m QSO separately from those without one.
- In a Needed row, distinguish `ATNO` (no QSO on any band) from `Worked on other bands`. Show the selected-band QSO count for worked entities.
- Display a bell button on each row. Its accessible label and selected state make alert status clear without relying on color. The bell manages the alert target independent of the current worked filter so operators can watch any entity.
- Keep an Islands group as an additional lens over the continental lists; the same DXCC code appears in its continent and Islands views but counts only once in totals.
- Classify island DXCC entities with explicit code-based metadata rather than name-string guesses. Island status is an additional grouping attribute, not a replacement for the CTY continent.

## Data and alert behavior

- Build a planner projection on the existing statistics worker, keyed by integer ADIF DXCC code. Derive its active entity names and continent from the bundled CTY/DXCC catalogs.
- Resolve each local QSO through `LogDXCCEntity.resolve`, using the established recorded-code, country, and callsign fallback policy. A QSO with unresolved or excluded DXCC identity does not mark an entity worked; existing unresolved-identity counts remain visible.
- Normalize the QSO band through the existing statistics band normalizer. `All Bands` means any eligible QSO; a selected band such as 30 m means a QSO on that band. Confirmation is shown separately and does not determine whether an entity is worked.
- Persist the watchlist as a set of ADIF codes in ordinary app preferences. No database migration is needed.
- Evaluate only newly received DX Cluster spots in the live spot ingestion path, resolve the callsign to a DXCC code with the shared resolver, and notify when that code is selected. Do not notify for the old spot history when reconnecting or reopening a view.
- At notification receipt, ignore a spot whose cluster timestamp is more than 15 minutes old or over two minutes in the future, so reconnect backlogs and invalid clocks do not masquerade as live opportunities.
- Include callsign, DXCC entity, band, mode, and frequency in the banner. Suppress duplicate spot IDs and apply a per-entity cooldown to avoid repeated banners from a stream of the same entity; the first matching spot remains immediate. Reuse the existing native-notification preference and macOS authorization behavior.

## Accessibility and layout

- Keep filters compact and responsive using the existing wrapping controls and `ViewThatFits` conventions.
- Preserve text labels (`Worked`, `Needed`, `ATNO`, `Worked on other bands`) alongside status colors and SF Symbols.
- Ensure the planner remains useful in the embedded Statistics tab and in its separate window at the app's supported minimum sizes.

## Scope and acceptance

- Add the planner model, tab UI, exact-code alert watchlist, and live spot notification integration.
- Update the relevant Statistics and DX Cluster help/manual text.
- A Europe + 30 m selection must show correct worked/needed totals and let the operator inspect each group immediately.
- Selecting an entity's bell must persist and produce a notification for a new matching live spot; other DXCC codes and previously loaded spots must not notify.
- Island grouping and continent grouping must share entity status without double-counting a DXCC code.

## Implementation calls left to the builder

- Keep the active entity set synchronized with the bundled active CTY catalog; do not include deleted DXCC entries in the default planner.
- Store a reviewed set of island entity codes in one focused catalog so classification is transparent and maintainable.
- Reuse the project's existing notification preference and spot-processing lifecycle, with per-entity cooldown defaulting to ten minutes unless existing cooldown preferences provide a more appropriate shared setting.
- Do not change the release version as part of design approval; versioning belongs to the completed implementation/release workflow.
