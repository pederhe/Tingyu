import AppKit

extension Player {
    func updateNASStatus() {
        let settings = library.network
        let mounts = NAS.mounts
        onlineShares = settings.shares.keys.filter { settings.state($0, in: mounts) == .online }.count
    }
    var nasStatus: String {
        if connecting { return L("network.connecting") }
        let settings = library.network
        let count = settings.protected.count
        if count == 0 { return L("network.addFolder") }
        if settings.shares.isEmpty { return L("network.chooseTheFolderAgain") }
        if count == 1 { return onlineShares == 0 ? L("output.disconnected") : L("network.connected") }
        return L("network.connectedCount", onlineShares, count)
    }

    func addNAS() {
        guard !connecting else { return }
        let alert = NSAlert()
        alert.messageText = L("browse.addNASFolder")
        alert.informativeText = L("network.alreadyConnectedInFinderChooseA")
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        input.placeholderString = L("network.addressPlaceholder")
        alert.accessoryView = input
        alert.window.initialFirstResponder = input
        alert.addButton(withTitle: L("network.chooseFolder"))
        alert.addButton(withTitle: L("action.cancel"))
        while alert.runModal() == .alertFirstButtonReturn {
            let address = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if address.isEmpty { chooseNASFolder(); return }
            guard let target = NAS.destination(address) else {
                alert.informativeText = L("network.enterSmbStorageExampleShareWith")
                continue
            }
            connecting = true
            redraw()
            NAS.connect(target.share, interactive: true) { [weak self] path in
                guard let self else { return }
                self.connecting = false
                self.redraw()
                guard let path else {
                    self.message(L("network.couldntConnectPressKInFinder"), seconds: 8)
                    return
                }
                let volume = URL(fileURLWithPath: path, isDirectory: true)
                self.chooseNASFolder(volume.appendingPathComponent(target.subfolder, isDirectory: true))
            }
            return
        }
    }

    private func chooseNASFolder(_ start: URL? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = L("menu.addToLibrary")
        panel.message = L("network.chooseANetworkShareOrFolder")
        panel.directoryURL = start ?? URL(fileURLWithPath: "/Volumes", isDirectory: true)
        panel.beginSheetModal(for: window) { [weak self] result in
            guard let self, result == .OK else { return }
            let table = NAS.mounts
            for url in panel.urls {
                let path = url.standardizedFileURL.path
                guard table.volume(for: path) != nil else {
                    self.message(L("network.noNetworkShareDetectedConnectIn"), seconds: 8)
                    return
                }
                if let volume = self.library.network.volume(for: path),
                    self.library.network.state(volume, in: table) == .conflict {
                    self.message(L("network.anotherShareIsUsingThisMount"), seconds: 8)
                    return
                }
            }
            self.add(panel.urls)
        }
    }

    func networkMenu() -> NSMenu {
        let menu = NSMenu()
        let settings = library.network
        let mounts = NAS.mounts
        menu.option(L("menu.addNASFolder")) { self.addNAS() }
        for volume in settings.protected.sorted() {
            guard let share = settings.shares[volume] else {
                menu.option(L("network.chooseFolderAgain") + volume) { self.addNAS() }
                continue
            }
            let state = settings.state(volume, in: mounts)
            let status: String
            switch state {
            case .online: status = L("network.connected")
            case .absent: status = share.scheme == "smb" ? L("libraryTools.offline") : L("network.connectInFinder")
            case .conflict: status = L("network.mountConflictLibraryPreserved")
            case .unknown: status = L("network.unavailable")
            }
            let roots = library.roots.filter { settings.volume(for: $0) == volume }
            menu.option(share.label + " · " + status).toolTip = roots.joined(separator: "\n")
            if !library.reconnecting && ((state == .absent && share.scheme == "smb")
                || (state == .online && !library.offline.isDisjoint(with: roots))) {
                menu.option(state == .online ? L("network.rescanLibrary") : L("network.retryConnectionNow")) { [weak self] in
                    self?.library.retryNAS(volume) { [weak self] note in self?.message(note, seconds: 6) }
                }
            }
        }
        if library.reconnecting { menu.option(L("network.reconnecting")) }
        menu.sep()
        let reconnect = menu.option(L("network.reconnectSMBSharesWhenIdle"), settings.reconnect) {
            self.library.setAutoReconnect(!settings.reconnect)
            self.message(self.library.network.reconnect ? L("network.silentReconnectEnabledPhonoCoveWaits10") : L("network.automaticReconnectDisabled"))
        }
        reconnect.isEnabled = !settings.reconnectable.isEmpty
        reconnect.toolTip = L("network.onlyAddedSMBSharesAreChecked")
        menu.sep()
        menu.option(L("network.refreshAllSourcesOnASchedule"))
        let titles = [0: L("network.manually"), 15: L("network.every15Minutes"), 60: L("network.everyHour"), 240: L("network.every4Hours")]
        for minutes in NASOptions.intervals {
            let item = menu.option(titles[minutes] ?? "", settings.minutes == minutes) {
                self.library.setScanMinutes(minutes)
                self.message(minutes == 0 ? L("network.scheduledRefreshDisabled") : L("network.phonocoveWillCheckForNewMusic"))
            }
            item.isEnabled = !library.roots.isEmpty
        }
        return menu
    }
}
