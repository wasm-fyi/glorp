// Ported from glorp’s V implementation. The reference model is in reference.py.
private var pages = InlineArray<27, Int>(repeating: 0)
private var accessed = InlineArray<27, Int>(repeating: 0)
private var dirty = InlineArray<27, Int>(repeating: 0)
private var owner = InlineArray<176, Int>(repeating: 0)



private func computeResult() -> Int {
    var digest = 17
    for tenant in (0)..<(53) {
        for i in (0)..<(176) {
            owner[i] = -1
        }
        for i in (0)..<(27) {
            pages[i] = -1
            accessed[i] = 0
            dirty[i] = 0
        }
        var hand = 0
        for operation in (0)..<(2411) {
            let phase = (operation / 113 + tenant * 5) % 8
            let page = (phase * 17 + operation * 13 + operation / 41 * 31) % 176
            var entry = owner[page]
            var outcome = 1
            if entry < 0 {
                outcome = 5
                while accessed[hand] != 0 {
                    accessed[hand] = 0
                    hand = (hand + 1) % 27
                }
                entry = hand
                if pages[entry] >= 0 {
                    owner[pages[entry]] = -1
                    if dirty[entry] != 0 {
                        outcome += 17
                    }
                }
                dirty[entry] = 0
                pages[entry] = page
                owner[page] = entry
                hand = (hand + 1) % 27
            }
            accessed[entry] = 1
            if (operation + tenant * 7) % 31 < 7 {
                dirty[entry] = 1
            }
            digest = (digest * 31 + 11 * page + 7 * outcome + hand) % 16777213
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
