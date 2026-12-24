import AVFoundation
import AVKit
import MediaPlayer
import SwiftUI

// The player native apps share. An app hands it a list of tracks (each with
// an address to stream from, usually on the app's own server) and it does
// the rest the way an iOS music app does: plays on with the screen off,
// shows on the lock screen and in Control Centre, answers headphone
// buttons, and moves to the next track by itself.

/// Where the playing track has got to. Kept apart from the player so that
/// only the views that show the time are redrawn twice a second.
@MainActor
final class SUIPlayerClock: ObservableObject {
    @Published var position: Double = 0
    @Published var duration: Double = 0
}

@MainActor
final class SatchelPlayer: ObservableObject {
    static let shared = SatchelPlayer()

    @Published private(set) var queue: [SUITrack] = []
    @Published private(set) var index = 0
    @Published private(set) var isPlaying = false
    /// Waiting for enough of the track to arrive.
    @Published private(set) var isWaiting = false
    @Published private(set) var shuffled = false
    /// 0 off, 1 the whole queue, 2 this track.
    @Published private(set) var repeats = 0
    @Published private(set) var artwork: UIImage?
    let clock = SUIPlayerClock()

    /// The app whose tracks these are.
    private(set) var appId: String?
    private weak var session: SatchelNativeSession?
    /// The queue as the app gave it, for when shuffle is turned off.
    private var original: [SUITrack] = []
    private let player = AVPlayer()
    private var timeObserver: Any?
    private var statusWatch: NSKeyValueObservation?
    private var waitingWatch: NSKeyValueObservation?
    private var itemObservers: [NSObjectProtocol] = []
    private var observers: [NSObjectProtocol] = []
    private var holdsSession = false
    private var resumeAfterInterruption = false

    var current: SUITrack? { queue.indices.contains(index) ? queue[index] : nil }

    /// The app to show as making sound, if this player is.
    var soundingAppId: String? { isPlaying ? appId : nil }

