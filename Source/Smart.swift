import Cocoa

// Match the file, independent of the current output route and DAC settings.
enum Fidelity: String, Codable, CaseIterable {
    case any, cd, hiRes, pcm96, pcm192, dsd, dsd64, dsd128, dsd256, flac, wav, alac, aiff, ape
    var label: String {
        switch self {
        case .any: return "全部音质"
        case .cd: return "CD 规格 · 16 bit / 44.1 kHz"
        case .hiRes: return "高解析 PCM · ≥ 24 bit / ≥ 88.2 kHz"
        case .pcm96: return "PCM · 24 bit / 96 kHz"
        case .pcm192: return "PCM · 24 bit / 192 kHz"
        case .dsd: return "全部 DSD"
        default: return rawValue.uppercased()
        }
    }
    var short: String {
        switch self {
        case .any: return "音质"
        case .cd: return "CD 规格"
        case .hiRes: return "高解析"
        case .pcm96: return "24/96"
        case .pcm192: return "24/192"
        case .dsd: return "DSD"
        default: return label
        }
    }
    func matches(_ t: Track) -> Bool {
        switch self {
        case .any: return true
        case .dsd: return t.isDSD
        case .dsd64, .dsd128, .dsd256:
            let multiple = self == .dsd64 ? 64.0 : (self == .dsd128 ? 128.0 : 256.0)
            return t.isDSD && t.rate == multiple * 44100
        case .cd, .hiRes, .pcm96, .pcm192:
            guard ["FLAC", "AIFF", "ALAC", "WAV", "APE", "CAF"].contains(t.format.uppercased()) else { return false }
            if self == .cd { return t.bits == 16 && t.rate == 44100 }
            if self == .hiRes { return t.bits >= 24 && t.rate >= 88200 }
            return t.bits == 24 && t.rate == (self == .pcm96 ? 96000 : 192000)
        default: return t.format.uppercased() == label
        }
    }
}

struct SmartRule: Codable, Equatable {
    var quality: Fidelity = .any
    var text = ""
    var liked = false
    var days = 0
    var decade = 0
    static let intervals = [0, 7, 30, 90, 365]
    static let decades = [0] + Array(stride(from: 2020, through: 1900, by: -10))
    var valid: Bool {
        Self.intervals.contains(days) && Self.decades.contains(decade)
            && text.count <= 200 && !text.utf8.contains(0) && text.utf8.count <= 1024
    }
    func select(_ index: TrackLookup, liked ids: Set<String>, now: Double = Date().timeIntervalSince1970) -> [Track] {
        guard valid else { return [] }
        let start = now - Double(days) * 86400
        let candidates = text.isEmpty ? index.entries : index.matching(index.entries, text, path: false, all: true)
        return candidates.filter {
            (!liked || ids.contains($0.id)) && (days == 0 || $0.added >= start)
                && (decade == 0 || ($0.year >= decade && $0.year < decade + 10)) && quality.matches($0)
        }
    }
}

