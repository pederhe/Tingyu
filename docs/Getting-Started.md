# Listening with PhonoCove

[English home](../README.md) · [简体中文使用指南](Getting-Started.zh-CN.md)

PhonoCove runs on macOS 14 or later. The same universal build supports Apple silicon and Intel Macs. [Build the app](../README.md#build-and-run) and open it to get started.

## Install or update

Unzip the universal download and drag `PhonoCove.app` to Applications. Finder can display “PhonoCove” or “留声湾” depending on your language. To check the filename, select the app, press **⌘I** and expand **Name & Extension**.

Quit the player before updating. Move any older `Tingyu.app` or `听屿.app` out of Applications. If you already have `PhonoCove.app`, choose **Replace**. Keep only one copy. PhonoCove uses the same application identifier and reuses your library, history and preferences.

The backup picker accepts both `.phonocovebackup` and earlier `.tingyubackup` files. To resume MCP sharing, copy a new configuration from PhonoCove so the client uses the current executable and session.

When installing from source, [`./build.sh install`](Development.md#build) handles the rename automatically.

## Choose a language

Choose **PhonoCove → Language → System Default**, **English** or **简体中文**, then quit and reopen the app. If you’re starting in Chinese, the menu is **留声湾 → 语言**. The first preferred language determines the interface. Unsupported languages use English. Changing the interface keeps your playlists, listening history, file paths and metadata intact.

## Try the player

1. Turn your volume down. The initial setup uses the system output in shared mode with the app volume at 25%.
2. Choose **Library → Add Demo Tracks**. Open an album and click a song. The three synthetic FLAC tracks are 14 seconds long.
3. Click the small cover in the playback bar for Now Playing. Press Esc to return.
4. Press **⌘O** to add music files or folders. To refresh the index, press **⌘R**. Use **⌘F** to search by song, artist or album.

![Album view with three demo tracks before the rename](images/albums-en.png)

## Surprise Me

Click **Surprise Me** in the sidebar or press **⇧⌘D** to start listening. **Another Album** draws a new pick. The heart saves the whole album. Albums play in track order and the next pick starts automatically. Multiple editions get one chance per album. PhonoCove prefers your default edition and skips offline sources.

Use the mode selector or right-click the sidebar entry. PhonoCove remembers the last mode.

- **Random Album** gives less weight to recent plays.
- **Rediscover** favors albums you played a long time ago.
- **Unplayed** picks albums with no playback records across editions in scope and stops when none remain.
- **Track Radio** picks individual songs. The heart saves the current song.

In a category or folder, click the dice beside Play All to draw from the current results, including search and quality filters. Browse freely and click **Surprise Me** again to return to the current pick. Click **Restore Queue** or press Esc on that page to return to your earlier queue and position. Quitting the app preserves that queue too. Starting a different selection or clearing the queue ends the session and replaces the queue.

## Curation Center

Open **Library → Curation Center** to check edition and track metadata and preview local title cleanup. Optionally grant temporary MCP access to read data or propose edits. See [Curation Center and tools](Curation.md).

## Listening Journal and For You

Under **Library → Listening Journal**, optionally enable detailed history. The summary covers the last 1,024 ended plays. Clearing the journal leaves favorites, recent items and standard counts intact.

In **Library → For You**, select an installed official CLI and sign in using that tool. The selection alone sends nothing. Choose **Preview and generate** on the unfiltered album wall for full albums or from another page to sample individual tracks across the library. Check the request and usage settings before sending. A background task can be cancelled and will never start playback. Play the cached results when ready. Switch picks or restore your queue without calling AI. Edit your own preferences separately from inferred suggestions.

**Personal stations** stores up to eight requests and their latest selections. Play a saved station offline or ask for similar artists or genres locally. Refreshing a station requires confirmation. Automatic updates are separately opt-in for Codex and agy, at most once in 24 hours while viewing an unfiltered album wall. Claude Code is manual only.

**Clear recommendations and stations** also removes saved notes and inferred preferences and stops automatic updates. Turning the provider off keeps cached selections available. Clearing saved data preserves current playback.

**Share read-only via MCP** copies a session-specific server configuration. Use its command, arguments and environment only with a trusted local client. A search inspects up to 1,024 tracks and returns up to 20 matches. Use nextOffset to continue, even after an empty page. The client can also see existing audio measurements and inferred artist and genre preferences. Stop sharing or quit PhonoCove to revoke access. Read the [privacy notes](../PRIVACY.md) before enabling either integration.

## Browse categories and folders

Choose **Categories** in the sidebar. The pop-up menu switches between folders, genre, decade, region, language, composer, tags and **My Categories**. Each card shows artwork and album and song counts. Search by category name, then open a card to search its music, filter by quality, play everything or add it to the queue.

- **Browse folders**. Each source contributes its immediate subfolders. Loose files at the source root get a separate card. In **Folders**, select any directory and switch between albums, artists, songs and subfolders. Toggle **Include subfolders** to change the scope. Right-click a folder and choose **Pin to My Categories** for quick access.
- **Browse metadata**. Use semicolons to separate multiple genres or tags. Missing values appear under **Unspecified**. Artist pages stay within the category. Play All on the album grid uses the selected edition of each album. Switch to **Songs** to see all matching editions. PhonoCove remembers the view, quality filter and scroll position for each category.
- **Combine sources**. Choose **New Category** and search by folder path. Command-click to select folders across drives. With no folders selected, all sources are included. **All rules** and **Any rule** both apply within the selected folders. For example, use All rules to find high-resolution Jazz releases from 1990 through 1999. Results update as you add music or edit its details.
- **Find gaps**. Filter for missing release years or artwork. Artwork rules use the latest **Check Album Artwork** result from the current session. Run it from the “…” menu. Offline sources are skipped.

Right-click a saved category to edit or remove it. Categories are local and included in library backups. Removing one leaves your files in place. If the mount path changes, edit the category to select the new folder.

## Network music folders

Use **Library → Add NAS Folder**. Select an already mounted folder, or enter an address such as `smb://storage.example/music` and choose the folder after connecting. Enter credentials only in the macOS login dialog.

PhonoCove scans the selected folders and keeps an index on this Mac. If a share goes offline, previously indexed albums remain visible. Reconnect the same share and refresh before resuming. Automatic SMB reconnect is optional and off by default.

## USB audio and DSD

Open **PhonoCove → Audio Output** with **⌘,**. Select your output or keep System Default. Enabling DoP turns on exclusive output. DoP selects its carrier rate automatically. The sample rate matching switch applies to PCM.

The **Bit-Perfect** row describes the signal path on your Mac. PhonoCove cannot compare the samples received by the DAC bit for bit.

- **Verified on this Mac** (green) means integer PCM or DoP passed checks for exclusive access, sample rate, physical and virtual integer formats, and gain.
- **Original sample rate** (blue) means exclusive floating-point PCM uses the source rate with 0 dB software gain.
- **Audio processed** (orange) means PhonoCove resampled the audio, adjusted volume or loudness, or converted DSD to PCM. The note below gives the reason.

Shared output may include system mixing. If the checks are incomplete, open **Playback → Playback Diagnostics** to inspect the current virtual and physical formats. For example, Core Audio may use 32-bit float while the device uses 32-bit integer at the same sample rate. A format appears as unavailable if the driver does not report it or the active stream cannot be identified.

**Remove your headphones and turn down the DAC or amplifier before enabling bit-perfect PCM or DoP.** These modes bypass the app’s volume and mute controls. Use a hardware output with adjustable volume.

DSD plays as PCM by default. For DoP, choose a USB device explicitly, confirm that the device supports DoP, then right-click a DSD song and choose **Check DSD Passthrough**. The check is silent. Pause playback and select **DSD Passthrough (DoP)** in Audio Output when you are ready to test the device.

| Stereo input | Required DoP carrier |
| --- | --- |
| DSD64 | 176.4 kHz |
| DSD128 | 352.8 kHz |
| DSD256 | 705.6 kHz |

PhonoCove checks the carrier and integer stream formats on the Mac. Start with an uncompressed stereo DSD64 file. Check that the device displays DSD input before raising the hardware volume. Pause immediately if it keeps displaying PCM or you hear noise. Turn passthrough off to use PCM conversion.

## Keep your library safe

**Library → Back Up Library** saves playlists, categories, favorites, play counts, history and edits. Restoring a backup from before categories were introduced keeps your current categories. Backups include paths and may contain artwork. They are unencrypted. Store them privately and back up the music files separately.

After a move, reconnect storage, add the original folders and select **Library → Restore Library**. Review the summary before confirming. PhonoCove creates a rollback copy first. When sharing a bug report, use the demo tracks and remove personal paths, share addresses and device identifiers.
