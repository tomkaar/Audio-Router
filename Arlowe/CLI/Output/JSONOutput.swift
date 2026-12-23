import Foundation

/// `--json` output (decision Q12): the API's own JSON, pretty-printed with sorted keys, so `jq` and people both get
/// the documented contract (web/openapi.yaml) and no second schema.
enum JSONOutput {
    /// The app's answer as it came, re-indented: fields this tool doesn't know (a newer app's) stay in.
    static func pretty(raw: Data) throws -> String {
        do {
            let object = try JSONSerialization.jsonObject(with: raw)
            let data = try JSONSerialization.data(withJSONObject: object,
                                                  options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            return String(decoding: data, as: UTF8.self)
        } catch {
            throw CLIError.failed("Arlowe Audio Router answered something that isn't JSON: \(error)")
        }
    }

    /// A part of the state the tool picked (a list's rows), in the API's field names.
    static func pretty(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            return String(decoding: try encoder.encode(value), as: UTF8.self)
        } catch {
            throw CLIError.failed("couldn't write JSON: \(error)")
        }
    }
}
