import ArgumentParser

/// A volume on the command line: `50` or `50%`, 0–100. Anything else is a usage error (exit 64) before anything runs.
struct Percent: ExpressibleByArgument, Equatable {
    let value: Int

    init?(argument: String) {
        let digits = argument.hasSuffix("%") ? String(argument.dropLast()) : argument
        guard let value = Int(digits), (0...100).contains(value) else { return nil }
        self.value = value
    }

    /// 0…1, as the API wants it.
    var fraction: Double { Double(value) / 100 }
}
