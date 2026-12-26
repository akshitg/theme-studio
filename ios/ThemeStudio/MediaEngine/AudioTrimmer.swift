import AVFoundation
import Foundation

struct AudioTrimResult: Sendable {
    let ringtoneURL: URL
    let alertToneURL: URL
    let durationSeconds: Double
}

enum AudioTrimmerError: LocalizedError {
    case noAudioTrack
    case exportSessionUnavailable
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .noAudioTrack:
            return "The selected file does not contain an audio track."
        case .exportSessionUnavailable:
            return "Could not initialize audio exporter on this device."
        case .exportFailed(let reason):
            return "Audio export failed: \(reason)"
        }
    }
}

/// On-device AVFoundation audio & video-to-audio trimmer enforcing iOS 26's <= 30s ringtone cap.
final class AudioTrimmer: Sendable {
    static let maxRingtoneDuration: Double = 29.5

    /// Compute normalized [0...1] peak amplitude bars for rendering an interactive waveform scrubber.
    func extractWaveform(from url: URL, sampleCount: Int = 120) async throws -> (peaks: [Float], duration: Double) {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let track = tracks.first else { throw AudioTrimmerError.noAudioTrack }

        let reader = try AVAssetReader(asset: asset)
        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        reader.add(output)
        reader.startReading()

        var allSamples: [Float] = []
        while let buffer = output.copyNextSampleBuffer(),
              let block = CMSampleBufferGetDataBuffer(buffer) {
            let length = CMBlockBufferGetDataLength(block)
            var data = Data(count: length)
            data.withUnsafeMutableBytes { ptr in
                if let base = ptr.baseAddress {
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: base)
                }
            }
            let count = length / MemoryLayout<Int16>.size
            data.withUnsafeBytes { raw in
                let ints = raw.bindMemory(to: Int16.self)
                // Downsample stride to keep memory light on long tracks
                let strideStep = max(1, count / 64)
                for i in Swift.stride(from: 0, to: count, by: strideStep) {
                    allSamples.append(abs(Float(ints[i])) / Float(Int16.max))
                }
            }
        }

        guard !allSamples.isEmpty else {
            return (Array(repeating: 0.25, count: sampleCount), max(duration, 1.0))
        }

        let bucketSize = max(1, allSamples.count / sampleCount)
        var peaks: [Float] = []
        peaks.reserveCapacity(sampleCount)
        for i in 0..<sampleCount {
            let start = i * bucketSize
            let end = min(allSamples.count, start + bucketSize)
            if start < end {
                let slice = allSamples[start..<end]
                peaks.append(slice.max() ?? 0.1)
            } else {
                peaks.append(0.05)
            }
        }
        let maxPeak = max(peaks.max() ?? 1.0, 0.01)
        return (peaks.map { max(0.08, $0 / maxPeak) }, max(duration, 1.0))
    }

    /// Trims any user audio or Photos video into an iOS 26-ready .m4a ringtone (<= 29.5s) + 2.5s alert chime.
    func exportRingtoneAndAlert(
        from sourceURL: URL,
        startSeconds: Double,
        durationSeconds: Double,
        fadeEnabled: Bool,
        outputDirectory: URL
    ) async throws -> AudioTrimResult {
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let asset = AVURLAsset(url: sourceURL)
        let totalDuration = try await asset.load(.duration).seconds
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let sourceTrack = tracks.first else { throw AudioTrimmerError.noAudioTrack }

        let safeStart = max(0, min(startSeconds, max(0, totalDuration - 1.0)))
        let clampedDuration = min(Self.maxRingtoneDuration, max(1.0, min(durationSeconds, totalDuration - safeStart)))

        let ringtoneURL = outputDirectory.appendingPathComponent("ringtone.m4a")
        let alertURL = outputDirectory.appendingPathComponent("alert_tone.m4a")

        try await exportSegment(
            sourceTrack: sourceTrack,
            start: safeStart,
            duration: clampedDuration,
            fadeDuration: fadeEnabled ? min(0.5, clampedDuration / 4.0) : 0,
            destinationURL: ringtoneURL
        )

        let alertDuration = min(2.5, clampedDuration)
        try await exportSegment(
            sourceTrack: sourceTrack,
            start: safeStart,
            duration: alertDuration,
            fadeDuration: fadeEnabled ? 0.25 : 0,
            destinationURL: alertURL
        )

        return AudioTrimResult(
            ringtoneURL: ringtoneURL,
            alertToneURL: alertURL,
            durationSeconds: clampedDuration
        )
    }

    private func exportSegment(
        sourceTrack: AVAssetTrack,
        start: Double,
        duration: Double,
        fadeDuration: Double,
        destinationURL: URL
    ) async throws {
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try FileManager.default.removeItem(at: destinationURL)
        }

        let composition = AVMutableComposition()
        guard let compTrack = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw AudioTrimmerError.noAudioTrack
        }

        let timeRange = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 600),
            duration: CMTime(seconds: duration, preferredTimescale: 600)
        )
        try compTrack.insertTimeRange(timeRange, of: sourceTrack, at: .zero)

        let audioMix = AVMutableAudioMix()
        if fadeDuration > 0 {
            let params = AVMutableAudioMixInputParameters(track: compTrack)
            let fadeInRange = CMTimeRange(
                start: .zero,
                duration: CMTime(seconds: fadeDuration, preferredTimescale: 600)
            )
            let fadeOutRange = CMTimeRange(
                start: CMTime(seconds: max(0, duration - fadeDuration), preferredTimescale: 600),
                duration: CMTime(seconds: fadeDuration, preferredTimescale: 600)
            )
            params.setVolumeRamp(fromStartVolume: 0.0, toEndVolume: 1.0, timeRange: fadeInRange)
            params.setVolumeRamp(fromStartVolume: 1.0, toEndVolume: 0.0, timeRange: fadeOutRange)
            audioMix.inputParameters = [params]
        }

        guard let exporter = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetAppleM4A
        ) else {
            throw AudioTrimmerError.exportSessionUnavailable
        }
        exporter.outputURL = destinationURL
        exporter.outputFileType = .m4a
        exporter.audioMix = audioMix

        try await exporter.export(to: destinationURL, as: .m4a)
    }
}
