import Foundation
import AuthenticationServices
import CryptoKit
import Security
import UIKit

enum GoogleAuthError: LocalizedError, Sendable {
    case missingClientIDConfig
    case cancelled
    case stateMismatch
    case missingAuthorizationCode
    case missingDriveScope
    case notSignedIn
    case sessionExpired
    case tokenExchangeFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingClientIDConfig:
            return L.t(
                "Client ID Google belum ditetapkan dalam Config.swift.",
                "Google Client ID is not configured in Config.swift."
            )
        case .cancelled:
            return L.t("Log masuk dibatalkan.", "Sign-in was cancelled.")
        case .stateMismatch:
            return L.t("Pengesahan keselamatan OAuth gagal. Sila cuba lagi.", "OAuth security state verification failed. Please try again.")
        case .missingAuthorizationCode:
            return L.t("Tiada kod pengesahan diterima daripada Google.", "No authorization code was received from Google.")
        case .missingDriveScope:
            return L.t(
                "Log masuk semula dan tandakan kotak Google Drive.",
                "Sign in again and check the Google Drive permission box."
            )
        case .notSignedIn:
            return L.t("Sila log masuk ke akaun Google terlebih dahulu.", "Please sign in to your Google account first.")
        case .sessionExpired:
            return L.t("Sesi tamat. Sila log masuk semula.", "Session expired. Please sign in again.")
        case .tokenExchangeFailed(let detail):
            return detail
        }
    }

    var isPermanentAuthFailure: Bool {
        switch self {
        case .missingClientIDConfig, .missingDriveScope, .notSignedIn, .sessionExpired:
            return true
        default:
            return false
        }
    }
}

private final class WebAuthPresentationProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            if let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }),
               let keyWindow = activeScene.windows.first(where: { $0.isKeyWindow }) ?? activeScene.windows.first {
                return keyWindow
            }
            if let anyWindow = scenes.flatMap({ $0.windows }).first {
                return anyWindow
            }
            if let anyScene = scenes.first {
                return UIWindow(windowScene: anyScene)
            }
            return ASPresentationAnchor()
        }
    }
}

@MainActor
final class GoogleAuth: ObservableObject {
    @Published private(set) var session: GoogleStoredSession?
    @Published private(set) var isAuthenticating: Bool = false
    @Published var authErrorMessage: String?

    private var activeWebSession: ASWebAuthenticationSession?
    private let presentationProvider = WebAuthPresentationProvider()
    private var inFlightRefreshTask: Task<String, Error>?
    private var forceConsentOnNextLogin: Bool = false

    var isSignedIn: Bool {
        session != nil
    }

    var userEmail: String? {
        session?.email
    }

    var onSignedIn: (@MainActor () -> Void)?
    var onSignedOut: (@MainActor () -> Void)?

    init() {
        self.session = KeychainStore.loadSession()
    }

    // MARK: - Sign In / Switch Account
    func signIn() async {
        guard !isAuthenticating else { return }
        authErrorMessage = nil

        guard Config.isGoogleClientIDConfigured,
              let scheme = Config.reversedClientIDScheme,
              let redirectURI = Config.oauthRedirectURI else {
            authErrorMessage = GoogleAuthError.missingClientIDConfig.localizedDescription
            return
        }

        isAuthenticating = true
        defer {
            isAuthenticating = false
            activeWebSession = nil
        }

        do {
            let verifier = Self.generateRandomBase64URL(byteCount: 32)
            let challenge = Self.sha256Base64URL(of: verifier)
            let state = Self.generateRandomBase64URL(byteCount: 16)
            let promptValue = forceConsentOnNextLogin ? "select_account consent" : "select_account"

            var components = URLComponents(url: Config.oauthAuthEndpoint, resolvingAgainstBaseURL: false)!
            components.queryItems = [
                URLQueryItem(name: "client_id", value: Config.googleClientID.trimmingCharacters(in: .whitespacesAndNewlines)),
                URLQueryItem(name: "redirect_uri", value: redirectURI),
                URLQueryItem(name: "response_type", value: "code"),
                URLQueryItem(name: "scope", value: Config.oauthScopes),
                URLQueryItem(name: "code_challenge", value: challenge),
                URLQueryItem(name: "code_challenge_method", value: "S256"),
                URLQueryItem(name: "prompt", value: promptValue),
                URLQueryItem(name: "state", value: state)
            ]

            guard let authURL = components.url else {
                throw GoogleAuthError.missingClientIDConfig
            }

            let callbackURL = try await performWebAuth(url: authURL, callbackScheme: scheme)
            let callbackComponents = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)
            let queryItems = callbackComponents?.queryItems ?? []

            if let errorParam = queryItems.first(where: { $0.name == "error" })?.value {
                if errorParam == "access_denied" {
                    throw GoogleAuthError.cancelled
                }
                throw GoogleAuthError.tokenExchangeFailed(errorParam)
            }

            let returnedState = queryItems.first(where: { $0.name == "state" })?.value
            guard returnedState == state else {
                throw GoogleAuthError.stateMismatch
            }

            guard let code = queryItems.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
                throw GoogleAuthError.missingAuthorizationCode
            }

