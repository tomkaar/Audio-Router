import Foundation

/// Runs AppleScript off the main thread, one script at a time.
///
/// **Why not on the main thread.** An Apple Event waits for the other app to answer. A busy player can take a moment,
/// and the very first event to an app waits until the user answers macOS's "Arlo Audio Router wants to control Spotify"
/// prompt. On the main thread either would freeze the menu bar panel.
///
/// **Why one serial queue.** `NSAppleScript` isn't thread-safe. Every compile and run happens on `queue`, so no two
/// scripts ever run at once, and the compiled scripts are only touched there (hence `@unchecked Sendable`).
///
/// Scripts are compiled once and cached by their source: compiling loads the target app's scripting dictionary,
/// which is the slow part. Scripts with a value written into them (a seek's position) pass `cache: false`: each is
/// different, so caching them would only grow the cache.
final class AppleScriptRunner: @unchecked Sendable {
    static let shared = AppleScriptRunner()

    private let queue = DispatchQueue(label: "com.tommyk.ArloAudioRouter.AppleScript", qos: .userInitiated)
    /// Only read and written on `queue`.
    private var compiled: [String: NSAppleScript] = [:]

    /// Runs `source` and turns its result into a Swift value with `parse`, which also runs on the script queue:
    /// `NSAppleEventDescriptor` isn't Sendable, so it must not leave it.
    func run<T: Sendable>(
        _ source: String,
        cache: Bool = true,
        parse: @escaping @Sendable (NSAppleEventDescriptor) -> T
    ) async throws(AppleScriptError) -> T {
        let result: Result<T, AppleScriptError> = await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.execute(source, cache: cache).map(parse))
            }
        }
        return try result.get()
    }

    private func execute(_ source: String, cache: Bool) -> Result<NSAppleEventDescriptor, AppleScriptError> {
        dispatchPrecondition(condition: .onQueue(queue))
        var errorInfo: NSDictionary?

        let script: NSAppleScript
        if let cached = compiled[source] {
            script = cached
        } else {
            guard let new = NSAppleScript(source: source) else {
                return .failure(AppleScriptError(number: 0, message: "the script couldn't be created"))
            }
            guard new.compileAndReturnError(&errorInfo) else {
                return .failure(AppleScriptError(errorInfo: errorInfo))
            }
            if cache { compiled[source] = new }
            script = new
        }

        let result = script.executeAndReturnError(&errorInfo)
        if let errorInfo { return .failure(AppleScriptError(errorInfo: errorInfo)) }
        return .success(result)
    }
}

/// An AppleScript compile or run error: AppleScript's error number and message.
struct AppleScriptError: Error, Equatable, CustomStringConvertible {
    let number: Int
    let message: String

    init(number: Int, message: String) {
        self.number = number
        self.message = message
    }

    init(errorInfo: NSDictionary?) {
        number = errorInfo?[NSAppleScript.errorNumber] as? Int ?? 0
        message = errorInfo?[NSAppleScript.errorMessage] as? String ?? "unknown AppleScript error"
    }

    /// -1743 (errAEEventNotPermitted): the user said Don't Allow to "Arlo Audio Router wants to control …", or turned it
    /// off in System Settings › Privacy & Security › Automation. macOS doesn't ask again; only Settings can change it.
    var isNotAllowed: Bool { number == -1743 }

    var description: String { "\(message) (\(number))" }
}

extension NSAppleEventDescriptor {
    /// A script's list result as an array (AppleScript lists count from 1). Empty when it isn't a list.
    var listItems: [NSAppleEventDescriptor] {
        guard descriptorType == typeAEList else { return [] }
        return (0..<numberOfItems).compactMap { atIndex($0 + 1) }
    }

    /// AppleScript's `missing value`, which players use for "none" (no artwork, no duration).
    var isMissingValue: Bool {
        descriptorType == typeType && typeCodeValue == 0x6D73_6E67  // 'msng'
    }

    /// The item as text; nil for `missing value`.
    var text: String? {
        isMissingValue ? nil : stringValue
    }

    /// The item as a number; nil for `missing value`. Numbers are read as numbers, not via text: AppleScript
    /// turns 12.5 into "12,5" in a Swedish locale.
    var number: Double? {
        if isMissingValue { return nil }
        if descriptorType == typeUnicodeText || descriptorType == typeUTF8Text {
            return stringValue.flatMap(Double.init)
        }
        return doubleValue
    }
}
