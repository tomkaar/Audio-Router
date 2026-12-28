import Foundation
import MCP

/// Rich, author-written metadata for one MCP tool, beyond what the MCP SDK's `Tool` already carries.
/// The MCP server never reads this: it feeds the docs site's `<MCPToolPage>` via `arlowe mcp dump-tools`.
///
/// `Tool` already gives the docs: the wire name, the description, the input JSON Schema with per-field
/// descriptions, and the annotations (`readOnly`, `idempotent`, `nonDestructive`). `MCPToolDoc` adds
/// the pieces a reference page needs that the schema can't hold:
///
/// - `title`: the human-readable heading ("Set application volume").
/// - `category`: the top-level grouping chip ("Apps", "Devices", "Inputs", "System"). Independent of
///   the tier — a tier is "can the model do this at all?", a category is "what is it about?".
/// - `argumentExample`: a sample arguments object the generator renders as the Request body.
/// - `outputSchema` / `outputExample`: the shape of a successful `structuredContent`, so the page can
///   render an Output block and a Response example parallel to the Request.
/// - `errors`: the result error codes this tool can raise, each with a short title + description. The
///   model already sees codes in the result; the docs reader needs the plain-English story.
/// - `usageExamples`: natural-language prompts a user might give the model, with the behaviour to expect.
///
/// `outputSchema`, `outputExample`, and `argumentExample` are `Value` so authors can write them inline
/// (`["bundleId": "com.spotify.client", "volume": 0.5]`) and the dump-tools JSON matches the wire
/// shape exactly.
struct MCPToolDoc: Encodable, Sendable {
    let title: String
    let category: String
    let argumentExample: Value?
    let outputSchema: Value?
    let outputExample: Value?
    let errors: [ErrorDoc]
    let usageExamples: [UsageExample]

    init(
        title: String,
        category: String,
        argumentExample: Value? = nil,
        outputSchema: Value? = nil,
        outputExample: Value? = nil,
        errors: [ErrorDoc] = [],
        usageExamples: [UsageExample] = []
    ) {
        self.title = title
        self.category = category
        self.argumentExample = argumentExample
        self.outputSchema = outputSchema
        self.outputExample = outputExample
        self.errors = errors
        self.usageExamples = usageExamples
    }

    /// One documented failure mode. `code` matches `MCPToolResult.ErrorCode.rawValue` for the
    /// standard codes (`arlowe_not_running`, `invalid_volume`, …); a tool-specific code is fine too.
    struct ErrorDoc: Encodable, Sendable {
        /// Wire code as it appears in `structuredContent.error.code`.
        let code: String
        /// Short label for the collapsed Errors row ("No rule for app").
        let title: String
        /// Full-sentence explanation of when this fires and what the model should do about it.
        let description: String

        init(code: String, title: String, description: String) {
            self.code = code
            self.title = title
            self.description = description
        }

        /// Convenience for the standard codes.
        init(_ code: MCPToolResult.ErrorCode, title: String, description: String) {
            self.init(code: code.rawValue, title: title, description: description)
        }
    }

    /// One natural-language scenario shown at the bottom of the tool page.
    struct UsageExample: Encodable, Sendable {
        /// What the user types to the model. Quotes are added by the renderer.
        let prompt: String
        /// What the model does with it.
        let behaviour: String
    }
}
