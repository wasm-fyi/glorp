private let v_VERSION_COUNT: Int = 1056
private let v_KEYS: Int = 96
private var v_head = InlineArray<96, Int>(repeating: 0)
private var v_next = InlineArray<1056, Int>(repeating: 0)
private var v_begin = InlineArray<1056, Int>(repeating: 0)
private var v_end = InlineArray<1056, Int>(repeating: 0)
private var v_stamp = InlineArray<1056, Int>(repeating: 0)
private var v_balance = InlineArray<1056, Int>(repeating: 0)

private func p_versionAt(_ v_key: Int, _ v_effectiveDate: Int, _ v_revision: Int) -> Int {
    var v_latest = (-1)
    var v_version = v_head[v_key]
    while (v_version >= 0) {
        if (((v_stamp[v_version] <= v_revision) && (v_begin[v_version] <= v_effectiveDate)) && (v_effectiveDate < v_end[v_version])) {
            if (((v_latest < 0) || (v_stamp[v_version] > v_stamp[v_latest])) || ((v_stamp[v_version] == v_stamp[v_latest]) && (v_version > v_latest))) {
                v_latest = v_version
            }
        }
        v_version = v_next[v_version]
    }
    return v_latest
}

private func p_benchmark() -> Int {
    var v_digest = 17
    do {
        var v_ledger = 0
        while (v_ledger < 41) {
            defer { v_ledger += 1 }
            do {
                var v_key = 0
                while (v_key < v_KEYS) {
                    defer { v_key += 1 }
                    v_head[v_key] = (-1)
                }
            }
            do {
                var v_i = 0
                while (v_i < v_VERSION_COUNT) {
                    defer { v_i += 1 }
                    var v_key = (((v_i * 13) + (v_ledger * 31)) % v_KEYS)
                    v_next[v_i] = v_head[v_key]
                    v_head[v_key] = v_i
                    v_begin[v_i] = (((((v_i / v_KEYS) * 31) + ((v_i % 29) * 11)) + (v_ledger * 13)) % 733)
                    v_end[v_i] = ((v_begin[v_i] + 20) + (((v_i * 53) + (v_ledger * 19)) % 247))
                    v_stamp[v_i] = (((((v_i / 17) * 7) + (v_ledger * 43)) + ((v_i % 31) * 13)) % 721)
                    v_balance[v_i] = ((((v_i * 331) + (v_ledger * 131)) % 16303) - 7900)
                }
            }
            do {
                var v_q = 0
                while (v_q < 913) {
                    defer { v_q += 1 }
                    var v_effectiveDate = ((((v_q * 37) + (v_ledger * 19)) + ((v_q / 19) * 3)) % 913)
                    var v_revision = (((v_q * 61) + (v_ledger * 131)) % 721)
                    var v_portfolio = (((v_q * 23) + (v_ledger * 11)) % 12)
                    var v_total = 0
                    var v_rows = 0
                    do {
                        var v_account = v_portfolio
                        while (v_account < v_KEYS) {
                            defer { v_account += 12 }
                            var v_version = p_versionAt(v_account, v_effectiveDate, v_revision)
                            if (v_version >= 0) {
                                v_total += v_balance[v_version]
                                v_rows += 1
                            }
                        }
                    }
                    v_digest = ((((((v_digest * 31) + v_total) + 64000) + (131 * v_rows)) + v_effectiveDate) % 16777213)
                }
            }
        }
    }
    return v_digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: p_benchmark())
}
