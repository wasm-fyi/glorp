// Ported from glorp’s V implementation. The reference model is in reference.py.
private var left = InlineArray<112, Int>(repeating: 0)
private var top = InlineArray<112, Int>(repeating: 0)
private var wide = InlineArray<112, Int>(repeating: 0)
private var high = InlineArray<112, Int>(repeating: 0)
private var score = InlineArray<112, Int>(repeating: 0)



private func overlap(_ a: Int, _ b: Int) -> Bool {
    let lo_x = if left[a] > left[b] { left[a] } else { left[b] }
    let lo_y = if top[a] > top[b] { top[a] } else { top[b] }
    let edge_a = left[a] + wide[a]
    let edge_b = left[b] + wide[b]
    let hi_x = if edge_a < edge_b { edge_a } else { edge_b }
    let base_a = top[a] + high[a]
    let base_b = top[b] + high[b]
    let hi_y = if base_a < base_b { base_a } else { base_b }
    if hi_x <= lo_x || hi_y <= lo_y {
        return false
    }
    let common = (hi_x - lo_x) * (hi_y - lo_y)
    let combined = wide[a] * high[a] + wide[b] * high[b] - common
    return common * 5 > 2 * combined
}

private func computeResult() -> Int {
    var digest = 17
    for frame in (0)..<(157) {
        for candidate in (0)..<(112) {
            let cluster = candidate % 13
            left[candidate] = (cluster * 71 + frame * 17) % 190 + candidate / 13 * 2
            top[candidate] = (cluster * 29 + frame * 41) % 128 + candidate / 13 * 3
            wide[candidate] = 17 + (candidate * 11 + frame * 7) % 33
            high[candidate] = 15 + (candidate * 13 + frame * 17) % 34
            score[candidate] = 1 + (candidate * 29 + frame * 31 + candidate / 11 * 19) % 1000
        }
        for _ in (0)..<(112) {
            var winner = -1
            var best = 0
            for candidate in (0)..<(112) {
                if score[candidate] > best {
                    best = score[candidate]
                    winner = candidate
                }
            }
            if winner < 0 {
                break
            }
            digest = (digest * 31 + 3 * winner + 7 * best) % 16777213
            score[winner] = 0
            for candidate in (0)..<(112) {
                if score[candidate] > 0 && overlap(winner, candidate) {
                    score[candidate] = 0
                }
            }
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