    private init() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
                                                      queue: .main) { time in
            let seconds = time.seconds
            Task { @MainActor in SatchelPlayer.shared.tick(seconds) }
        }
        waitingWatch = player.observe(\.timeControlStatus, options: [.new]) { _, _ in
            Task { @MainActor in SatchelPlayer.shared.waitingChanged() }
        }
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                                                object: nil, queue: .main) { note in
            let kind = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) ?? 0
            let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
            let began = kind == AVAudioSession.InterruptionType.began.rawValue
            let mayResume = AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
            Task { @MainActor in SatchelPlayer.shared.interrupted(began: began, mayResume: mayResume) }
        })
        setUpRemote()
    }

    // Called by the system off the main thread, so kept clear of the main actor.
    nonisolated private static func cover(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    // MARK: What an app asks for

    /// Replaces the queue and starts playing. With shuffle and no starting
    /// place, the first track is picked at random too.
    func play(_ tracks: [SUITrack], at start: Int?, shuffled wanted: Bool, for session: SatchelNativeSession) {
        guard !tracks.isEmpty else { return }
        self.session = session
        appId = session.appId
        original = tracks
        if wanted {
            var rest = tracks
            let first = start.map { min(max($0, 0), tracks.count - 1) } ?? Int.random(in: 0..<tracks.count)
            let chosen = rest.remove(at: first)
            queue = [chosen] + rest.shuffled()
            index = 0
        } else {
            queue = tracks
            index = min(max(start ?? 0, 0), tracks.count - 1)
        }
        shuffled = wanted
        begin()
    }

    func add(_ tracks: [SUITrack], next: Bool, for session: SatchelNativeSession) {
        guard !tracks.isEmpty else { return }
        if current == nil || appId != session.appId {
            play(tracks, at: 0, shuffled: false, for: session)
            return
        }
        if next {
            queue.insert(contentsOf: tracks, at: index + 1)
        } else {
            queue.append(contentsOf: tracks)
        }
        original.append(contentsOf: tracks)
    }

    /// The app has new details for a track (it was starred, say).
    func update(_ node: SUINode) {
        guard let key = node.string("id") else { return }
        for place in queue.indices where queue[place].key == key { queue[place].node = node }
        for place in original.indices where original[place].key == key { original[place].node = node }
    }

    // MARK: Controls

    func toggle() {
        if isPlaying { pause() } else { resume() }
    }

    func pause() {
        guard current != nil else { return }
        player.pause()
        resumeAfterInterruption = false
        setPlaying(false)
    }

    func resume() {
        guard current != nil else { return }
        if player.currentItem == nil {
            begin()
            return
        }
        hold()
        player.play()
        setPlaying(true)
    }

    func next() { advance(byItself: false) }

    func previous() {
        guard current != nil else { return }
        if clock.position > 3 || index == 0 {
            seek(to: 0)
        } else {
            index -= 1
            begin()
        }
    }

    func seek(to seconds: Double) {
        guard current != nil, seconds.isFinite else { return }
        let target = max(0, seconds)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
        clock.position = target
        publish()
    }

    func jump(to place: Int) {
        guard queue.indices.contains(place) else { return }
        index = place
        begin()
    }

    func toggleShuffle() {
        guard let playing = current else { return }
        if shuffled {
            queue = original
            index = original.firstIndex(of: playing) ?? 0
        } else {
            let rest = queue.filter { $0 != playing }.shuffled()
            queue = [playing] + rest
            index = 0
        }
        shuffled.toggle()
    }

    func cycleRepeat() {
        repeats = (repeats + 1) % 3
    }

    /// Something else in Satchel has started making sound.
    func pauseForOther() {
        if isPlaying { pause() }
    }

    /// The app has stopped, or asked for silence: let go of everything.
    func stop(ownedBy id: String) {
        guard appId == id else { return }
        player.pause()
        player.replaceCurrentItem(with: nil)
        statusWatch = nil
        for old in itemObservers { NotificationCenter.default.removeObserver(old) }
        itemObservers = []
        queue = []
        original = []
        index = 0
        artwork = nil
        appId = nil
        session = nil
        clock.position = 0
        clock.duration = 0
        isWaiting = false
        resumeAfterInterruption = false
        setPlaying(false)
        if holdsSession {
            holdsSession = false
            AudioSessionCoordinator.shared.end(.appPlayer)
        }
        setRemote(enabled: false)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: Playing

    private func begin() {
        guard let track = current else { return }
        guard let url = session?.url(track.url) else {
            failed("This track has no address to play from.")
            return
        }
        let item = AVPlayerItem(url: url)
        statusWatch = item.observe(\.status, options: [.new]) { _, _ in
            Task { @MainActor in SatchelPlayer.shared.statusChanged() }
        }
        let center = NotificationCenter.default
        for old in itemObservers { center.removeObserver(old) }
        itemObservers = [
            center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { _ in
                Task { @MainActor in SatchelPlayer.shared.ended() }
            },
            center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { _ in
                Task { @MainActor in SatchelPlayer.shared.failed("The track stopped part way through.") }
            },
        ]
        player.replaceCurrentItem(with: item)
        clock.position = 0
        clock.duration = track.duration
        isWaiting = true
        artwork = nil
        hold()
        setRemote(enabled: true)
        player.play()
        setPlaying(true)
        loadArtwork(for: track)
        session?.report("started", track: track, position: 0)
    }

    private func advance(byItself: Bool) {
        guard !queue.isEmpty else { return }
        if byItself, repeats == 2 {
            seek(to: 0)
            player.play()
            setPlaying(true)
            return
        }
        if index + 1 < queue.count {
            index += 1
            begin()
        } else if repeats == 1 || (!byItself && queue.count > 1) {
            index = 0
            begin()
        } else if byItself {
            // The end of the queue: stop at the start of the last track.
            player.pause()
            seek(to: 0)
            setPlaying(false)
        }
    }

    private func tick(_ seconds: Double) {
        guard seconds.isFinite, current != nil else { return }
        clock.position = max(0, seconds)
    }

    private func statusChanged() {
        guard let item = player.currentItem else { return }
        switch item.status {
        case .readyToPlay:
            let seconds = item.duration.seconds
            if seconds.isFinite, seconds > 0 { clock.duration = seconds }
            publish()
        case .failed:
            failed(item.error?.localizedDescription ?? "The track could not be played.")
        default:
            break
        }
    }

    private func waitingChanged() {
        isWaiting = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
    }

    private func ended() {
        if let track = current { session?.report("finished", track: track, position: clock.position) }
        advance(byItself: true)
    }

    private func failed(_ message: String) {
        player.pause()
        isWaiting = false
        setPlaying(false)
        session?.toast = SUIToast(text: message, failed: true)
    }

    private func interrupted(began: Bool, mayResume: Bool) {
        if began {
            guard isPlaying else { return }
            resumeAfterInterruption = true
            setPlaying(false)
        } else if resumeAfterInterruption {
            resumeAfterInterruption = false
            if mayResume { resume() }
        }
    }

    /// Takes the device's audio for music: not mixed with other apps, which
    /// is what puts the player on the lock screen.
    private func hold() {
        guard !holdsSession else { return }
        holdsSession = true
        AudioSessionCoordinator.shared.begin(.appPlayer)
    }

    private func setPlaying(_ playing: Bool) {
        if isPlaying != playing { isPlaying = playing }
        if playing {
            // One thing plays at a time across Satchel.
            SatchelBackgroundAudio.shared.quiet(apps: true)
            SatchelBackgroundAudio.shared.quiet(apps: false)
        }
        SatchelBackgroundAudio.shared.refreshSound()
        publish()
    }

    private func loadArtwork(for track: SUITrack) {
        guard let url = session?.url(track.artwork) else { return }
        Task {
            let image = await SUIImageLoader.fetch(url)
            guard current == track else { return }
            artwork = image
            publish()
        }
    }

    // MARK: The lock screen

    private func publish() {
        guard let track = current else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: clock.position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if clock.duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = clock.duration }
        if let artwork { info[MPMediaItemPropertyArtwork] = SatchelPlayer.cover(artwork) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func setUpRemote() {
        let remote = MPRemoteCommandCenter.shared()
        remote.playCommand.addTarget { _ in
            Task { @MainActor in SatchelPlayer.shared.resume() }
            return .success
        }
        remote.pauseCommand.addTarget { _ in
            Task { @MainActor in SatchelPlayer.shared.pause() }
            return .success
        }
        remote.togglePlayPauseCommand.addTarget { _ in
            Task { @MainActor in SatchelPlayer.shared.toggle() }
            return .success
        }
        remote.nextTrackCommand.addTarget { _ in
            Task { @MainActor in SatchelPlayer.shared.next() }
            return .success
        }
        remote.previousTrackCommand.addTarget { _ in
            Task { @MainActor in SatchelPlayer.shared.previous() }
            return .success
        }
        remote.changePlaybackPositionCommand.addTarget { event in
            let seconds = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime ?? 0
            Task { @MainActor in SatchelPlayer.shared.seek(to: seconds) }
            return .success
        }
        setRemote(enabled: false)
    }

    /// Only answers the lock screen and headphones while it has something
    /// to play, so it never takes them from a page playing in the browser.
    private func setRemote(enabled: Bool) {
        let remote = MPRemoteCommandCenter.shared()
        remote.playCommand.isEnabled = enabled
        remote.pauseCommand.isEnabled = enabled
        remote.togglePlayPauseCommand.isEnabled = enabled
        remote.nextTrackCommand.isEnabled = enabled
        remote.previousTrackCommand.isEnabled = enabled
        remote.changePlaybackPositionCommand.isEnabled = enabled
    }
}

// MARK: - The bar above the tabs

struct SUIArtwork: View {
    let image: UIImage?

    var body: some View {
        Color(.tertiarySystemFill)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "music.note").font(.title3).foregroundStyle(.secondary)
                }
            }
            .clipped()
    }
}

