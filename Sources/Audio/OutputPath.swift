import AppKit
import Foundation

/// Only the selected route lives in the legacy settings fields. Other routes
/// are saved by UID on departure. The empty UID is the system default route.
/// DoP and volume confirmations deliberately never travel between routes.
struct OutputProfile: Codable {
    let exclusive: Bool
    let match: Bool
    let gain: Float
    let gainBeforeMute: Float?

    var boundedGain: Float { gain.isFinite ? max(0, min(1, gain)) : 0 }
}

extension Settings {
    mutating func switchOutput(to target: String, name label: String, allowLouder: Bool = false) {
        guard uid != target else { return }
        if outputProfiles == nil { outputProfiles = [:] }
        outputProfiles?[uid] = OutputProfile(exclusive: exclusive, match: match, gain: gain, gainBeforeMute: gainBeforeMute)
        let saved = outputProfiles?[target]
        let level = saved?.boundedGain ?? 0.25
        // Never unmute, ramp up, or start at full volume just because a
        // different output was selected. Raising gain requires a separate click.
        gain = allowLouder && saved != nil && gain > 0 ? level : min(gain, level)
        gainBeforeMute = gain == 0 ? (level == 0 ? saved?.gainBeforeMute : min(level, 0.25)) : nil
        exclusive = saved?.exclusive ?? false
        match = saved?.match ?? true
        dop = false
        uid = target
        name = target.isEmpty ? "" : label
    }
}

/// A snapshot of the output the host *actually* started. Never infer DoP from a
/// rate, infer exclusive access from the preference, or assert DAC readback.
struct OutputPath {
    let active: Bool
    let direct: Bool
    let dsd: Bool
    let title: String
    let source: String
    let processing: String
    let level: String
    let stream: String
    let device: String
    let verification: String
    let note: String

    static func percent(_ gain: Float) -> String {
        if gain <= 0 { return L("volume.muted") }
        if gain == 1 { return "100%" }
        // Don't round an attenuated value up to unity.
        return gain < 0.005 ? "<1%" : (gain >= 0.995 ? ">99%" : "\(Int((100 * gain).rounded()))%")
    }

    init(_ player: Player, selected: OutputDevice?, unavailable: Bool, pausedForChange: Bool) {
        let song = player.now
        let settings = player.prefs
        let rate = player.actualRate
        active = player.playing && !player.starting && rate > 0 && song != nil
        dsd = song?.isDSD == true
        direct = active && player.dopActive
        source = song?.pretty ?? L("output.noTrackSelected")
        let name = active ? player.deviceName : (selected?.name ?? (unavailable ? L("output.disconnected") : L("output.searching")))
        device = direct ? "USB · " + name : name
        let percent = Self.percent(settings.gain)
        if !active {
            title = player.starting ? L("output.preparing") : (song == nil ? L("output.stopped") : L("output.paused"))
            processing = song == nil ? "—" : (player.usesDoP ? L("output.readyForDoP") : (dsd ? L("output.readyToConvertToPCM") : L("output.readyForPCM")))
            level = player.usesDoP || player.usesInteger ? L("output.bypassedDuringPassthrough") : percent
            stream = "—"
            verification = L("output.noOutputYet")
            if unavailable {
                note = L("output.reconnectTheDeviceOrChooseAnother")
            } else if player.usesDoP {
                note = settings.gain == 0 ? L("output.unmuteBeforeEnablingPassthrough") : L("output.removeYourHeadphonesAndTurnThe")
            } else if pausedForChange {
                note = L("output.outputChangedCheckTheVolumeBefore")
            } else if dsd {
                note = L("output.passthroughIsOffDSDWillPlay")
            } else if let selected {
                note = L("output.deviceRate") + hz(selected.rate) + L("output.playToSeeTheSignalPath")
            } else {
                note = L("output.startPlaybackToSeeTheActual")
            }
            return
        }
        let mode = player.realHog ? L("player.exclusive") : L("player.shared")
        let resampled = !dsd && abs((song?.rate ?? 0) - rate) > 0.1
        title = player.buffering ? L("output.buffering") : (direct ? L("output.dsdPassthrough") : (dsd ? "DSD → PCM" : "PCM"))
        if player.usesInteger {
            processing = L("output.bitPerfectIntegerPCM")
            level = L("output.bypassedUseTheAmp")
            stream = mode + " · " + hz(rate) + L("output.bitDepth", player.engine.live?.bits ?? 0)
            verification = L("output.endToEndUnverified")
            note = L("output.integerFormatsVerifiedOnThisMac")
        } else if direct {
            processing = L("output.doPDSDDataPreserved")
            level = L("output.bypassedUseHardwareVolume")
            stream = mode + L("output.carrier") + hz(rate)
            verification = L("output.endToEndUnverified")
            note = L("output.doPVerifiedOnThisMacCheck")
        } else {
            processing = (dsd ? L("output.dsdToPCM") : (resampled ? L("output.resampled") : L("output.sampleRateMatched"))) + L("output.32BitFloat")
            level =
                settings.gain > 0
                ? percent + String(format: "  ·  %.2f dB", 20 * log10(Double(settings.gain))) : percent
            stream = mode + " · PCM " + hz(rate)
            if (player.engine.live?.gain ?? 1) != 1 {
                verification = L("output.audioProcessed")
                note = L("output.loudnessGainIsActiveSeePlayback")
            } else if dsd || resampled || settings.gain != 1 {
                verification = L("output.audioProcessed")
                if dsd {
                    note = L("output.dsdIsPlayingAsPCMEnable")
                } else if resampled {
                    if !player.realHog {
                        note = L("output.sharedOutputUsesTheDevicesCurrent")
                    } else if !settings.match {
                        note = L("output.sampleRateMatchingIsOffAudio")
                    } else {
                        note = L("output.theDeviceCouldntMatchTheSource")
                    }
                } else {
                    note = L("output.tingyuIsAdjustingPCMVolumeWhich")
                }
            } else {
                verification = L("output.endToEndUnverified")
                note = player.realHog ? L("output.sampleRateMatchedAt0DB") : L("output.sharedOutputMayIncludeSystemMixing")
            }
        }
    }
}

