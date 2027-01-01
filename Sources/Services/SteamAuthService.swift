import Foundation
import AuthenticationServices
import UIKit

/// Steam OpenID 2.0 登录验证：只确认 Steam 账号身份（SteamID64），供联机识别使用。
/// 不校验游戏购买、不读取 Steam 票据、不需要 API Key；登录与否不阻塞启动游戏。
final class SteamAuthService: ObservableObject {
    static let shared = SteamAuthService()
    /// 需在 project.yml 的 CFBundleURLTypes 中注册
    static let callbackScheme = "dirttownlauncher"

    private let steamIDKey = "steam_verified_id64"
    private let verifiedAtKey = "steam_verified_at"

    @Published private(set) var steamID64: String?
    @Published private(set) var verifiedAt: String?
    @Published private(set) var isBusy = false
    @Published var errorMessage: String?

    private var session: ASWebAuthenticationSession?

    private init() {
        steamID64 = UserDefaults.standard.string(forKey: steamIDKey)
        verifiedAt = UserDefaults.standard.string(forKey: verifiedAtKey)
    }

    var isLoggedIn: Bool { steamID64 != nil }

    @MainActor
    func logout() {
        steamID64 = nil
        verifiedAt = nil
        errorMessage = nil
        UserDefaults.standard.removeObject(forKey: steamIDKey)
        UserDefaults.standard.removeObject(forKey: verifiedAtKey)
    }

    enum AuthError: LocalizedError {
        case cancelled
        case invalidResponse
        case verificationFailed
        case steamIDNotFound

        var errorDescription: String? {
            switch self {
            case .cancelled: return "已取消 Steam 登录。"
            case .invalidResponse: return "Steam 回调信息不完整，请重试。"
            case .verificationFailed: return "Steam 身份验证未通过，请重试。"
            case .steamIDNotFound: return "未能从 Steam 登录结果中读取 SteamID64。"
            }
        }
    }

    func login() async {
        guard !isBusy else { return }
        await MainActor.run {
            isBusy = true
            errorMessage = nil
        }
        defer {
            Task { @MainActor in self.isBusy = false }
        }

        let returnTo = "\(SteamAuthService.callbackScheme)://steam-auth"
        var components = URLComponents(string: "https://steamcommunity.com/openid/login")!
        components.queryItems = [
            URLQueryItem(name: "openid.ns", value: "http://specs.openid.net/auth/2.0"),
            URLQueryItem(name: "openid.mode", value: "checkid_setup"),
            URLQueryItem(name: "openid.return_to", value: returnTo),
            URLQueryItem(name: "openid.realm", value: returnTo),
            URLQueryItem(name: "openid.identity", value: "http://specs.openid.net/auth/2.0/identifier_select"),
            URLQueryItem(name: "openid.claimed_id", value: "http://specs.openid.net/auth/2.0/identifier_select")
        ]
        guard let authURL = components.url else {
            await MainActor.run { errorMessage = "无法生成 Steam 登录地址。" }
            return
        }

        let callbackURL: URL
        do {
            callbackURL = try await withCheckedThrowingContinuation { continuation in
                let authSession = ASWebAuthenticationSession(
                    url: authURL,
                    callbackURLScheme: SteamAuthService.callbackScheme
                ) { url, error in
                    if let error = error {
                        continuation.resume(throwing: error)
                    } else if let url = url {
                        continuation.resume(returning: url)
                    } else {
                        continuation.resume(throwing: AuthError.cancelled)
                    }
                }
                authSession.presentationContextProvider = ContextProvider()
                authSession.prefersEphemeralWebBrowserSession = false
                self.session = authSession
                authSession.start()
            }
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
            return
        }

        guard let queryItems = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems,
              !queryItems.isEmpty else {
            await MainActor.run { errorMessage = AuthError.invalidResponse.localizedDescription }
            return
        }
        var params: [String: String] = [:]
        for item in queryItems { params[item.name] = item.value ?? "" }

        do {
            let valid = try await verifyWithSteam(params: params)
            guard valid else {
                await MainActor.run { errorMessage = AuthError.verificationFailed.localizedDescription }
                return
            }
            guard let id = Self.extractSteamID(from: params["openid.claimed_id"] ?? "") else {
                await MainActor.run { errorMessage = AuthError.steamIDNotFound.localizedDescription }
                return
            }
            let stamp = ISO8601DateFormatter().string(from: Date())
            UserDefaults.standard.set(id, forKey: steamIDKey)
            UserDefaults.standard.set(stamp, forKey: verifiedAtKey)
            await MainActor.run {
                steamID64 = id
                verifiedAt = stamp
            }
        } catch {
            await MainActor.run { errorMessage = error.localizedDescription }
        }
    }

    /// 按 OpenID 2.0 规范把回调参数回传给 Steam 做 check_authentication
    private func verifyWithSteam(params: [String: String]) async throws -> Bool {
        guard let endpoint = URL(string: "https://steamcommunity.com/openid/login") else {
            return false
        }
        var filtered: [URLQueryItem] = []
        for (key, value) in params.sorted(by: { $0.key < $1.key }) where key != "openid.mode" {
            filtered.append(URLQueryItem(name: key, value: value))
        }
        filtered.append(URLQueryItem(name: "openid.mode", value: "check_authentication"))

        var components = URLComponents()
        components.queryItems = filtered
        guard let body = components.query?.data(using: .utf8) else { return false }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let (data, _) = try await URLSession.shared.data(for: request)
        let text = String(data: data, encoding: .utf8) ?? ""
        return text.contains("is_valid:true")
    }

    /// 从 `https://steamcommunity.com/openid/id/76561198...` 提取 17 位 SteamID64
    static func extractSteamID(from claimedID: String) -> String? {
        let pattern = #"^https?://steamcommunity\.com/openid/id/(\d{17})/?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(
                in: claimedID,
                range: NSRange(claimedID.startIndex..., in: claimedID)
              ),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: claimedID) else {
            return nil
        }
        return String(claimedID[range])
    }

    private final class ContextProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
        func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
            let scenes = UIApplication.shared.connectedScenes
            let windowScene = scenes.first { $0.activationState == .foregroundActive } as? UIWindowScene
            return windowScene?.windows.first { $0.isKeyWindow } ?? ASPresentationAnchor()
        }
    }
}