extension Player {
    var smartIndex: Int? {
        let i = section - 8
        return prefs.lists.indices.contains(i) && prefs.lists[i].rule != nil ? i : nil
    }
    func applyQuality(_ value: Fidelity) {
        quality = value
        detail = nil
        recompute(top: true)
    }
    func qualityMenu(allowSmart: Bool = true) -> NSMenu {
        let menu = NSMenu()
        for value in Fidelity.allCases {
            if value == .cd || value == .dsd || value == .flac { menu.sep() }
            menu.option(value.label, quality == value) { self.applyQuality(value) }
        }
        if allowSmart {
            menu.sep()
            menu.option("将当前筛选存为智能歌单…") { self.smartEditor() }
        }
        return menu
    }
    func newPlaylistMenu() {
        let m = NSMenu()
        m.option("新建播放列表…") { self.newList() }
        m.option("新建智能歌单…") { self.smartEditor() }
        m.sep()
        m.option("最近 30 天添加的音乐…") {
            self.smartEditor(preset: SmartRule(days: 30), suggested: "最近 30 天")
        }
        m.option("我喜欢的 DSD…") {
            self.smartEditor(preset: SmartRule(quality: .dsd, liked: true), suggested: "我喜欢的 DSD")
        }
        m.show()
    }
    func smartEditor(_ index: Int? = nil, preset: SmartRule? = nil, suggested: String = "") {
        guard window.attachedSheet == nil else { return }
        if let i = index, !prefs.lists.indices.contains(i) || prefs.lists[i].rule == nil { return }
        let previous = index.map { prefs.lists[$0] }
        let rule = previous?.rule ?? preset ?? SmartRule(quality: quality, text: query)
        let alert = NSAlert()
        alert.messageText = index == nil ? "新建智能歌单" : "编辑智能歌单"
        alert.informativeText = "自动收录曲库中满足以下全部条件的歌曲。"
        let view = NSView(frame: R(x: 0, y: 0, width: 378, height: 212))
        func row(_ caption: String, _ control: NSControl, _ n: Int) {
            let y = CGFloat(180 - 35 * n)
            let label = NSTextField(labelWithString: caption)
            label.frame = R(x: 0, y: y + 3, width: 76, height: 21)
            label.textColor = .secondaryLabelColor
            control.frame = R(x: 80, y: y, width: 296, height: 26)
            control.setAccessibilityLabel(caption)
            view.addSubview(label)
            view.addSubview(control)
        }
        let name = NSTextField(), words = NSTextField()
        name.placeholderString = "歌单名称"
        name.stringValue = previous?.name ?? suggested
        words.placeholderString = "歌名、专辑或艺人，可留空"
        words.stringValue = rule.text
        row("名称", name, 0)
        row("关键词", words, 1)
        func pop(_ caption: String, _ items: [String], _ value: Int?, _ n: Int) -> NSPopUpButton {
            let button = NSPopUpButton(frame: .zero, pullsDown: false)
            button.addItems(withTitles: items)
            button.selectItem(at: value ?? 0)
            row(caption, button, n)
            return button
        }
        let qualities = Fidelity.allCases
        let source = pop("音质", qualities.map(\.label), qualities.firstIndex(of: rule.quality), 2)
        let year = pop("发行年代", SmartRule.decades.map { $0 == 0 ? "不限年代" : "\($0)–\($0 + 9) 年" },
                       SmartRule.decades.firstIndex(of: rule.decade), 3)
        let added = pop("添加时间", SmartRule.intervals.map { $0 == 0 ? "不限时间" : "最近 \($0) 天" },
                        SmartRule.intervals.firstIndex(of: rule.days), 4)
        let heart = NSButton(checkboxWithTitle: "仅限我喜欢的歌曲", target: nil, action: nil)
        heart.state = rule.liked ? .on : .off
        heart.frame = R(x: 80, y: 4, width: 270, height: 24)
        view.addSubview(heart)
        alert.accessoryView = view
        alert.addButton(withTitle: index == nil ? "创建" : "保存")
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = name
        while alert.runModal() == .alertFirstButtonReturn {
            let value = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let keyword = words.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let chosen = SmartRule(quality: qualities[source.indexOfSelectedItem], text: keyword,
                                   liked: heart.state == .on, days: SmartRule.intervals[added.indexOfSelectedItem],
                                   decade: SmartRule.decades[year.indexOfSelectedItem])
            if value.isEmpty || value.count > 80 {
                alert.informativeText = "请填写 1 到 80 个字的歌单名称。"
            } else if !chosen.valid {
                alert.informativeText = "请缩短搜索关键词，最多 200 个字。"
            } else if prefs.lists.indices.contains(where: {
                $0 != index && prefs.lists[$0].name.localizedCaseInsensitiveCompare(value) == .orderedSame
            }) {
                alert.informativeText = "已有同名歌单，请换个名称。"
            } else {
                let entry = ListInfo(name: value, rule: chosen)
                if let i = index {
                    guard prefs.lists.indices.contains(i), prefs.lists[i].name == previous?.name else { return }
                    prefs.lists[i] = entry
                } else {
                    prefs.lists.append(entry)
                }
                save()
                if mini { toggleMini() }
                navigate(8 + (index ?? (prefs.lists.count - 1)))
                return
            }
        }
    }
}
