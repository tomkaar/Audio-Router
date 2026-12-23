/// Finds the one thing a name on the command line means (decision Q7), the same way for apps and devices.
///
/// Case-insensitive, in steps; the first step with any match decides:
/// 1. an exact ID (`com.spotify.client`, a device UID, `default`),
/// 2. an exact name (`Spotify`; a device's own name or macOS's),
/// 3. a unique prefix of a name or ID (`spot`, `airp`).
///
/// Several matches in a step is `.many`, never a guess: a typo must never mute the wrong app.
enum Resolver {
    struct Candidate<Value> {
        let value: Value
        let ids: [String]
        let names: [String]
        /// How it's named in messages.
        let label: String
    }

    enum Match<Value> {
        case one(Value)
        case many([String])
        case none
    }

    static func match<Value>(_ query: String, in candidates: [Candidate<Value>]) -> Match<Value> {
        let query = query.lowercased()
        let steps: [(Candidate<Value>) -> Bool] = [
            { $0.ids.contains { $0.lowercased() == query } },
            { $0.names.contains { $0.lowercased() == query } },
            { ($0.names + $0.ids).contains { $0.lowercased().hasPrefix(query) } },
        ]
        for step in steps {
            let found = candidates.filter(step)
            if found.count == 1 { return .one(found[0].value) }
            if found.count > 1 { return .many(found.map(\.label)) }
        }
        return .none
    }
}
