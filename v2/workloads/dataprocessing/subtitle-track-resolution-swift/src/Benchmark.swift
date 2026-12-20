// Ported from glorp’s V implementation. The reference model is in reference.py.
private var start = InlineArray<385, Int>(repeating: 0)
private var finish = InlineArray<385, Int>(repeating: 0)
private var rank = InlineArray<385, Int>(repeating: 0)



@_cdecl("benchmark")
public func benchmark() -> Int {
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
            let time = SIMD4(repeating: Int32(frame))
            for base in stride(from: 0, to: 384, by: 4) {
                let entry = SIMD4(Int32(start[base]), Int32(start[base+1]),
                                  Int32(start[base+2]), Int32(start[base+3]))
                let exit = SIMD4(Int32(finish[base]), Int32(finish[base+1]),
                                 Int32(finish[base+2]), Int32(finish[base+3]))
                let visible = (entry .<= time) .& (time .< exit)
                for lane in 0..<4 where visible[lane] {
                    let cue = base + lane
                    if best < 0 || rank[cue] < rank[best] ||
                        (rank[cue] == rank[best] && start[cue] > start[best]) {
                        best = cue
                    }
                }
            }
            let finalCue = 384
            if start[finalCue] <= frame && frame < finish[finalCue] &&
                (best < 0 || rank[finalCue] < rank[best] ||
                 (rank[finalCue] == rank[best] && start[finalCue] > start[best])) {
                best = finalCue
            }
            if best != active {
                digest = (digest * 31 + 13 * (best + 1) + frame) % 16777213
                active = best
            }
        }
    }
    return digest
}
