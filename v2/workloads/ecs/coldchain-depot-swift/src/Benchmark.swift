@_extern(c, "zero_component")
private func zeroComponent(_ destination: UnsafeMutableRawPointer, _ bytes: Int)

private func clearComponent<Storage>(_ array: inout Storage) {
    withUnsafeMutablePointer(to: &array) { output in
        zeroComponent(UnsafeMutableRawPointer(output), MemoryLayout<Storage>.size)
    }
}

private var v_temperature = InlineArray<1344, Int>(repeating: 0)
private var v_quantity = InlineArray<1344, Int>(repeating: 0)
private var v_age = InlineArray<1344, Int>(repeating: 0)
private var v_spoiled = InlineArray<1344, Int>(repeating: 0)
private var v_shipped = InlineArray<1344, Int>(repeating: 0)
private var v_budget = InlineArray<24, Int>(repeating: 0)

private func p_lesser(_ v_first: Int, _ v_second: Int) -> Int {
    return ((v_first < v_second) ? v_first : v_second)
}

@_cdecl("benchmark")
public func benchmark() -> Int {
    clearComponent(&v_shipped)
    clearComponent(&v_spoiled)
    do {
        var v_room = 0
        while (v_room < 1344) {
            defer { v_room += 1 }
            v_temperature[v_room] = (10 + ((11 * v_room) % 21))
            v_quantity[v_room] = (30 + ((19 * v_room) % 65))
            v_age[v_room] = (v_room % 7)
        }
    }
    var v_checksum = 17
    do {
        var v_tick = 0
        while (v_tick < 72) {
            defer { v_tick += 1 }
            do {
                var v_depot = 0
                while (v_depot < 24) {
                    defer { v_depot += 1 }
                    v_budget[v_depot] = (130 + (((37 * v_depot) + (29 * v_tick)) % 613))
                }
            }
            var v_digest = (17 + v_tick)
            do {
                var v_room = 0
                while (v_room < 1344) {
                    defer { v_room += 1 }
                    var v_depot = (v_room % 24)
                    var v_desired = (11 + (v_room % 13))
                    v_temperature[v_room] += (((((17 * v_depot) + (11 * v_tick)) + v_quantity[v_room]) % 15) + (v_quantity[v_room] / 24))
                    var v_need = ((v_temperature[v_room] > v_desired) ? (v_temperature[v_room] - v_desired) : 0)
                    var v_cooling = p_lesser(v_need, p_lesser(17, v_budget[v_depot]))
                    v_budget[v_depot] -= v_cooling
                    v_temperature[v_room] -= v_cooling
                    v_age[v_room] += 1
                    if ((v_temperature[v_room] > 30) && (v_age[v_room] > 4)) {
                        var v_waste = p_lesser((1 + ((v_temperature[v_room] - 28) / 2)), v_quantity[v_room])
                        v_quantity[v_room] -= v_waste
                        v_spoiled[v_room] += v_waste
                    }
                    if (((v_depot + v_age[v_room]) % 7) == 0) {
                        var v_outbound = p_lesser((((7 * v_tick) + (11 * v_depot)) % 29), v_quantity[v_room])
                        v_quantity[v_room] -= v_outbound
                        v_shipped[v_room] += v_outbound
                    }
                    if (v_quantity[v_room] < 12) {
                        v_quantity[v_room] = (30 + (((13 * v_depot) + (17 * v_tick)) % 65))
                        v_age[v_room] = 0
                    }
                    var v_result = ((((v_temperature[v_room] + (3 * v_quantity[v_room])) + (7 * v_spoiled[v_room])) + (13 * v_shipped[v_room])) + v_cooling)
                    v_digest = (((31 * v_digest) + v_result) % 16777213)
                }
            }
            do {
                var v_depot = 0
                while (v_depot < 24) {
                    defer { v_depot += 1 }
                    v_digest = (((31 * v_digest) + v_budget[v_depot]) % 16777213)
                }
            }
            v_checksum = (((31 * v_checksum) + v_digest) % 16777213)
        }
    }
    return v_checksum
}
