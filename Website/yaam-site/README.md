# YAAM website

Public URL: https://yaam.asis.sh/

Original, buildless English product website. System-font stack and #18A4D1 / #F9A229 / #0E262E / #34270E palette follow the requested Audio Hijack reference. Artwork is YAAM's; illustrations and globe are original. No analytics, cookies, CDN scripts, runtime packages or third-party browser requests are required.

## Preview

From this directory, run `python3 -m http.server 4317 --bind 127.0.0.1`, then open http://127.0.0.1:4317/. The production download archive lives on the server and is intentionally not copied into this repository.

## Source

- `index.html`: semantic, searchable feature directory and product copy; useful without scripting.
- `features.json`: editable capability content. Run `python3 ops/render_features.py` to refresh its HTML.
- `style.css`: responsive layouts, reference palette/system typography, reduced-motion support.
- `app.js`: local globe, gallery/dialog, feature search, deep links, mobile navigation, motion control.
- `assets/`: compressed app artwork, bundled-guide screenshots, Natural Earth public-domain land data; see attribution.
- `ops/nginx.conf`: dedicated server configuration; includes the generated JSON-LD CSP hash.

Feature descriptions were checked against local source v1.37.55 on November 5, 2026. Digital-mode limitations are explicit. The latest published release at creation was GitHub's **v1.37.37 pre-release**, October 18, 2026, build 187, Apple Silicon, macOS 15.6+. It is intentionally not represented as a v1.37.55 binary. The older `ep2aes.asis.sh` ZIP was v1.0.0 and is not used.

Published archive: `/releases/YAAM-1.37.37-macOS.zip` (29,954,922 bytes).

SHA-256: `b97aec2bbd84662487974bff90cbb464549460117bbea8ec4e9d3d47eeea5a09` (matched to the official GitHub release asset).

## Hosting and updates

- Host: `root@65.109.192.152`; nginx site: `/etc/nginx/sites-available/yaam.asis.sh`.
- Site root: `/var/www/yaam/current`, a symlink to a timestamped immutable web directory.
- Archives: `/var/www/yaam/releases/` (separate from website versions).
- Certificate: `/etc/letsencrypt/live/yaam.asis.sh/`; renews with the existing certbot timer and webroot `/var/www/yaam/acme`.
- Upload only `index.html`, `404.html`, `style.css`, `app.js`, `robots.txt`, `sitemap.xml` and `assets/` into a new version directory. Verify it, then atomically repoint `current`. Keep previous versions for rollback.
- Download updates: verify the official archive hash, version, architecture and minimum OS; update all version/size/hash references together. Do not substitute a local development build without an intentional application release.
- When editing the structured-data script, update its SHA-256 in nginx before reloading. Run `nginx -t` first. No other virtual hosts need changing.

## Verification

JavaScript syntax, HTML IDs/anchors/assets, local HTTP responses, responsive browser layouts, gallery and modal, feature search/empty state/expansion, deep links and motion control were checked. Production checks cover TLS, HTTP redirect, page/assets/404, official binary SHA-256 and partial-content download support.


## November 5 update: comparison and updater bootstrap

The site now includes a 23-row comparison with MacLoggerDX, RUMlogNG and Wavelog, a seven-row integrated-advantage filter, explicit unknown/companion distinctions, dated official sources and competitor strengths. It introduces the website preview v1.37.56 (206), its corresponding source ZIP and first-install guidance for the signed Sparkle updater. See `Docs/Software-Updates.md` for the trust/signing/release workflow and actual validation.

Previous download: `/releases/YAAM-1.37.56-macOS.zip`, 32,393,072 bytes, SHA-256 `b23edf2138694787b23546bd942be3cc26bee949d14ac33aa053d6dcf0d35767`. This is explicitly a non-notarized developer preview. The historical v1.37.37 archive remains available. `/updates/` is separately mapped to `/var/www/yaam/updates/`; signed appcast bytes must be uploaded unchanged. No private key is deployed.


## 1.37.57 (207) — reviewed sync and radio evidence

Current download: `/releases/YAAM-1.37.57-macOS.zip`, 32,436,009 bytes, SHA-256 `c9078e6b1e56982a649e5154e53a631fe7489f4456d3f6f6a006de0be0f25141`. Corresponding source: `/releases/YAAM-1.37.57-source.zip`; GitHub release: https://github.com/fact0real/yaam/releases/tag/v1.37.57 .

The website feature reference matches this build. Sync All reviews per-provider counts before queueing, Digital Suite logging requires fresh radio frequency evidence, and Olivia/Contestia is explicitly a tone prototype without native interoperable text coding. Relative FT8 DT does not diagnose the local clock; independent reference acquisition remains unimplemented. Russia grouping preserves ADIF entity distinctions. This remains a non-notarized developer preview. Existing 1.37.56 users can update through the signed feed; older builds need a manual bootstrap installation.


