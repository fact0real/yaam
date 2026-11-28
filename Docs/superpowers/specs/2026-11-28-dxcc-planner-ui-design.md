# DXCC Planner UI Redesign

## Intent

Make the DXCC Planner the visual focus when its Statistics tab is selected. The current screen repeats the global statistics header and eleven summary cards above the planner, leaves large side margins around a narrow list, and compresses the filters until the Status label wraps.

## Goals

- Put the planner title, useful controls, filters, counts, and entity list in the first viewport.
- Use the available Statistics width while keeping a readable maximum line length at large window sizes.
- Keep filters legible at compact widths and avoid split labels or cramped search.
- Make status and alert state easy to scan with short text, shape, and symbols.
- Preserve existing Statistics tabs, DXCC data, filtering meaning, and alert behavior.

## Non-goals

- Change the DXCC classification, QSO status, spot alert behavior, or log data.
- Redesign the other Statistics tabs or create another window/route for the planner.
- Change app version, release packaging, or site content.

## Approaches

1. **Planner-first Statistics context (selected).** Keep the Statistics navigation and a small planner header, but omit the generic log-statistics cards and unrelated actions while tag 8 is active. Let the planner fill the remaining width. This removes the primary source of vertical clutter while preserving other tabs unchanged.
2. **Compact the existing global summary.** Reduce the height and count of metric cards but keep them above the planner. This leaves the requested task below a large dashboard and still competes for attention.
3. **Move the planner to a dedicated window.** This provides space but splits a simple planning task across routes and adds window state/navigation.

## Design details

- Keep the current Statistics section picker visible.
- In planner context, show the planner title and active-log name, with Refresh and Pop Out where available. Keep Sync QSLs, Reconcile, global metrics, and DXCC issue summary on the other Statistics views.
- Use a two-row filter surface: region and band together; Worked/Needed/All counts and search together. At narrower widths, let the rows wrap as units without breaking labels.
- Expand the planner list to the available content width with a sensible maximum. Use compact, divider-separated entity rows rather than large floating cards.
- Preserve the entity name, flag, DXCC code, ATNO/other-band status, QSO count, confirmation cue, and accessible bell toggle.
- Keep a visible empty search state and the no-log explanation.

## Builder choices

- Use existing SwiftUI and system colors; do not add a design dependency or new assets.
- Preserve selected filters during redraws and leave their defaults and underlying semantics unchanged.
- Verify by building the Debug scheme and reviewing the resulting layout against the supplied screenshot. Automated tests are not part of this visual-only task.
