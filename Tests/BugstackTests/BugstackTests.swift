import Foundation
import XCTest
@testable import Bugstack

final class Recording: BugstackTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _sent: [[String: Any]] = []
    private var statuses: [Int]
    private var calls = 0

    init(_ statuses: [Int] = [202]) { self.statuses = statuses }

    func send(_ json: Data) throws -> Int {
        lock.lock()
        defer { lock.unlock() }
        _sent.append((try? JSONSerialization.jsonObject(with: json)) as? [String: Any] ?? [:])
        let status = statuses[min(calls, statuses.count - 1)]
        calls += 1
        return status
    }

    var sent: [[String: Any]] { lock.lock(); defer { lock.unlock() }; return _sent }
}

enum ImportError: Error, LocalizedError {
    case badQuantity(String)
    var errorDescription: String? {
        switch self { case .badQuantity(let raw): return "quantity \"\(raw)\" is not a whole number" }
    }
}

struct Opaque: Error {}

final class BugstackTests: XCTestCase {
    private func client(_ t: Recording, _ tweak: (inout BugstackOptions) -> Void = { _ in }) -> Client {
        var o = BugstackOptions()
        o.apiKey = "bsk_test"
        o.transport = t
        tweak(&o)
        return Client(options: o, environment: [:])
    }

    func testSendsTheErrorInTheIngestShape() throws {
        let t = Recording()
        let c = client(t) { $0.environment = "staging"; $0.release = "abc123" }
        var event = BugstackEvent(error: ImportError.badQuantity(" 3"))
        event.request = RequestInfo(route: "/api/orders/:id", method: "GET", status: 500)
        XCTAssertTrue(c.capture(event))
        XCTAssertTrue(c.flush(timeout: 2))
        let p = try XCTUnwrap(t.sent.first)
        let error = try XCTUnwrap(p["error"] as? [String: Any])
        XCTAssertEqual(error["name"] as? String, "BugstackTests.ImportError")
        XCTAssertEqual(error["message"] as? String, "quantity \" 3\" is not a whole number")
        XCTAssertEqual(error["stackTrace"] as? String, "BugstackTests.ImportError: quantity \" 3\" is not a whole number")
        XCTAssertNil(error["file"])
        XCTAssertNil(error["function"])
        let env = try XCTUnwrap(p["environment"] as? [String: Any])
        XCTAssertEqual(env["language"] as? String, "swift")
        XCTAssertEqual(env["environment"] as? String, "staging")
        let request = try XCTUnwrap(p["request"] as? [String: Any])
        XCTAssertEqual(request["route"] as? String, "/api/orders/:id")
        XCTAssertEqual(request["statusCode"] as? Int, 500)
        XCTAssertEqual((p["metadata"] as? [String: String])?["release"], "abc123")
    }

    func testAnErrorWithNoDescriptionIsNamedByItsType() {
        let event = BugstackEvent(error: Opaque())
        XCTAssertEqual(event.errorType, "BugstackTests.Opaque")
        XCTAssertFalse(event.message.isEmpty)
        XCTAssertEqual(BugstackEvent(kind: "Timeout", message: "").message, "Timeout")
    }

    func testDoesNothingWithoutAnApiKey() {
        let t = Recording()
        var o = BugstackOptions()
        o.transport = t
        let c = Client(options: o, environment: [:])
        XCTAssertFalse(c.enabled)
        XCTAssertFalse(c.capture(BugstackEvent(kind: "E", message: "m")))
        XCTAssertTrue(t.sent.isEmpty)
    }

    func testReadsTheKeyAndSettingsFromTheEnvironment() {
        let c = Client(options: BugstackOptions(), environment: [
            "BUGSTACK_API_KEY": "bsk_env", "BUGSTACK_ENVIRONMENT": "dev", "BUGSTACK_RELEASE": "r1", "BUGSTACK_ENDPOINT": "http://localhost:9/x",
        ])
        XCTAssertTrue(c.enabled)
        XCTAssertEqual(c.apiKey, "bsk_env")
        XCTAssertEqual(c.environmentName, "dev")
        XCTAssertEqual(c.release, "r1")
        XCTAssertEqual(c.endpoint, "http://localhost:9/x")
    }

    func testSendsARepeatOnceInsideTheDedupWindow() {
        let t = Recording()
        let c = client(t)
        XCTAssertTrue(c.capture(BugstackEvent(kind: "E", message: "same")))
        XCTAssertFalse(c.capture(BugstackEvent(kind: "E", message: "same")))
        c.flush(timeout: 2)
        XCTAssertEqual(t.sent.count, 1)
    }

    func testBeforeSendCanEditOrDrop() {
        let t = Recording()
        let c = client(t) {
            $0.beforeSend = { e in
                if e.message.contains("drop") { return nil }
                var e = e
                e.message = "scrubbed"
                e.metadata["tenant"] = "t-1"
                return e
            }
        }
        XCTAssertFalse(c.capture(BugstackEvent(kind: "E", message: "please drop me")))
        XCTAssertTrue(c.capture(BugstackEvent(kind: "E", message: "card 4111")))
        c.flush(timeout: 2)
        XCTAssertEqual(t.sent.count, 1)
        XCTAssertEqual((t.sent[0]["error"] as? [String: Any])?["message"] as? String, "scrubbed")
        XCTAssertEqual((t.sent[0]["metadata"] as? [String: String])?["tenant"], "t-1")
    }

    func testRetriesAServerErrorAndGivesUpOnARefusal() {
        let retry = Recording([503, 202])
        let c = client(retry)
        c.capture(BugstackEvent(kind: "E", message: "retry"))
        XCTAssertTrue(c.flush(timeout: 5))
        XCTAssertEqual(retry.sent.count, 2)
        let refused = Recording([401])
        let r = client(refused)
        r.capture(BugstackEvent(kind: "E", message: "refused"))
        XCTAssertTrue(r.flush(timeout: 5))
        XCTAssertEqual(refused.sent.count, 1)
    }

    func testTheFacadeIsSafeBeforeStart() {
        XCTAssertTrue(Bugstack.flush(timeout: 0.1))
    }
}
