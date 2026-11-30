// SPDX-License-Identifier: Apache-2.0
import Bugstack
import Vapor

/// Reports a request that fails with a 5xx, with the route template that matched.
///
///     Bugstack.start(BugstackOptions())
///     app.middleware.use(BugstackMiddleware())
///
/// Vapor's own `ErrorMiddleware` is first in the chain, so this runs inside it: a
/// thrown error passes through here on its way to being answered. An `AbortError`
/// with a status under 500 (a 404, a validation 400) is not a bug report and is not
/// sent. The error is thrown on unchanged.
public struct BugstackMiddleware: AsyncMiddleware {
    public init() {}

    public func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        do {
            let response = try await next.respond(to: request)
            return response
        } catch {
            let status = (error as? any AbortError)?.status.code ?? 500
            if status >= 500 {
                Bugstack.capture(error, request: RequestInfo(route: Self.route(of: request), method: request.method.rawValue, status: Int(status)))
            }
            throw error
        }
    }

    /// The matched route as a template: `/api/orders/:id`.
    static func route(of request: Request) -> String? {
        guard let path = request.route?.path, !path.isEmpty else { return nil }
        return "/" + path.map(\.description).joined(separator: "/")
    }
}

extension BugstackOptions {
    /// Options for a Vapor app: the framework is named on every event.
    public static var vapor: BugstackOptions {
        var options = BugstackOptions()
        options.framework = "vapor"
        return options
    }
}