            let newSession = try await exchangeAuthorizationCode(
                code: code,
                codeVerifier: verifier,
                redirectURI: redirectURI
            )

            try KeychainStore.saveSession(newSession)
            self.session = newSession
            self.forceConsentOnNextLogin = false
            self.authErrorMessage = nil
            self.onSignedIn?()
        } catch let authErr as GoogleAuthError {
            if case .cancelled = authErr {
                // Pengguna menutup tetingkap log masuk; jangan papar ralat merah.
            } else {
                if case .missingDriveScope = authErr {
                    forceConsentOnNextLogin = true
                }
                authErrorMessage = authErr.localizedDescription
            }
        } catch {
            authErrorMessage = error.localizedDescription
        }
    }

    func switchAccount() async {
        await signIn()
    }

    func signOut() async {
        let oldToken = session?.refreshToken.isEmpty == false ? session?.refreshToken : session?.accessToken
        session = nil
        authErrorMessage = nil
        KeychainStore.clearSession()
        onSignedOut?()

        if let token = oldToken, !token.isEmpty {
            await Self.revokeTokenQuietly(token)
        }
    }

    // MARK: - Valid Access Token & Automatic Refresh
    func validAccessToken(forceRefresh: Bool = false) async throws -> String {
        guard let current = session else {
            throw GoogleAuthError.notSignedIn
        }

        let remaining = current.expiresAt.timeIntervalSinceNow
        if !forceRefresh && remaining >= Config.tokenRefreshThreshold {
            return current.accessToken
        }

        if let existingTask = inFlightRefreshTask {
            return try await existingTask.value
        }

        let refreshToken = current.refreshToken
        let currentEmail = current.email

        let task = Task<String, Error> { @MainActor in
            defer { self.inFlightRefreshTask = nil }
            guard !refreshToken.isEmpty else {
                await self.handleInvalidGrantLogout()
                throw GoogleAuthError.sessionExpired
            }

            let updated = try await self.refreshAccessToken(refreshToken: refreshToken, existingEmail: currentEmail)
            try KeychainStore.saveSession(updated)
            self.session = updated
            return updated.accessToken
        }

        inFlightRefreshTask = task
        return try await task.value
    }

    // MARK: - Private Network Helpers
    private func performWebAuth(url: URL, callbackScheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let webSession = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { callbackURL, error in
                if let error = error as? ASWebAuthenticationSessionError,
                   error.code == .canceledLogin {
                    continuation.resume(throwing: GoogleAuthError.cancelled)
                    return
                }
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let callbackURL else {
                    continuation.resume(throwing: GoogleAuthError.missingAuthorizationCode)
                    return
                }
                continuation.resume(returning: callbackURL)
            }
            webSession.presentationContextProvider = presentationProvider
            webSession.prefersEphemeralWebBrowserSession = false
            self.activeWebSession = webSession
            if !webSession.start() {
                continuation.resume(throwing: GoogleAuthError.tokenExchangeFailed(
                    L.t("Gagal memulakan sesi pelayar pengesahan.", "Failed to start web authentication session.")
                ))
            }
        }
    }

    private struct TokenEndpointResponse: Decodable {
        let access_token: String?
        let refresh_token: String?
        let expires_in: Double?
        let scope: String?
        let id_token: String?
        let error: String?
        let error_description: String?
    }

    private func exchangeAuthorizationCode(code: String, codeVerifier: String, redirectURI: String) async throws -> GoogleStoredSession {
        var request = URLRequest(url: Config.oauthTokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        let params: [(String, String)] = [
            ("client_id", Config.googleClientID.trimmingCharacters(in: .whitespacesAndNewlines)),
            ("code", code),
            ("code_verifier", codeVerifier),
            ("grant_type", "authorization_code"),
            ("redirect_uri", redirectURI)
        ]
        request.httpBody = Self.formURLEncodedBody(params)

        let (data, response) = try await URLSession.shared.data(for: request)
        let decoded = try? JSONDecoder().decode(TokenEndpointResponse.self, from: data)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0

        guard (200..<300).contains(statusCode),
              let tokenResp = decoded,
              let accessToken = tokenResp.access_token else {
            let msg = decoded?.error_description ?? decoded?.error ?? L.t("Pertukaran token Google gagal.", "Google token exchange failed.")
            throw GoogleAuthError.tokenExchangeFailed(msg)
        }

        // Wajib pastikan pengguna menandakan kotak skop drive.file
        let grantedScopes = tokenResp.scope ?? ""
        if !grantedScopes.contains(Config.requiredDriveScopeFragment) {
            await Self.revokeTokenQuietly(tokenResp.refresh_token ?? accessToken)
            throw GoogleAuthError.missingDriveScope
        }

        let email: String
        if let idToken = tokenResp.id_token, let jwtEmail = Self.extractEmailFromIDToken(idToken) {
            email = jwtEmail
        } else {
            email = (try? await Self.fetchUserInfoEmail(accessToken: accessToken)) ?? "Google Drive"
        }

        let expiresIn = tokenResp.expires_in ?? 3600
        let refreshToken = tokenResp.refresh_token ?? session?.refreshToken ?? ""

        return GoogleStoredSession(
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresAt: Date().addingTimeInterval(expiresIn),
            email: email
        )
    }

    private func refreshAccessToken(refreshToken: String, existingEmail: String) async throws -> GoogleStoredSession {
        var request = URLRequest(url: Config.oauthTokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        let params: [(String, String)] = [
            ("client_id", Config.googleClientID.trimmingCharacters(in: .whitespacesAndNewlines)),
            ("refresh_token", refreshToken),
            ("grant_type", "refresh_token")
        ]
        request.httpBody = Self.formURLEncodedBody(params)

        let (data, response) = try await URLSession.shared.data(for: request)
        let decoded = try? JSONDecoder().decode(TokenEndpointResponse.self, from: data)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0

        if decoded?.error == "invalid_grant" || statusCode == 401 {
            await handleInvalidGrantLogout()
            throw GoogleAuthError.sessionExpired
        }

        guard (200..<300).contains(statusCode),
              let tokenResp = decoded,
              let accessToken = tokenResp.access_token else {
            let detail = decoded?.error_description ?? decoded?.error ?? L.t("Gagal memperbaharui sesi Google.", "Failed to refresh Google session.")
            throw GoogleAuthError.tokenExchangeFailed(detail)
        }

        if let grantedScopes = tokenResp.scope, !grantedScopes.isEmpty,
           !grantedScopes.contains(Config.requiredDriveScopeFragment) {
            await handleInvalidGrantLogout()
            throw GoogleAuthError.missingDriveScope
        }

        let email: String
        if let idToken = tokenResp.id_token, let jwtEmail = Self.extractEmailFromIDToken(idToken) {
            email = jwtEmail
        } else {
            email = existingEmail
        }

        return GoogleStoredSession(
            accessToken: accessToken,
            refreshToken: tokenResp.refresh_token ?? refreshToken,
            expiresAt: Date().addingTimeInterval(tokenResp.expires_in ?? 3600),
            email: email
        )
    }

    private func handleInvalidGrantLogout() async {
        session = nil
        KeychainStore.clearSession()
        authErrorMessage = GoogleAuthError.sessionExpired.localizedDescription
        onSignedOut?()
    }

    private static func revokeTokenQuietly(_ token: String) async {
        var components = URLComponents(url: Config.oauthRevokeEndpoint, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "token", value: token)]
        guard let url = components?.url else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        _ = try? await URLSession.shared.data(for: request)
    }

    private static func fetchUserInfoEmail(accessToken: String) async throws -> String? {
        guard let url = URL(string: "https://openidconnect.googleapis.com/v1/userinfo") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, _) = try await URLSession.shared.data(for: req)
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return json?["email"] as? String
    }

    // MARK: - PKCE & JWT Utilities
    private static func generateRandomBase64URL(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URLEncode(Data(bytes))
    }

    private static func sha256Base64URL(of input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return base64URLEncode(Data(digest))
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func extractEmailFromIDToken(_ jwt: String) -> String? {
        let segments = jwt.split(separator: ".")
        guard segments.count >= 2 else { return nil }
        var base64 = String(segments[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64.append(String(repeating: "=", count: 4 - remainder))
        }
        guard let payloadData = Data(base64Encoded: base64),
              let json = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any],
              let email = json["email"] as? String else {
            return nil
        }
        return email
    }

    private static func formURLEncodedBody(_ params: [(String, String)]) -> Data? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=")
        let encoded = params.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
        return encoded.data(using: .utf8)
    }
}
