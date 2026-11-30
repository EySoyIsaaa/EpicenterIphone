import ExtensionFoundation
import Foundation
import MediaDevice
import Network
import UniformTypeIdentifiers
import os

@main
final class GlobalExtension: MediaDeviceExtension, RealtimeSampleHandling {
    private static let protocolID = "media-device-protocol.com.epicenterdsp.fusiondev.global"
    private static let deviceID = UUID(uuidString: "45504943-474C-4F42-8000-000000000001")!
    private let log = Logger(subsystem: "com.epicenterdsp.player.fusiondev.global", category: "route")

    var protocolType: UTType { UTType(exportedAs: Self.protocolID) }
    var supportsSimultaneousSessions: Bool { false }
    lazy var routingManager: MediaDeviceRoutingManager = .routingManager(for: self)
    private var sessionID: String?
    private var preparingExit = false
    private lazy var output = MediaOutputDevice(
        id: Self.deviceID,
        displayName: "EpicenterDSP Global",
        capabilities: [.realtimeAudioStreaming],
        canGroupWithCurrentlyActivatedDevices: false,
        deviceType: .hifiSpeaker,
        volumeControl: .none,
        canMute: false,
        requiredNetworkEndpoints: [.hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: UInt16(MDP_LINK_PORT))!)],
        txtRecords: [],
        supportsSimultaneousSessions: false
    )

    required init() {}

    func startDeviceDiscovery() {
        guard let output else {
            routingManager.discoveryFailed(MediaDeviceError(.discoveryFailed))
            return
        }
        routingManager.foundDevice(output)
    }

    func stopDeviceDiscovery() {
        if let output { routingManager.lostDevice(output) }
    }

    func activateDevice(_ device: MediaOutputDevice, session: MediaOutputSession,
                        for deviceFeatures: MediaOutputDevice.Capabilities) {
        guard device.id == Self.deviceID, !preparingExit, sessionID == nil else {
            routingManager.failedToActivateDevice(device, session: session, error: MediaDeviceError(.connectionFailed))
            return
        }
        let result = MDPDriver.shared.publish(withDeviceUID: Self.deviceID.uuidString)
        guard result == noErr else {
            log.error("Driver registration failed: \(result)")
            routingManager.failedToActivateDevice(device, session: session, error: MediaDeviceError(.connectionFailed))
            retireDriver()
            return
        }
        sessionID = String(describing: session.id)
        routingManager.activatedDevice(device, session: session)
    }

    func connectUsingPairingCode(_ pairingCode: String?, to device: MediaOutputDevice,
                                 session: MediaOutputSession) {
        routingManager.failedToActivateDevice(device, session: session, error: MediaDeviceError(.connectionFailed))
    }

    func deactivateDevice(_ device: MediaOutputDevice, session: MediaOutputSession) {
        guard sessionID == String(describing: session.id) else { return }
        retireDriver()
    }

    private func retireDriver() {
        guard !preparingExit else { return }
        preparingExit = true
        sessionID = nil
        MDPDriver.shared.stopCapture()
        MDPLinkSender.shared.stop()
        MDPDriver.shared.unpublish()
        // The registration API has no public unregister call. The OS can relaunch
        // this extension with the same stable route UID after deactivation.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { exit(0) }
    }

    func startRealtimeSampleDelivery(session: MediaOutputSession) {
        guard sessionID == String(describing: session.id) else { return }
        let sender = MDPLinkSender.shared
        sender.start()
        MDPDriver.shared.startCapture { planes, channels, frames, _ in
            sender.pushInterleaved(planes[0], frames: frames, channels: channels)
        }
    }

    func stopRealtimeSampleDelivery(session: MediaOutputSession) {
        guard sessionID == String(describing: session.id) else { return }
        MDPDriver.shared.stopCapture()
        MDPLinkSender.shared.stop()
    }

    func setVolume(_ volume: Float, for device: MediaOutputDevice) {}
    func volume(for device: MediaOutputDevice) -> Float { 1 }
    func changeVolume(by increments: Int, for device: MediaOutputDevice) {}
    func muteDevice(_ device: MediaOutputDevice) {}
    func isDeviceMuted(_ device: MediaOutputDevice) -> Bool { false }

    func startSession(_ session: MediaOutputSession, identifier: String?, url: URL) {
        routingManager.sessionFailed(session, error: MediaDeviceError(.sessionFailed))
    }
    func stopSession(_ session: MediaOutputSession) {}
    func sendData(_ data: Data, toApplication applicationIdentifier: String, session: MediaOutputSession) {}
}
