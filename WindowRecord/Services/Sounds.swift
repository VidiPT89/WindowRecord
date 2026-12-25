import AVFoundation

/// Two short sounds made by the app, for the start and the end.
@MainActor
enum Sounds {
    case start, end
    private static var players: [Sounds: AVAudioPlayer] = [:]
    static let length = 0.32

    func play() {
        guard AppSettings.shared.values.playsSounds else { return }
        if Self.players[self] == nil { Self.players[self] = try? AVAudioPlayer(data: Self.wave(self == .start ? [587.33, 880] : [880, 587.33])) }
        Self.players[self]?.currentTime = 0
        Self.players[self]?.play()
    }

    private static func wave(_ notes: [Double]) -> Data {
        let rate = 44_100.0, count = Int(rate * length)
        var data = Data()
        func add<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); add(UInt32(36 + count * 2)); data.append(contentsOf: Array("WAVEfmt ".utf8))
        add(UInt32(16)); add(UInt16(1)); add(UInt16(1)); add(UInt32(rate)); add(UInt32(rate * 2)); add(UInt16(2)); add(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); add(UInt32(count * 2))
        for index in 0..<count {
            let t = Double(index) / rate, half = length / 2
            let note = notes[t < half ? 0 : 1], local = t < half ? t : t - half
            let envelope = min(1, local * 240) * exp(-local * 14)
            add(Int16((sin(2 * .pi * note * t) + 0.25 * sin(4 * .pi * note * t)) * envelope * 0.2 * 32767))
        }
        return data
    }
}
