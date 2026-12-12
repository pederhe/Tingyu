import Cocoa

extension Player {
    func controls(_ c: Surface, _ r: R, large: Bool = false) {
        let active = large ? Color.white : accent
        let fg = large ? Color.white : ink
        let center = r.midY
        let w: CGFloat = large ? 54 : 32
        let idle = !large && now == nil
        func b(_ i: Int, _ symbol: String, _ tip: String, _ chosen: Bool = false, _ click: @escaping () -> Void) {
            let p = r.minX + CGFloat(i) * r.width / 4
            let secondary = i == 0 || i == 4
            let size: CGFloat = i == 2 ? (large ? 34 : 19) : secondary ? (large ? 19 : 12) : (large ? 23 : 15)
            let opacity: CGFloat = idle ? (secondary ? 0.38 : 0.55) : (secondary ? 0.72 : 1)
            let tint = chosen ? active : fg.withAlphaComponent(opacity)
            c.button(symbol, R(x: p - w / 2, y: center - w / 2, width: w, height: w), size, tint, tip, click)
            if chosen { box(R(x: p - 2, y: center + w / 2 - 1, width: 4, height: 4), 2, tint) }
        }
        b(0, "shuffle", "随机播放", prefs.shuffle) {
            self.prefs.shuffle.toggle()
            self.engine.queueChanged()
            self.historyBack = []
            self.save()
            self.redraw()
        }
        b(1, large ? "backward.end.fill" : "backward.fill", "上一首") { self.prev() }
        b(2, playing ? "pause.fill" : "play.fill", playing ? "暂停  空格" : "播放  空格") { self.toggle() }
        b(3, large ? "forward.end.fill" : "forward.fill", "下一首") { self.next() }
        b(4, prefs.loop == 2 ? "repeat.1" : "repeat", ["顺序播放", "列表循环", "单曲循环"][prefs.loop], prefs.loop != 0) {
            self.prefs.loop = (self.prefs.loop + 1) % 3
            self.engine.queueChanged()
            self.save()
            self.redraw()
            self.message(["顺序播放", "列表循环", "单曲循环"][self.prefs.loop], seconds: 1.3)
        }
    }
    func scrub(_ c: Surface, _ t: Track, _ r: R, _ tint: Color) {
        let value = t.duration > 0 ? elapsed / t.duration : 0
        c.slider(r, value, tint, "拖动以跳转") { value, done in
            guard self.now?.id == t.id else { return }
            if done {
                self.seek(t.duration * value)
            } else {
                self.preview = t.duration * value
                self.tick()
            }
        }
    }
    func volumeMenu() {
        guard !volumeLocked else {
            message("DSD 直通时请用耳放调节音量，按空格可暂停。")
            return
        }
        let m = NSMenu()
        m.option("听屿音量  \(Int(round(prefs.gain*100)))%")
        m.sep()
        for v in [100, 90, 80, 70, 60, 50, 40, 30, 25, 20, 15, 10, 5, 0] {
            m.option(v == 0 ? "静音" : "\(v)%", Int(round(prefs.gain * 100)) == v) {
                self.gain(Double(v) / 100)
                self.redraw()
            }
        }
        m.show()
    }
    var volumeIcon: String {
        prefs.gain == 0
            ? "speaker.slash.fill"
            : prefs.gain < 0.4 ? "speaker.wave.1.fill" : prefs.gain < 0.75 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }
    // A shared geometry keeps the hit targets and the separately composited
    // seek bar aligned at every window width, including the floating mini player.
    private struct StripLayout {
        let first: CGFloat
        let span: CGFloat
        let art: CGFloat
        let side: CGFloat
        let text: CGFloat
        let divider: CGFloat
        let queue: CGFloat
        let showDevice: Bool

