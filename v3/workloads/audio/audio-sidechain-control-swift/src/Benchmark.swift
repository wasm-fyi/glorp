// Ported from glorp’s V implementation. The reference model is in reference.py.
private var input = InlineArray<2048, Int>(repeating: 0)
private var control = InlineArray<2048, Int>(repeating: 0)



private func computeResult() -> Int {
    var digest = 17
    for take in (0)..<(47) {
        for i in (0)..<(2048) {
            let signal = (i * 17 + take * 31 + i / 51 * 5) % 511
            input[i] = (signal - 255) * 47
            control[i] = (i * 51 + take * 11 + i / 37 * 29) % 20001
        }
        var envelope = 0
        var gain = 4096
        for i in (0)..<(2048) {
            let weight = if control[i] > envelope { 5 } else { 71 }
            envelope = (envelope * weight + control[i] * (72 - weight)) / 72
            let threshold = 2400 + take * 71 % 2900
            var desired = 4096
            if envelope > threshold {
                desired = (threshold + (envelope - threshold) / 4) * 4096 / envelope
            }
            let balance = if desired < gain { 2 } else { 15 }
            gain = (gain * balance + desired * (16 - balance)) / 16
            let sample = input[i] * gain / 4096
            digest = (digest * 31 + sample + 16000 + envelope % 111) % 16777213
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
