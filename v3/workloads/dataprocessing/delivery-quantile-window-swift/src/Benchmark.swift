private var v_buckets = InlineArray<257, Int>(repeating: 0)
private var v_recent = InlineArray<91, Int>(repeating: 0)

private func p_index_change(_ v_value: Int, _ v_delta: Int) -> Void {
    var v_index = (v_value + 1)
    while (v_index < 257) {
        v_buckets[v_index] += v_delta
        v_index += (v_index & (-v_index))
    }
}

private func p_select_rank(_ v_target: Int) -> Int {
    var v_total = 0
    var v_found = 0
    var v_step = 128
    while (v_step > 0) {
        var v_position = (v_found + v_step)
        if ((v_position < 257) && ((v_total + v_buckets[v_position]) < v_target)) {
            v_found = v_position
            v_total += v_buckets[v_position]
        }
        v_step /= 2
    }
    return v_found
}

private func p_benchmark() -> Int {
    var v_digest = 17
    do {
        var v_route = 0
        while (v_route < 31) {
            defer { v_route += 1 }
            do {
                var v_index = 0
                while (v_index < 257) {
                    defer { v_index += 1 }
                    v_buckets[v_index] = 0
                }
            }
            do {
                var v_delivery = 0
                while (v_delivery < 2700) {
                    defer { v_delivery += 1 }
                    var v_slot = (v_delivery % 91)
                    if (v_delivery >= 91) {
                        p_index_change(v_recent[v_slot], (-1))
                    }
                    var v_waiting = (((((v_route * 7) + ((v_delivery / 19) * 13)) + (v_delivery * 31)) % 83) + (((v_delivery % 37) < 9) ? 87 : 0))
                    v_recent[v_slot] = v_waiting
                    p_index_change(v_waiting, 1)
                    if ((v_delivery >= (91 - 1)) && ((v_delivery % 11) == 0)) {
                        var v_percentile = p_select_rank(82)
                        var v_median = p_select_rank(46)
                        v_digest = ((((v_digest * 31) + (19 * v_percentile)) + (3 * v_median)) % 16777213)
                    }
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