        init(width: CGFloat, mini: Bool) {
            showDevice = !mini && width >= 660
            first = mini ? 32 : 39
            span = mini ? 136 : 132
            art = first + span + 27
            side = mini ? 44 : 38
            text = art + side + 11
            queue = width - (mini ? 98 : 95)
            divider = queue - (showDevice ? (width >= 745 ? 194 : 170) : 50)
        }
    }
    // Keep time updates on their own small layer, separate from the album
    // thumbnails, gradients and shadows. Stopped playback has no display timer.
    func positionTime() {
        timeView.isHidden = now == nil
        guard now != nil else { return }
        if full && !mini {
            let w = root.bounds.width
            let h = root.bounds.height
            let size = floor(min(w * 0.391, h - 235, 635))
            let y = round((h - size) / 2) - 27 + size / 2
            timeView.frame = R(x: w - round((w - size * 2) / 3) - size, y: y - 12, width: size, height: 48)
        } else {
            let strip = StripLayout(width: bar.frame.width, mini: mini)
            timeView.frame = R(
                x: bar.frame.minX + strip.text, y: bar.frame.midY + (mini ? 8 : 0),
                width: max(1, strip.divider - strip.text - 12), height: 22)
        }
    }
    func drawTime(_ c: Surface) {
        guard let t = now else { return }
        let w = c.bounds.width
        if full && !mini {
            let dim = Color.white.withAlphaComponent(0.75)
            scrub(c, t, R(x: 4, y: 0, width: w - 8, height: 24), .white)
            label(clock(elapsed), R(x: 0, y: 22, width: 112, height: 25), 13, dim, .medium, .left, true)
            label(clock(t.duration), R(x: w - 114, y: 22, width: 114, height: 25), 13, dim, .medium, .right, true)
        } else {
            let slot: CGFloat = t.duration >= 3600 || elapsed >= 3600 ? 53 : 36
            label(clock(elapsed), R(x: 0, y: 1, width: slot, height: 19), 10.5, pale, .regular, .left, true)
            label(clock(t.duration), R(x: w - slot, y: 1, width: slot, height: 19), 10.5, pale, .regular, .right, true)
            scrub(c, t, R(x: slot, y: 0, width: max(20, w - 2 * slot), height: 22), ink)
        }
    }
    func transport(_ c: Surface) {
        let w = c.bounds.width
        let y = c.bounds.midY + (mini ? 7 : 0)
        let strip = StripLayout(width: w, mini: mini)
        if !mini {
            let r = c.bounds.insetBy(dx: 12, dy: 12)
            let radius = r.height / 2
            let material = dark ? rgb(0x39393C, 0.98) : rgb(0xF3F3F5, 0.98)
            let rim = dark ? rgb(0xFFFFFF, 0.13) : rgb(0xFFFFFF, 0.95)
            box(r, radius, material, shadow: 8)
            box(r.insetBy(dx: 0.5, dy: 0.5), radius - 0.5, .clear, rim)
        }
        controls(c, R(x: strip.first, y: y - 20, width: strip.span, height: 40))
        let right = strip.divider
        let area = R(x: strip.art - 5, y: y - 24, width: right - strip.art, height: 48)
        let tip = mini ? "返回大窗口" : (now == nil ? "添加音乐" : "正在播放")
        c.tap(area, tip, menu: { if let t = self.now { self.songMenu(t) } }) {
            if self.now == nil && !self.mini { self.addFiles() } else { self.toggleFull() }
        }
        if let t = now {
            cover(t, R(x: strip.art, y: y - strip.side / 2, width: strip.side, height: strip.side), 6)
            let title = buffering ? "正在缓冲…" : starting ? "正在载入…" : t.title
            let tx = strip.text
            let space = right - tx - 43
            let tw = min(width(title, 13, .semibold) + 3, max(62, space * 0.66))
            label(title, R(x: tx, y: y - 21, width: tw, height: 22), 13, ink, .semibold)
            label(t.artist, R(x: tx + tw + 7, y: y - 21, width: space - tw - 7, height: 22), 12, pale)
            let liked = prefs.liked.contains(t.id)
            c.button(
                liked ? "heart.fill" : "heart", R(x: right - 39, y: y - 24, width: 31, height: 24), 13,
                liked ? accent : pale,
                liked ? "取消喜欢" : "我喜欢"
            ) { self.like(t) }
        } else {
            let mark = R(x: c.bounds.midX - 19, y: y - 19, width: 38, height: 38)
            icon("waveform", mark, 21, ink.withAlphaComponent(0.35), .semibold)
        }
        let q = strip.queue
        if now != nil {
            box(R(x: right, y: y - 14, width: 1, height: 28), 0, edge)
        }
        let deviceIcon = R(x: right + 9, y: y - 17, width: 32, height: 34)
        c.button("hifispeaker", deviceIcon, 16, dopActive ? linkBlue : ink, "音频输出与信号路径") { self.outputs() }
        if strip.showDevice {
            let title = device.replacingOccurrences(of: "TOPPING ", with: "", options: [.caseInsensitive])
            let tx = right + 44
            let available = q - tx - 9
            let mode = "  ·  " + outText
            let modeWidth = width(mode, 12, .medium) + 1
            let nameWidth = min(width(title, 12, .medium) + 1, available - modeWidth)
            label(title, R(x: tx, y: y - 19, width: nameWidth, height: 20), 12, ink, .medium)
            label(mode, R(x: tx + nameWidth, y: y - 19, width: modeWidth, height: 20), 12, ink, .medium)
            var desc = actualRate > 0 ? "PCM · " + hz(actualRate) : "音频输出"
            if let t = now, t.isDSD {
                if usesDoP {
                    desc = dopActive ? t.format + " → DoP" : "DSD 直通待机"
                } else {
                    let conversion = t.format + " → PCM"
                    let detail = conversion + " " + hz(actualRate)
                    desc = actualRate > 0 && width(detail, 11) + 1 <= available ? detail : conversion
                }
            }
            label(desc, R(x: tx, y: y, width: available, height: 19), 11, dopActive ? linkBlue : pale)
            c.tap(R(x: tx - 3, y: y - 22, width: available + 8, height: 44), device + " · " + desc + " · 信号路径") {
                self.outputs()
            }
        }
        c.button("list.bullet", R(x: q, y: y - 17, width: 32, height: 34), 15, section == 7 ? accent : ink, "播放队列") {
            self.showQueue()
        }
        let volumeTip = volumeLocked ? "DSD 直通 · 请用耳放调节音量" : "音量 \(Int(round(prefs.gain*100)))%"
        c.button(volumeLocked ? "lock.fill" : volumeIcon, R(x: q + 35, y: y - 17, width: 32, height: 34),
                 volumeLocked ? 13 : 16, volumeLocked ? pale : ink, volumeTip) {
            self.volumeMenu()
        }
        if mini {
            c.button("arrow.up.left.and.arrow.down.right", R(x: w - 37, y: 2, width: 28, height: 26), 11, ink, "返回大窗口") {
                self.toggleMini()
            }
            if !banner.isEmpty { label(banner, R(x: 95, y: 1, width: w - 146, height: 21), 11, accent, .medium, .center) }
        }
    }
    func palette(_ t: Track) -> [Color] {
        if gradientKey == t.artworkID && !gradient.isEmpty { return gradient }
        guard let image = art(t) else { return [rgb(0x594551), rgb(0x20324B), rgb(0x192233)] }
        var repr = R(origin: .zero, size: image.size)
        guard let cg = image.cgImage(forProposedRect: &repr, context: nil, hints: nil) else {
            return [rgb(0x474556), rgb(0x162636)]
        }
        let n = 6
        var bytes = [UInt8](repeating: 0, count: n * n * 4)
        bytes.withUnsafeMutableBytes { ptr in
            let ctx = CGContext(
                data: ptr.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 4 * n,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            ctx?.interpolationQuality = .high
            ctx?.draw(cg, in: R(x: 0, y: 0, width: n, height: n))
        }
        func sample(_ i: Int, _ shade: CGFloat) -> Color {
            let k = i * 4
            let r = CGFloat(bytes[k])
            let g = CGFloat(bytes[k + 1])
            let b = CGFloat(bytes[k + 2])
            let scale = shade / max(115, max(r, g, b))
            return Color(srgbRed: 0.058 + r * scale, green: 0.062 + g * scale, blue: 0.084 + b * scale, alpha: 1)
        }
        // Choose the more saturated highlights for the top of the listening view.
        let highlight =
            (0..<(n * n)).max { a, b in
                func saturation(_ i: Int) -> Int {
                    let v = [Int(bytes[4 * i]), Int(bytes[4 * i + 1]), Int(bytes[4 * i + 2])]
                    return 2 * v.max()! - v.min()!
                }
                return saturation(a) < saturation(b)
            } ?? 34
        gradient = [sample(highlight, 0.42), sample(20, 0.24), sample(1, 0.12)]
        gradientKey = t.artworkID
        return gradient
    }
    func listening(_ c: Surface, _ t: Track) {
        let w = c.bounds.width
        let h = c.bounds.height
        grad(c.bounds, palette(t), 77)
        let white = Color.white
        let dim = white.withAlphaComponent(0.75)
        c.button("chevron.down", R(x: 100, y: 16, width: 33, height: 31), 15, white, "返回曲库") { self.back() }
        label("返回曲库", R(x: 143, y: 16, width: 130, height: 31), 14, white, .medium)
        c.tap(R(x: 136, y: 16, width: 135, height: 31), "返回曲库") { self.back() }
        c.button("arrow.down.right.and.arrow.up.left", R(x: w - 148, y: 15, width: 45, height: 33), 16, white, "迷你模式") {
            self.toggleMini()
        }
        c.button("list.bullet", R(x: w - 95, y: 15, width: 45, height: 33), 16, white, "播放队列") { self.showQueue() }
        let size = floor(min(w * 0.391, h - 235, 635))
        let x = round((w - size * 2) / 3)
        let y = round((h - size) / 2) - 27
        let tx = w - x - size
        let ratio = size / 480
        cover(t, R(x: x, y: y, width: size, height: size), 14, 23)
        label(t.album, R(x: x, y: y + size + 18, width: size - 55, height: 28), 17, white, .semibold)
        label(
            t.albumArtist + (t.year == 0 ? "" : "   ·   \(t.year)"), R(x: x, y: y + size + 47, width: size - 20, height: 22),
            14, dim)
        c.button("ellipsis", R(x: x + size - 35, y: y + size + 18, width: 34, height: 30), 16, white, "更多操作") {
            self.songMenu(t)
        }
        icon("waveform", R(x: tx, y: y + 4, width: 23, height: 30), 16, white)
        label(
            buffering ? "正在缓冲" : starting ? "正在载入" : playing ? "正在播放" : "已暂停",
            R(x: tx + 31, y: y + 3, width: size - 145, height: 32), 14, white, .medium)
        label(
            String(format: "%02d   /   %02d", cursor + 1, queue.count),
            R(x: tx + size - 144, y: y + 3, width: 139, height: 32), 14, dim, .medium, .right, true)
        label(t.title, R(x: tx, y: y + 76 * ratio, width: size - 53, height: 65 * ratio), min(46, 43 * ratio), white, .bold)
        let liked = prefs.liked.contains(t.id)
        c.button(
            liked ? "heart.fill" : "heart", R(x: tx + size - 42, y: y + 105 * ratio - 18, width: 40, height: 38), 20, white,
            "我喜欢"
        ) { self.like(t) }
        label(
            t.artist + "   ·   " + t.album, R(x: tx, y: y + 144 * ratio, width: size, height: 34 * ratio),
            min(23, 21 * ratio), dim)
        controls(c, R(x: tx + 25, y: y + size * 0.704 - 32, width: size - 50, height: 64), large: true)
        let bottom = y + size * 0.87
        box(R(x: tx, y: bottom, width: size, height: 1), 0, white.withAlphaComponent(0.24))
        icon("waveform", R(x: tx, y: bottom + 21, width: 24, height: 34), 15, white)
        label(device + "  ·  " + outText, R(x: tx + 32, y: bottom + 20, width: size - 66, height: 36), 15, white, .medium)
        icon("chevron.right", R(x: tx + size - 24, y: bottom + 23, width: 23, height: 29), 12, white)
        let format: String
        if usesDoP {
            format = t.format + "    →    DoP  ·  " + (dopActive ? "直通  ·  载波 " + hz(actualRate) : "待播放")
        } else {
            format = t.pretty + "    →    "
                + (actualRate > 0 ? "PCM  " + hz(actualRate) + (actualRate == t.rate ? "  ·  匹配" : "  ·  已转换") : "PCM  ·  待播放")
        }
        label(format, R(x: tx, y: bottom + 60, width: size, height: 28), 14, dim)
        c.tap(R(x: tx, y: bottom, width: size, height: 95), "配置输出设备") { self.outputs() }
        let fy = h - 77
        box(R(x: x, y: fy, width: w - 2 * x, height: 1), 0, white.withAlphaComponent(0.20))
        icon(nasPath == nil ? "wifi.slash" : "wifi", R(x: x, y: fy + 17, width: 24, height: 33), 14, dim)
        label(nasPath == nil ? "NAS 未连接" : "NAS 已连接", R(x: x + 32, y: fy + 17, width: 220, height: 33), 13, dim)
        let up = queueNext()
        label(
            prefs.shuffle ? "随机播放" : up.map { "下一首     " + $0.title } ?? "队列末尾",
            R(x: w * 0.36, y: fy + 17, width: w * 0.32, height: 33), 14, dim, .medium, .center)
        if volumeLocked {
            icon("lock.fill", R(x: w - x - 148, y: fy + 16, width: 28, height: 34), 13, dim)
            label("请用耳放调节音量", R(x: w - x - 117, y: fy + 17, width: 117, height: 33), 13, dim, .medium, .right)
            return
        }
        c.button(volumeIcon, R(x: w - x - 151, y: fy + 16, width: 36, height: 34), 16, white, "调整音量") { self.volumeMenu() }
        c.slider(R(x: w - x - 102, y: fy + 19, width: 102, height: 28), Double(prefs.gain), white, "音量") { v, _ in
            self.gain(v)
            c.needsDisplay = true
        }
    }
}
