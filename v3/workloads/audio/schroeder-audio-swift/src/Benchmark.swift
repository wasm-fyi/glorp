// Ported from glorp’s V implementation. The reference model is in reference.py.
private var long_delay = InlineArray<389, Int>(repeating: 0)
private var short_delay = InlineArray<233, Int>(repeating: 0)
private var diffusion = InlineArray<71, Int>(repeating: 0)



private func computeResult() -> Int {
    var digest = 17
    for mix in (0)..<(19) {
        for i in (0)..<(389) {
            long_delay[i] = 0
        }
        for i in (0)..<(233) {
            short_delay[i] = 0
        }
        for i in (0)..<(71) {
            diffusion[i] = 0
        }
        for sample in (0)..<(4900) {
            let phase = (sample * (19 + mix) + sample / 32 * 11) % 511
            var signal = (phase - 255) * 9
            if sample % 317 < 3 {
                signal += 3390
            }
            let first = sample % 389
            let second = sample % 233
            let third = sample % 71
            let delayed_a = long_delay[first]
            let delayed_b = short_delay[second]
            let delayed_c = diffusion[third]
            long_delay[first] = signal + delayed_a * (23 + mix) / 64
            short_delay[second] = signal + delayed_b * (37 - mix) / 64
            let comb = (delayed_a + delayed_b) / 2
            diffusion[third] = comb + delayed_c * 17 / 32
            let wet = delayed_c - comb * 17 / 32
            let digital = (signal * 3 + wet * 5) / 8
            if sample % 11 == 0 {
                digest = (digest * 31 + digital + 16000) % 16777213
            }
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
