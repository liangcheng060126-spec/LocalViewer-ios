import MediaPlayer
import UIKit

@MainActor final class NowPlayingService {
    private weak var coordinator: PlaybackCoordinator?
    private var handlers: [(MPRemoteCommand, Any)] = []
    init(coordinator: PlaybackCoordinator) {
        self.coordinator = coordinator
        let commands = MPRemoteCommandCenter.shared()
        register(commands.playCommand) { $0.play() }
        register(commands.pauseCommand) { $0.pause() }
        register(commands.togglePlayPauseCommand) { $0.toggle() }
        register(commands.nextTrackCommand) { $0.advance(1) }
        register(commands.previousTrackCommand) { session in if session.relativePosition > 3000 { session.seek(0) } else { session.advance(-1) } }
        let target = commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            guard position.isFinite, position >= 0, position < Double(Int64.max / 1000) else { return .commandFailed }
            Task { @MainActor in self?.coordinator?.controlling?.seek(Int64(position * 1000)) }; return .success
        }
        handlers.append((commands.changePlaybackPositionCommand, target))
    }
    private func register(_ command: MPRemoteCommand, action: @escaping @MainActor (MediaSession) -> Void) {
        let target = command.addTarget { [weak self] _ in
            Task { @MainActor in if let session = self?.coordinator?.controlling { action(session) } }; return .success
        }
        handlers.append((command, target))
    }
    func update(_ session: MediaSession?) {
        let commands = MPRemoteCommandCenter.shared()
        for (command, _) in handlers { command.isEnabled = session?.active == true }
        guard let session = session, let entry = session.current else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: session.tags.title.isEmpty ? entry.item.title : session.tags.title,
            MPMediaItemPropertyArtist: session.tags.artist,
            MPMediaItemPropertyAlbumTitle: session.tags.album,
            MPMediaItemPropertyPlaybackDuration: Double(session.relativeDuration) / 1000,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(session.relativePosition) / 1000,
            MPNowPlayingInfoPropertyPlaybackRate: session.playing ? session.rate : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: session.rate,
            MPNowPlayingInfoPropertyPlaybackQueueIndex: session.queue.entries.firstIndex { $0.id == entry.id } ?? 0,
            MPNowPlayingInfoPropertyPlaybackQueueCount: session.queue.entries.count
        ]
        if let artwork = session.artwork { info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: artwork.size) { _ in artwork } }
        commands.nextTrackCommand.isEnabled = session.queue.neighbor(direction: 1, automatic: false) != nil
        commands.previousTrackCommand.isEnabled = session.relativePosition > 3000 || session.queue.neighbor(direction: -1, automatic: false) != nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
