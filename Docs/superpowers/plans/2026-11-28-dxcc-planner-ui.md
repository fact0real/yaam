# DXCC Planner UI Redesign Implementation Plan

> Scope: deliver the approved planner-first visual redesign from `Docs/superpowers/specs/2026-11-28-dxcc-planner-ui-design.md`.

## Task 1: Give the planner its own Statistics context

- Update `YAAM/StatisticsView.swift` so tab 8 shows a compact planner header and section picker without the generic summary grid and unrelated QSL/reconciliation controls.
- Keep the existing header and all current global metrics and actions on tabs 0–7.
- Preserve Refresh and Pop Out functionality where they remain useful.

## Task 2: Refine the planner layout

- Update `YAAM/StatisticsDXCCPlannerView.swift` to use available width and a restrained maximum width.
- Replace the compressed single-row `ViewThatFits` filters with two stable filter rows and compact-width fallbacks that preserve whole labels.
- Replace card-heavy entity rows with a compact, easy-to-scan list while retaining DXCC code, flag, status, QSO/confirmation information, and accessible alert control.
- Keep current filter meanings, selection state, and no-log/no-results behavior.

## Task 3: Build and review

- Run the YAAM Debug build (no test suite).
- Review the final diff and the supplied screenshot requirements for the planner-first, readable, width-adaptive result.
- Record any visual state that could not be inspected directly.
