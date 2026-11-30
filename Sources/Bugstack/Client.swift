// SPDX-License-Identifier: Apache-2.0
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Builds payloads and sends them, in order, on one serial queue. Never throws into
/// the application: every failure is dropped (and logged when `debug` is on).
final class Client: @unchecked Sendable {
    static let maxMessage = 16_000
    static let maxStack = 128_000
    private static let maxAttempts = 3

    let apiKey: String?
    let endpoint: String
    let environmentName: String
    let release: String?
    let enabled: Bool
    private let options: BugstackOptions
    private let transport: any BugstackTransport
    private let queue = DispatchQueue(label: "ai.bugstack.transport")
    private let state = NSLock()
    private var pending = 0
    private var lastSent: [String: Date] = [:]

    init(options: BugstackOptions, environment env: [String: String]) {
        func present(_ v: String?) -> String? {
            guard let v = v?.trimmingCharacters(in: .whitespaces), !v.isEmpty else { return nil }
            return v
        }
        apiKey = present(options.apiKey) ?? present(env["BUGSTACK_API_KEY"])
        endpoint = present(options.endpoint) ?? present(env["BUGSTACK_ENDPOINT"]) ?? BugstackOptions.defaultEndpoint
        environmentName = present(options.environment) ?? present(env["BUGSTACK_ENVIRONMENT"]) ?? "production"
        release = present(options.release) ?? present(env["BUGSTACK_RELEASE"])
        enabled = options.enabled && apiKey != nil
        self.options = options
        transport = options.transport ?? URLSessionTransport(endpoint: endpoint, apiKey: apiKey ?? "", timeout: options.timeout)
    }

    /// Queue one event. True when queued; false when disabled, dropped or deduplicated.
    func capture(_ input: BugstackEvent) -> Bool {
        guard enabled else { return false }
        var event = input
        let now = Date()
        state.lock()
        if let at = lastSent[event.dedupKey], now.timeIntervalSince(at) < options.dedupWindow {
            state.unlock()
            log("dropped a repeat of \(event.errorType) inside the dedup window")
            return false
        }
        if pending >= options.maxQueue {
            state.unlock()
            log("queue full (\(options.maxQueue)); dropped \(event.errorType)")
            return false
        }
        if lastSent.count > 1_000 { lastSent.removeAll() }
        lastSent[event.dedupKey] = now
        state.unlock()

        if let release { event.metadata["release"] = release }
        if let hook = options.beforeSend {
            guard let edited = hook(event) else {
                log("beforeSend dropped \(event.errorType)")
                return false
            }
            event = edited
        }
        guard let body = try? JSONSerialization.data(withJSONObject: payload(event), options: [.sortedKeys]) else {
            log("could not encode \(event.errorType)")
            return false
        }
        state.lock()
        pending += 1
        state.unlock()
        queue.async { [self] in
            send(body)
            state.lock()
            pending -= 1
            state.unlock()
        }
        return true
    }

    func flush(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            state.lock()
            let left = pending
            state.unlock()
            if left == 0 { return true }
            if Date() >= deadline { return false }
            Thread.sleep(forTimeInterval: 0.01)
        }
    }

    func payload(_ event: BugstackEvent) -> [String: Any] {
        let error: [String: Any] = [
            "message": cap(event.message, Self.maxMessage),
            "name": event.errorType,
            "errorType": event.errorType,
            // No `file` / `function`: ingest turns them into one line-less frame.
            "stackTrace": cap(event.stackTrace, Self.maxStack),
        ]
        var body: [String: Any] = [
            "apiKey": apiKey ?? NSNull(),
            "error": error,
            "environment": [
                "language": "swift",
                "languageVersion": "",
                "framework": options.framework,
                "frameworkVersion": "",
                "os": ProcessInfo.processInfo.operatingSystemVersionString,
                "sdkVersion": Bugstack.version,
                "environment": environmentName,
            ],
            "timestamp": ISO8601DateFormatter().string(from: Date()),
        ]
        if let r = event.request {
            var request: [String: Any] = [:]
            if let route = r.route { request["route"] = route }
            if let method = r.method { request["method"] = method }
            if let status = r.status { request["statusCode"] = status }
            body["request"] = request
        }
        if !event.metadata.isEmpty { body["metadata"] = event.metadata }
        return body
    }

    private func send(_ body: Data) {
        var backoff: TimeInterval = 0.5
        for attempt in 1...Self.maxAttempts {
            do {
                let status = try transport.send(body)
                if (200..<300).contains(status) {
                    log("sent (\(status))")
                    return
                }
                if status != 429 && status < 500 {
                    // A 4xx is the server refusing this event (a bad key, a bad payload): retrying cannot help.
                    log("refused (\(status)); not retried")
                    return
                }
                log("attempt \(attempt) answered \(status)")
            } catch {
                log("attempt \(attempt) failed: \(error)")
            }
            if attempt < Self.maxAttempts {
                Thread.sleep(forTimeInterval: backoff)
                backoff *= 2
            }
        }
    }

    private func cap(_ s: String, _ max: Int) -> String {
        s.utf8.count <= max ? s : String(s.prefix(max))
    }

    private func log(_ message: String) {
        if options.debug { FileHandle.standardError.write(Data("[bugstack] \(message)\n".utf8)) }
    }
}

/// POSTs a payload with URLSession, blocking the transport queue until it answers.
struct URLSessionTransport: BugstackTransport {
    let endpoint: String
    let apiKey: String
    let timeout: TimeInterval

    func send(_ json: Data) throws -> Int {
        guard let url = URL(string: endpoint) else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.httpBody = json
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "X-BugStack-API-Key")
        request.setValue(Bugstack.version, forHTTPHeaderField: "X-BugStack-SDK-Version")
        request.setValue("bugstack-swift/\(Bugstack.version)", forHTTPHeaderField: "User-Agent")
        let done = DispatchSemaphore(value: 0)
        let box = ResultBox()
        URLSession.shared.dataTask(with: request) { _, response, error in
            box.set(status: (response as? HTTPURLResponse)?.statusCode, error: error)
            done.signal()
        }.resume()
        done.wait()
        if let error = box.error { throw error }
        return box.status ?? 0
    }
}

private final class ResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _status: Int?
    private var _error: (any Error)?

    func set(status: Int?, error: (any Error)?) {
        lock.lock()
        _status = status
        _error = error
        lock.unlock()
    }

    var status: Int? { lock.lock(); defer { lock.unlock() }; return _status }
    var error: (any Error)? { lock.lock(); defer { lock.unlock() }; return _error }
}
