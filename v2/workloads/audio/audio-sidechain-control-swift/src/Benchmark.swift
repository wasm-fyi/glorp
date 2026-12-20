// Ported from glorp’s V implementation. The reference model is in reference.py.
private var input = InlineArray<2048, Int>(repeating: 0)
private var control = InlineArray<2048, Int>(repeating: 0)



@_cdecl("benchmark")
public func benchmark() -> Int {
    var digest = 17
    for take in (0)..<(47) {
        for i in (0)..<(2048) {
            let signal = (i * 17 + take * 31 + i / 51 * 5) % 511
            input[i] = (signal - 255) * 47
            control[i] = (i * 51 + take * 11 + i / 37 * 29) % 20001
        }
        var envelope = 0
        var gain = 4096
        for block in stride(from: 0, to: 2048, by: 4) {
            var gains = SIMD4<Int32>.zero
            var envelopes = SIMD4<Int32>.zero
            for lane in 0..<4 {
                let i = block + lane
                let weight = control[i] > envelope ? 5 : 71
                envelope = (envelope * weight + control[i] * (72 - weight)) / 72
                let threshold = 2400 + take * 71 % 2900
                let desired = envelope > threshold
                    ? (threshold + (envelope - threshold) / 4) * 4096 / envelope
                    : 4096
                let balance = desired < gain ? 2 : 15
                gain = (gain * balance + desired * (16 - balance)) / 16
                gains[lane] = Int32(gain)
                envelopes[lane] = Int32(envelope)
            }
            let signal = SIMD4(Int32(input[block]), Int32(input[block+1]),
                Int32(input[block+2]), Int32(input[block+3]))
            let scaled = signal &* gains
            for lane in 0..<4 {
                let sample = Int(scaled[lane]) / 4096
                digest = (digest * 31 + sample + 16000 + Int(envelopes[lane]) % 111) % 16777213
            }
        }
    }
    return digest
}
