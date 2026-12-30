import ArloweContracts

/// Shows a device's level after a volume key press. A protocol so tests use a fake: a test must never open windows.
@MainActor
public protocol VolumeHUDPresenting: AnyObject {
    func show(_ volume: DeviceVolume, at position: VolumeHUDPosition)
}
