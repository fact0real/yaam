# YAAM development context

For work in this repository, use the local project skills in `.codex/skills/` when present. They are intentionally Git-ignored. Read only the skill relevant to the request:

- `yaam-feature`: architecture, navigation, feature changes, and verification.
- `yaam-visual`: responsive macOS layouts, graphics, readability, and visual review.
- `yaam-logbook`: ADIF, QSO identity, SQLite, profiles, and export.
- `yaam-connectivity`: radios, digital modes, network services, sync, and credentials.

For cross-cutting changes, read `yaam-feature` first and then the relevant specialist skill. If the local skills are absent, inspect the current source before relying on `DEVELOPER_DOCUMENTATION.md`; some details in that guide are older than the project settings.

## Mac Laptop Layout and Visual Quality

For every shipped window or interface change, apply `yaam-visual` and keep YAAM usable and visually polished across recent MacBook display sizes:

- Design for the available window size and macOS scaling, from compact 13-inch MacBook workspaces to roomy 16-inch layouts. Prefer flexible stacks, wrapping, `ViewThatFits`, and scrolling over fixed screen-specific dimensions. Set a meaningful minimum window size where content requires it; keep controls reachable at that minimum.
- Preserve a clear macOS visual hierarchy, readable type, balanced density and spacing, and sufficient contrast in light and dark appearances. Convey status with text or symbols as well as color.
- Before completing visual work, inspect the affected view at compact and roomy window sizes and in light and dark appearances. Check the states touched by the change for clipping, overlap, hidden actions, awkward truncation, or excessive empty space; report any state that could not be inspected.

## QRZ Web Authentication

For any QRZ sign-in, session capture, or credential persistence change, follow this contract:

- Treat QRZ's page structure as an external interface that can change. Detect an authenticated account using account-specific evidence from the current page (for example, an account callsign paired with a QRZ Logbook action), while retaining supported legacy account links. Accept only HTTPS pages and links on `qrz.com` or its official subdomains. Do not make verification depend on one route, one DOM element ID, or a hidden logout link/token.
- Require a non-expired QRZ cookie and account evidence before saving a session. A login/password form, active MFA or browser challenge, or login/challenge URL must keep the authenticator open. A cookie by itself is not proof of sign-in.
- Close the authenticator only after `QRZSessionStore` has successfully persisted the session through the credential vault. Keep vault failures visible and retryable.
- Make failed verification diagnosable in the authenticator with the evidence checks that failed and a safe cookie count. Never put cookie names or values, tokens, or other credential material in diagnostics, tests, or documentation.
- Keep `Tests/QRZAuthenticationRegression.swift` aligned with this contract. Cover both current dashboard evidence and legacy account links, and preserve rejection coverage for pre-login cookies, login forms, MFA/challenges, untrusted or insecure pages, and missing/expired cookies. When changing the page inspection script, add coverage for its DOM evidence so upstream markup changes cannot silently break the flow again.
