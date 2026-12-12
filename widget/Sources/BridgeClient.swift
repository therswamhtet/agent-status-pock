import Foundation
import AppKit

final class BridgeClient {

    struct AgentInfo: Codable {
        let agent: String
        let name: String
        let symbol: String
        let color: String
        let status: String
        let label: String
        let tool: String?
        let detail: String?
        let lastActive: Double
    }

    struct BridgeState: Codable {
        let agents: [AgentInfo]
    }

    private let baseURL: URL
    private let session: URLSession

    init() {
        let port = UInt16(ProcessInfo.processInfo.environment["AGENTBRIDGE_PORT"] ?? "3939") ?? 3939
        baseURL = URL(string: "http://127.0.0.1:\(port)")!
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2.0
        config.timeoutIntervalForResource = 3.0
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.connectionProxyDictionary = [:]
        session = URLSession(configuration: config, delegate: LocalOnlyDelegate(), delegateQueue: nil)
    }

    func fetchState(completion: @escaping (BridgeState?) -> Void) {
        let url = baseURL.appendingPathComponent("/v1/state")
        var request = URLRequest(url: url)
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".agentbridge/token")
        guard let token = try? String(contentsOf: file, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines), token.count == 64 else {
            completion(nil)
            return
        }
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.httpMethod = "GET"
        request.timeoutInterval = 2.0
        session.dataTask(with: request) { data, response, error in
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let data = data else {
                completion(nil)
                return
            }
            let state = try? JSONDecoder().decode(BridgeState.self, from: data)
            completion(state)
        }.resume()
    }
}

// MARK: - Shared preferences

enum AgentPrefs {
    static let suiteName = "com.touchbar.agentstatus"
    static let changedNotification = Notification.Name("AgentTouchBarPreferencesChanged")

    static var defaults: UserDefaults {
        return UserDefaults(suiteName: suiteName) ?? .standard
    }

    static var widgetEnabled: Bool {
        if defaults.object(forKey: "widgetEnabled") == nil { return true }
        return defaults.bool(forKey: "widgetEnabled")
    }

    static func isAgentEnabled(_ id: String) -> Bool {
        let dict = defaults.dictionary(forKey: "enabledAgents")
        if let dict = dict, let enabled = dict[id] as? Bool {
            return enabled
        }
        return true
    }

    static var shimmerEnabled: Bool {
        if defaults.object(forKey: "shimmerEnabled") == nil { return true }
        return defaults.bool(forKey: "shimmerEnabled")
    }

    /// always: full ready state, compact: 36pt logo while idle,
    /// active: near-hidden 18pt anchor while idle (keeps Pock expandable).
    static var visibilityMode: String {
        if let mode = defaults.string(forKey: "visibilityMode") { return mode }
        // Migrate the previous boolean preference.
        return showOnlyWhileActive ? "compact" : "always"
    }

    static var hasEnabledAgents: Bool {
        return ["claude", "codex", "opencode"].contains { isAgentEnabled($0) }
    }

    static var showOnlyWhileActive: Bool {
        if defaults.object(forKey: "showOnlyWhileActive") == nil { return false }
        return defaults.bool(forKey: "showOnlyWhileActive")
    }

    /// `hidden` returns the Touch Bar space to neighboring items; `icon`
    /// keeps a compact 36pt neutral indicator while agents are idle.
    static var idlePresentation: String {
        return defaults.string(forKey: "idlePresentation") ?? "hidden"
    }
}

// MARK: - Color helper

extension NSColor {
    convenience init?(hex: String) {
        var hex = hex.trimmingCharacters(in: .whitespaces)
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard hex.count == 6, let value = UInt64(hex, radix: 16) else { return nil }
        self.init(
            red: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }
}


private final class LocalOnlyDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
