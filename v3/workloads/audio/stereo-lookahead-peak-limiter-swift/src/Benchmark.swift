private var v_left = InlineArray<1688, Int>(repeating: 0)
private var v_right = InlineArray<1688, Int>(repeating: 0)
private var v_maximum = InlineArray<1688, Int>(repeating: 0)
private var v_queue = InlineArray<1688, Int>(repeating: 0)
private var v_gains = InlineArray<1664, Int>(repeating: 0)

private func p_magnitude(_ v_value: Int) -> Int {
    return ((v_value < 0) ? (-v_value) : v_value)
}

private func p_benchmark() -> Int {
    var v_digest = 17
    do {
        var v_take = 0
        while (v_take < 31) {
            defer { v_take += 1 }
            do {
                var v_i = 0
                while (v_i < 1688) {
                    defer { v_i += 1 }
                    var v_mid = (29 * (((((17 * v_i) + (61 * (v_i / 43))) + (v_take * 31)) % 1103) - 551))
                    var v_side = (23 * ((((7 * v_i) + (v_take * 19)) % 419) - 209))
                    var v_transientValue = ((((v_i + (17 * v_take)) % 97) < 3) ? 9130 : 0)
                    v_left[v_i] = ((v_mid + v_side) + v_transientValue)
                    v_right[v_i] = ((v_mid - v_side) + (v_transientValue / 2))
                    v_maximum[v_i] = ((p_magnitude(v_left[v_i]) > p_magnitude(v_right[v_i])) ? p_magnitude(v_left[v_i]) : p_magnitude(v_right[v_i]))
                }
            }
            var v_head = 0
            var v_tail = 0
            var v_gain = 4096
            do {
                var v_i = 0
                while (v_i < 1687) {
                    defer { v_i += 1 }
                    while ((v_tail > v_head) && (v_maximum[v_queue[(v_tail - 1)]] <= v_maximum[v_i])) {
                        v_tail -= 1
                    }
                    v_queue[v_tail] = v_i
                    v_tail += 1
                    if (v_queue[v_head] < (v_i - 23)) {
                        v_head += 1
                    }
                    if (v_i >= 23) {
                        var v_peak = v_maximum[v_queue[v_head]]
                        var v_desired = ((v_peak > 15800) ? (64716800 / v_peak) : 4096)
                        if (v_desired < v_gain) {
                            v_gain = v_desired
                        } else {
                            v_gain += (((v_desired - v_gain) + 21) / 22)
                        }
                        v_gains[(v_i - 23)] = v_gain
                    }
                }
            }
            do {
                var v_i = 0
                while (v_i < 1664) {
                    defer { v_i += 1 }
                    var v_l = ((v_left[v_i] * v_gains[v_i]) / 4096)
                    var v_r = ((v_right[v_i] * v_gains[v_i]) / 4096)
                    v_digest = ((((((31 * v_digest) + v_l) + (3 * v_r)) + v_gains[v_i]) + 64000) % 16777213)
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
