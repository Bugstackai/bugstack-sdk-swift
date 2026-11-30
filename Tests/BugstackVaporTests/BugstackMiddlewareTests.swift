import Bugstack
import BugstackVapor
import Foundation
import XCTVapor

final class Recording: BugstackTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _sent: [[String: Any]] = []

    func send(_ json: Data) throws -> Int {
        lock.lock()
        defer { lock.unlock() }
        _sent.append((try? JSONSerialization.jsonObject(with: json)) as? [String: Any] ?? [:])
        return 202
    }

    var sent: [[String: Any]] { lock.lock(); defer { lock.unlock() }; return _sent }
}

enum PricingError: Error {
    case noDiscount(tier: String)
}

final class BugstackMiddlewareTests: XCTestCase {
    func testReportsAFailedRequestWithTheRouteAndNotA4xx() async throws {
        let sent = Recording()
        var options = BugstackOptions.vapor
        options.apiKey = "bsk_test"
        options.transport = sent
        options.dedupWindow = 0
        Bugstack.start(options, environment: [:])

        let app = try await Application.make(.testing)
        app.middleware.use(BugstackMiddleware())
        app.get("api", "v1", "customers", ":id", "quote") { _ -> String in
            throw PricingError.noDiscount(tier: "Gold")
        }
        app.get("api", "v1", "orders", ":id") { _ -> String in
            throw Abort(.notFound, reason: "no such order")
        }

        try await app.test(.GET, "api/v1/customers/C-104/quote") { res async in
            XCTAssertEqual(res.status, .internalServerError)
        }
        try await app.test(.GET, "api/v1/orders/A-17") { res async in
            XCTAssertEqual(res.status, .notFound)
        }
        try await app.test(.GET, "no/such/route") { res async in
            XCTAssertEqual(res.status, .notFound)
        }
        XCTAssertTrue(Bugstack.flush(timeout: 5))
        try await app.asyncShutdown()

        XCTAssertEqual(sent.sent.count, 1)
        let p = try XCTUnwrap(sent.sent.first)
        let error = try XCTUnwrap(p["error"] as? [String: Any])
        XCTAssertEqual(error["name"] as? String, "BugstackVaporTests.PricingError")
        XCTAssertEqual(error["message"] as? String, "noDiscount(tier: \"Gold\")")
        let request = try XCTUnwrap(p["request"] as? [String: Any])
        XCTAssertEqual(request["route"] as? String, "/api/v1/customers/:id/quote")
        XCTAssertEqual(request["method"] as? String, "GET")
        XCTAssertEqual(request["statusCode"] as? Int, 500)
        XCTAssertEqual((p["environment"] as? [String: Any])?["framework"] as? String, "vapor")
        XCTAssertFalse(String(describing: p).contains("C-104"))
    }
}
