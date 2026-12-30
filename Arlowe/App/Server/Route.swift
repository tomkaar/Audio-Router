import Foundation

/// One row in the API's route table: a path template, the methods it accepts, and the handler for each.
/// Paths are REST-style templates with `{name}` capture segments, parsed at init so a typo fails at startup
/// instead of per-request. The `any:` handler matches any method — used by the browser routes, which do
/// their own method dispatching inside `handleBrowserAPI`.
///
/// Each handler is `throws(APIError)`; the dispatcher catches and converts via `APIError.toHTTPResponse()`,
/// so handlers never spell out HTTP statuses, error codes, or message prefixes.
struct Route {
    /// Handlers throw `APIError` in practice; the typealias uses untyped `throws` because Swift can't infer
    /// typed throws through closure literals in the route table. `dispatch` catches `APIError` first and
    /// falls through to a safety-net conversion for anything else — which shouldn't happen.
    typealias Handler = @MainActor (HTTPRequest, (String) -> String) throws -> HTTPResponse

    let pattern: [Segment]
    let handlers: [String: Handler]

    enum Segment: Equatable {
        case literal(String)
        case capture(name: String)
    }

    init(_ template: String,
         get: Handler? = nil,
         put: Handler? = nil,
         delete: Handler? = nil,
         post: Handler? = nil,
         any: Handler? = nil) {
        self.pattern = Self.parse(template)
        var handlers: [String: Handler] = [:]
        if let get { handlers["GET"] = get }
        if let put { handlers["PUT"] = put }
        if let delete { handlers["DELETE"] = delete }
        if let post { handlers["POST"] = post }
        if let any { handlers["*"] = any }
        precondition(!handlers.isEmpty, "Route \(template) declares no handlers")
        self.handlers = handlers
    }

    /// Parse `/v1/devices/{uid}/volume` into `[.literal("v1"), .literal("devices"), .capture("uid"), .literal("volume")]`.
    /// Traps on unbalanced braces or `{}` so a typo'd route fails at startup, not per-request.
    private static func parse(_ template: String) -> [Segment] {
        let stripped = template.hasPrefix("/") ? String(template.dropFirst()) : template
        let parts = stripped.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        return parts.map { part in
            if part.hasPrefix("{") && part.hasSuffix("}") {
                let name = String(part.dropFirst().dropLast())
                precondition(!name.isEmpty && !name.contains("{") && !name.contains("}"),
                             "Invalid capture in route template segment \"\(part)\"")
                return .capture(name: name)
            }
            precondition(!part.contains("{") && !part.contains("}"),
                         "Unbalanced braces in route template segment \"\(part)\"")
            return .literal(part)
        }
    }

    /// Match `segments` against this route's pattern. Returns a capture accessor on match, nil on mismatch.
    /// The accessor traps on an unknown capture name — a handler asking for a capture its route didn't declare
    /// is a static bug, not a runtime one.
    func match(_ segments: [String]) -> ((String) -> String)? {
        guard segments.count == pattern.count else { return nil }
        var captures: [String: String] = [:]
        for (pat, seg) in zip(pattern, segments) {
            switch pat {
            case .literal(let text):
                guard text == seg else { return nil }
            case .capture(let name):
                captures[name] = seg
            }
        }
        return { name in
            if let value = captures[name] { return value }
            preconditionFailure("No capture named \"\(name)\" in this route")
        }
    }

    /// The handler for `method`, or the wildcard `any:` handler when no explicit method handler exists.
    func handler(for method: String) -> Handler? {
        handlers[method] ?? handlers["*"]
    }

    /// Explicitly-declared methods in a stable order (GET, PUT, DELETE, POST). Used for the `Allow` header on
    /// 405 responses; the wildcard `any:` is excluded so a browser-style catch-all doesn't advertise every
    /// method.
    var allowedMethods: [String] {
        ["GET", "PUT", "DELETE", "POST"].filter { handlers[$0] != nil }
    }
}

extension Route {
    /// Walk `routes` in declaration order, run the first row whose path pattern matches. Convert any thrown
    /// `APIError` through `toHTTPResponse()`. Path matched but no method handler → 405 with `Allow` listing
    /// the row's methods. No path matched → 404 `not_found`.
    @MainActor static func dispatch(_ request: HTTPRequest, routes: [Route]) -> HTTPResponse {
        for route in routes {
            guard let captures = route.match(request.pathSegments) else { continue }
            if let handler = route.handler(for: request.method) {
                do {
                    return try handler(request, captures)
                } catch let error as APIError {
                    return error.toHTTPResponse()
                } catch {
                    return APIError.encodingFailed(String(describing: error)).toHTTPResponse()
                }
            }
            return APIError.methodNotAllowed(allow: route.allowedMethods).toHTTPResponse()
        }
        return APIError.routeNotFound(method: request.method, path: request.path).toHTTPResponse()
    }
}
