import Foundation

/// One logical run, even when seeking or pausing reopens the audio engine.
/// Only committed listening time and the once-only latch survive a relaunch.
/// Cursor belongs to a single render session and must never be restored.
struct PlayProgress: Codable {
    let trackID: String
    private(set) var heard = 0.0
    private(set) var counted = false
    private var cursor: Double?
    private var lastSample = DispatchTime.now().uptimeNanoseconds

    private enum CodingKeys: String, CodingKey { case trackID, heard, counted }

    init(trackID: String, from: Double, resuming prior: PlayProgress?) {
        self.trackID = trackID
        if let prior, prior.trackID == trackID {
            heard = prior.heard.isFinite ? min(30, max(0, prior.heard)) : 0
            counted = prior.counted
        }
        if from.isFinite && from >= 0 { cursor = from }
    }

    /// Gapless transitions have already reset the public render clock. Limit
    /// the inferred final fraction to elapsed time plus one callback buffer,
    /// so stale duration tags cannot turn a truncated file into a long play.
    func boundaryPosition(duration: Double) -> Double {
        guard let cursor, duration.isFinite else { return 0 }
        let now = DispatchTime.now().uptimeNanoseconds
        let recent = now >= lastSample ? Double(now - lastSample) / 1e9 : 0
        return min(duration, cursor + recent + 0.15)
    }

    /// Subtract two positions in the SAME session. The engine advances these
    /// using rendered frames only, so a seek, prefetch or underrun adds nothing.
    mutating func observe(position: Double, duration: Double) -> Bool {
        lastSample = DispatchTime.now().uptimeNanoseconds
        guard !counted, let cursor, duration.isFinite, duration > 0,
            position.isFinite, position > cursor, cursor < duration else { return false }
        let rendered = min(duration, position)
        self.cursor = rendered
        let threshold = min(30, duration / 2)
        heard = min(threshold, heard + (rendered - cursor))
        // Frame-to-second round trips can differ by a small fraction of a sample.
        guard heard + 1e-9 >= threshold else { return false }
        counted = true
        return true
    }
}

extension Player {
    /// Called before replacing a session, including a seek in a playing song.
    func preparePlayCount(_ track: Track, continuing: Bool) {
        samplePlayCount()
        if !continuing || prefs.playProgress?.trackID != track.id { prefs.playProgress = nil }
    }

    /// Only a successful engine start opens a new render cursor. Never infer
    /// listening time from a saved seek location, even in a pre-1.7 library.
    func beginPlayCount(_ track: Track, from position: Double) {
        prefs.playProgress = PlayProgress(trackID: track.id, from: position, resuming: prefs.playProgress)
    }

    /// Called by the existing playback timer, also when the window is hidden.
    func samplePlayCount() {
        guard playing, !starting, let track = now else { return }
        let counting = prefs.playProgress?.counted == false
        guard counting || listeningRun != nil else { return }
        let seconds = engine.position
        listeningRun?.observe(seconds)
        if counting { recordListening(track, until: seconds) }
    }

    /// On a gapless join the engine has already rebased its clock to the new
    /// item. Only the previous item's unobserved tail belongs to the old run.
    func joinPlayCount(_ track: Track) {
        if let previous = now, playing, !starting, let progress = prefs.playProgress, !progress.counted {
            recordListening(previous, until: progress.boundaryPosition(duration: previous.duration))
        }
        // A repeat or a duplicate queue entry may have the same track ID.
        prefs.playProgress = PlayProgress(trackID: track.id, from: 0, resuming: nil)
    }

    /// Errors never synthesize a successful ending. A manual retry can reuse
    /// the last checkpoint, including the latch of an already counted run.
    func endPlayCount(failed: Bool) {
        guard !failed else { return }
        samplePlayCount()
        prefs.playProgress = nil
    }

    private func recordListening(_ track: Track, until seconds: Double) {
        let id = track.id
        guard !id.isEmpty, prefs.playProgress?.trackID == id,
            prefs.playProgress?.observe(position: seconds, duration: track.duration) == true else { return }
        let previous = prefs.playCounts?[id] ?? 0
        let maximum = Int(Int32.max)
        let updated = previous >= maximum ? maximum : max(0, previous) + 1
        if previous != updated {
            if prefs.playCounts == nil { prefs.playCounts = [:] }
            prefs.playCounts?[id] = updated
            playCountDidChange()
        }
        // Persist the count and its latch in the same atomic settings snapshot.
        save()
    }
}
