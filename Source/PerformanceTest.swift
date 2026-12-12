#if DEBUG
    import AppKit
    import CoreAudio
    private func metrics() -> (cpu: Double, time: Double, memory: Double) {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
        var info = task_vm_info()
        var n = mach_msg_type_number_t(MemoryLayout<task_vm_info>.stride / 4)
        _ = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { buf in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), buf, &n)
            }
        }
        return (
            seconds(usage.ru_utime) + seconds(usage.ru_stime), ProcessInfo.processInfo.systemUptime,
            Double(info.phys_footprint) / 1e6
        )
    }
    extension Player {
        func measureIdle() {
            let start = metrics()
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) {
                let end = metrics()
                print("Idle over 4s: CPU %", 100 * (end.cpu-start.cpu)/(end.time-start.time), "footprint MB", end.memory)
                NSApp.terminate(nil)
            }
        }
        func measure(_ file: String) {
            var devices = [AudioDeviceID](repeating: 0, count: 128)
            let n = tyDevices(&devices, 128)
            var name = [CChar](repeating: 0, count: 2048)
            var uid = name
            guard
                let id = devices.prefix(Int(n)).first(where: {
                    tyIdentity($0, &uid, &name, 2048) && String(cString: name) == "DX5 II"
                })
            else {
                print("No DX5 II")
                NSApp.terminate(nil)
                return
            }
            func property(_ key: AudioObjectPropertySelector) -> Int32? {
                var addr = AudioObjectPropertyAddress(
                    mSelector: key, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
                var size: UInt32 = 4
                var v: Int32 = 0
                guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &v) == noErr else { return nil }
                return v
            }
            let key = String(cString: uid)
            let original = tyRate(id)
            let before = metrics()
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                let idle = metrics()
                print("Idle CPU %", 100 * (idle.cpu - before.cpu) / (idle.time - before.time), "footprint MB", idle.memory)
                guard property(kAudioDevicePropertyDeviceIsRunningSomewhere) == 0,
                    property(kAudioDevicePropertyHogMode) == -1
                else {
                    print("Skipping busy DAC")
                    NSApp.terminate(nil)
                    return
                }
                let t = Track(
                    path: file, title: "数字静音", artist: "集成测试", album: "静音", format: "FLAC", rate: 44100, bits: 16,
                    duration: 30)
                self.prefs.uid = key
                self.prefs.exclusive = false
                self.prefs.name = "DX5 II"
                self.engine.volume = 0
                self.prefs.gain = 0
                self.play([t], 0)
                let ticker = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { _ in
                    self.tick()
                    self.window.displayIfNeeded()
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    guard !self.starting, self.playing, self.elapsed > 1 else {
                        print("Skipped", self.banner)
                        NSApp.terminate(nil)
                        return
                    }
                    let start = metrics()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 14) {
                        let end = metrics()
                        ticker.invalidate()
                        print(
                            "Playing CPU %", 100 * (end.cpu - start.cpu) / (end.time - start.time), "footprint MB",
                            end.memory, "elapsed", self.elapsed, "rate", self.actualRate)
                        self.pause()
                        precondition(!self.playing && self.elapsed > 14 && self.elapsed < 21 && tyRate(id) == original)
                        NSApp.terminate(nil)
                    }
                }
            }
        }
    }
#endif
