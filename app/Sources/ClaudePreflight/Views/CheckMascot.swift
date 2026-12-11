import AppKit
import ImageIO
import SwiftUI

struct CheckMascot: View {
    let running: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var clip: MascotClip?
    @State private var startedAt = Date.now

    private var action: String { running ? "search" : "waiting" }
    private var animatedAction: String? { reduceMotion || scenePhase != .active ? nil : action }

    var body: some View {
        ZStack {
            Circle()
                .fill(PreflightTheme.highlight.opacity(0.09))
                .frame(width: 180, height: 180)
            Circle()
                .strokeBorder(PreflightTheme.accent.opacity(0.23), style: StrokeStyle(lineWidth: 1, dash: [2, 5]))
                .frame(width: 218, height: 218)
            Circle()
                .strokeBorder(PreflightTheme.accent.opacity(0.20))
                .frame(width: 192, height: 192)

            if running && !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 24, paused: scenePhase != .active)) { phase in
                    let turn = phase.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.7) / 1.7
                    Circle()
                        .trim(from: 0, to: 0.24)
                        .stroke(PreflightTheme.accent.opacity(0.55), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .frame(width: 192, height: 192)
                        .rotationEffect(.degrees(turn * 360))
                }
            }

            artwork
                .frame(width: 208, height: 208)
        }
        .frame(width: 228, height: 223)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(running ? "克劳德娘正在查找" : "克劳德娘")
        .accessibilityAddTraits(.isImage)
        .task(id: animatedAction) {
            clip = nil
            guard let name = animatedAction, let url = Self.resource(name, suffix: "webp") else { return }
            let loader = Task.detached(priority: .userInitiated) { MascotClip.load(name: name, from: url) }
            let loaded = await withTaskCancellationHandler {
                await loader.value
            } onCancel: {
                loader.cancel()
            }
            guard !Task.isCancelled else { return }
            startedAt = .now
            clip = loaded
        }
    }

    @ViewBuilder private var artwork: some View {
        if let clip, clip.name == animatedAction {
            TimelineView(.animation(minimumInterval: 1.0 / 24)) { phase in
                Image(decorative: clip.image(at: phase.date.timeIntervalSince(startedAt)), scale: 1)
                    .resizable()
                    .scaledToFit()
            }
        } else if let url = Self.resource(action, suffix: "png"), let poster = NSImage(contentsOf: url) {
            Image(nsImage: poster)
                .resizable()
                .scaledToFit()
        } else {
            Image(systemName: "shield.lefthalf.filled")
                .font(.system(size: 45, weight: .medium))
                .foregroundStyle(PreflightTheme.accent)
        }
    }

    private static func resource(_ name: String, suffix: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: suffix, subdirectory: "ClaudeMascot")
    }
}

private struct MascotClip {
    struct Frame {
        let image: CGImage
        let end: TimeInterval
    }

    let name: String
    let frames: [Frame]
    let duration: TimeInterval

    static func load(name: String, from url: URL) -> MascotClip? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        var frames: [Frame] = []
        var duration: TimeInterval = 0
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary

        for index in 0..<CGImageSourceGetCount(source) {
            guard !Task.isCancelled, let image = CGImageSourceCreateImageAtIndex(source, index, options) else { return nil }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any]
            let webp = properties?[kCGImagePropertyWebPDictionary as String] as? [String: Any]
            let delay = webp?[kCGImagePropertyWebPUnclampedDelayTime as String] as? Double ?? 1.0 / 12
            duration += delay.isFinite && delay > 0 ? delay : 1.0 / 12
            frames.append(Frame(image: image, end: duration))
        }
        guard !frames.isEmpty else { return nil }
        return MascotClip(name: name, frames: frames, duration: duration)
    }

    func image(at elapsed: TimeInterval) -> CGImage {
        let offset = max(0, elapsed).truncatingRemainder(dividingBy: duration)
        return (frames.first { $0.end > offset } ?? frames[0]).image
    }
}