struct SUIMiniProgress: View {
    @ObservedObject var clock: SUIPlayerClock

    var body: some View {
        GeometryReader { proxy in
            let part = clock.duration > 0 ? min(max(clock.position / clock.duration, 0), 1) : 0
            Capsule()
                .fill(Color.accentColor)
                .frame(width: proxy.size.width * CGFloat(part), height: 2)
        }
        .frame(height: 2)
        .padding(.horizontal, 14)
    }
}

/// What is playing, small, above the tab bar on every screen of the app.
struct SUIMiniPlayer: View {
    let session: SatchelNativeSession
    @ObservedObject private var player = SatchelPlayer.shared

    var body: some View {
        if let track = player.current, player.appId == session.appId {
            HStack(spacing: 10) {
                SUIArtwork(image: player.artwork)
                    .frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: track.title)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    if !track.artist.isEmpty {
                        Text(verbatim: track.artist)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Button {
                    SatchelHaptics.tap()
                    player.toggle()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(player.isPlaying ? "Pause" : "Play"))
                Button {
                    SatchelHaptics.tap()
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.body)
                        .frame(width: 36, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Next"))
            }
            .padding(.leading, 8)
            .padding(.trailing, 4)
            .padding(.vertical, 7)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(alignment: .bottom) { SUIMiniProgress(clock: player.clock) }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onTapGesture { session.showsPlayer = true }
            .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
        }
    }
}

// MARK: - The full player

struct SUIScrubber: View {
    @ObservedObject var clock: SUIPlayerClock
    @State private var dragging = false
    @State private var drag: Double = 0

