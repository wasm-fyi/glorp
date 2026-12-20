@_extern(c, "zero_component")
private func zeroComponent(_ destination: UnsafeMutableRawPointer, _ bytes: Int)

private func clearComponent<Storage>(_ array: inout Storage) {
    withUnsafeMutablePointer(to: &array) { output in
        zeroComponent(UnsafeMutableRawPointer(output), MemoryLayout<Storage>.size)
    }
}

private var v_stored = InlineArray<1536, Int>(repeating: 0)
private var v_capacity = InlineArray<1536, Int>(repeating: 0)
private var v_overflow = InlineArray<1536, Int>(repeating: 0)
private var v_exported = InlineArray<1536, Int>(repeating: 0)
private var v_receipts = InlineArray<1536, Int>(repeating: 0)

@_cdecl("benchmark")
public func benchmark() -> Int {
    clearComponent(&v_exported)
    clearComponent(&v_overflow)
    do {
        var v_basin = 0
        while (v_basin < 1536) {
            defer { v_basin += 1 }
            v_stored[v_basin] = (14 + ((v_basin * 11) % 95))
            v_capacity[v_basin] = (130 + ((v_basin * 17) % 113))
        }
    }
    var v_checksum = 17
    do {
        var v_tick = 0
        while (v_tick < 72) {
            defer { v_tick += 1 }
            clearComponent(&v_receipts)
            do {
                var v_basin = 0
                while (v_basin < 1536) {
                    defer { v_basin += 1 }
                    var v_rain = ((((13 * v_tick) + (19 * v_basin)) + (7 * (v_basin / 17))) % 41)
                    var v_water = ((v_stored[v_basin] + v_rain) - ((v_basin + v_tick) % 5))
                    if (v_water < 0) {
                        v_water = 0
                    }
                    var v_spill = (v_water - v_capacity[v_basin])
                    if (v_spill < 0) {
                        v_spill = 0
                    }
                    v_overflow[v_basin] += v_spill
                    var v_release = v_spill
                    if (v_water > (v_capacity[v_basin] / 2)) {
                        v_release += ((8 + (v_basin % 19)) + (v_basin % 9))
                    }
                    v_stored[v_basin] = (v_water - v_release)
                    if ((v_basin % 23) == 0) {
                        v_exported[v_basin] += v_release
                    } else {
                        v_receipts[(((29 * v_basin) + 17) % 1536)] += v_release
                    }
                }
            }
            var v_digest = (17 + v_tick)
            do {
                var v_basin = 0
                while (v_basin < 1536) {
                    defer { v_basin += 1 }
                    v_stored[v_basin] += v_receipts[v_basin]
                    v_digest = (((((31 * v_digest) + (5 * v_stored[v_basin])) + (7 * v_exported[v_basin])) + (3 * v_overflow[v_basin])) % 16777213)
                }
            }
            v_checksum = (((31 * v_checksum) + v_digest) % 16777213)
        }
    }
    return v_checksum
}
