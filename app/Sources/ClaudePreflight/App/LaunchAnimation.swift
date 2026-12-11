import AppKit
import AVFoundation
import Combine
import SwiftUI

@MainActor
final class LaunchAnimation: NSObject, NSWindowDelegate {
    static let preferenceKey = "showLaunchAnimation"
    static let transparencyKey = "launchAnimationTransparency"

    private var attemptedLaunch = false
    private var preparation: Task<Void, Never>?
    private var playback: Playback?

    private struct Playback {
        let window: NSWindow
        weak var mainWindow: NSWindow?
        let player: AVPlayer
        let fadeObserver: Any
        let events: AnyCancellable
        let timeout: Task<Void, Never>
    }

    func presentOnce(from mainWindow: NSWindow, enabled: Bool, transparency: Double) {
        guard !attemptedLaunch else { return }
        attemptedLaunch = true
        guard enabled, let url = Self.localVideoURL else { return }

        preparation = Task { [weak self, weak mainWindow] in
            let asset = AVURLAsset(url: url)
            guard let (playable, duration) = try? await asset.load(.isPlayable, .duration),
                  playable, duration.seconds.isFinite, duration.seconds > 0,
                  let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty,
                  !Task.isCancelled, NSApp.isActive,
                  let mainWindow, mainWindow.isKeyWindow,
                  let screen = mainWindow.screen else { return }
            let opacity = 1 - min(max(transparency, 0), 100) / 100
            self?.present(asset: asset, duration: duration.seconds, from: mainWindow, on: screen, opacity: opacity)
        }
    }

    func dismiss() {
        finish(animated: true)
    }

    func windowDidResignKey(_ notification: Notification) {
        finish(animated: false, restoreFocus: false)
    }

    static var localVideoURL: URL? {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        guard let url = base?.appendingPathComponent("ClaudePreflight/LaunchAnimation/intro.mp4"),
              (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return nil }
        return url
    }

    private func present(
        asset: AVURLAsset, duration: TimeInterval, from mainWindow: NSWindow, on screen: NSScreen, opacity: Double
    ) {
        let window = LaunchAnimationWindow(
            contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false
        )
        window.setFrame(screen.frame, display: false)
        window.title = "ClaudePreflight 开屏动画"
        window.level = .statusBar
        window.collectionBehavior = [.transient, .fullScreenAuxiliary]
        window.isExcludedFromWindowsMenu = true
        window.isMovable = false
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.delegate = self
        let skip: () -> Void = { [weak self] in self?.dismiss() }
        window.skip = skip

        let item = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: item)
        let safeTop = screen.safeAreaInsets.top
        window.contentView = NSHostingView(
            rootView: LaunchAnimationView(player: player, opacity: opacity, safeTop: safeTop, skip: skip)
        )

        let notifications = NotificationCenter.default
        let events = notifications.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
            .merge(with: notifications.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: item))
            .map { $0.name != AVPlayerItem.didPlayToEndTimeNotification }
            .merge(with: item.publisher(for: \.status).filter { $0 == .failed }.map { _ in true })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] animated in self?.finish(animated: animated) }
        // The original intro finishes its main sequence before the extended tail.
        let fadeDuration = min(2, duration)
        let fadeStart = min(12, duration - fadeDuration)
        let handoff = fadeStart + fadeDuration
        let fadeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 30), queue: .main
        ) { [weak self, weak window, weak player] position in
            let time = position.seconds
            guard time.isFinite, time >= fadeStart else { return }
            let fraction = max(0, (handoff - time) / fadeDuration)
            let visibility = fraction * fraction * (3 - 2 * fraction)
            window?.alphaValue = visibility
            player?.volume = Float(visibility)
            if time >= handoff {
                Task { @MainActor in self?.finish(animated: false) }
            }
        }
        let timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(handoff + 3))
            if !Task.isCancelled { self?.dismiss() }
        }
        playback = Playback(
            window: window, mainWindow: mainWindow, player: player,
            fadeObserver: fadeObserver, events: events, timeout: timeout
        )
        window.makeKeyAndOrderFront(nil)
        player.play()
    }

    private func finish(animated: Bool, restoreFocus: Bool = true) {
        preparation?.cancel()
        preparation = nil
        guard let playback else { return }
        self.playback = nil
        playback.player.removeTimeObserver(playback.fadeObserver)
        playback.events.cancel()
        playback.timeout.cancel()
        playback.player.pause()
        playback.window.delegate = nil

        let close = {
            playback.window.close()
            if restoreFocus, NSApp.isActive, let mainWindow = playback.mainWindow, mainWindow.isVisible {
                mainWindow.makeKeyAndOrderFront(nil)
            }
        }
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.23
                playback.window.animator().alphaValue = 0
            } completionHandler: {
                MainActor.assumeIsolated { close() }
            }
        } else {
            close()
        }
    }
}

struct MainWindowObserver: NSViewRepresentable {
    let windowDidBecomeKey: (NSWindow) -> Void

    func makeNSView(context: Context) -> WindowObserver {
        let view = WindowObserver()
        view.windowDidBecomeKey = windowDidBecomeKey
        return view
    }

    func updateNSView(_ view: WindowObserver, context: Context) {
        view.windowDidBecomeKey = windowDidBecomeKey
    }

    final class WindowObserver: NSView {
        var windowDidBecomeKey: ((NSWindow) -> Void)?
        private var keyEvent: AnyCancellable?
        private var closeEvent: AnyCancellable?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            keyEvent = nil
            closeEvent = nil
            guard let window else { return }
            let notifications = NotificationCenter.default
            keyEvent = notifications.publisher(for: NSWindow.didBecomeKeyNotification, object: window)
                .sink { [weak self, weak window] _ in
                    if let window { self?.windowDidBecomeKey?(window) }
                }
            closeEvent = notifications.publisher(for: NSWindow.willCloseNotification, object: window)
                .sink { _ in
                    Task { @MainActor in NSApp.terminate(nil) }
                }
            if window.isKeyWindow { windowDidBecomeKey?(window) }
        }
    }
}

private final class LaunchAnimationWindow: NSWindow {
    var skip: (() -> Void)?

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53 {
            skip?()
        } else {
            super.sendEvent(event)
        }
    }
}

private struct LaunchAnimationView: View {
    let player: AVPlayer
    let opacity: Double
    let safeTop: CGFloat
    let skip: () -> Void

    var body: some View {
        LaunchVideoSurface(player: player, opacity: opacity)
            .accessibilityHidden(true)
            .overlay {
                LaunchCaptions(player: player)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .topTrailing) {
                Button("跳过", action: skip)
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .colorScheme(.dark)
                    .help("跳过开屏动画（Esc）")
                    .padding(16)
                    .padding(.top, safeTop)
            }
    }
}

private struct LaunchVideoSurface: NSViewRepresentable {
    let player: AVPlayer
    let opacity: Double

    func makeNSView(context: Context) -> VideoView {
        let view = VideoView()
        view.videoLayer.player = player
        view.layer?.opacity = Float(opacity)
        return view
    }

    func updateNSView(_ view: VideoView, context: Context) {
        view.layer?.opacity = Float(opacity)
    }

    final class VideoView: NSView {
        let videoLayer = AVPlayerLayer()

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            layer?.backgroundColor = NSColor.black.cgColor
            videoLayer.videoGravity = .resizeAspect
            layer?.addSublayer(videoLayer)
        }

        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            videoLayer.frame = bounds
        }
    }
}
