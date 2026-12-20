@_extern(c, "zero_component")
private func zeroComponent(_ destination: UnsafeMutableRawPointer, _ bytes: Int)

private func clearComponent<Storage>(_ array: inout Storage) {
    withUnsafeMutablePointer(to: &array) { output in
        zeroComponent(UnsafeMutableRawPointer(output), MemoryLayout<Storage>.size)
    }
}

private var v_waiting = InlineArray<288, Int>(repeating: 0)
private var v_release = InlineArray<288, Int>(repeating: 0)
private var v_stop = InlineArray<384, Int>(repeating: 0)
private var v_travel = InlineArray<384, Int>(repeating: 0)
private var v_riders = InlineArray<384, Int>(repeating: 0)
private var v_revenue = InlineArray<384, Int>(repeating: 0)

private func p_lesser(_ v_first: Int, _ v_second: Int) -> Int {
    return ((v_first < v_second) ? v_first : v_second)
}

@_cdecl("benchmark")
public func benchmark() -> Int {
    clearComponent(&v_release)
    clearComponent(&v_waiting)
    clearComponent(&v_revenue)
    do {
        var v_train = 0
        while (v_train < 384) {
            defer { v_train += 1 }
            v_stop[v_train] = ((v_train / 12) % 24)
            v_travel[v_train] = ((7 * v_train) % 19)
            v_riders[v_train] = (v_train % 43)
        }
    }
    var v_checksum = 17
    do {
        var v_tick = 0
        while (v_tick < 72) {
            defer { v_tick += 1 }
            var v_phase = 17
            do {
                var v_station = 0
                while (v_station < 288) {
                    defer { v_station += 1 }
                    v_waiting[v_station] += ((((17 * v_station) + (31 * v_tick)) + (13 * (v_tick / 7))) % 19)
                }
            }
            do {
                var v_train = 0
                while (v_train < 384) {
                    defer { v_train += 1 }
                    var v_line = (v_train % 12)
                    var v_station = ((24 * v_line) + v_stop[v_train])
                    var v_capacity = (43 + (v_train % 35))
                    if (v_travel[v_train] > 0) {
                        v_travel[v_train] -= 1
                    } else {
                        if (v_tick >= v_release[v_station]) {
                            var v_alighting = p_lesser(v_riders[v_train], ((((11 * v_tick) + (17 * v_stop[v_train])) + v_riders[v_train]) % 21))
                            v_riders[v_train] -= v_alighting
                            var v_boarding = p_lesser((v_capacity - v_riders[v_train]), v_waiting[v_station])
                            v_riders[v_train] += v_boarding
                            v_revenue[v_train] += (v_boarding * (2 + (v_line % 4)))
                            v_waiting[v_station] -= v_boarding
                            v_release[v_station] = ((v_tick + 1) + (v_boarding / 17))
                            v_travel[v_train] = ((2 + (((19 * v_station) + v_line) % 9)) + (v_boarding / 12))
                            v_stop[v_train] = ((v_stop[v_train] + 1) % 24)
                        }
                    }
                    v_phase = ((((((31 * v_phase) + (7 * v_riders[v_train])) + v_revenue[v_train]) + (13 * v_stop[v_train])) + v_travel[v_train]) % 16777213)
                }
            }
            do {
                var v_station = 0
                while (v_station < 288) {
                    defer { v_station += 1 }
                    v_phase = (((31 * v_phase) + v_waiting[v_station]) % 16777213)
                }
            }
            v_checksum = (((31 * v_checksum) + v_phase) % 16777213)
        }
    }
    return v_checksum
}
