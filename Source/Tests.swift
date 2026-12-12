#if DEBUG
    import Cocoa
    let began = ProcessInfo.processInfo.systemUptime
    extension Player {
        func testing() -> Bool {
            let env = ProcessInfo.processInfo.environment
            guard let target = env["TINGYU_TEST"], env["TINGYU_HOME"] != nil else { return false }
            let dir = URL(fileURLWithPath: target, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            func delay(_ t: Double, _ block: @escaping () -> Void) {
                DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: block)
            }
            func snap(_ name: String, _ v: NSView? = nil) {
                let view = v ?? root
                window.displayIfNeeded()
                view.layoutSubtreeIfNeeded()
                guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError("bitmap") }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try! bitmap.representation(using: .png, properties: [:])!.write(
                    to: dir.appendingPathComponent(name + ".png"))
            }
            var timeout = 0
            func wait(_ cond: @escaping () -> Bool, _ run: @escaping () -> Void) {
                timeout += 1
                if timeout > 1200 { fatalError("timeout \(self.library.status) \(self.catalog.display.count)") }
                if cond() { run() } else { delay(0.02) { wait(cond, run) } }
            }
            let t0 = ProcessInfo.processInfo.systemUptime
            print("ready \(t0-began)")
            checkAlbums()
            if env["CHECK_DISCS"] != nil {
                wait({ !self.library.scanning && self.catalog.display.count == 32 }) {
                    precondition(self.catalog.albums.count == 1)
                    self.prefs.style = 1
                    self.applyAppearance()
                    let album = self.catalog.albums[0]
                    precondition(album.discs.map { $0.range.count } == [16,16])
                    let cover = album.first.albumCoverTrack
                    let keys = [cover,album.songs[0],album.songs[16]]
                    keys.forEach { _ = self.art($0) }
                    wait({ keys.allSatisfy { self.art($0) != nil } }) {
                        snap("wall")
                        self.viewAlbum(album)
                        snap("double")
                        self.scroll.contentView.scroll(to: P(x: 0, y: 885))
                        self.scroll.reflectScrolledClipView(self.scroll.contentView)
                        snap("second")
                        print("Two discs, 16 + 16, shared and per-disc pictures decoded. No playback.")
                        NSApp.terminate(nil)
                    }
                }
                return true
            }
            if let directory = env["DOP_INDEX"] {
                self.library.add([URL(fileURLWithPath: directory, isDirectory: true)])
                wait({ !self.library.scanning && self.catalog.display.count == 3 }) {
                    let sources = self.catalog.display
                    precondition(Set(sources.map(\.format)) == Set(["DSD64", "DSD128", "DSD256"]))
                    for t in sources {
                        let reader = try! DoPReader(path: t.path, offset: 0)
                        precondition(t.isDSD && t.rate == reader.rate * 16)
                        precondition(abs(Double(reader.totalFrames) / reader.rate - t.duration) < 0.012)
                    }
                    print("DSD import passed", sources.map(\.pretty))
                    NSApp.terminate(nil)
                }
                return true
            }
            if env["DOP_UI"] != nil {
                // Offscreen fixture only. Never open a device, read a song or start the engine.
                delay(0.32) {
                    let original = self.prefs
                    var legacy = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as! [String: Any]
                    legacy.removeValue(forKey: "directDSD")
                    let decoded = try! JSONDecoder().decode(Settings.self, from: JSONSerialization.data(withJSONObject: legacy))
                    precondition(!decoded.dop && decoded.gain == original.gain)
                    self.prefs.uid = "test.dx5"
                    self.prefs.name = "DX5 II"
                    self.prefs.exclusive = true
                    self.prefs.style = 1
                    self.applyAppearance()
                    let t = Track(path: "/example/record.dsf", title: "远岸", artist: "听屿试听", album: "潮汐之间",
                                  format: "DSD128", rate: 5_644_800, bits: 1, duration: 121)
                    self.now = t
                    self.queue = [t]
                    self.layout()
                    func panel(_ file: String) {
                        let controller = self.testOutputPanel()
                        let v = controller.view
                        v.appearance = NSApp.appearance
                        self.root.addSubview(v)
                        withExtendedLifetime(controller) { snap(file, v) }
                        v.removeFromSuperview()
                    }
                    panel("dop-off")
                    self.prefs.dop = true
                    let persisted = try! JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(self.prefs))
                    precondition(persisted.dop && !self.dopConfirmed)
                    self.deviceName = "DX5 II"
                    self.realHog = true
                    self.playing = true
                    self.actualRate = 352800
                    precondition(self.dopActive && self.volumeLocked)
                    self.redraw()
                    snap("dop-bar", self.bar)
                    panel("dop-on")
                    self.prefs.style = 2
                    self.applyAppearance()
                    panel("dop-dark")
                    self.full = true
                    self.layout()
                    snap("dop-now")
                    self.playing = false
                    self.now = nil
                    self.prefs = original
                    print("Passed DoP UI and settings migration")
                    NSApp.terminate(nil)
                }
                return true
            }
            if let path = env["SILENT_TEST"] {
                wait({ self.catalog.display.count == 50000 }) { delay(1) { self.measure(path) } }
                return true
            }
            if env["BENCH"] != nil {
                wait({ self.catalog.albums.count == 5000 }) {
                    print("loaded", ProcessInfo.processInfo.systemUptime - t0, self.catalog.display.count)
                    delay(0.35) {
                        let s = ProcessInfo.processInfo.systemUptime
                        self.search.stringValue = "远岸"
                        self.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
                        wait({ self.catalog.display.count == 4900 }) {
                            self.window.displayIfNeeded()
                            print("search incl drawing", ProcessInfo.processInfo.systemUptime - s)
                            snap("result")
                            self.scroll.contentView.scroll(to: P(x: 0, y: 32000))
                            self.scroll.reflectScrolledClipView(self.scroll.contentView)
                            self.window.displayIfNeeded()
                            snap("scrolled")
                            print("scrolled", self.page.visibleRect, self.page.hits.count)
                            self.navigate(3)
                            wait({ self.catalog.display.count == 50000 }) {
                                self.scroll.contentView.scroll(to: P(x: 0, y: 2_000_000))
                                self.scroll.reflectScrolledClipView(self.scroll.contentView)
                                self.window.displayIfNeeded()
                                snap("songs")
                                delay(1) { NSApp.terminate(nil) }
                            }
                        }
                    }
                }
                return true
            }
            if env["RESTORE"] != nil {
                wait({ self.catalog.display.count == 3 }) {
                    precondition(self.now != nil && self.queue.count == 3 && self.prefs.liked.count == 1 && !self.playing)
                    print("Restored state", self.position)
                    NSApp.terminate(nil)
                }
                return true
            }
            delay(0.24) {
                self.prefs.style = 1
                self.applyAppearance()
                snap("empty")
                let demoButton = self.page.hits.first { $0.tip.contains("添加本机试听曲") }!
                demoButton.click()
                wait({ self.catalog.display.count == 3 && !self.library.scanning }) {
                    self.banner = ""
                    for t in self.library.tracks { _ = self.art(t) }
                    delay(0.35) {
                        snap("album")
                        let songs = self.catalog.display
                        let t = songs.first { $0.title.contains("远岸") } ?? songs[0]
                        self.setQueue(songs)
                        self.cursor = songs.firstIndex { $0.id == t.id }!
                        self.now = t
                        self.position = 3.2
                        self.like(t)
                        self.viewAlbum(self.catalog.albums.first { $0.first.id == t.id }!)
                        let previousExclusive = self.prefs.exclusive
                        self.prefs.exclusive = true
                        self.redraw()
                        snap("lightDetail")
                        self.prefs.style = 2
                        self.applyAppearance()
                        snap("detail")
                        self.side.hits.first { $0.tip == "文件夹" }!.click()
                        wait({ self.catalog.tree.count >= 4 }) {
                            snap("folder")
                            let folderButton = self.folders.hits.first { $0.tip == parent(t.path) }!
                            folderButton.click()
                            wait({ self.catalog.display.count == 1 }) {
                                precondition(self.folder == parent(t.path))
                                snap("folderSelection")
                                self.prefs.exclusive = previousExclusive
                                self.toggleFull()
                                snap("listening")
                                self.toggleMini()
                                snap("mini")
                                self.toggleMini()
                                self.full = false
                                self.navigate(7)
                                wait({ self.catalog.display.count == 3 }) {
                                    self.window.setContentSize(NSSize(width: 940, height: 620))
                                    self.layout()
                                    snap("queue")
                                    self.prefs.style = 1
                                    self.applyAppearance()
                                    self.navigate(1)
                                    wait({ self.catalog.display.count == 3 }) {
                                        snap("small")
                                        self.save(true)
                                        precondition(self.query.isEmpty)
                                        print("UI test passed", self.library.tracks.map { $0.pretty })
                                        NSApp.terminate(nil)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            return true
        }
    }
#endif
