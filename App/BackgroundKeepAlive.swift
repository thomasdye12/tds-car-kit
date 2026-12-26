// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation

/// Keeps the app running while it is in the background so an active CarPlay
/// link is not dropped when the user swipes to the Home Screen. iOS keeps an app
/// with the `audio` background mode alive while it is playing audio, so this
/// plays a silent loop that mixes with everything else.
final class BackgroundKeepAlive {
    private var player: AVAudioPlayer?
    private var observer: NSObjectProtocol?
    var onLog: ((String) -> Void)?
    var isActive: Bool { player != nil }

    func start() {
        guard player == nil else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            // Leave a category CarPlay audio already chose alone; otherwise mix
            // silently with other apps.
            if session.category != .playback && session.category != .playAndRecord {
                try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            }
            try session.setActive(true)
            let player = try AVAudioPlayer(data: Self.silentWAV())
            player.numberOfLoops = -1
            player.volume = 0.01
            player.prepareToPlay()
            guard player.play() else { onLog?("Background keep-alive could not start"); return }
            self.player = player
            observer = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                                              object: session, queue: .main) { [weak self] note in
                guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
                try? AVAudioSession.sharedInstance().setActive(true)
                self?.player?.play()
            }
            onLog?("Keeping the connection alive in the background")
        } catch {
            onLog?("Background keep-alive failed: \(error.localizedDescription)")
        }
    }

    func stop() {
        guard let player else { return }
        player.stop(); self.player = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    /// One second of 16-bit mono silence at 8 kHz.
    private static func silentWAV() -> Data {
        let rate: UInt32 = 8000, samples = 8000
        let dataSize = UInt32(samples * 2)
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { var v = value.littleEndian; withUnsafeBytes(of: &v) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36) + dataSize)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(rate); append(rate * 2); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(dataSize)
        data.append(Data(count: Int(dataSize)))
        return data
    }
}
