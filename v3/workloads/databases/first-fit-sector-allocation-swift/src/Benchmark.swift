// Ported from glorp’s V implementation. The reference model is in reference.py.
private var occupied = InlineArray<640, Int>(repeating: 0)
private var origins = InlineArray<71, Int>(repeating: 0)
private var lengths = InlineArray<71, Int>(repeating: 0)



private func computeResult() -> Int {
    var digest = 17
    for volume in (0)..<(31) {
        for i in (0)..<(640) {
            occupied[i] = 0
        }
        for handle in (0)..<(71) {
            lengths[handle] = 0
        }
        for event in (0)..<(1196) {
            let handle = (event * 19 + event / 71 * 17 + volume * 11) % 71
            for sector in (origins[handle])..<(origins[handle] + lengths[handle]) {
                occupied[sector] = 0
            }
            lengths[handle] = 0
            if (event + volume * 7) % 11 < 3 {
                digest = (digest * 31 + handle + 1) % 16777213
                continue
            }
            let span = 2 + (event * 31 + volume * 19 + event / 59 * 7) % 33
            var free = 0
            var start = -1
            for sector in (0)..<(640) {
                if occupied[sector] == 0 {
                    free += 1
                    if free == span {
                        start = sector - span + 1
                        break
                    }
                } else {
                    free = 0
                }
            }
            if start >= 0 {
                origins[handle] = start
                lengths[handle] = span
                for sector in (start)..<(start + span) {
                    occupied[sector] = 1
                }
            }
            digest = (digest * 31 + 7 * (start + 1) + 13 * span + handle) % 16777213
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
