import Cocoa

extension Player {
    private var volumeIcon: String {
        prefs.gain == 0
            ? "speaker.slash.fill"
            : prefs.gain < 0.4 ? "speaker.wave.1.fill" : prefs.gain < 0.75 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }

    private var volumeLabel: String {
        prefs.gain == 0 ? "0%" : OutputPath.percent(prefs.gain)
    }

    private func scrollVolume(_ event: NSEvent) {
        // Ignore inertial scrolling when a list scroll ends over the transport.
        guard !volumeLocked, event.momentumPhase.isEmpty, event.scrollingDeltaY != 0,
              abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) else { return }
        let delta = event.scrollingDeltaY * (event.isDirectionInvertedFromDevice ? -1 : 1)
        let step = event.hasPreciseScrollingDeltas ? max(-0.03, min(0.03, delta / 1000)) : (delta > 0 ? 0.01 : -0.01)
        gain(CGFloat(prefs.gain) + step)
    }

    func volumeButton(_ c: Surface, _ speaker: R, _ tint: Color) {
        if volumeLocked {
            c.button("lock.fill", speaker, 13, tint.withAlphaComponent(0.65), L("volume.volumeBypassedAdjustOnYourAmp")) {
                self.message(L("volume.adjustVolumeOnYourAmpDuring"))
            }
            return
        }
        c.wheel = (speaker, { [weak self] in self?.scrollVolume($0) })
        c.button(volumeIcon, speaker, 16, tint, L("volume.adjust", volumeLabel)) { [weak self, weak c] in
            guard let c else { return }
            self?.showVolume(at: speaker, in: c)
        }
    }

    private var unmutedGain: Float { prefs.gainBeforeMute ?? 0.25 }

    func volumePanel() -> Surface {
        let panel = Surface(frame: R(x: 0, y: 0, width: 58, height: 190))
        panel.paint = { [weak self] c in
            guard let self, !self.volumeLocked else { return }
            let x = c.bounds.midX
            label(self.volumeLabel, R(x: 0, y: 7, width: c.bounds.width, height: 20), 12, ink, .medium, .center, true)
            let track = R(x: x - 18, y: 37, width: 36, height: 104)
            c.slider(track, Double(self.prefs.gain), ink, L("volume.dragToAdjustVolume"), vertical: true) { [weak self] value, _ in
                self?.gain(value)
            }
            let tip = self.prefs.gain > 0 ? L("volume.mute") : L("volume.unmute", OutputPath.percent(self.unmutedGain))
            c.button(self.volumeIcon, R(x: x - 18, y: 150, width: 36, height: 34), 16, ink, tip) { [weak self] in
                guard let self else { return }
                self.gain(self.prefs.gain > 0 ? 0 : CGFloat(self.unmutedGain))
            }
            c.wheel = (c.bounds, { [weak self] in self?.scrollVolume($0) })
        }
        return panel
    }

    private func showVolume(at speaker: R, in view: Surface) {
        guard !volumeLocked else { return }
        if let old = volumePopover, old.isShown {
            old.close()
            return
        }
        let panel = NSPopover()
        volumePopover = panel
        let controller = NSViewController()
        controller.view = volumePanel()
        panel.contentViewController = controller
        panel.behavior = .transient
        panel.appearance = window.appearance ?? NSApp.appearance
        panel.show(relativeTo: speaker, of: view, preferredEdge: .minY)
    }

    func refreshVolumePopover() {
        guard let panel = volumePopover, panel.isShown else { return }
        if volumeLocked { panel.close() }
        else { panel.contentViewController?.view.needsDisplay = true }
    }
}
