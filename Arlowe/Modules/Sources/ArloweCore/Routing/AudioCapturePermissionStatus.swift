/// Whether Arlowe Audio Router may record system audio, which routing needs. Read by the app's `AudioCapturePermission`.
public enum AudioCapturePermissionStatus: String, Sendable {
    case granted
    case denied
    /// Never asked. The only state in which asking actually shows a prompt.
    case notDetermined
    /// The private API isn't available, or returned something we don't recognise.
    case unknown
}
