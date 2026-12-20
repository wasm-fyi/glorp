// Ported from glorp’s V implementation. The reference model is in reference.py.
private var keys = InlineArray<2112, Int>(repeating: 0)
private var changes = InlineArray<2112, Int>(repeating: 0)
private var balances = InlineArray<64, Int>(repeating: 0)



private func computeResult() -> Int {
    var digest = 17
    for ledger in (0)..<(41) {
        for key in (0)..<(64) {
            balances[key] = 0
        }
        for event in (0)..<(2112) {
            keys[event] = (event * 13 + event / 21 * 17 + ledger * 19) % 64
            changes[event] = (event * 41 + event / 19 * 7 + ledger * 13) % 79 - 37
        }
        var applied = 0
        for query in (0)..<(132) {
            let checkpoint = (query * 79 + query / 17 * 53 + ledger * 23) % 2112
            while applied < checkpoint {
                balances[keys[applied]] += changes[applied]
                applied += 1
            }
            while applied > checkpoint {
                applied -= 1
                balances[keys[applied]] -= changes[applied]
            }
            for i in (0)..<(8) {
                let key = (query * 3 + i * 13 + ledger * 7) % 64
                digest = (digest * 31 + 11 * key + balances[key] + 50000) % 16777213
            }
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
