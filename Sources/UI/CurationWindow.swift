import AppKit

final class CurationWindow: NSObject, NSWindowDelegate {
    let session: CurationSession
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 590),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
    private let summary = NSTextField(labelWithString: "")
    private let note = NSTextField(labelWithString: "")
    private let tabs = NSSegmentedControl(labels: ["", "", L("tools.title")], trackingMode: .selectOne, target: nil, action: nil)
    private let recent = NSButton(checkboxWithTitle: L("curation.changed"), target: nil, action: nil)
    private let scroll = NSScrollView()
    private let records = NSStackView()
    private let analysisButton = NSButton()
    private let tools = NSStackView()
    private var showingTools: Bool { tabs.selectedSegment == 2 }
    private let details = NSTextView.scrollableTextView()
    private let empty = NSTextField(labelWithString: "")
    private let check = NSButton(), rules = NSButton(), share = NSButton(), undo = NSButton()
    private let suggest = NSButton(), reject = NSButton(), lock = NSButton(), apply = NSButton(), safe = NSButton()
    private var changes: Bool { tabs.selectedSegment == 1 }
    private var list: ReviewTable { changes ? proposals : issues }
    private lazy var issues = ReviewTable([(L("field.album"), 380), (L("curation.trackCount"), 70),
                                            (L("curation.issues"), 436)], count: 0) { [weak self] i, column in
        guard let audit = self?.session.audit, audit.releases.indices.contains(i) else { return "" }
        let e = audit.releases[i]
        if column == 0 { return audit.label(i) }
        if column == 1 { return String(e.rows.count) }
        return e.issues.map(\.label).joined(separator: " · ")
    }
    private lazy var proposals = ReviewTable([(L("curation.target"), 241), (L("curation.field"), 118),
        (L("curation.before"), 198), (L("curation.after"), 208), (L("curation.origin"), 115)], count: 0) {
        [weak self] i, column in
        guard let session = self?.session, session.pending.indices.contains(i) else { return "" }
        let item = session.pending[i]
        return [item.title, item.fieldName, item.original, item.after, item.local ? L("curation.local") : "MCP"][column]
    }
    private var shownToken: String?
    private var shownRecent = false

    init(_ session: CurationSession) {
        self.session = session
        super.init()
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.title = L("curation.title")
        window.contentMinSize = NSSize(width: 918, height: 490)
        window.center()
        summary.font = .systemFont(ofSize: 17, weight: .semibold)
        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: 12)
        empty.textColor = .secondaryLabelColor
        for field in [note, summary, empty] {
            field.lineBreakMode = .byTruncatingTail
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        tabs.selectedSegment = 0
        tabs.target = self
        tabs.action = #selector(switchView)
        recent.target = self
        recent.action = #selector(switchView)
        for (button, title, action) in [
            (check, L("curation.check"), #selector(checkAgain)), (rules, L("curation.rules"), #selector(editRules)),
            (share, L("curation.share"), #selector(sharing)), (undo, L("curation.undo"), #selector(undoLast)),
            (suggest, L("curation.suggest"), #selector(generate)), (reject, L("curation.reject"), #selector(decline)),
            (lock, L("curation.lock"), #selector(protect)), (apply, L("curation.apply"), #selector(accept)),
            (safe, L("curation.safe"), #selector(acceptLocal))
        ] {
            button.title = title
            button.target = self
            button.action = action
            button.bezelStyle = .rounded
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.borderType = .bezelBorder
        if let text = details.documentView as? NSTextView {
            text.isEditable = false
            text.isSelectable = true
            text.font = .systemFont(ofSize: 13)
            text.textContainerInset = NSSize(width: 6, height: 6)
            text.drawsBackground = false
        }
        details.drawsBackground = false
        for table in [issues.table, proposals.table] {
            NotificationCenter.default.addObserver(self, selector: #selector(selectionChanged),
                name: NSTableView.selectionDidChangeNotification, object: table)
            table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        }
        func row(_ views: [NSView]) -> NSStackView {
            let line = NSStackView(views: views)
            line.spacing = 8
            line.alignment = .centerY
            return line
        }
        tools.orientation = .vertical
        tools.alignment = .leading
        tools.spacing = 8
        tools.distribution = .fillEqually
        tools.translatesAutoresizingMaskIntoConstraints = false
        func tool(_ title: String, _ description: String, _ action: Selector, button: NSButton = NSButton()) {
            let line = row([NSTextField(labelWithString: description), NSView(), button])
            button.title = title
            button.target = self
            button.action = action
            button.bezelStyle = .rounded
            tools.addArrangedSubview(line)
            line.widthAnchor.constraint(equalTo: tools.widthAnchor).isActive = true
        }
        tool(L("libraryTools.libraryHealth"), L("tools.health"), #selector(health(_:)))
        tool(L("libraryTools.duplicatesAndEditions"), L("tools.duplicates"), #selector(duplicates(_:)))
        tool(L("libraryTools.relinkMissingTracks"), L("tools.relink"), #selector(relink))
        tool("", L("tools.audio"), #selector(toggleAnalysis), button: analysisButton)
        tool(L("libraryTools.locallyEditedSongs"), L("tools.changes"), #selector(localChanges))
        updateAnalysisControl()
        let workspace = NSView()
        records.addArrangedSubview(scroll)
        records.addArrangedSubview(details)
        records.orientation = .vertical
        records.spacing = 12
        records.alignment = .leading
        records.translatesAutoresizingMaskIntoConstraints = false
        for panel in [records, tools] {
            workspace.addSubview(panel)
            NSLayoutConstraint.activate([
                panel.leadingAnchor.constraint(equalTo: workspace.leadingAnchor),
                panel.trailingAnchor.constraint(equalTo: workspace.trailingAnchor),
                panel.topAnchor.constraint(equalTo: workspace.topAnchor),
                panel.bottomAnchor.constraint(equalTo: workspace.bottomAnchor)
            ])
        }
        scroll.widthAnchor.constraint(equalTo: workspace.widthAnchor).isActive = true
        details.widthAnchor.constraint(equalTo: workspace.widthAnchor).isActive = true
        let head = row([summary, NSView(), check, rules, share])
        let filters = row([tabs, recent, NSView(), empty])
        let actions = row([undo, NSView(), reject, lock, safe, apply, suggest])
        let content = NSStackView(views: [head, filters, workspace, note, actions])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 12
        content.translatesAutoresizingMaskIntoConstraints = false
        let root = window.contentView!
        root.addSubview(content)
        for view in [head, filters, workspace, note, actions] {
            view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
            content.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            content.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            content.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 172),
            details.heightAnchor.constraint(equalToConstant: 88)
        ])
        render()
    }

    func updateAnalysisControl() {
        analysisButton.title = session.owner?.analysis == nil ? L("tools.start") : L("tools.stop")
    }
    @objc private func health(_ sender: NSButton) {
        session.owner?.healthMenu().show(relativeTo: sender.bounds, in: sender)
    }
    @objc private func duplicates(_ sender: NSButton) {
        session.owner?.duplicateOptions().show(relativeTo: sender.bounds, in: sender)
    }
    @objc private func relink() { session.owner?.reviewLinks() }
    @objc private func toggleAnalysis() { session.owner?.toggleAnalysis() }
    @objc private func localChanges() { session.owner?.reviewLocalChanges() }

    func showChanges() { tabs.selectedSegment = 1 }
    @objc private func switchView() { render() }
    @objc private func checkAgain() { session.status = ""; session.refresh() }
    @objc private func generate() { session.suggest(list.selection.isEmpty ? list.order : list.selection) }
    @objc private func decline() { session.reject(list.selection, lock: false) }
    @objc private func protect() { session.reject(list.selection, lock: true) }
    @objc private func accept() { confirm(list.selection) }
    @objc private func acceptLocal() { confirm(session.pending.indices.filter { session.pending[$0].local }) }
    @objc private func undoLast() { confirm([], undo: true) }

    func updateScanStatus() {
        if let library = session.owner?.library, library.scanning {
            summary.stringValue = library.status
        } else {
            summary.stringValue = session.audit.map { L("curation.stats", $0.releases.count, $0.affectedCount, $0.changedCount) }
                ?? L("curation.title")
        }
        let waiting = session.context() == nil && session.owner?.mcp.selection.permissions.curation == true &&
            session.owner?.musicBridge != nil
        share.toolTip = waiting ? L("curation.shareWait") : L("settings.sharing")
        note.stringValue = session.busy ? L("curation.working") :
            (waiting ? L("curation.shareWait") : (session.status.isEmpty ? L("curation.hint") : session.status))
        note.toolTip = note.stringValue
    }

    func render() {
        let audit = session.audit, count = session.pending.count
        let ready = session.context() != nil
        updateScanStatus()
        tabs.setLabel(L("curation.issues"), forSegment: 0)
        tabs.setLabel(L("curation.queue", count), forSegment: 1)
        tools.isHidden = !showingTools
        records.isHidden = showingTools
        recent.isHidden = changes || showingTools
        empty.isHidden = showingTools
        suggest.isHidden = changes || showingTools
        for button in [apply, reject, lock, safe] { button.isHidden = !changes }
        for button in [rules, check] { button.isEnabled = !session.busy }
        undo.isEnabled = ready && session.owner?.prefs.curationReceipt != nil
        safe.isEnabled = ready && session.pending.contains(where: \.local)
        guard !showingTools else { return }
        if shownToken != audit?.token || shownRecent != (recent.state == .on) {
            issues.table.deselectAll(nil)
            proposals.table.deselectAll(nil)
            shownToken = audit?.token
            shownRecent = recent.state == .on
            issues.order = shownRecent ? (audit?.changedIssues ?? []) : (audit?.affected ?? [])
        }
        if proposals.order.count > count { proposals.table.deselectAll(nil) }
        proposals.order = Array(0..<count)
        if scroll.documentView !== list.table {
            list.table.frame.size = scroll.contentSize
            list.table.autoresizingMask = [.width]
            scroll.documentView = list.table
        }
        list.table.reloadData()
        suggest.isEnabled = ready && !issues.order.isEmpty && count < CurationContext.limit
        empty.stringValue = !ready || !list.order.isEmpty ? "" : (changes ? L("curation.noQueue") : L("curation.clean"))
        selectionChanged()
    }

    @objc private func selectionChanged() {
        guard !showingTools else { return }
        let rows = list.table.selectedRowIndexes.compactMap { list.order.indices.contains($0) ? list.order[$0] : nil }
        let selected = rows.compactMap { i in changes && session.pending.indices.contains(i) ? session.pending[i] : nil }
        let active = session.context() != nil && !selected.isEmpty
        apply.isEnabled = active
        reject.isEnabled = active
        lock.isEnabled = active && !selected.contains(where: \.relation)
        var info = changes ? L("curation.reviewHint") : L("curation.issueHint")
        if let item = selected.first {
            let count = item.relation ? L("curation.pair") : trackCountText(item.affected)
            info = [item.title + "  ·  " + item.fieldName + "  ·  " + count, item.original + "  →  " + item.after,
                    item.reason, item.source.map { L("curation.source", $0) } ?? ""].joined(separator: "\n")
        } else if !changes, let audit = session.audit {
            if let n = rows.first, audit.releases.indices.contains(n) {
                info = audit.label(n) + "\n" + audit.releases[n].issues.map(\.label).joined(separator: " · ")
                if audit.releases[n].issues.contains(.format) {
                    info += "\n" + audit.first(n).album + "  →  " + session.state.cleanAlbum(audit.first(n).album)
                }
            } else {
                let counts = MetadataIssue.allCases.compactMap { issue in
                    audit.issueCounts[issue].map { "\(issue.label) \($0)" }
                }
                if !counts.isEmpty { info += "\n" + counts.joined(separator: "    ") }
            }
        }
        if let text = details.documentView as? NSTextView, text.string != info {
            text.string = info
            text.scrollRangeToVisible(NSRange(location: 0, length: 0))
        }
    }

    private func confirm(_ indices: [Int], undo: Bool = false) {
        guard let view = session.context() else { return }
        let alert = NSAlert()
        alert.messageText = undo ? L("curation.undo") : L("curation.confirm", indices.count)
        alert.informativeText = undo ? L("curation.undoHelp") : L("curation.confirmHelp")
        if !undo {
            let review = NSTextView.scrollableTextView()
            review.frame = NSRect(x: 0, y: 0, width: 448, height: min(265, 85 * CGFloat(indices.count)))
            if let text = review.documentView as? NSTextView {
                text.isEditable = false
                text.font = .systemFont(ofSize: 13)
                text.textContainerInset = NSSize(width: 5, height: 4)
                text.string = indices.map { index in
                    let i = view.pending[index]
                    let amount = i.relation ? L("curation.pair") : trackCountText(i.affected)
                    return "\(i.title) · \(i.fieldName) · \(amount)\n\(i.original) → \(i.after)\n\(i.reason)" +
                        (i.source.map { "\n" + L("curation.source", $0) } ?? "")
                }.joined(separator: "\n\n")
            }
            alert.accessoryView = review
        }
        alert.addButton(withTitle: L("action.cancel"))
        alert.addButton(withTitle: undo ? L("curation.undo") : L("curation.apply"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertSecondButtonReturn, self.session.audit?.token == view.audit.token else { return }
            self.session.commit(indices, undo: undo)
        }
    }

    @objc private func sharing() { session.owner?.showSettings(.privacy) }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if session.committing { return false }
        if session.pending.isEmpty { return true }
        let alert = NSAlert()
        alert.messageText = L("curation.discard", session.pending.count)
        alert.informativeText = L("curation.closeHelp")
        alert.addButton(withTitle: L("action.cancel"))
        alert.addButton(withTitle: L("action.close"))
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertSecondButtonReturn { self?.window.close() }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        session.owner?.curator = nil
        session.owner?.curationWindow = nil
        session.owner?.root.needsDisplay = true
    }
}

extension CurationWindow {
    @objc private func editRules() {
        let original = session.state
        let alert = NSAlert()
        alert.messageText = L("curation.rules")
        alert.informativeText = L("curation.rulesHelp")
        let artist = NSPopUpButton(), year = NSPopUpButton()
        let styles = ["asCredited", "originalScript", "simplifiedChinese", "latin"]
        artist.addItems(withTitles: [L("curation.credited"), L("curation.original"), L("curation.chinese"), L("curation.latin")])
        artist.selectItem(at: styles.firstIndex(of: original.artistStyle) ?? 0)
        year.addItems(withTitles: [L("collection.originalYear"), L("collection.editionYear")])
        year.selectItem(at: original.yearStyle == "original" ? 0 : 1)
        func checkbox(_ title: String, _ on: Bool) -> NSButton {
            let box = NSButton(checkboxWithTitle: title, target: nil, action: nil)
            box.state = on ? .on : .off
            return box
        }
        let strip = checkbox(L("curation.strip"), original.stripFormat)
        let manual = checkbox(L("curation.manual"), original.protectManual)
        let references = checkbox(L("curation.references"), original.allowReferences)
        let unlock = checkbox(L("curation.unlock", original.protected.count), false)
        unlock.isEnabled = !original.protected.isEmpty
        let instructions = NSTextField(string: original.instruction)
        instructions.placeholderString = L("curation.instruction")
        let panel = NSView(frame: NSRect(x: 0, y: 0, width: 544, height: 366))
        func put(_ view: NSView, _ x: Int, _ y: Int, _ width: Int) {
            view.frame = NSRect(x: x, y: y, width: width, height: 25)
            panel.addSubview(view)
        }
        put(NSTextField(labelWithString: L("field.artist")), 0, 337, 75)
        put(artist, 78, 340, 184)
        put(NSTextField(labelWithString: L("curation.prefer")), 278, 337, 99)
        put(year, 378, 340, 166)
        put(strip, 0, 304, 540)
        put(manual, 0, 274, 540)
        put(references, 0, 244, 540)
        put(instructions, 0, 210, 540)
        let title = NSTextField(labelWithString: L("curation.locked"))
        title.font = .boldSystemFont(ofSize: 13)
        put(title, 0, 172, 540)
        let fields = Player.editableFields.filter { MetadataProtocol.fields.contains($0.0) }
        let boxes = fields.enumerated().map { n, field in
            let box = checkbox(field.1, original.locked.contains(field.0))
            box.toolTip = field.1
            put(box, (n % 4) * 136, 149 - (n / 4) * 27, 136)
            return box
        }
        put(unlock, 0, 0, 540)
        alert.accessoryView = panel
        alert.addButton(withTitle: L("music.save"))
        alert.addButton(withTitle: L("action.cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            var rules = original
            rules.artistStyle = styles[artist.indexOfSelectedItem]
            rules.yearStyle = year.indexOfSelectedItem == 0 ? "original" : "edition"
            rules.stripFormat = strip.state == .on
            rules.protectManual = manual.state == .on
            rules.allowReferences = references.state == .on
            rules.instruction = String(instructions.stringValue.prefix(320))
            rules.locked = Set(fields.indices.filter { boxes[$0].state == .on }.map { fields[$0].0 })
            if unlock.state == .on { rules.protected.removeAll() }
            self.session.saveRules(rules)
        }
    }
}
