import Foundation

nonisolated private final class AutoPi8LegacySessionCookieCapture: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var cookieHeader: String?
    private let allowedHost: String

    init(allowedHost: String) { self.allowedHost = allowedHost }

    func capturedCookieHeader() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return cookieHeader
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard request.url?.scheme?.lowercased() == "https",
              request.url?.host?.caseInsensitiveCompare(allowedHost) == .orderedSame else {
            completionHandler(nil)
            return
        }
        if let responseURL = response.url {
            let headers = Dictionary(uniqueKeysWithValues: response.allHeaderFields.compactMap { entry -> (String, String)? in
                guard let key = entry.key as? String, let value = entry.value as? String else { return nil }
                return (key, value)
            })
            if let sessionCookie = HTTPCookie.cookies(withResponseHeaderFields: headers, for: responseURL)
                .first(where: { $0.name == "session_id" && !$0.value.isEmpty }) {
                let value = "\(sessionCookie.name)=\(sessionCookie.value)"
                lock.lock()
                cookieHeader = value
                lock.unlock()

                var redirectedRequest = request
                redirectedRequest.setValue(value, forHTTPHeaderField: "Cookie")
                completionHandler(redirectedRequest)
                return
            }
        }
        completionHandler(request)
    }
}

nonisolated enum AutoPi8LegacyLogbookClient {
    static func downloadADIF(baseURL rawBaseURL: String, username: String, password: String) async throws -> Data {
        let baseText = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let baseURL = URL(string: baseText), baseURL.scheme?.lowercased() == "https", baseURL.host != nil else {
            throw AutoPi8LegacyLogbookError.invalidServerURL
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = HTTPCookieStorage()
        configuration.httpShouldSetCookies = true
        configuration.timeoutIntervalForRequest = 25
        configuration.timeoutIntervalForResource = 45
        let cookieCapture = AutoPi8LegacySessionCookieCapture(allowedHost: baseURL.host!)
        let session = URLSession(configuration: configuration, delegate: cookieCapture, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        let loginURL = baseURL.appending(path: "login")
        var loginRequest = URLRequest(url: loginURL)
        loginRequest.httpMethod = "POST"
        loginRequest.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        loginRequest.httpBody = FormURLEncoding.body([
            URLQueryItem(name: "username", value: username),
            URLQueryItem(name: "password", value: password)
        ])
        let (loginData, loginResponse) = try await session.data(for: loginRequest)
        guard let loginHTTP = loginResponse as? HTTPURLResponse else {
            throw AutoPi8LegacyLogbookError.invalidResponse
        }
        guard loginHTTP.url?.scheme?.lowercased() == "https",
              loginHTTP.url?.host?.caseInsensitiveCompare(baseURL.host ?? "") == .orderedSame,
              (200..<300).contains(loginHTTP.statusCode) else {
            throw AutoPi8LegacyLogbookError.loginRejected(loginHTTP.statusCode)
        }
        if let loginPage = String(data: loginData, encoding: .utf8),
           loginPage.localizedCaseInsensitiveContains("Invalid username or password") {
            throw AutoPi8LegacyLogbookError.invalidCredentials
        }

        let exportURL = baseURL.appending(path: "api/v1/export/adif")
        var exportRequest = URLRequest(url: exportURL)
        exportRequest.httpMethod = "GET"
        exportRequest.setValue("text/plain", forHTTPHeaderField: "Accept")
        if let cookieHeader = cookieCapture.capturedCookieHeader() {
            exportRequest.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }
        let (data, response) = try await session.data(for: exportRequest)
        guard let http = response as? HTTPURLResponse else { throw AutoPi8LegacyLogbookError.invalidResponse }
        guard http.url?.scheme?.lowercased() == "https",
              http.url?.host?.caseInsensitiveCompare(baseURL.host ?? "") == .orderedSame else {
            throw AutoPi8LegacyLogbookError.invalidResponse
        }
        guard http.statusCode == 200 else {
            if http.statusCode == 401 || http.statusCode == 403 { throw AutoPi8LegacyLogbookError.sessionRejected }
            throw AutoPi8LegacyLogbookError.serverRejected(http.statusCode)
        }
        guard let text = String(data: data, encoding: .utf8),
              text.localizedCaseInsensitiveContains("<EOH>") else {
            throw AutoPi8LegacyLogbookError.invalidADIF
        }
        return data
    }
}

nonisolated enum AutoPi8LegacyLogbookError: LocalizedError {
    case invalidServerURL
    case invalidCredentials
    case loginRejected(Int)
    case sessionRejected
    case invalidResponse
    case serverRejected(Int)
    case invalidADIF

    var errorDescription: String? {
        switch self {
        case .invalidServerURL: return "Enter a valid HTTPS AutoPi8 Hub URL."
        case .invalidCredentials: return "AutoPi8 rejected the username or password. Check the login details saved in Settings."
        case .loginRejected(let status): return "AutoPi8 login request failed with HTTP \(status)."
        case .sessionRejected: return "AutoPi8 accepted the login request but did not accept the session for ADIF export."
        case .invalidResponse: return "AutoPi8 returned an invalid response."
        case .serverRejected(let status): return "AutoPi8 export request failed with HTTP \(status)."
        case .invalidADIF: return "AutoPi8 returned a response that is not a valid ADIF export."
        }
    }
}