    private static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let whole = Int(seconds)
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }

    var body: some View {
        let length = max(clock.duration, 1)
        let shown = dragging ? drag : min(clock.position, length)
        VStack(spacing: 4) {
            Slider(value: Binding(get: { dragging ? drag : min(clock.position, length) }, set: { drag = $0 }),
                   in: 0...length,
                   onEditingChanged: { editing in
                       if editing {
                           drag = min(clock.position, length)
                           dragging = true
                       } else {
                           SatchelPlayer.shared.seek(to: drag)
                           dragging = false
                       }
                   })
            HStack {
                Text(verbatim: SUIScrubber.time(shown))
                Spacer()
                Text(verbatim: clock.duration > 0 ? SUIScrubber.time(clock.duration) : "--:--")
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
    }
}

/// The system's button for sending sound to a speaker or headphones.
struct SUIRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .label
        view.activeTintColor = .tintColor
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

struct SUINowPlaying: View {
    @ObservedObject var session: SatchelNativeSession
    @ObservedObject private var player = SatchelPlayer.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showsQueue = false

    private func run(_ action: SUINode?) {
        session.run(action, in: SUIContext(screen: nil, stack: nil))
    }

    var body: some View {
        VStack(spacing: 0) {
            if let track = player.current {
                header(track)
                Spacer(minLength: 12)
                SUIArtwork(image: player.artwork)
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .shadow(color: .black.opacity(0.3), radius: 20, y: 10)
                    .scaleEffect(player.isPlaying ? 1 : 0.86)
                    .animation(.spring(response: 0.4, dampingFraction: 0.7), value: player.isPlaying)
                    .padding(.horizontal, 12)
                Spacer(minLength: 16)
                titles(track)
                SUIScrubber(clock: player.clock)
                    .padding(.top, 10)
                controls
                    .padding(.top, 14)
                footer
                    .padding(.top, 18)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .background {
            if let art = player.artwork {
                Image(uiImage: art)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 70)
                    .opacity(0.35)
                    .ignoresSafeArea()
            }
        }
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showsQueue) {
            SUIQueueView().tint(session.tint)
        }
        .onChange(of: player.queue.isEmpty) { empty in
            if empty { dismiss() }
        }
    }

    private func header(_ track: SUITrack) -> some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.title3.weight(.semibold))
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text("Close"))
            Spacer()
            Text(verbatim: track.album.isEmpty ? session.appName : track.album)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            let menu = track.node.nodes("menu")
            if menu.isEmpty {
                Color.clear.frame(width: 40, height: 40)
            } else {
                Menu {
                    SUIMenuItems(items: menu, run: run)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.title3.weight(.semibold))
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
            }
        }
        .foregroundStyle(Color.primary)
    }

    private func titles(_ track: SUITrack) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: track.title)
                    .font(.title3.weight(.bold))
                    .lineLimit(2)
                if !track.artist.isEmpty {
                    Text(verbatim: track.artist)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            ForEach(Array(track.node.nodes("actions").enumerated()), id: \.offset) { _, item in
                Button {
                    SatchelHaptics.tap()
                    run(item.action())
                } label: {
                    Image(systemName: SUISymbol.safe(item.string("icon"), fallback: "ellipsis"))
                        .font(.title3)
                        .foregroundStyle(SUIColor.named(item.string("color")) ?? Color.primary)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text(verbatim: item.text("title")))
            }
        }
    }

    private var controls: some View {
        HStack {
            Button {
                SatchelHaptics.tick()
                player.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(player.shuffled ? Color.accentColor : Color.secondary)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(Text("Shuffle"))
            Spacer()
            Button {
                SatchelHaptics.tap()
                player.previous()
            } label: {
                Image(systemName: "backward.fill").font(.title).frame(width: 56, height: 56)
            }
            .accessibilityLabel(Text("Previous"))
            Spacer()
            Button {
                SatchelHaptics.tap()
                player.toggle()
            } label: {
                ZStack {
                    Circle().fill(Color.accentColor).frame(width: 72, height: 72)
                    if player.isWaiting && player.isPlaying {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title)
                            .foregroundStyle(Color.white)
                    }
                }
            }
            .accessibilityLabel(Text(player.isPlaying ? "Pause" : "Play"))
            Spacer()
            Button {
                SatchelHaptics.tap()
                player.next()
            } label: {
                Image(systemName: "forward.fill").font(.title).frame(width: 56, height: 56)
            }
            .accessibilityLabel(Text("Next"))
            Spacer()
            Button {
                SatchelHaptics.tick()
                player.cycleRepeat()
            } label: {
                Image(systemName: player.repeats == 2 ? "repeat.1" : "repeat")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(player.repeats == 0 ? Color.secondary : Color.accentColor)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(Text("Repeat"))
        }
        .foregroundStyle(Color.primary)
    }

    private var footer: some View {
        HStack {
            SUIRoutePicker().frame(width: 44, height: 44)
            Spacer()
            Button {
                showsQueue = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(Text("Queue"))
        }
        .foregroundStyle(Color.secondary)
    }
}

struct SUIQueueView: View {
    @ObservedObject private var player = SatchelPlayer.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(player.queue.enumerated()), id: \.element.id) { place, track in
                    Button {
                        player.jump(to: place)
                    } label: {
                        HStack(spacing: 12) {
                            if place == player.index {
                                SatchelSoundBars().frame(width: 20)
                            } else {
                                Text(verbatim: String(place + 1))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                    .frame(width: 20)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: track.title)
                                    .foregroundStyle(place == player.index ? Color.accentColor : Color.primary)
                                    .lineLimit(1)
                                if !track.artist.isEmpty {
                                    Text(verbatim: track.artist)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.plain)
            .navigationTitle("Queue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
