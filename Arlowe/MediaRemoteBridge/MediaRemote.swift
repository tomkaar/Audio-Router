import Foundation

/// The private MediaRemote functions the bridge uses, looked up by name at run time. Nothing links against the
/// framework, so a function Apple removes makes `init` fail with its name instead of the library not loading.
///
/// The signatures aren't documented by Apple. They were worked out by ungive/mediaremote-adapter,
/// an open-source project that uses the same way in.
struct MediaRemote {
    struct MissingFunction: Error { let name: String }

    typealias GetClients = @convention(c) (DispatchQueue, @escaping @convention(block) (NSArray?) -> Void) -> Void
    typealias ClientBundleID = @convention(c) (AnyObject) -> Unmanaged<CFString>?
    typealias ClientPID = @convention(c) (AnyObject) -> Int32
    typealias GetLocalOrigin = @convention(c) () -> Unmanaged<AnyObject>?
    typealias CreatePlayerPath = @convention(c) (AnyObject, AnyObject, AnyObject?) -> Unmanaged<AnyObject>?
    typealias GetInfo = @convention(c) (
        AnyObject, Bool, DispatchQueue, @escaping @convention(block) (NSDictionary?, AnyObject?) -> Void
    ) -> Void
    typealias GetPlaybackState = @convention(c) (
        AnyObject, DispatchQueue, @escaping @convention(block) (UInt32) -> Void
    ) -> Void
    typealias GetCommands = @convention(c) (
        AnyObject, DispatchQueue, @escaping @convention(block) (NSArray?) -> Void
    ) -> Void
    typealias CommandID = @convention(c) (AnyObject) -> UInt32
    typealias CommandIsEnabled = @convention(c) (AnyObject) -> DarwinBoolean
    typealias CopyCommandValue = @convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?
    typealias SendCommand = @convention(c) (
        UInt32, NSDictionary?, AnyObject, UInt32, DispatchQueue, @escaping @convention(block) (UInt32, NSArray?) -> Void
    ) -> DarwinBoolean
    typealias Register = @convention(c) (DispatchQueue) -> Void

    /// Every app that has told macOS what it plays, playing or not.
    let getClients: GetClients
    let clientBundleID: ClientBundleID
    let clientPID: ClientPID
    /// This Mac, as opposed to e.g. an Apple TV.
    let getLocalOrigin: GetLocalOrigin
    /// (origin, client, player) → the address the functions below take. A nil player means the client's active one.
    let createPlayerPath: CreatePlayerPath
    /// (path, with artwork, …)
    let getInfo: GetInfo
    let getPlaybackState: GetPlaybackState
    /// The commands a player says it takes; the three below read one of them.
    let getCommands: GetCommands
    let commandID: CommandID
    let commandIsEnabled: CommandIsEnabled
    /// (command, key) → more about it, e.g. how far a skip goes.
    let copyCommandValue: CopyCommandValue
    /// (command ID, options, path, flags, queue, reply) → whether it was sent. The reply is an error (0: none) and
    /// what the app made of it (0: done, 404: it has no such command).
    let sendCommand: SendCommand
    /// Makes MediaRemote post its notifications to this process's default notification center.
    let register: Register

    init() throws {
        let library = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW)
        func find<Function>(_ name: String) throws -> Function {
            guard let library, let symbol = dlsym(library, name) else { throw MissingFunction(name: name) }
            return unsafeBitCast(symbol, to: Function.self)
        }
        getClients = try find("MRMediaRemoteGetNowPlayingClients")
        clientBundleID = try find("MRNowPlayingClientGetBundleIdentifier")
        clientPID = try find("MRNowPlayingClientGetProcessIdentifier")
        getLocalOrigin = try find("MRMediaRemoteGetLocalOrigin")
        createPlayerPath = try find("MRNowPlayingPlayerPathCreate")
        getInfo = try find("MRMediaRemoteGetNowPlayingInfoForPlayer")
        getPlaybackState = try find("MRMediaRemoteGetPlaybackStateForPlayer")
        getCommands = try find("MRMediaRemoteGetSupportedCommandsForPlayer")
        commandID = try find("MRMediaRemoteCommandInfoGetCommand")
        commandIsEnabled = try find("MRMediaRemoteCommandInfoGetEnabled")
        copyCommandValue = try find("MRMediaRemoteCommandInfoCopyValueForKey")
        sendCommand = try find("MRMediaRemoteSendCommandToPlayer")
        register = try find("MRMediaRemoteRegisterForNowPlayingNotifications")
    }
}

/// MediaRemote's numbers for the commands the bridge uses.
enum CommandID {
    static let play: UInt32 = 0
    static let pause: UInt32 = 1
    static let togglePlayPause: UInt32 = 2
    static let next: UInt32 = 4
    static let previous: UInt32 = 5
    static let skipForward: UInt32 = 17
    static let skipBackward: UInt32 = 18
    static let seek: UInt32 = 24
}
