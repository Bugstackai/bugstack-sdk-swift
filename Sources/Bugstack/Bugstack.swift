// SPDX-License-Identifier: Apache-2.0
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The request an error happened in. `route` is the route TEMPLATE the framework
/// matched (`/api/orders/:id`), never the URL: Bugstack uses it to find the code that
/// handled the request, and a URL with ids in it would split one bug into many.
public struct RequestInfo: Sendable, Equatable {
    public var route: String?
    public var method: String?
    public var status: Int?

    public init(route: String?, method: String?, status: Int? = nil) {
        self.route = route
        self.method = method
        self.status = status
    }
}

/// One error as it will be sent. `beforeSend` may change `message` or `metadata`, or
/// return nil to drop it.
public struct BugstackEvent: Sendable {
    /// The error's type, e.g. `App.ImportError`.
    public var errorType: String
    public var message: String
    /// What Bugstack reads to find the code. A Swift error carries no stack, so this
    /// is its type and description; a thrown error is found by its route.
    public var stackTrace: String
    public var request: RequestInfo?
    public var metadata: [String: String] = [:]
    var dedupKey: String

    /// An error you describe yourself: its kind and message.
    public init(kind: String, message: String) {
        let message = message.isEmpty ? kind : message
        self.errorType = kind
        self.message = message
        self.stackTrace = "\(kind): \(message)"
        self.dedupKey = "\(kind)|\(message)"
    }

    /// A thrown error: its type and its description.
    public init(error: any Error) {
        let type = String(reflecting: Swift.type(of: error))
        self.init(kind: type, message: Self.describe(error))
    }

    static func describe(_ error: any Error) -> String {
        if let localized = error as? LocalizedError, let text = localized.errorDescription, !text.isEmpty {
            return text
        }
        return String(describing: error)
    }
}

/// Sends one JSON payload and answers the HTTP status. The SDK's own posts with
/// URLSession; a test can pass its own as `BugstackOptions.transport`.
public protocol BugstackTransport: Sendable {
    func send(_ json: Data) throws -> Int
}

/// How the SDK reports. Every field has a default, and the key, endpoint, environment
/// and release are read from `BUGSTACK_API_KEY`, `BUGSTACK_ENDPOINT`,
/// `BUGSTACK_ENVIRONMENT` and `BUGSTACK_RELEASE` when left nil.
public struct BugstackOptions: Sendable {
    public static let defaultEndpoint = "https://dashboard.bugstack.ai/api/ingest/sdk"

    /// The project's API key from the Bugstack dashboard. Without one nothing is sent.
    public var apiKey: String?
    public var endpoint: String?
    public var environment: String?
    /// The deployed version, e.g. a git SHA.
    public var release: String?
    public var enabled = true
    /// Log what is sent, and why anything is dropped, to stderr.
    public var debug = false
    public var timeout: TimeInterval = 5
    /// Events waiting to send; past this, new events are dropped rather than held.
    public var maxQueue = 100
    /// The same error (type and message) is sent once per window, in seconds.
    public var dedupWindow: TimeInterval = 60
    /// Change an event before it is sent, or return nil to drop it.
    public var beforeSend: (@Sendable (BugstackEvent) -> BugstackEvent?)?
    /// Replace the HTTP transport, for tests.
    public var transport: (any BugstackTransport)?
    /// Set by an integration (e.g. BugstackVapor); applications rarely need it.
    public var framework = ""

    public init() {}
}

/// The SDK's entry point.
///
///     Bugstack.start(BugstackOptions())   // key from BUGSTACK_API_KEY
///     do { try importOrders() } catch { Bugstack.capture(error); throw error }
///
/// Every function is safe to call before `start` or without an API key: it does nothing.
public enum Bugstack {
    public static let version = "1.0.0"

    private static let lock = NSLock()
    nonisolated(unsafe) private static var client: Client?

    /// Start reporting. Calling it again replaces the earlier settings.
    public static func start(_ options: BugstackOptions = BugstackOptions(), environment: [String: String] = ProcessInfo.processInfo.environment) {
        let next = Client(options: options, environment: environment)
        lock.lock()
        let previous = client
        client = next
        lock.unlock()
        _ = previous?.flush(timeout: 1)
    }

    /// Report an error. True when it was queued.
    @discardableResult
    public static func capture(_ error: any Error, request: RequestInfo? = nil) -> Bool {
        var event = BugstackEvent(error: error)
        event.request = request
        return capture(event)
    }

    /// Report an event you built (see `BugstackEvent(kind:message:)`).
    @discardableResult
    public static func capture(_ event: BugstackEvent) -> Bool {
        current()?.capture(event) ?? false
    }

    /// Wait up to `timeout` seconds for queued events to send. True when nothing is left.
    @discardableResult
    public static func flush(timeout: TimeInterval = 5) -> Bool {
        current()?.flush(timeout: timeout) ?? true
    }

    public static var isEnabled: Bool { current()?.enabled ?? false }

    private static func current() -> Client? {
        lock.lock()
        defer { lock.unlock() }
        return client
    }
}
