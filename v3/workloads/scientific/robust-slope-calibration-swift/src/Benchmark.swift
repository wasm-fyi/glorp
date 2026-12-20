// Ported from glorp’s V implementation. The reference model is in reference.py.
private var readings = InlineArray<49, Int>(repeating: 0)
private var votes = InlineArray<401, Int>(repeating: 0)
private var intercepts = InlineArray<49, Int>(repeating: 0)



private func computeResult() -> Int {
    var digest = 17
    for unit in (0)..<(119) {
        for index in (0)..<(401) {
            votes[index] = 0
        }
        for reading in (0)..<(49) {
            let trim = if (reading * 7 + unit) % 41 < 6 { 91 + unit % 17 } else { 0 }
            readings[reading] = 71 + (unit + 9) % 44 +
                reading * (9 + unit % 53) / 8 + (reading * 31 + unit * 19) % 23 - 11 + trim
        }
        var population = 0
        for left in (0)..<(49) {
            for right in (left + 1)..<(49) {
                let distance = right - left
                if distance < 4 {
                    continue
                }
                let slope = 8 * (readings[right] - readings[left]) / distance
                let limited = if slope < -200 { -200 } else if slope > 200 { 200 } else { slope }
                votes[limited + 200] += 1
                population += 1
            }
        }
        let median = (population + 1) / 2
        var rank = 0
        var fitted = 0
        for slot in (0)..<(401) {
            rank += votes[slot]
            if rank >= median {
                fitted = slot - 200
                break
            }
        }
        for i in (0)..<(49) {
            let estimate = readings[i] - fitted * i / 8
            var place = i
            while place > 0 && intercepts[place - 1] > estimate {
                intercepts[place] = intercepts[place - 1]
                place -= 1
            }
            intercepts[place] = estimate
        }
        let offset = intercepts[24]
        var residual = 0
        for i in (0)..<(49) {
            let error = readings[i] - offset - fitted * i / 8
            residual += abs(error)
        }
        digest = (digest * 31 + 11 * (fitted + 200) + 17 * (offset + 1000) + residual) % 16777213
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
