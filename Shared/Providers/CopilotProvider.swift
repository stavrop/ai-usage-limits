import Foundation

/// GitHub Copilot.
///
/// Sign-in is GitHub's OAuth device flow (RFC 8628) with the public client id the
/// Copilot editor plugins use (copilot.vim, the JetBrains and Xcode plugins): the
/// app shows a short code, the user enters it at github.com/login/device and
/// approves "GitHub Copilot Plugin", and the app polls until a token is issued.
/// That client is a GitHub App, so the token carries no OAuth scopes — it can
/// only do what the Copilot plugin itself can.
///
/// Usage comes from `api.github.com/copilot_internal/user`, the undocumented
/// endpoint the editor extensions read their quota from. Each entry under
/// `quota_snapshots` (premium_interactions, chat, completions) carries an
/// `entitlement`, `remaining`, `percent_remaining` and an `unlimited` flag.
/// Verified live against a Copilot Free account on 2026-11-30.
struct CopilotProvider: UsageProvider {
    let id: ProviderID = .copilot

    static let clientID = "Iv1.b507a08c87ecfe98"   // public GitHub Copilot plugin client
    static let deviceCodeURL = "https://github.com/login/device/code"
    static let tokenURL = "https://github.com/login/oauth/access_token"
    static let usageURL = "https://api.github.com/copilot_internal/user"

    var auth: AuthKind {
        .deviceCode(DeviceCodeConfig(
            verificationURL: "https://github.com/login/device",
            timeout: 900))
    }

    // MARK: Login

    struct PendingLogin: Sendable {
        let deviceCode: String
        let userCode: String
        let verificationURL: URL
        let interval: TimeInterval
        let expiresAt: Date
    }

    /// Asks GitHub for a device code and the short user code to show.
    func beginLogin() async throws -> PendingLogin {
        let obj = try await postForm(Self.deviceCodeURL, [
            "client_id": Self.clientID,
            "scope": "read:user",
        ])
        guard let device = obj["device_code"] as? String,
              let user = obj["user_code"] as? String else {
            throw ProviderError.badResponse("GitHub didn't return a sign-in code.")
        }
        let uri = (obj["verification_uri"] as? String).flatMap(URL.init(string:))
            ?? URL(string: "https://github.com/login/device")!
        let interval = (obj["interval"] as? NSNumber)?.doubleValue ?? 5
        let expires = (obj["expires_in"] as? NSNumber)?.doubleValue ?? 900
        return PendingLogin(deviceCode: device, userCode: user, verificationURL: uri,
                            interval: max(interval, 5),
                            expiresAt: Date().addingTimeInterval(expires))
    }

    /// Polls until the user approves, then stores the token and reads the
    /// account name for Settings.
    func completeLogin(_ pending: PendingLogin) async throws {
        var interval = pending.interval
        while Date() < pending.expiresAt {
            try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            let obj = try await postForm(Self.tokenURL, [
                "client_id": Self.clientID,
                "device_code": pending.deviceCode,
                "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
            ])
            if let token = obj["access_token"] as? String, !token.isEmpty {
                CredentialStore.save(Credential(apiKey: token), for: id)
                return
            }
            switch obj["error"] as? String {
            case "authorization_pending":
                continue
            case "slow_down":
                // RFC 8628: add 5 seconds, or use the interval GitHub names.
                interval = (obj["interval"] as? NSNumber)?.doubleValue ?? interval + 5
            case "expired_token":
                throw ProviderError.badResponse("The code expired. Try connecting again.")
            case "access_denied":
                throw CancellationError()
            default:
                let detail = (obj["error_description"] as? String)
                    ?? (obj["error"] as? String) ?? "unknown error"
                throw ProviderError.badResponse("GitHub sign-in failed: \(detail)")
            }
        }
        throw ProviderError.badResponse("The code expired. Try connecting again.")
    }

