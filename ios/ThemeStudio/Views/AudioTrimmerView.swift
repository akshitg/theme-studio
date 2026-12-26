import AVFoundation
import SwiftUI

/// Interactive waveform ringtone trimmer locked strictly <= 29.5s for iOS 26's native Share Sheet ringtones.
struct AudioTrimmerView: View {
    let sourceURL: URL
    @Binding var startSeconds: Double
    @Binding var durationSeconds: Double
    @Binding var fadeEnabled: Bool

    @State private var peaks: [Float] = Array(repeating: 0.25, count: 90)
    @State private var totalDuration: Double = 30.0
    @State private var isPlaying = false
    @State private var player: AVAudioPlayer?

    private let trimmer = AudioTrimmer()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Ringtone Clip (max 29.5s)", systemImage: "waveform")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(String(format: "%.1fs – %.1fs (%.1fs)", startSeconds, startSeconds + durationSeconds, durationSeconds))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            // Waveform bars with highlighted selection window
            GeometryReader { geo in
                HStack(alignment: .center, spacing: 2) {
                    ForEach(Array(peaks.enumerated()), id: \.offset) { idx, peak in
                        let ratio = Double(idx) / Double(max(1, peaks.count))
                        let t = ratio * totalDuration
                        let inWindow = t >= startSeconds && t <= (startSeconds + durationSeconds)
                        Capsule()
                            .fill(inWindow ? Color.orange : Color.secondary.opacity(0.32))
                            .frame(height: max(6, CGFloat(peak) * geo.size.height))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(height: 54)
            .padding(.horizontal, 8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))

            VStack(spacing: 8) {
                HStack {
                    Text("Start")
                        .font(.caption)
                        .frame(width: 48, alignment: .leading)
                    Slider(
                        value: $startSeconds,
                        in: 0...max(0.5, totalDuration - 1.0),
                        step: 0.5
                    )
                    .onChange(of: startSeconds) { _, newStart in
                        let remaining = max(1.0, totalDuration - newStart)
                        durationSeconds = min(durationSeconds, min(AudioTrimmer.maxRingtoneDuration, remaining))
                    }
                }

                HStack {
                    Text("Length")
                        .font(.caption)
                        .frame(width: 48, alignment: .leading)
                    Slider(
                        value: $durationSeconds,
                        in: 1.0...min(AudioTrimmer.maxRingtoneDuration, max(1.5, totalDuration - startSeconds)),
                        step: 0.5
                    )
                }
            }

            HStack {
                Toggle("Smooth fade in/out", isOn: $fadeEnabled)
                    .font(.caption)
                Spacer()
                Button {
                    togglePreview()
                } label: {
                    Label(isPlaying ? "Stop" : "Preview", systemImage: isPlaying ? "stop.fill" : "play.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        .task(id: sourceURL) {
            if let result = try? await trimmer.extractWaveform(from: sourceURL, sampleCount: 84) {
                peaks = result.peaks
                totalDuration = result.duration
                startSeconds = 0
                durationSeconds = min(AudioTrimmer.maxRingtoneDuration, result.duration)
            }
        }
        .onDisappear {
            player?.stop()
        }
    }

    private func togglePreview() {
        if isPlaying {
            player?.stop()
            isPlaying = false
            return
        }
        do {
            let p = try AVAudioPlayer(contentsOf: sourceURL)
            p.currentTime = startSeconds
            p.play()
            player = p
            isPlaying = true
            Task {
                try? await Task.sleep(for: .seconds(durationSeconds))
                if player === p {
                    p.stop()
                    isPlaying = false
                }
            }
        } catch {
            isPlaying = false
        }
    }
}
