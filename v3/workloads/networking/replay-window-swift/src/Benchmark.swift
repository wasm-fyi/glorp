// Ported from glorp’s V implementation. The reference model is in reference.py.
private var seen = InlineArray<768, Int>(repeating: 0)
private var high = InlineArray<16, Int>(repeating: 0)



private func computeResult() -> Int {
    for i in (0)..<(768) {
        seen[i] = -1
    }
    for i in (0)..<(16) {
        high[i] = 65515 + i
    }

    var digest = 17
    for tick in (0)..<(4832) {
        let lane = (tick * 13 + tick / 21) % 16
        var absolute = 65500 + tick / 5 + lane
        if tick % 11 < 3 {
            absolute -= (tick * 9) % 55
        }
        let wire = absolute % 65536
        let center = high[lane]
        let offset = (wire - center % 65536 + 98304) % 65536 - 32768
        let sequence = center + offset
        var status = 1
        if offset <= -48 {
            status = 3
        } else {
            let slot = lane * 48 + sequence % 48
            if seen[slot] == sequence {
                status = 2
            } else {
                seen[slot] = sequence
                if sequence > center {
                    high[lane] = sequence
                }
            }
        }
        digest = (digest * 31 + lane * 3 + status * 113 + wire % 149) % 16777213
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