/// Read-only: no hog, no rate switch and no audio output. Test the same
/// header and first frames used by the player, not just a file extension.
enum DoPPreflight {
    static func inspect(_ track: Track, uid: String) throws -> (DoPFormat, OutputDevice?) {
        let reader = try DoPReader(path: track.path, offset: track.start)
        var samples = [UInt16](repeating: 0, count: 2048)
        guard abs(reader.rate * 16 - track.rate) < 0.1, try reader.read(&samples, frames: 1024) > 0 else {
            throw NSError(domain: "Tingyu.DSD", code: 1, userInfo: [NSLocalizedDescriptionKey: L("output.theFileChangedRefreshYourLibrary")])
        }
        let selected = uid.isEmpty ? nil : AudioEngine.devices().first { $0.uid == uid }
        return (reader.format, selected)
    }

    static func report(_ format: DoPFormat, device: OutputDevice?, settings: Settings) -> String {
        let source = L("dop.carrierRequired", format.label, hz(format.carrierRate))
        guard !settings.uid.isEmpty else { return source + L("output.selectADoPCapableUSBDevice") }
        guard let device else { return source + L("output.theSelectedDeviceIsDisconnected") }
        guard device.dopFormats.contains(format) else {
            let available = device.hasDoPCarrier ? L("output.availableCarrierRatesSupport", device.dopLevels) : ""
            return source + [L("dop.missingCarrier", device.name), available, L("output.turnOffPassthroughToPlayAs")]
                .filter { !$0.isEmpty }.joined(separator: " ")
        }
        let mode = settings.dop ? L("output.exclusiveAccessAndDeviceFormatWill") : L("output.passthroughIsOffPlaybackWillConvert")
        return source + L("dop.confirmSupport", device.name) + " " + mode
    }
}
extension Player {
    func inspectDoP(_ track: Track) {
        guard library.canAccess(track.path) else { message(L("output.reconnectTheOriginalNASShareFirst")); return }
        guard !checkingDSD else {
            message(L("output.checkingPassthrough"))
            return
        }
        checkingDSD = true
        let uid = prefs.uid
        message(L("output.readingTheSourceAndSupportedDevice"), seconds: 1.5)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try DoPPreflight.inspect(track, uid: uid) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.checkingDSD = false
                guard self.prefs.uid == uid else {
                    self.message(L("output.outputDeviceChangedCheckAgain"))
                    return
                }
                let alert = NSAlert()
                alert.messageText = L("output.dsdPassthroughCheck")
                var report = "\(track.title) · \(track.pretty)\n\n"
                switch result {
                case .failure(let error): report += error.localizedDescription
                case .success(let (format, device)):
                    report += DoPPreflight.report(format, device: device, settings: self.prefs)
                }
                alert.informativeText = report + L("dop.silentCheck")
                alert.addButton(withTitle: L("action.ok"))
                alert.beginSheetModal(for: self.window)
            }
        }
    }
}
