@_extern(c, "clear_working_prefix")
private func clearWorkingPrefix(_ storage: UnsafeMutableRawPointer, _ bytes: Int)

private func clear<let Count: Int>(_ storage: inout InlineArray<Count, Int>) {
    withUnsafeMutablePointer(to: &storage) { current in
        clearWorkingPrefix(UnsafeMutableRawPointer(current), Count * MemoryLayout<Int>.stride)
    }
}

private var v_counts = InlineArray<1025, Int>(repeating: 0)
private var v_ring = InlineArray<113, Int>(repeating: 0)

private func p_update(_ v_bin: Int, _ v_change: Int) -> Void {
    var v_index = (v_bin + 1)
    while (v_index <= 1024) {
        v_counts[v_index] += v_change
        v_index += (v_index & (-v_index))
    }
}

private func p_select(_ v_ordinal: Int) -> Int {
    var v_index = 0
    var v_rank = v_ordinal
    do {
        var v_step = 1024
        while (v_step > 0) {
            defer { v_step /= 2 }
            var v_next = (v_index + v_step)
            if ((v_next <= 1024) && (v_counts[v_next] < v_rank)) {
                v_index = v_next
                v_rank -= v_counts[v_next]
            }
        }
    }
    return v_index
}

@_cdecl("benchmark")
public func benchmark() -> Int {
    var v_digest = 17
    do {
        var v_region = 0
        while (v_region < 61) {
            defer { v_region += 1 }
            clear(&v_counts)
            do {
                var v_sample = 0
                while (v_sample < 931) {
                    defer { v_sample += 1 }
                    var v_column = (v_sample % 113)
                    if (v_sample >= 113) {
                        p_update(v_ring[v_column], (-1))
                    }
                    var v_latency = ((((17 * v_sample) + ((v_sample / 11) * (31 + v_region))) + (v_region * 49)) % 607)
                    if (((v_region + (v_sample / 31)) % 13) < 3) {
                        v_latency += 411
                    }
                    v_ring[v_column] = v_latency
                    p_update(v_latency, 1)
                    if ((v_sample >= 112) && ((v_sample % 7) == 0)) {
                        var v_median = p_select(57)
                        var v_high = p_select(108)
                        var v_peak = p_select(112)
                        v_digest = (((((31 * v_digest) + (17 * v_median)) + (7 * v_high)) + v_peak) % 16777213)
                    }
                }
            }
        }
    }
    return v_digest
}
