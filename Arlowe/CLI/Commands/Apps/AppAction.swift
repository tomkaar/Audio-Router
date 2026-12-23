/// The steps every `apps` command that changes something takes: get the state (starting the app if needed), find
/// what the arguments name, plan the requests, send them, say what happened.
enum AppAction {
    static func run(_ makePlan: (API.State) throws -> Plan) throws {
        try CommandRunner.run {
            let state = try AppConnection.live().state(startingApp: true).state
            let plan = try makePlan(state)
            try RequestSender.live().run(plan.requests)
            print(plan.message)
        }
    }
}
