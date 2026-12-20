@_extern(c, "clear_working_prefix")
private func clearWorkingPrefix(_ storage: UnsafeMutableRawPointer, _ bytes: Int)

private func clear<let Count: Int>(_ storage: inout InlineArray<Count, Int>) {
    withUnsafeMutablePointer(to: &storage) { current in
        clearWorkingPrefix(UnsafeMutableRawPointer(current), Count * MemoryLayout<Int>.stride)
    }
}

private var v_parent = InlineArray<5600, Int>(repeating: 0)
private var v_lo = InlineArray<5600, Int>(repeating: 0)
private var v_hi = InlineArray<5600, Int>(repeating: 0)
private var v_sizes = InlineArray<5600, Int>(repeating: 0)

private func p_find(_ v_start: Int) -> Int {
    var v_node = v_start
    while (v_parent[v_node] != v_node) {
        v_parent[v_node] = v_parent[v_parent[v_node]]
        v_node = v_parent[v_node]
    }
    return v_node
}

private func p_active(_ v_x: Int, _ v_y: Int, _ v_plate: Int) -> Int {
    var v_field = ((((((v_x / 3) * 67) + ((v_y / 3) * 47)) + ((v_x * v_y) / 41)) + (v_plate * 71)) % 193)
    if ((v_field < 113) && ((((v_x + v_y) + v_plate) % 67) != 0)) {
        return 1
    }
    return 0
}

@_cdecl("benchmark")
public func benchmark() -> Int {
    var v_digest = 17
    do {
        var v_plate = 0
        while (v_plate < 57) {
            defer { v_plate += 1 }
            clear(&v_sizes)
            var v_prevFirst = 0
            var v_prevEnd = 0
            var v_used = 0
            do {
                var v_y = 0
                while (v_y < 70) {
                    defer { v_y += 1 }
                    var v_rowFirst = v_used
                    var v_previous = v_prevFirst
                    var v_x = 0
                    while (v_x < 80) {
                        if (p_active(v_x, v_y, v_plate) == 0) {
                            v_x += 1
                            continue
                        }
                        var v_first = v_x
                        v_x += 1
                        while ((v_x < 80) && (p_active(v_x, v_y, v_plate) != 0)) {
                            v_x += 1
                        }
                        v_lo[v_used] = v_first
                        v_hi[v_used] = v_x
                        v_parent[v_used] = v_used
                        while ((v_previous < v_prevEnd) && (v_hi[v_previous] <= v_first)) {
                            v_previous += 1
                        }
                        do {
                            var v_j = v_previous
                            while ((v_j < v_prevEnd) && (v_lo[v_j] < v_x)) {
                                defer { v_j += 1 }
                                var v_a = p_find(v_used)
                                var v_b = p_find(v_j)
                                if (v_a < v_b) {
                                    v_parent[v_b] = v_a
                                } else {
                                    if (v_b < v_a) {
                                        v_parent[v_a] = v_b
                                    }
                                }
                            }
                        }
                        v_used += 1
                    }
                    v_prevFirst = v_rowFirst
                    v_prevEnd = v_used
                }
            }
            var v_area = 0
            var v_components = 0
            do {
                var v_run = 0
                while (v_run < v_used) {
                    defer { v_run += 1 }
                    var v_length = (v_hi[v_run] - v_lo[v_run])
                    v_sizes[p_find(v_run)] += v_length
                    v_area += v_length
                }
            }
            do {
                var v_run = 0
                while (v_run < v_used) {
                    defer { v_run += 1 }
                    if (v_sizes[v_run] != 0) {
                        var v_region = v_sizes[v_run]
                        v_digest = ((((31 * v_digest) + (v_region * v_region)) + (3 * v_region)) % 16777213)
                        v_components += 1
                    }
                }
            }
            v_digest = ((((31 * v_digest) + (11 * v_area)) + v_components) % 16777213)
        }
    }
    return v_digest
}
