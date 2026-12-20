// Ported from glorp’s V implementation. The reference model is in reference.py.
private var stock = InlineArray<32, Int>(repeating: 0)
private var pipeline = InlineArray<384, Int>(repeating: 0)
private var estimate = InlineArray<32, Int>(repeating: 0)
private var pending = InlineArray<32, Int>(repeating: 0)



private func computeResult() -> Int {
    var digest = 17
    for scenario in (0)..<(53) {
        for i in (0)..<(384) {
            pipeline[i] = 0
        }
        for part in (0)..<(32) {
            stock[part] = 51 + (part * 7 + scenario * 31) % 63
            estimate[part] = 96
            pending[part] = 0
        }
        for day in (0)..<(138) {
            for part in (0)..<(32) {
                let open = part * 12 + day % 12
                let arriving = pipeline[open]
                stock[part] += arriving
                pending[part] -= arriving
                pipeline[open] = 0
                let rush = if (day + part * 3 + scenario) % 37 < 4 { 15 } else { 0 }
                let demand = (day * 11 + part * 19 + scenario * 7 + day / 13 * 17) % 21 + rush
                let provided = if stock[part] < demand { stock[part] } else { demand }
                stock[part] -= provided
                estimate[part] = (7 * estimate[part] + demand * 8) / 8
                let lead = 2 + (day / 13 + part * 3 + scenario) % 9
                let safety = 10 + part % 11
                let target = estimate[part] * (lead + 2) / 8 + safety
                let position = stock[part] + pending[part]
                if position < target {
                    let packs = (target - position + 7) / 8
                    let units = packs * 8
                    let slot = part * 12 + (day + lead) % 12
                    pipeline[slot] += units
                    pending[part] += units
                    digest = (digest * 31 + 7 * units + day) % 16777213
                }
                digest = (digest * 31 + 17 * (demand - provided) + stock[part] + part) % 16777213
            }
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
