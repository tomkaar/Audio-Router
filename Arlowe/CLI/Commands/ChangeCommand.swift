/// The steps every command that changes something takes: get the state (starting the app if needed), find what the
/// arguments name, plan the requests, send them, say what happened.
enum ChangeCommand {
    static func run(_ makePlan: (API.State) throws -> Plan) throws {
        try CommandRunner.run {
            let state = try AppConnection.live().state(startingApp: true).state
            let plan = try makePlan(state)
            do {
                try RequestSender.live().run(plan.requests)
            } catch let failure as APIClient.Failure {
                throw VersionGate.explain(failure, appVersion: state.version)
            }
            print(plan.message)
        }
    }
}
