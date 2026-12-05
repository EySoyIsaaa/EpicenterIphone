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
    /// Build 26 callback diagnostics (YouTube Music investigation). Categorical only: no
    /// URLs, identifiers or user content are logged. Read with Console.app (select the
    /// iPhone, filter `subsystem:com.epicenterdsp.player.fusiondev.global`) or
    /// `log collect --device` and open the archive in Console.
    private var callbackCounts: [String: Int] = [:]
    private let traceLock = NSLock()  // callbacks may arrive on different queues
    private func trace(_ callback: String, _ detail: String = "") {
        traceLock.lock()
        callbackCounts[callback, default: 0] += 1
        let count = callbackCounts[callback] ?? 0
        traceLock.unlock()
        log.notice("callback=\(callback, privacy: .public) n=\(count, privacy: .public) \(detail, privacy: .public)")
    }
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
        trace("startDeviceDiscovery")
        guard let output else {
            routingManager.discoveryFailed(MediaDeviceError(.discoveryFailed))
            return
        }
        routingManager.foundDevice(output)
    }

    func stopDeviceDiscovery() {
        trace("stopDeviceDiscovery")
        if let output { routingManager.lostDevice(output) }
    }

    func activateDevice(_ device: MediaOutputDevice, session: MediaOutputSession,
                        for deviceFeatures: MediaOutputDevice.Capabilities) {
        // Which capabilities the source app negotiates is the key YouTube Music question:
        // realtime PCM is the only one this device implements.
        trace("activateDevice", "features=\(deviceFeatures) realtime=\(deviceFeatures.contains(.realtimeAudioStreaming)) "
              + "ourDevice=\(device.id == Self.deviceID) exiting=\(preparingExit) busy=\(sessionID != nil)")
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
        trace("activatedDevice")
    }

    func connectUsingPairingCode(_ pairingCode: String?, to device: MediaOutputDevice,
                                 session: MediaOutputSession) {
        trace("connectUsingPairingCode", "hasCode=\(pairingCode != nil)")
        routingManager.failedToActivateDevice(device, session: session, error: MediaDeviceError(.connectionFailed))
    }

    func deactivateDevice(_ device: MediaOutputDevice, session: MediaOutputSession) {
        trace("deactivateDevice", "current=\(sessionID == String(describing: session.id))")
        guard sessionID == String(describing: session.id) else { return }
        retireDriver()
    }

    private func retireDriver() {
        guard !preparingExit else { return }
        trace("retireDriver")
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
        trace("startRealtimeSampleDelivery", "current=\(sessionID == String(describing: session.id))")
        guard sessionID == String(describing: session.id) else { return }
        let sender = MDPLinkSender.shared
        sender.start()
        MDPDriver.shared.startCapture { planes, channels, frames, _ in
            sender.pushInterleaved(planes[0], frames: frames, channels: channels)
        }
    }

    func stopRealtimeSampleDelivery(session: MediaOutputSession) {
        trace("stopRealtimeSampleDelivery", "current=\(sessionID == String(describing: session.id))")
        guard sessionID == String(describing: session.id) else { return }
        MDPDriver.shared.stopCapture()
        MDPLinkSender.shared.stop()
    }

    func setVolume(_ volume: Float, for device: MediaOutputDevice) {}
    func volume(for device: MediaOutputDevice) -> Float { 1 }
    func changeVolume(by increments: Int, for device: MediaOutputDevice) {}
    func muteDevice(_ device: MediaOutputDevice) {}
    func isDeviceMuted(_ device: MediaOutputDevice) -> Bool { false }

    /// URL sessions (the source app asks the device to fetch and play a URL itself) are not
    /// supported: this device only receives realtime PCM. If YouTube Music shows up here
    /// instead of in startRealtimeSampleDelivery, that is why it does not play through Global.
    func startSession(_ session: MediaOutputSession, identifier: String?, url: URL) {
        trace("startSession(url)", "scheme=\(url.scheme ?? "none") hasIdentifier=\(identifier != nil) → sessionFailed")
        routingManager.sessionFailed(session, error: MediaDeviceError(.sessionFailed))
    }
    func stopSession(_ session: MediaOutputSession) { trace("stopSession") }
    func sendData(_ data: Data, toApplication applicationIdentifier: String, session: MediaOutputSession) {
        trace("sendData", "bytes=\(data.count)")
    }
}
