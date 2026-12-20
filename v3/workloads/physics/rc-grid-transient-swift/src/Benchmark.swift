// Ported from glorp’s V implementation. The reference model is in reference.py.
private var voltage = InlineArray<156, Int>(repeating: 0)
private var next_voltage = InlineArray<156, Int>(repeating: 0)



private func computeResult() -> Int {
    var digest = 17
    for board in (0)..<(53) {
        for node in (0)..<(156) {
            voltage[node] = 0
        }
        for tick in (0)..<(152) {
            let supply = if tick % 41 < 26 { 950 + board * 17 } else { 140 + board * 3 }
            for node in (0)..<(156) {
                let row = node / 13
                let column = node % 13
                let nv = voltage[node]
                let left = if column == 0 { supply } else { voltage[node - 1] }
                let right = if column == 12 { 0 } else { voltage[node + 1] }
                let up = if row == 0 { nv } else { voltage[node - 13] }
                let down = if row == 11 { nv } else { voltage[node + 13] }
                let lateral = 1 + (node * 7 + board) % 3
                let vertical = 1 + (node * 17 + board * 13) % 3
                let capacitance = 15 + (board * 19 + node * 5) % 21
                let divisor = capacitance + 2 * lateral + 2 * vertical
                next_voltage[node] = (capacitance * nv + lateral * (left + right) +
                    vertical * (up + down)) / divisor
            }
            for node in (0)..<(156) {
                voltage[node] = next_voltage[node]
            }
            if tick % 7 == 0 {
                let drop = voltage[36] + voltage[75] * 2 + voltage[91] * 3 + voltage[142] * 5
                digest = (digest * 31 + 17 * drop + tick) % 16777213
            }
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
