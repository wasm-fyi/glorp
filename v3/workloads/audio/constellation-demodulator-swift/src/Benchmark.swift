// Ported from glorp’s V implementation. The reference model is in reference.py.
private var real_part = InlineArray<1752, Int>(repeating: 0)
private var imag_part = InlineArray<1752, Int>(repeating: 0)



private func computeResult() -> Int {
    var digest = 17
    for burst in (0)..<(47) {
        let baseline_i = (burst * 13) % 31 - 15
        let baseline_q = (burst * 17) % 29 - 14
        for i in (0)..<(1752) {
            let symbol = (i * 57 + i / 19 * 37 + burst * 31) % 16
            let expected_i = if i < 32 { -54 } else { 36 * (symbol % 4) - 54 }
            let expected_q = if i < 32 { 54 } else { 36 * (symbol / 4) - 54 }
            let offset_i = (i * 13 + burst * 17 + i / 11 * 3) % 29 - 14
            let offset_q = (i * 7 + burst * 19 + i / 31 * 3) % 27 - 13
            real_part[i] = expected_i + baseline_i + offset_i
            imag_part[i] = expected_q + baseline_q + offset_q
        }
        var mean_i = 0
        var mean_q = 0
        for pilot in (0)..<(32) {
            mean_i += real_part[pilot] + 54
            mean_q += imag_part[pilot] - 54
        }
        mean_i /= 32
        mean_q /= 32
        for i in (32)..<(1752) {
            let measured_i = real_part[i] - mean_i
            let measured_q = imag_part[i] - mean_q
            var best = 99999
            var label = 0
            for symbol in (0)..<(16) {
                let dx = measured_i - (36 * (symbol % 4) - 54)
                let dy = measured_q - (36 * (symbol / 4) - 54)
                let distance = dx * dx + dy * dy
                if distance < best {
                    best = distance
                    label = symbol
                }
            }
            digest = (digest * 31 + label * 7 + best % 101) % 16777213
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
