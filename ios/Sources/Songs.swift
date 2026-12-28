import AuthenticationServices
import CryptoKit
import Foundation
import Security
import UIKit

struct SongError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct Song: Equatable {
    let title: String
    let artist: String
    var line: String { artist.isEmpty ? title : artist + " - " + title }
}

/// What a song service said. `wait` means it asked us to slow down.
enum SongAnswer {
    case song(Song)
    case nothing
    case wait(TimeInterval)
}

private func getJSON(_ request: URLRequest) async throws -> (HTTPURLResponse, [String: Any]) {
    let (data, response) = try await URLSession.shared.data(for: request)
    guard let http = response as? HTTPURLResponse else { throw SongError(message: "No answer from the song service.") }
    return (http, (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:])
}

enum LastFm {
    static func nowPlaying(user: String, key: String) async throws -> SongAnswer {
        var url = URLComponents(string: "https://ws.audioscrobbler.com/2.0/")!
        url.queryItems = [
            .init(name: "method", value: "user.getRecentTracks"),
            .init(name: "user", value: user),
            .init(name: "api_key", value: key),
            .init(name: "format", value: "json"),
            .init(name: "limit", value: "1"),
        ]
        let (http, body) = try await getJSON(URLRequest(url: url.url!, timeoutInterval: 10))
        if let code = body["error"] as? Int {
            if code == 29 { return .wait(30) }
            throw SongError(message: body["message"] as? String ?? "Last.fm could not load the song.")
        }
        guard http.statusCode == 200 else { throw SongError(message: "Last.fm returned \(http.statusCode).") }
        return song(from: body).map(SongAnswer.song) ?? .nothing
    }

    static func song(from body: [String: Any]) -> Song? {
        let recent = body["recenttracks"] as? [String: Any]
        // One track comes back as an object instead of a list.
        let tracks = recent?["track"] as? [[String: Any]]
            ?? (recent?["track"] as? [String: Any]).map { [$0] } ?? []
        for track in tracks {
            guard (track["@attr"] as? [String: Any])?["nowplaying"] as? String == "true",
                  let title = track["name"] as? String, !title.isEmpty else { continue }
            let artist = (track["artist"] as? [String: Any])?["#text"] as? String ?? ""
            return Song(title: title, artist: artist)
        }
        return nil
    }
}

