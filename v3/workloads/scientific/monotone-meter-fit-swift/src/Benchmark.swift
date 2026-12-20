// Ported from glorp’s V implementation. The reference model is in reference.py.
private var sums = InlineArray<40, Int>(repeating: 0)
private var weights = InlineArray<40, Int>(repeating: 0)
private var spans = InlineArray<40, Int>(repeating: 0)



private func computeResult() -> Int {
    var digest = 17
    for meter in (0)..<(57) {
        var blocks = 0
        for reading in (0)..<(40) {
            let value = 70 + reading * (5 + meter % 17) + (reading * 37 + meter * 13) % 47 - 23
            let weight = 1 + (reading * 13 + meter * 7) % 12
            sums[blocks] = value * weight
            weights[blocks] = weight
            spans[blocks] = 1
            blocks += 1
            while blocks > 1 {
                let current = blocks - 1
                let previous = current - 1
                if sums[previous] * weights[current] <= sums[current] * weights[previous] {
                    break
                }
                sums[previous] += sums[current]
                weights[previous] += weights[current]
                spans[previous] += spans[current]
                blocks -= 1
            }
        }
        var sample = 0
        for block in (0)..<(blocks) {
            let value = sums[block] * 128 / weights[block]
            for _ in (0)..<(spans[block]) {
                digest = (digest * 31 + 7 * value + 11 * sample) % 16777213
                sample += 1
            }
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
