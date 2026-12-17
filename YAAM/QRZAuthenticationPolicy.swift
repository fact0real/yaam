import Foundation

nonisolated enum QRZAuthenticationState: Equatable, Sendable {
    case loading, signIn, challenge, authenticated, failed
    var title: String {
        switch self {
        case .loading: return "Checking QRZ sign-in"
        case .signIn: return "Sign in to QRZ"
        case .challenge: return "Complete verification on QRZ"
        case .authenticated: return "Authenticated session verified"
        case .failed: return "Sign-in needs attention"
        }
    }
    var symbol: String {
        switch self {
        case .loading: return "arrow.triangle.2.circlepath"
        case .signIn: return "person.crop.circle.badge.key"
        case .challenge: return "lock.shield"
        case .authenticated: return "checkmark.shield.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }
}
nonisolated enum QRZAuthenticationPolicy {
    static func trustedHost(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return host == "qrz.com" || host.hasSuffix(".qrz.com")
    }
    static func evaluate(url: URL?, logout: Bool, account: Bool = false, loginForm: Bool, challenge: Bool, sessionCookie: Bool) -> QRZAuthenticationState {
        guard let url, url.scheme == "https", trustedHost(url.host ?? "") else { return .failed }
        let path = url.path.lowercased()
        if challenge || ["mfa", "2fa", "challenge", "verify"].contains(where: path.contains) { return .challenge }
        if loginForm || path.contains("login") { return .signIn }
        return (logout || account) && sessionCookie ? .authenticated : .signIn
    }
    static let inspectionScript = #"""
    (() => {
      const visible = e => !!e && e.getClientRects().length > 0 && getComputedStyle(e).visibility !== 'hidden';
      const inputs = Array.from(document.querySelectorAll('input')).filter(visible);
      const loginForm = inputs.some(e => e.type === 'password');
      const challenge = inputs.some(e => e.autocomplete === 'one-time-code' || /^(otp|totp|mfa|authcode|verification_code)$/i.test(e.name)) ||
        Array.from(document.querySelectorAll('iframe')).filter(visible).some(e => /captcha|challenge/.test(e.src)) ||
        /verify you are human|checking your browser|complete the security check/i.test(document.body?.innerText || '');
      // QRZ has multiple header layouts. Older pages expose /manager or /db links;
      // the current logbook dashboard shows the account callsign and QRZ Logbook action.
      const headers = Array.from(document.querySelectorAll('#qrztop, header, nav, [role="navigation"]'));
      const trustedLink = e => {
        try { const u = new URL(e.href, location.href);
          return u.protocol === 'https:' && (u.hostname === 'qrz.com' || u.hostname.toLowerCase().endsWith('.qrz.com'));
        } catch { return false; }
      };
      const headerAccount = headers.some(header => Array.from(header.querySelectorAll('a[href]')).some(e => {
        if (!trustedLink(e)) return false;
        try { const u = new URL(e.href, location.href);
          return /^\/manager(?:\/|$)/i.test(u.pathname) ||
            (/^\/db\/[A-Z0-9/.-]{3,}$/i.test(u.pathname) && /^[A-Z0-9/.-]{3,}$/i.test((e.textContent || '').trim()));
        } catch { return false; }
      }));
      const callsignLabel = headers.some(header => Array.from(header.querySelectorAll('a[href],button,[role="button"]')).some(e => {
        const label = (e.textContent || e.getAttribute('aria-label') || '').trim();
        return trustedLink(e) && /^[A-Z0-9]{3,}(?:\/[A-Z0-9]+)*$/i.test(label);
      }));
      const logbookAction = Array.from(document.querySelectorAll('a[href],button,[role="button"]')).some(e => {
        const label = (e.textContent || e.getAttribute('aria-label') || '').replace(/\s+/g, ' ').trim();
        return /QRZ\s+Logbook/i.test(label) && (e.tagName !== 'A' || trustedLink(e));
      });
      const account = !!headerAccount || (callsignLabel && logbookAction);
      const logout = Array.from(document.querySelectorAll('a[href],form[action]')).some(e => {
        try { const u = new URL(e.href || e.action, location.href);
          return u.protocol === 'https:' && (u.hostname === 'qrz.com' || u.hostname.endsWith('.qrz.com')) && /^\/(logout|signout)(\/|$)/i.test(u.pathname) &&
            (visible(e) || (headerAccount && headers.some(header => header.contains(e)) && /^\/logout\/[A-Za-z0-9]+\/?$/.test(u.pathname)));
        } catch { return false; }
      });
      return {logout, account, loginForm, challenge};
    })()
    """#
}

nonisolated struct QRZAuthenticationAttempt {
    private(set) var generation = 0
    private(set) var cancelled = false
    private(set) var delivered = false
    mutating func navigate() { generation += 1 }
    mutating func cancel() { cancelled = true; generation += 1 }
    func canCapture(ticket: Int) -> Bool { !cancelled && !delivered && generation == ticket }
    mutating func saved(_ success: Bool) { if success { delivered = true } }
}