/// Spotify sign-in with PKCE, so there is no client secret in the app.
@MainActor
final class Spotify: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    nonisolated static let redirectURI = "backpackhud-login://callback"
    private static let scopes = "user-read-currently-playing user-read-playback-state"

    @Published private(set) var signedIn: Bool

    private var access: (token: String, expires: Date)?
    private var refresh: String?
    private var session: ASWebAuthenticationSession?

    override init() {
        refresh = Keychain.read("spotifyRefresh")
        signedIn = refresh != nil
        super.init()
    }

    func signIn(clientID: String) async throws {
        let verifier = Self.randomText(48)
        let state = Self.randomText(16)
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        var url = URLComponents(string: "https://accounts.spotify.com/authorize")!
        url.queryItems = [
            .init(name: "response_type", value: "code"),
            .init(name: "client_id", value: clientID),
            .init(name: "scope", value: Self.scopes),
            .init(name: "redirect_uri", value: Self.redirectURI),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: challenge),
            .init(name: "state", value: state),
        ]
        let callback = try await authenticate(url.url!)
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if let error = value("error") {
            throw SongError(message: error == "access_denied" ? "Spotify sign-in was cancelled." : error)
        }
        guard value("state") == state, let code = value("code") else {
            throw SongError(message: "Spotify sign-in did not match. Try again.")
        }
        try await requestToken([
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": Self.redirectURI,
            "client_id": clientID,
            "code_verifier": verifier,
        ])
    }

    func signOut() {
        access = nil
        refresh = nil
        Keychain.write("spotifyRefresh", nil)
        signedIn = false
    }

    /// The phone app often answers "nothing playing" on the first address
    /// while a song is on. The other two are the backups.
    func nowPlaying(clientID: String) async throws -> SongAnswer {
        for path in ["currently-playing?additional_types=track,episode",
                     "?additional_types=track,episode",
                     "queue"] {
            let separator = path.hasPrefix("?") ? "" : "/"
            let url = URL(string: "https://api.spotify.com/v1/me/player\(separator)\(path)")!
            var request = URLRequest(url: url, timeoutInterval: 10)
            request.setValue("Bearer " + (try await accessToken(clientID)), forHTTPHeaderField: "Authorization")
            let (http, body) = try await getJSON(request)
            switch http.statusCode {
            case 200:
                if let song = Self.song(from: body) { return .song(song) }
            case 204:
                continue
            case 401:
                access = nil // The next check gets a new token.
                return .wait(1)
            case 429:
                return .wait(Double(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 30)
            default:
                let message = (body["error"] as? [String: Any])?["message"] as? String
                throw SongError(message: message ?? "Spotify returned \(http.statusCode).")
            }
        }
        return .nothing
    }

    nonisolated static func song(from body: [String: Any]) -> Song? {
        guard let item = (body["item"] ?? body["currently_playing"]) as? [String: Any],
              let title = item["name"] as? String, !title.isEmpty else { return nil }
        let artists = (item["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        let show = (item["show"] as? [String: Any])?["name"] as? String
        return Song(title: title, artist: artists.isEmpty ? (show ?? "") : artists.joined(separator: ", "))
    }

    private func accessToken(_ clientID: String) async throws -> String {
        if let access, access.expires > Date().addingTimeInterval(60) { return access.token }
        guard let refresh else { throw SongError(message: "Sign in to Spotify again.") }
        return try await requestToken([
            "grant_type": "refresh_token",
            "refresh_token": refresh,
            "client_id": clientID,
        ])
    }

    @discardableResult
    private func requestToken(_ fields: [String: String]) async throws -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(fields.map { key, value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }.joined(separator: "&").utf8)
        let (http, body) = try await getJSON(request)
        guard http.statusCode == 200, let token = body["access_token"] as? String else {
            if body["error"] as? String == "invalid_grant" {
                signOut()
                throw SongError(message: "Spotify signed this app out. Sign in again.")
            }
            throw SongError(message: body["error_description"] as? String ?? "Spotify sign-in failed.")
        }
        access = (token, Date().addingTimeInterval(body["expires_in"] as? Double ?? 3600))
        if let next = body["refresh_token"] as? String {
            refresh = next
            Keychain.write("spotifyRefresh", next)
        }
        signedIn = true
        return token
    }

    private func authenticate(_ url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "backpackhud-login") { url, error in
                if let url {
                    continuation.resume(returning: url)
                } else {
                    let cancelled = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
                    continuation.resume(throwing: SongError(message: cancelled
                        ? "Spotify sign-in was cancelled."
                        : error?.localizedDescription ?? "Spotify sign-in failed."))
                }
            }
            session.presentationContextProvider = self
            self.session = session
            if !session.start() {
                // The completion handler is not called when start fails.
                continuation.resume(throwing: SongError(message: "Could not open the Spotify sign-in page."))
            }
        }
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes
                .compactMap { ($0 as? UIWindowScene)?.keyWindow }
                .first ?? ASPresentationAnchor()
        }
    }

    private static func randomText(_ count: Int) -> String {
        base64URL(Data((0..<count).map { _ in UInt8.random(in: 0...255) }))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

enum Keychain {
    private static func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "BackpackHUD",
         kSecAttrAccount as String: name]
    }

    static func read(_ name: String) -> String? {
        var query = query(name)
        query[kSecReturnData as String] = true
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ name: String, _ value: String?) {
        SecItemDelete(query(name) as CFDictionary)
        guard let value else { return }
        var item = query(name)
        item[kSecValueData as String] = Data(value.utf8)
        // Readable while the phone is locked, which is when a ride needs it.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
    }
}
