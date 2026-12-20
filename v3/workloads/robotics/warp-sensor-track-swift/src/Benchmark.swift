// Ported from glorp’s V implementation. The reference model is in reference.py.
private var previous = InlineArray<65, Int>(repeating: 0)
private var current = InlineArray<65, Int>(repeating: 0)



private func computeResult() -> Int {
    let infinity = 1000000
    var digest = 17
    for sensor in (0)..<(91) {
        for j in (0)..<(65) {
            previous[j] = infinity
        }
        previous[0] = 0
        for i in (1)..<(65) {
            for j in (0)..<(65) {
                current[j] = infinity
            }
            let first = if i > 9 { i - 9 } else { 1 }
            let last = if i < 55 { i + 9 } else { 64 }
            let position_a = i + (sensor % 7)
            let a = (position_a * 13 + position_a / 9 * 17 + sensor * 31) % 97
            for j in (first)..<(last + 1) {
                let position_b = j + (sensor + j / 13) % 7
                let b = (position_b * 13 + position_b / 9 * 17 + sensor * 31) % 97
                let best = previous[j - 1]
                var cost = best
                if previous[j] + 5 < cost {
                    cost = previous[j] + 5
                }
                if current[j - 1] + 5 < cost {
                    cost = current[j - 1] + 5
                }
                let difference = if a >= b { a - b } else { b - a }
                current[j] = cost + difference
            }
            for j in (0)..<(65) {
                previous[j] = current[j]
            }
        }
        digest = (digest * 31 + 11 * previous[64] + sensor) % 16777213
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