## 1.37.59 (209) — QRZ Incoming follow-up

Current download: `/releases/YAAM-1.37.59-macOS.zip`, 32,475,322 bytes, SHA-256 `e16028c4b3ed406075d11ec18555b521156774d6d0c994461a57fa61ad60c7a0`. Corresponding source: `/releases/YAAM-1.37.59-source.zip`. Release notes: `/updates/release-1.37.59.html`.

QRZ profile emails are checked automatically; only requests needing details with a published usable email can be selected. Bulk drafts receive their recipients atomically and combine request dates per callsign. Failed checks remain distinct from missing published emails; current no-email requests offer a prefilled rejection. The build also includes multi-file ADIF Live Sync from local 1.37.58. This remains a non-notarized developer preview with publisher-signed feed and archive.


## 1.37.60 (210) — consistent DXCC identities

Current download: `/releases/YAAM-1.37.60-macOS.zip`, 32,521,038 bytes, SHA-256 `7dd7421e1c54d0533a7ef4ff4419e6dd6104b24523cea6ce878875611b8f24ac`. Corresponding source: `/releases/YAAM-1.37.60-source.zip`. Release notes: `/updates/release-1.37.60.html`. Worked/confirmed counts and country/band views share an ADIF identity, missing codes use unambiguous country/operating-call evidence, and Russia entities remain distinct. Local QRZ confirmations are separate from all-source confirmations. Invalid/unresolved identities have a review list; original ADIF fields remain unchanged. Non-notarized preview, signed publisher feed/archive.


## 1.37.61 (211) — logbook scrolling

Current download: `/releases/YAAM-1.37.61-macOS.zip`, 32,518,447 bytes, SHA-256 `eda312df1e75c266cc37d5b1acba85228b35564b151fcc9ac1a1d55668e695ef`. Corresponding source: `/releases/YAAM-1.37.61-source.zip`; release notes: `/updates/release-1.37.61.html`; GitHub: https://github.com/fact0real/yaam/releases/tag/v1.37.61 .

The table constructs pinned and nearby horizontal cells, retains exact column positions, and exposes the complete filtered log without the 1,000-row loading boundary. Includes the complete 1.37.60 DXCC/Russia corrections and 1.37.59 QRZ follow-up changes. A 100,000-row/30-column production-rendering fixture, 2,800 geometry checks, DXCC regressions and Debug/Release builds cover the change. Measurements are fixture-specific; see the release notes. Non-notarized developer preview with signed publisher feed/archive. Activation is guarded against the prior 1.37.60 site and build 210; previous downloads/site directories remain available.


## 1.37.62 (212) — security hardening for HamClock kiosk remote control

Current download: `/releases/YAAM-1.37.62-macOS.zip`, 32,501,983 bytes, SHA-256 `cf42d16e1ec01cf70e381a9842c2a607db3aee30fdf84e31558eba38346d2d57`. Corresponding source: `/releases/YAAM-1.37.62-source.zip`; release notes: `/updates/release-1.37.62.html`; GitHub: https://github.com/fact0real/yaam/releases/tag/v1.37.62 .

The HamClock Remote Web Server enforces token authentication on all telemetry and rotator control endpoints, eliminates wildcard CORS, validates azimuth bearings, and repairs connection lifecycle state handling to prevent socket leaks. Non-notarized developer preview with signed publisher feed/archive.


## 1.37.63 (213) — complete active DXCC catalog

Current download: `/releases/YAAM-1.37.63-macOS.zip`, 32,534,278 bytes, SHA-256 `19e2d0aa25e556d496f8e3ee22487452f597b152f21382a4f123eda834df450f`. Corresponding source: `/releases/YAAM-1.37.63-source.zip`; release notes: `/updates/release-1.37.63.html`; GitHub: https://github.com/fact0real/yaam/releases/tag/v1.37.63 .

The station workspace now lists all 340 active DXCC entities from the bundled ADIF-coded CTY data. This build also improves background CPU behavior and reports SMTP credential-vault access failures. Non-notarized developer preview with signed publisher feed/archive.


## 1.37.64 (214) — regional SKED entities

Current download: `/releases/YAAM-1.37.64-macOS.zip`, 32,581,307 bytes, SHA-256 `2c58f6ad6a0cbeae43c93da85eb22c0037d44bdbc8cd582383f4ecb6efaa18dd`. Corresponding source: `/releases/YAAM-1.37.64-source.zip`; release notes: `/updates/release-1.37.64.html`; GitHub: https://github.com/fact0real/yaam/releases/tag/v1.37.64 .

