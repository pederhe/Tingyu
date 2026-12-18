# Listening with Tingyu

[English home](../README.md) · [简体中文使用指南](使用指南.md)

Tingyu 2.2.1 runs on macOS 14 or later. The same universal build supports Apple silicon and Intel Macs. [Build the app](../README.md#build-and-run) and open it to get started.

## Install or update

Unzip the universal download and drag `Tingyu.app` to Applications. Finder can display “Tingyu” or “听屿” depending on your language. To check the filename, select the app, press **⌘I** and expand **Name & Extension**.

Before updating, quit Tingyu. If you have the older `听屿.app`, move it out of Applications before dragging in `Tingyu.app`. If you already have `Tingyu.app`, choose **Replace**. If both names are present, check the versions in **Get Info** and keep only the intended copy in Applications. The new app uses your existing library, listening history and preferences.

When installing from source, [`./build.sh install`](Development.md#build) handles the rename automatically.

## Choose a language

Choose **Tingyu → Language → System Default**, **English** or **简体中文**, then quit and reopen the app. If you’re starting in Chinese, the menu is **听屿 → 语言**. The first preferred language determines the interface. Unsupported languages use English. Changing the interface keeps your playlists, listening history, file paths and metadata intact.

## Try the player

1. Turn your volume down. The initial setup uses the system output in shared mode with the app volume at 25%.
2. Choose **Library → Add Demo Tracks**. Open an album and click a song. The three synthetic FLAC tracks are 14 seconds long.
3. Click the small cover in the playback bar for Now Playing. Press Esc to return.
4. Press **⌘O** to add music files or folders. To refresh the index, press **⌘R**. Use **⌘F** to search by song, artist or album.

![Tingyu’s Albums view with three built-in samples](images/albums-en.png)

## Network music folders

Use **Library → Add NAS Folder**. Select an already mounted folder, or enter an address such as `smb://storage.example/music` and choose the folder after connecting. Enter credentials only in the macOS login dialog.

Tingyu scans the selected folders and keeps an index on this Mac. If a share goes offline, previously indexed albums remain visible. Reconnect the same share and refresh before resuming. Automatic SMB reconnect is optional and off by default.

## USB audio and DSD

Open **Tingyu → Audio Output** with **⌘,**. Select your output or keep System Default. Enabling DoP turns on exclusive output. DoP selects its carrier rate automatically. The sample rate matching switch applies to PCM.

The **Bit-Perfect** row describes the signal path on your Mac. Tingyu cannot compare the samples received by the DAC bit for bit.

- **Verified on this Mac** (green) means integer PCM or DoP passed checks for exclusive access, sample rate, physical and virtual integer formats, and gain.
- **Original sample rate** (blue) means exclusive floating-point PCM uses the source rate with 0 dB software gain.
- **Audio processed** (orange) means Tingyu resampled the audio, adjusted volume or loudness, or converted DSD to PCM. The note below gives the reason.

Shared output may include system mixing. If the checks are incomplete, open **Playback → Playback Diagnostics** to inspect the current virtual and physical formats. For example, Core Audio may use 32-bit float while the device uses 32-bit integer at the same sample rate. A format appears as unavailable if the driver does not report it or the active stream cannot be identified.

**Remove your headphones and turn down the DAC or amplifier before enabling bit-perfect PCM or DoP.** These modes bypass the app’s volume and mute controls. Use a hardware output with adjustable volume.

DSD plays as PCM by default. For DoP, choose a USB device explicitly, confirm that the device supports DoP, then right-click a DSD song and choose **Check DSD Passthrough**. The check is silent. Pause playback and select **DSD Passthrough (DoP)** in Audio Output when you are ready to test the device.

| Stereo input | Required DoP carrier |
| --- | --- |
| DSD64 | 176.4 kHz |
| DSD128 | 352.8 kHz |
| DSD256 | 705.6 kHz |

Tingyu checks the carrier and integer stream formats on the Mac. Start with an uncompressed stereo DSD64 file. Check that the device displays DSD input before raising the hardware volume. Pause immediately if it keeps displaying PCM or you hear noise. Turn passthrough off to use PCM conversion.

## Keep your library safe

**Library → Back Up Library** saves playlists, favorites, play counts, history and edits. Backups include paths and may contain artwork. They are unencrypted. Store them privately and back up the music files separately.

After a move, reconnect storage, add the original folders and select **Library → Restore Library**. Review the summary before confirming. Tingyu creates a rollback copy first. When sharing a bug report, use the demo tracks and remove personal paths, share addresses and device identifiers.
