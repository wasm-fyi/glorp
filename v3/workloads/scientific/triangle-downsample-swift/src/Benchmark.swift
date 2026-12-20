// Ported from glorp’s V implementation. The reference model is in reference.py.
private var values = InlineArray<1155, Int>(repeating: 0)



private func computeResult() -> Int {
    var digest = 17
    for track in (0)..<(41) {
        for sample in (0)..<(1155) {
            let period = (sample + track * 7) % 89
            let triangle = if period < 44 { period } else { 88 - period }
            let spike = if sample % 79 == track { 800 } else { 0 }
            values[sample] = triangle * 23 + (sample / 61 * 7 + track) % 29 + spike
        }
        var anchor = 0
        for bucket in (0)..<(64) {
            let start = 1 + bucket * 18
            let next_bucket = start + 18
            var mean_x = 0
            var mean_y = 0
            var samples = 0
            for i in (next_bucket)..<(next_bucket + 18) {
                if i < 1155 {
                    mean_x += i
                    mean_y += values[i]
                    samples += 1
                }
            }
            var best = start
            var best_area = -1
            for i in (start)..<(next_bucket) {
                let signed_area = (i - anchor) * (mean_y - samples * values[anchor]) -
                    (values[i] - values[anchor]) * (mean_x - samples * anchor)
                let area = if signed_area < 0 { -signed_area } else { signed_area }
                if area > best_area {
                    best = i
                    best_area = area
                }
            }
            digest = (digest * 31 + best * 7 + values[best]) % 16777213
            anchor = best
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