SKED now uses the six supplied regional entity lists (North America, South America, Europe, Asia, Africa and Oceania). Regional plans remain distinct, history is matched by ADIF DXCC code, and directory rankings are requested only for exact supported entity matches. Northern Cyprus remains a separate item without its own ADIF DXCC code. This is a non-notarized developer preview with a publisher-signed update feed and archive.


## 1.37.67 (217) — DXCC planner and stability

Current download: `/releases/YAAM-1.37.67-macOS.zip`. Corresponding source: `/releases/YAAM-1.37.67-source.zip`; release notes: `/updates/release-1.37.67.html`; GitHub: https://github.com/fact0real/yaam/releases/tag/v1.37.67 .

Archive: 32,667,574 bytes, SHA-256 `730ed9a576e7af4b9021b0a638a654d40ac06678a0e0da683d7f86a7e6b38fde`.

This release adds the DXCC Coverage Planner, exact-entity spot alerts, and a responsive Statistics layout. It also reduces repeated SwiftUI view-graph work in planner rows and removes their redundant dynamic tooltips while preserving accessibility labels. This is an ad-hoc-signed, non-notarized developer preview; the supplied crash report lacked a symbolicated YAAM call-site, so the mitigation targets the strongest matching view path without claiming a proven sole cause.


## 1.37.67 (217) — DXCC planner stability

The DXCC planner now snapshots its filtered entities once per view update and uses stable entity identities for rows. Repeated dynamic per-entity tooltips were removed from spot-alert controls while accessible action labels remain. This developer preview includes a mitigation for a SwiftUI AttributeGraph crash shape; the supplied report did not contain a symbolicated YAAM call-site, so the diagnosis remains evidence-based but not conclusive.


## 1.37.72 (222) — targeted confirmations, large logs, and safer transmit

Current download: `/releases/YAAM-1.37.72-macOS.zip`, 32,832,397 bytes, SHA-256 `5fa3979d5fa19e4563fa7abf373880f53a67db7a4c59d009ae2823f2ee51c2c3`. Corresponding source: `/releases/YAAM-1.37.72-source.zip`; release notes: `/updates/release-1.37.72.html`; GitHub: https://github.com/fact0real/yaam/releases/tag/v1.37.72 .

Selected-QSO confirmation checks gate one-QSO resend offers on a fresh absent result. Large logbooks use newest-first SQLite paging. FT8 and FX-4CR transmit paths now fail closed when fresh PTT/RTS release cannot be confirmed; CW stop failures remain visible. Ad-hoc-signed, non-notarized developer preview; live radio hardware behavior was not verified for this release.


## 1.37.73 (223) — restore responsive log window rendering

Current download: `/releases/YAAM-1.37.73-macOS.zip`, 32,830,547 bytes, SHA-256 `ab6e4fcababbea4272c2f3618e2c5620be5f821f1cb1248bf8f3d651bfccd1dc`. Corresponding source: `/releases/YAAM-1.37.73-source.zip`; release notes: `/updates/release-1.37.73.html`; GitHub: https://github.com/fact0real/yaam/releases/tag/v1.37.73 .

Restores row-level lazy rendering in the Log Table. The previous nested 128-row eager groups caused high CPU in SwiftUI AttributeGraph and could leave the main window unresponsive with large logs. The 100-QSO page limit and load-more controls remain. Ad-hoc-signed, non-notarized developer preview.


## 1.37.74 (224) — faster LogBook and country-band planning

Current download: `/releases/YAAM-1.37.74-macOS.zip`; corresponding source: `/releases/YAAM-1.37.74-source.zip`; release notes: `/updates/release-1.37.74.html`; GitHub: https://github.com/fact0real/yaam/releases/tag/v1.37.74 .

Binary archive: 32,861,381 bytes, SHA-256 `4be5202c1b5a3ea92a883de596a0942c858cde9a66973044e7141ffb49055de2` (matched to the signed GitHub asset).

The LogBook displays recent QSOs while loading the station workspace in the background, and reads table pages from SQLite without blocking its writer. Scheduled duplicate consolidation makes a recovery point first. Statistics adds a searchable country-band matrix by continent with direct QSO and SKED actions. This remains an ad-hoc-signed, non-notarized developer preview.

## Current release — 1.37.92 (249)

Published December 26, 2026 as a non-notarized macOS developer preview. The current download is `/releases/YAAM-1.37.92-macOS.zip`; the matching source archive is `/releases/YAAM-1.37.92-source.zip`; release notes are `/updates/release-1.37.92.html`. The signed Sparkle feed is `/updates/appcast.xml`. The archive is 33,374,404 bytes (31.8 MiB), SHA-256 `6e2d36f81b612eac12a7bfe02583f0439bf9c0b30aebd5e951a26bd053d98a5f`.
