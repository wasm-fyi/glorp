// Ported from glorp’s V implementation. The reference model is in reference.py.
private var start = InlineArray<385, Int>(repeating: 0)
private var finish = InlineArray<385, Int>(repeating: 0)
private var rank = InlineArray<385, Int>(repeating: 0)



private func computeResult() -> Int {
    var digest = 17
    for programme in (0)..<(31) {
        for cue in (0)..<(385) {
            start[cue] = (cue * 23 + cue / 13 * (19 + programme)) % 2951
            finish[cue] = start[cue] + 12 + (cue * 7 + programme * 17) % 111
            let style = (cue + programme) % 4
            rank[cue] = style * 3 + (cue / 7 + programme) % 3
        }
        var active = -1
        for frame in (0)..<(3100) {
            var best = -1
            for cue in (0)..<(385) {
                if start[cue] <= frame && frame < finish[cue] {
                    if best < 0 || rank[cue] < rank[best] ||
                        (rank[cue] == rank[best] && start[cue] > start[best]) {
                        best = cue
                    }
                }
            }
            if best != active {
                digest = (digest * 31 + 13 * (best + 1) + frame) % 16777213
                active = best
            }
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
