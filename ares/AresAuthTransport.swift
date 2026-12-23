// SPDX-License-Identifier: GPL-3.0-or-later
// ARES: direct Valve authentication transport; no project-owned credential relay.
import Foundation

private final class AresNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum AresAuthTransport {
    static func request(_ method: String, body: Data, verb: String) async throws -> (Data, HTTPURLResponse) {
        let methods: [String: String] = [
            "GetPasswordRSAPublicKey": "GET",
            "BeginAuthSessionViaCredentials": "POST",
            "UpdateAuthSessionWithSteamGuardCode": "POST",
            "BeginAuthSessionViaQR": "POST",
            "PollAuthSessionStatus": "POST"
        ]
        guard methods[method] == verb, body.count <= 262_144 else {
            throw SteamError.authenticationFailed("Authentication request rejected by ARES.")
        }
        var address = URLComponents()
        address.scheme = "https"
        address.host = "api.steampowered.com"
        address.path = "/IAuthenticationService/\(method)/v1/"
        let encoded = body.base64EncodedString().addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        if verb == "GET" { address.percentEncodedQuery = "input_protobuf_encoded=" + encoded }
        guard let url = address.url else { throw SteamError.authenticationFailed("Invalid Steam endpoint.") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = verb
        if verb == "POST" {
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(("input_protobuf_encoded=" + encoded).utf8)
        }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        let session = URLSession(configuration: config, delegate: AresNoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse,
              let final = http.url, final.scheme == "https", final.host == "api.steampowered.com",
              final.path == url.path, final.port == nil,
              final.user == nil, final.password == nil, data.count <= 1_048_576 else {
            throw SteamError.authenticationFailed("Unexpected authentication response.")
        }
        return (data, http)
    }

    static func validateChallenge(_ raw: String) -> Bool {
        guard let parts = URLComponents(string: raw), parts.scheme == "https",
              parts.host == "s.team", parts.port == nil, parts.user == nil, parts.password == nil,
              parts.path.hasPrefix("/q/"), parts.path.count > 3 else { return false }
        return true
    }
}