    /// GitHub's device-flow endpoints take a form body and answer JSON when asked,
    /// including for "still waiting" (HTTP 200 with an `error` field).
    private func postForm(_ url: String, _ fields: [String: String]) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: url)!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(Config.userAgent, forHTTPHeaderField: "User-Agent")
        var form = URLComponents()
        form.queryItems = fields.sorted { $0.key < $1.key }
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        req.httpBody = Data((form.percentEncodedQuery ?? "").utf8)
        return try await JSONFetch.object(req)
    }

    // MARK: Usage

    func fetchUsage(allowRefresh: Bool) async throws -> ProviderUsage {
        guard let token = CredentialStore.load(id)?.apiKey, !token.isEmpty else {
            throw ProviderError.notConnected
        }
        var req = URLRequest(url: URL(string: Self.usageURL)!)
        req.setValue("token \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(Config.userAgent, forHTTPHeaderField: "User-Agent")

        let data: Data, resp: URLResponse
        do {
            (data, resp) = try await URLSession.shared.data(for: req)
        } catch {
            throw ProviderError.network(error.localizedDescription)
        }
        guard let http = resp as? HTTPURLResponse else {
            throw ProviderError.badResponse("Unexpected response")
        }
        // GitHub answers a primary rate limit with 403 and remaining = 0, and a
        // signed-in account without Copilot with 403/404. Keep them apart: only
        // 401 means the token itself is bad.
        let outOfRequests = http.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0"
        switch http.statusCode {
        case 200...299:
            break
        case 401:
            throw ProviderError.unauthorized
        case 429, 403 where outOfRequests:
            let retry = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
                ?? http.value(forHTTPHeaderField: "x-ratelimit-reset")
                    .flatMap(TimeInterval.init).map { max(0, $0 - Date().timeIntervalSince1970) }
            throw ProviderError.rateLimited(retryAfter: retry)
        case 403, 404:
            throw ProviderError.badResponse("Copilot isn't enabled on this GitHub account.")
        default:
            throw ProviderError.badResponse("HTTP \(http.statusCode)")
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ProviderError.badResponse("Unexpected response from GitHub")
        }

        let usage = Self.parse(obj, fetchedAt: Date())
        // Remember who this is, for Settings, alongside the token.
        if var credential = CredentialStore.load(id), credential.accountLabel != usage.accountLabel {
            credential.accountLabel = usage.accountLabel
            CredentialStore.save(credential, for: id)
        }
        UsageCache.save(usage)
        return usage
    }

    /// Turns the response into bars: one per metered quota, in a fixed order,
    /// skipping unlimited ones and ones the plan doesn't include.
    static func parse(_ obj: [String: Any], fetchedAt: Date) -> ProviderUsage {
        let reset = resetDate(obj)
        var buckets: [Bucket] = []
        var overage: [String] = []

        if let snaps = obj["quota_snapshots"] as? [String: Any] {
            let known = ["premium_interactions", "chat", "completions"]
            let ids = known.filter { snaps[$0] != nil }
                + snaps.keys.filter { !known.contains($0) }.sorted()
            for key in ids {
                guard let q = snaps[key] as? [String: Any] else { continue }
                if (q["unlimited"] as? Bool) == true { continue }
                guard let ent = (q["entitlement"] as? NSNumber)?.doubleValue, ent > 0 else { continue }
                let remaining = (q["remaining"] as? NSNumber)?.doubleValue
                    ?? (q["quota_remaining"] as? NSNumber)?.doubleValue ?? ent
                let left = (q["percent_remaining"] as? NSNumber)?.doubleValue
                    ?? remaining / ent * 100
                let used = max(0, ent - remaining)
                var bucketReset = reset
                if let at = (q["quota_reset_at"] as? NSNumber)?.doubleValue, at > 0 {
                    bucketReset = Date(timeIntervalSince1970: at)
                }
                buckets.append(Bucket(id: key, label: label(key),
                                      subtitle: "\(count(used)) of \(count(ent)) this month",
                                      percent: min(max(100 - left, 0), 100),
                                      resetsAt: bucketReset))
                if let o = (q["overage_count"] as? NSNumber)?.doubleValue, o > 0 {
                    overage.append("\(count(o)) \(label(key).lowercased())")
                }
            }
        } else if let monthly = obj["monthly_quotas"] as? [String: Any],
                  let leftCounts = obj["limited_user_quotas"] as? [String: Any] {
            // Older Copilot Free shape: totals and remaining counts only.
            for key in ["chat", "completions"] {
                guard let ent = (monthly[key] as? NSNumber)?.doubleValue, ent > 0 else { continue }
                let remaining = (leftCounts[key] as? NSNumber)?.doubleValue ?? ent
                let used = max(0, ent - remaining)
                buckets.append(Bucket(id: key, label: label(key),
                                      subtitle: "\(count(used)) of \(count(ent)) this month",
                                      percent: min(used / ent * 100, 100), resetsAt: reset))
            }
        }

        var note: String?
        if !overage.isEmpty {
            note = "Overage: \(overage.joined(separator: ", "))"
        } else if buckets.isEmpty {
            note = "Nothing metered on this plan — no limits to show"
        }

        let login = obj["login"] as? String
        let plan = (obj["copilot_plan"] as? String) ?? (obj["access_type_sku"] as? String)
        let account = [login, plan.map { "plan: \($0)" }].compactMap { $0 }
            .joined(separator: " · ")

        return ProviderUsage(
            provider: .copilot,
            buckets: buckets,
            credits: note.map { CreditInfo(used: nil, limit: nil, remaining: nil,
                                           currency: "USD", note: $0) },
            accountLabel: account.isEmpty ? nil : account,
            fetchedAt: fetchedAt)
    }

    private static func label(_ key: String) -> String {
        switch key {
        case "premium_interactions": return "Premium requests"
        case "chat": return "Chat"
        case "completions": return "Completions"
        default: return key.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private static func count(_ n: Double) -> String {
        Int(n.rounded()).formatted()
    }

    /// "2026-12-01T00:00:00.000Z", or the date-only "2026-12-01" (UTC).
    private static func resetDate(_ obj: [String: Any]) -> Date? {
        if let d = JSONFetch.date(obj["quota_reset_date_utc"]) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        for key in ["quota_reset_date", "limited_user_reset_date"] {
            if let s = obj[key] as? String, let d = JSONFetch.date(s) ?? f.date(from: s) { return d }
        }
        return nil
    }
}
