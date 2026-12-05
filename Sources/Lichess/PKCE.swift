import CryptoKit
import Foundation

enum Form {
    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    static func escape(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }

    static func encode(_ fields: [(String, String)]) -> Data {
        Data(fields.map { "\(escape($0.0))=\(escape($0.1))" }.joined(separator: "&").utf8)
    }
}

public enum PKCE {
    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")

    /// 64 characters, one per byte, so 64 random bytes are needed. Fewer are cycled. A 64 letter alphabet keeps the mapping unbiased.
    public static func verifier(randomBytes: [UInt8]) -> String {
        guard !randomBytes.isEmpty else { return "" }
        return String((0..<64).map { alphabet[Int(randomBytes[$0 % randomBytes.count]) & 63] })
    }

    public static func randomVerifier() -> String {
        verifier(randomBytes: (0..<64).map { _ in UInt8.random(in: 0...255) })
    }

    public static func randomState() -> String {
        verifier(randomBytes: (0..<64).map { _ in UInt8.random(in: 0...255) })
    }

    /// BASE64URL(SHA256(verifier)) with no padding, as RFC 7636 section 4.2 has it.
    public static func challenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8)))
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// `signup` asks Lichess to show its sign-up form to a browser with no Lichess session, carrying this page through
    /// the confirmation email. A browser already signed in goes straight to the approval.
    public static func authorizeURL(config: LichessConfig, challenge: String, state: String, signup: Bool = false) -> URL {
        var parts = URLComponents(url: config.baseURL.appendingPathComponent("oauth"), resolvingAgainstBaseURL: false)!
        parts.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: config.clientID),
            URLQueryItem(name: "redirect_uri", value: config.redirectURI),
            URLQueryItem(name: "scope", value: config.scope),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
        ] + (signup ? [URLQueryItem(name: "signup", value: "true")] : [])
        return parts.url!
    }

    public static func tokenRequest(config: LichessConfig, code: String, verifier: String) -> URLRequest {
        var request = URLRequest(url: config.baseURL.appendingPathComponent("api/token"))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(config.userAgent(username: nil), forHTTPHeaderField: "User-Agent")
        request.httpBody = Form.encode([
            ("grant_type", "authorization_code"),
            ("code", code),
            ("code_verifier", verifier),
            ("redirect_uri", config.redirectURI),
            ("client_id", config.clientID),
        ])
        return request
    }
}

/// The token endpoint's answer. Every way of printing it hides the token.
public struct TokenResponse: Decodable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var accessToken: String
    public var expiresIn: Int?

    public var description: String { "TokenResponse(redacted)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case expiresIn = "expires_in"
    }
}
