import Foundation
import MediaPlayer
import UIKit

/// HID controls the active player; AMS metadata arrives from the round screen.
/// The optional App control mode uses the system Music player.
final class MusicBridge {
    static let shared = MusicBridge()
    private lazy var player = MPMusicPlayerController.systemMusicPlayer
    private var observing = false
    private var lastText = ""
    private var lastState = ""
    private var lastArtwork: Data?
    private var lastArtworkSide = 0
    private var artworkPublished = false
    private var lyricsSync = LyricsDisplaySync()
    private var connectionSync = MediaConnectionSync()
    private(set) var metadata = AMSMetadata()
    func receiveAMS(_ data: Data) {
        guard metadata.receive(data) else { return }
        BleLink.shared.mediaSongInfo = metadata.summary
        syncConnection()
        refresh()
    }
    func resetAMS() {
        metadata.reset(); connectionSync.reset(); lyricsSync.reset(); LyricsBridge.shared.stop(); lastText = ""; lastState = ""
        publishArtwork(nil)
        BleLink.shared.mediaSongInfo = ""
    }
    func syncMode() {
        syncConnection()
        syncLyrics()
    }
    /// Called on ready-link, mode replies and the shared BLE heartbeat. A missing
    /// initial CAP or mode ACK must not require changing the user's preference.
    func syncConnection() {
        let link = BleLink.shared
        connectionSync.configure(Settings.shared.musicHID)
        let now = ProcessInfo.processInfo.systemUptime
        if let command = connectionSync.modeCommand(now: now, ready: link.isReady) {
            link.sendOnce(command)
        }
        if let command = connectionSync.snapshotCommand(now: now, ready: link.isReady, metadataReady: metadata.snapshotReady) {
            link.sendOnce(command)
        }
    }
    func modeReply(_ enabled: Bool) {
        connectionSync.acknowledge(enabled)
        syncConnection()
    }
    func syncLyrics(force: Bool = false) {
        let desired = Settings.shared.musicLyrics && Settings.shared.musicHID
        let changed = lyricsSync.desired != desired
        lyricsSync.configure(desired, force: force)
        if !desired { LyricsBridge.shared.stop() }
        guard let command = lyricsSync.command(now: ProcessInfo.processInfo.systemUptime, ready: BleLink.shared.isReady || force || changed) else { return }
        BleLink.shared.sendLyricsMode(command)
    }
    func lyricsReply(_ enabled: Bool) { lyricsSync.acknowledge(enabled); syncLyrics() }
    func authorize() {
        if Settings.shared.musicHID { recoverMetadata(); return }
        MPMediaLibrary.requestAuthorization { _ in
            DispatchQueue.main.async { self.refresh(force: true) }
        }
    }
    /// Re-read the active player's AMS metadata without changing playback,
    /// media mode, Bluetooth pairing or Apple Music permissions.
    func recoverMetadata() {
        syncConnection()
        if Settings.shared.musicHID && BleLink.shared.isReady { BleLink.shared.sendOnce("#AMS?") }
        refresh(force: true)
    }
    func refresh(force: Bool = false) {
        if Settings.shared.musicHID {
            publishArtwork(nil)
            LyricsBridge.shared.update(metadata, force: force)
            let ready = BleLink.shared.mediaHIDSupported && BleLink.shared.mediaHIDMode &&
                (BleLink.shared.mediaHIDReady || BleLink.shared.mediaAMSControls != 0)
            if metadata.ready {
                let title = metadata.title.isEmpty ? "等待播放器歌曲信息" : metadata.title + (metadata.values[0].partial ? "…" : "")
                let artist = metadata.artist
                publish(title: title, artist: artist, available: !metadata.title.isEmpty, playing: metadata.playing == true, force: force)
            } else {
                publish(title: "蓝牙媒体按键", artist: ready ? "请先在汽水、网易云或 QQ 音乐播放歌曲" : "请在 iPhone 蓝牙设置完成配对", available: false, playing: false, force: force)
            }
            return
        }
        LyricsBridge.shared.stop()
        guard MPMediaLibrary.authorizationStatus() == .authorized else {
            publishArtwork(nil)
            publish(title: "请在手机授权 Apple Music", artist: "仅支持系统音乐 App", available: false, playing: false, force: force)
            return
        }
        if !observing {
            observing = true
            player.beginGeneratingPlaybackNotifications()
            NotificationCenter.default.addObserver(self, selector: #selector(changed), name: .MPMusicPlayerControllerNowPlayingItemDidChange, object: player)
            NotificationCenter.default.addObserver(self, selector: #selector(changed), name: .MPMusicPlayerControllerPlaybackStateDidChange, object: player)
        }
        let item = player.nowPlayingItem
        publishArtwork(item?.artwork?.image(at: CGSize(width: 64, height: 64)))
        publish(title: item?.title ?? "请先在音乐 App 播放歌曲", artist: item?.artist ?? "Apple Music", available: item != nil, playing: player.playbackState == .playing, force: force)
    }
    @objc private func changed() { DispatchQueue.main.async { self.refresh() } }
    private func publishArtwork(_ image: UIImage?) {
        let side = image.flatMap { _ in MusicArtworkTransferPolicy.side(maxWrite: BleLink.shared.maxWrite) } ?? 0
        let data = image.flatMap { side > 0 ? Self.rgb565Cover($0, side: side) : nil }
        guard !artworkPublished || data != lastArtwork || side != lastArtworkSide else { return }
        artworkPublished = true
        lastArtwork = data
        lastArtworkSide = side
        if let data, side > 0 {
            BleLink.shared.sendImage(slot: 13, w: side, h: side, data: data)
        } else {
            BleLink.shared.sendImage(slot: 13, w: 0, h: 0, data: Data())
        }
    }
    private static func rgb565Cover(_ image: UIImage, side: Int) -> Data? {
        guard let cgImage = image.cgImage else { return nil }
        let sourceSide = min(cgImage.width, cgImage.height)
        let outputSide = min(side, 64)
        guard sourceSide > 0, outputSide > 0,
              let square = cgImage.cropping(to: CGRect(
                x: (cgImage.width - sourceSide) / 2, y: (cgImage.height - sourceSide) / 2,
                width: sourceSide, height: sourceSide)) else { return nil }
        var rgba = [UInt8](repeating: 0, count: outputSide * outputSide * 4)
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.union(
            CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue))
        let rendered = rgba.withUnsafeMutableBytes { storage -> Bool in
            guard let context = CGContext(data: storage.baseAddress, width: outputSide, height: outputSide,
                bitsPerComponent: 8, bytesPerRow: outputSide * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(square, in: CGRect(x: 0, y: 0, width: outputSide, height: outputSide))
            return true
        }
        guard rendered else { return nil }
        var output = Data(count: outputSide * outputSide * 2)
        output.withUnsafeMutableBytes { target in
            guard let bytes = target.bindMemory(to: UInt8.self).baseAddress else { return }
            for y in 0..<outputSide {
              for x in 0..<outputSide {
                let index = y * outputSide + x
                let offset = ((outputSide - 1 - y) * outputSide + x) * 4
                let red = UInt16(rgba[offset] >> 3), green = UInt16(rgba[offset + 1] >> 2)
                let blue = UInt16(rgba[offset + 2] >> 3)
                let pixel = (red << 11) | (green << 5) | blue
                bytes[index * 2] = UInt8(pixel & 0xFF)
                bytes[index * 2 + 1] = UInt8(pixel >> 8)
              }
            }
        }
        return output
    }
    private func publish(title: String, artist: String, available: Bool, playing: Bool, force: Bool) {
        let text = title + "\n" + artist, state = "#Z,\(available ? 1 : 0),\(playing ? 1 : 0),\(available ? 7 : 0)"
        if force || text != lastText {
            lastText = text
            for (slot, value) in [(5, title), (6, artist)] {
                let im = TextImage.render(String(value.prefix(200)), maxW: 360, size: slot == 5 ? 32 : 24, minSize: 18)
                BleLink.shared.sendImage(slot: slot, w: im?.w ?? 0, h: im?.h ?? 0, data: im?.data ?? Data())
            }
        }
        if force || state != lastState { lastState = state; BleLink.shared.send(state) }
    }
    func handle(_ action: String) {
        if action == "Q", Settings.shared.musicHID { BleLink.shared.sendOnce("#AMS?") }
        refresh(force: action == "Q")
        guard ["P", "N", "T"].contains(action) else { return }
        // A delayed legacy App event must not also control Music while HID is selected.
        guard !Settings.shared.musicHID else { return }
        guard MPMediaLibrary.authorizationStatus() == .authorized, player.nowPlayingItem != nil else {
            BleLink.shared.sendOnce("#ZACK,5"); return
        }
        BleLink.shared.sendOnce("#ZACK,2")
        let before = player.nowPlayingItem?.persistentID, wasPlaying = player.playbackState == .playing
        switch action {
        case "P": player.skipToPreviousItem()
        case "N": player.skipToNextItem()
        default: wasPlaying ? player.pause() : player.play()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            let changed = action == "T" ? (self.player.playbackState == .playing) != wasPlaying : self.player.nowPlayingItem?.persistentID != before
            BleLink.shared.sendOnce(changed ? "#ZACK,3" : "#ZACK,4")
            self.refresh(force: true)
        }
    }
}
