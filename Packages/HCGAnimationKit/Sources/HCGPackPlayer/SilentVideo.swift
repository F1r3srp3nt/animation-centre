//
//  SilentVideo.swift
//  HCGPackPlayer — Hakmi Capital Group
//
//  Backgrounds are silent by construction, not by volume: the player is given a composition that contains ONLY the
//  source's video track. With no audio track in the item, AVFoundation has no audio to decode or render, so it does
//  not open or run an audio output for it (muting alone still runs audio I/O at zero volume).
//
//  Audio is not supported in format v1. Any future audio support must be an explicit opt-in (a new format key plus a
//  user setting); it must not reuse this path.
//

#if os(macOS)
import AVFoundation
import Foundation
import HCGAnimationPack

public enum SilentVideo {
    /// A composition holding only the video track of the file at `url`, at its original times and orientation.
    public static func asset(for url: URL) async throws -> AVComposition {
        let source = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let video = try await source.loadTracks(withMediaType: .video).first else {
            throw PackError(.mediaUnplayable, "\(url.lastPathComponent) has no video track.")
        }
        let (range, transform) = try await video.load(.timeRange, .preferredTransform)
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw PackError(.mediaUnplayable, "The video could not be prepared.")
        }
        try track.insertTimeRange(range, of: video, at: range.start)
        track.preferredTransform = transform
        return composition
    }

    /// Number of audio tracks in an asset that a player would render (0 for `asset(for:)`'s result).
    public static func audioTrackCount(_ asset: AVAsset) async -> Int {
        (try? await asset.loadTracks(withMediaType: .audio).count) ?? 0
    }
}
#endif
