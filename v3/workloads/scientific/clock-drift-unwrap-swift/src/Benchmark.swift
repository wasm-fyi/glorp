// Ported from glorp’s V implementation. The reference model is in reference.py.
private var phase = InlineArray<9, Int>(repeating: 0)
private var times = InlineArray<9, Int>(repeating: 0)



private func computeResult() -> Int {
    var digest = 17
    for node in (0)..<(9) {
        phase[node] = 4030 + 4 * node
        times[node] = 0
    }
    for epoch in (1)..<(733) {
        let elapsed = epoch * 83
        for node in (0)..<(9) {
            if (epoch * 7 + node * 3) % 29 < 4 {
                continue
            }
            let offset = 4030 + node * 4 + elapsed * (997 + 2 * node) / 1000
            let jitter = (epoch * 13 + node * 7) % 9 - 4
            let reported = (offset + jitter) % 4096
            let last = phase[node]
            let expected_ticks = elapsed - times[node]
            let prediction = last + expected_ticks
            let delta = (reported - prediction % 4096 + 6144) % 4096 - 2048
            let current = prediction + delta
            phase[node] = current
            times[node] = elapsed
            let signal = (current - last) * 17 + 37 * delta + 911
            digest = (digest * 31 + signal + node) % 16777213
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
