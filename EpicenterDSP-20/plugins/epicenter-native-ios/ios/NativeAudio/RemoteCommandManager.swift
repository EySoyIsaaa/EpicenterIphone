import Foundation
import MediaPlayer

final class RemoteCommandManager {
    static let shared = RemoteCommandManager()

    struct Handlers {
        var play: () -> Bool
        var pause: () -> Bool
        var togglePlayPause: () -> Bool
        var next: (String) -> Bool
        var previous: (String) -> Bool
        var seek: (Double) -> Bool
    }

    private let commandCenter = MPRemoteCommandCenter.shared()
    private var handlers: Handlers?
    private var isRegistered = false
    var registered: Bool { isRegistered }
    private var remoteRequestCounter = 0

    private init() {
        #if DEBUG || EPICENTER_LAB
        LocalAudioLifecycle.shared.note("remote")
        #endif
    }

    func configure(handlers: Handlers) -> [String: Any] {
        self.handlers = handlers
        guard !isRegistered else {
            print("[RemoteCommandManager] already registered, skipping")
            return ["status": "ok", "alreadyConfigured": true]
        }

        commandCenter.playCommand.isEnabled = true
        commandCenter.pauseCommand.isEnabled = true
        commandCenter.togglePlayPauseCommand.isEnabled = true
        commandCenter.nextTrackCommand.isEnabled = true
        commandCenter.previousTrackCommand.isEnabled = true
        commandCenter.changePlaybackPositionCommand.isEnabled = true
        commandCenter.skipForwardCommand.isEnabled = false
        commandCenter.skipBackwardCommand.isEnabled = false
        commandCenter.ratingCommand.isEnabled = false
        commandCenter.likeCommand.isEnabled = false
        commandCenter.dislikeCommand.isEnabled = false
        commandCenter.bookmarkCommand.isEnabled = false

        register(commandCenter.playCommand) { [weak self] _ in
            self?.handlers?.play() == true ? .success : .commandFailed
        }
        register(commandCenter.pauseCommand) { [weak self] _ in
            self?.handlers?.pause() == true ? .success : .commandFailed
        }
        register(commandCenter.togglePlayPauseCommand) { [weak self] _ in
            self?.handlers?.togglePlayPause() == true ? .success : .commandFailed
        }
        register(commandCenter.nextTrackCommand) { [weak self] _ in
            guard let self = self else { return .commandFailed }
            let requestId = self.nextRemoteRequestId(prefix: "remote-next")
            print("[RemoteCommand] next requestId=\(requestId)")
            return self.handlers?.next(requestId) == true ? .success : .noSuchContent
        }
        register(commandCenter.previousTrackCommand) { [weak self] _ in
            guard let self = self else { return .commandFailed }
            let requestId = self.nextRemoteRequestId(prefix: "remote-previous")
            print("[RemoteCommand] previous requestId=\(requestId)")
            return self.handlers?.previous(requestId) == true ? .success : .noSuchContent
        }
        register(commandCenter.changePlaybackPositionCommand) { [weak self] event in
            guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            return self?.handlers?.seek(positionEvent.positionTime) == true ? .success : .commandFailed
        }

        isRegistered = true
        return ["status": "ok", "alreadyConfigured": false]
    }

    private var tokens: [(MPRemoteCommand, Any)] = []
    private func register(_ cmd: MPRemoteCommand, _ action: @escaping (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
        tokens.append((cmd,cmd.addTarget(handler:action)))
    }
    func detach() {
        for (cmd,token) in tokens { cmd.removeTarget(token) }
        // Build 26 (handoff step M): also stop advertising the transport controls, so the
        // system does not keep presenting EpicenterDSP as a controllable player.
        for (cmd, _) in tokens { cmd.isEnabled = false }
        tokens.removeAll()
        handlers = nil
        isRegistered = false
    }
    private func nextRemoteRequestId(prefix: String) -> String {
        remoteRequestCounter += 1
        return "\(prefix)-\(remoteRequestCounter)"
    }
}
