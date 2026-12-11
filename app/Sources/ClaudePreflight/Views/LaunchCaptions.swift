import AVFoundation
import SwiftUI

struct LaunchCaptions: View {
    let player: AVPlayer
    @State private var playbackTime: Double = 0
    @State private var timeObserver: Any?

    private struct Cue {
        let text: String
        let time: Range<Double>
    }

    // Dialogue and timecodes for the original intro.mp4 by wynneceles.
    private static let cues = [
        Cue(text: "Under the moonlight... the blade awakens.", time: 4.087..<7.189),
        Cue(text: "I am Claude. Ask me anything.", time: 8.281..<11.3),
    ]

    var body: some View {
        GeometryReader { geometry in
            if let cue = Self.cues.first(where: { $0.time.contains(playbackTime) }) {
                let picture = AVMakeRect(
                    aspectRatio: CGSize(width: 16, height: 9),
                    insideRect: CGRect(origin: .zero, size: geometry.size)
                )
                let timeFromEdge = min(playbackTime - cue.time.lowerBound, cue.time.upperBound - playbackTime)
                Text(cue.text)
                    .font(.custom("BodoniSvtyTwoITCTT-BookIta", fixedSize: picture.width * 0.038))
                    .foregroundStyle(.white)
                    .shadow(color: .black, radius: 1, y: 1)
                    .shadow(color: .black.opacity(0.85), radius: 8, y: 2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(width: picture.width * 0.88)
                    .position(x: picture.midX, y: picture.maxY - picture.height * 0.15)
                    .opacity(min(1, timeFromEdge / 0.5))
            }
        }
        .onAppear {
            timeObserver = player.addPeriodicTimeObserver(
                forInterval: CMTime(value: 1, timescale: 30), queue: .main
            ) { [time = $playbackTime] position in
                time.wrappedValue = position.seconds
            }
        }
        .onDisappear {
            if let timeObserver {
                player.removeTimeObserver(timeObserver)
                self.timeObserver = nil
            }
        }
    }
}
