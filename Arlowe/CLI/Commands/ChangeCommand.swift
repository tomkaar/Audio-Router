import ArloweContracts

/// The steps every command that changes something takes: get the state (starting the app if needed), find what the
/// arguments name, plan the request, send it, say what happened.
enum ChangeCommand {
    /// `afterwards`: a second line, from what the app says once the request is done (only when something was sent).
    static func run(_ makePlan: (API.State) throws -> Plan,
                    afterwards: ((APIClient) -> String?)? = nil) throws {
        try CommandRunner.run {
            let state = try AppConnection.live().state(startingApp: true).state
            let plan = try makePlan(state)
            do {
                try plan.request?.send()
            } catch let failure as APIClient.Failure {
                throw VersionGate.explain(failure, appVersion: state.version)
            }
            print(Terminal.escaped(plan.message))
            if plan.request != nil, let note = afterwards?(APIClient()) { print(Terminal.escaped(note)) }
        }
    }
}
