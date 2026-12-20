@_extern(c, "zero_component")
private func zeroComponent(_ destination: UnsafeMutableRawPointer, _ bytes: Int)

private func clearComponent<Storage>(_ array: inout Storage) {
    withUnsafeMutablePointer(to: &array) { output in
        zeroComponent(UnsafeMutableRawPointer(output), MemoryLayout<Storage>.size)
    }
}

private var v_heat = InlineArray<1024, Int>(repeating: 0)
private var v_remaining = InlineArray<1024, Int>(repeating: 0)
private var v_defects = InlineArray<1024, Int>(repeating: 0)
private var v_completed = InlineArray<1024, Int>(repeating: 0)
private var v_queued = InlineArray<64, Int>(repeating: 0)

private func p_lesser(_ v_first: Int, _ v_second: Int) -> Int {
    return ((v_first < v_second) ? v_first : v_second)
}

@_cdecl("benchmark")
public func benchmark() -> Int {
    clearComponent(&v_queued)
    clearComponent(&v_completed)
    clearComponent(&v_defects)
    do {
        var v_cell = 0
        while (v_cell < 1024) {
            defer { v_cell += 1 }
            v_heat[v_cell] = (v_cell % 31)
            v_remaining[v_cell] = (v_cell % 53)
        }
    }
    var v_checksum = 17
    do {
        var v_tick = 0
        while (v_tick < 72) {
            defer { v_tick += 1 }
            do {
                var v_queue = 0
                while (v_queue < 64) {
                    defer { v_queue += 1 }
                    v_queued[v_queue] += (((31 * v_queue) + (17 * v_tick)) % 109)
                }
            }
            var v_phase = 17
            do {
                var v_cell = 0
                while (v_cell < 1024) {
                    defer { v_cell += 1 }
                    var v_queue = (v_cell % 64)
                    if (v_heat[v_cell] >= 90) {
                        v_heat[v_cell] -= 18
                    } else {
                        if (v_remaining[v_cell] == 0) {
                            v_remaining[v_cell] = p_lesser(v_queued[v_queue], (12 + (((17 * v_queue) + v_tick) % 31)))
                            v_queued[v_queue] -= v_remaining[v_cell]
                        }
                        var v_produced = p_lesser(v_remaining[v_cell], (1 + ((7 * v_cell) % 13)))
                        v_remaining[v_cell] -= v_produced
                        if (v_produced > 0) {
                            v_heat[v_cell] += (v_produced + 2)
                            var v_faults = ((((3 * v_heat[v_cell]) + (11 * v_tick)) + v_queue) % (v_produced + 1))
                            if (v_heat[v_cell] < 50) {
                                v_faults /= 4
                            }
                            v_defects[v_cell] += v_faults
                            v_completed[v_cell] += (v_produced - v_faults)
                            v_queued[((v_queue + 17) % 64)] += v_faults
                        } else {
                            v_heat[v_cell] /= 2
                        }
                    }
                    v_phase = ((((((31 * v_phase) + v_remaining[v_cell]) + (3 * v_completed[v_cell])) + (11 * v_defects[v_cell])) + (7 * v_heat[v_cell])) % 16777213)
                }
            }
            do {
                var v_queue = 0
                while (v_queue < 64) {
                    defer { v_queue += 1 }
                    v_phase = (((31 * v_phase) + v_queued[v_queue]) % 16777213)
                }
            }
            v_checksum = (((31 * v_checksum) + v_phase) % 16777213)
        }
    }
    return v_checksum
}
