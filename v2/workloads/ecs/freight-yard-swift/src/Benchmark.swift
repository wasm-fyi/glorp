@_extern(c, "zero_component")
private func zeroComponent(_ destination: UnsafeMutableRawPointer, _ bytes: Int)

private func clearComponent<Storage>(_ array: inout Storage) {
    withUnsafeMutablePointer(to: &array) { output in
        zeroComponent(UnsafeMutableRawPointer(output), MemoryLayout<Storage>.size)
    }
}

private var v_cargo = InlineArray<3072, Int>(repeating: 0)
private var v_destination = InlineArray<3072, Int>(repeating: 0)
private var v_urgency = InlineArray<3072, Int>(repeating: 0)
private var v_lane = InlineArray<3072, Int>(repeating: 0)
private var v_distance = InlineArray<3072, Int>(repeating: 0)
private var v_fuel = InlineArray<3072, Int>(repeating: 0)
private var v_delay = InlineArray<3072, Int>(repeating: 0)
private var v_rejects = InlineArray<3072, Int>(repeating: 0)

@_cdecl("benchmark")
public func benchmark() -> Int {
    clearComponent(&v_rejects)
    do {
        var v_shipment = 0
        while (v_shipment < 3072) {
            defer { v_shipment += 1 }
            v_cargo[v_shipment] = (((v_shipment * 41) % 113) + 1)
            v_destination[v_shipment] = ((v_shipment / 7) % 12)
            v_urgency[v_shipment] = ((v_shipment / 11) % 9)
            v_lane[v_shipment] = (v_shipment % 12)
            v_distance[v_shipment] = ((v_shipment * 11) % 111)
            v_fuel[v_shipment] = (83 + (v_shipment % 79))
            v_delay[v_shipment] = (v_shipment % 5)
        }
    }
    var v_checksum = 17
    do {
        var v_tick = 0
        while (v_tick < 72) {
            defer { v_tick += 1 }
            var v_phase = (17 + v_tick)
            do {
                var v_i = 0
                while (v_i < 3072) {
                    defer { v_i += 1 }
                    if (v_delay[v_i] == 0) {
                        var v_consumption = ((((v_cargo[v_i] + (3 * v_lane[v_i])) + v_tick) % 13) + 1)
                        if (v_consumption > v_fuel[v_i]) {
                            v_fuel[v_i] = (91 + (v_cargo[v_i] % 17))
                        } else {
                            v_fuel[v_i] -= v_consumption
                            var v_travel = ((v_distance[v_i] + v_urgency[v_i]) + 1)
                            v_lane[v_i] = ((v_lane[v_i] + ((v_travel / 120) * (1 + (v_urgency[v_i] % 3)))) % 12)
                            v_distance[v_i] = (v_travel % 120)
                        }
                    }
                    if (v_delay[v_i] != 0) {
                        v_delay[v_i] -= 1
                    } else {
                        if ((v_lane[v_i] == v_destination[v_i]) && (v_distance[v_i] < 16)) {
                            var v_ticket = (((v_tick + v_fuel[v_i]) + v_urgency[v_i]) % 7)
                            if (v_ticket < 2) {
                                v_delay[v_i] = (2 + v_ticket)
                                v_rejects[v_i] += 1
                            } else {
                                v_destination[v_i] = ((v_destination[v_i] + 5) % 12)
                                v_urgency[v_i] = ((v_urgency[v_i] + 2) % 9)
                                v_cargo[v_i] = ((((v_cargo[v_i] * 11) + v_ticket) % 113) + 1)
                            }
                        }
                    }
                    var v_reading = ((((v_distance[v_i] + (7 * v_lane[v_i])) + (11 * v_rejects[v_i])) + v_cargo[v_i]) + (5 * v_destination[v_i]))
                    v_phase = (((31 * v_phase) + v_reading) % 16777213)
                }
            }
            v_checksum = (((31 * v_checksum) + v_phase) % 16777213)
        }
    }
    return v_checksum
}
