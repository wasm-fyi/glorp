@_extern(c, "zero_component")
private func zeroComponent(_ destination: UnsafeMutableRawPointer, _ bytes: Int)

private func clearComponent<Storage>(_ array: inout Storage) {
    withUnsafeMutablePointer(to: &array) { output in
        zeroComponent(UnsafeMutableRawPointer(output), MemoryLayout<Storage>.size)
    }
}

private var v_energy = InlineArray<3072, Int>(repeating: 0)
private var v_outages = InlineArray<3072, Int>(repeating: 0)
private var v_delivered = InlineArray<3072, Int>(repeating: 0)

private func p_lesser(_ v_first: Int, _ v_second: Int) -> Int {
    return ((v_first < v_second) ? v_first : v_second)
}

@_cdecl("benchmark")
public func benchmark() -> Int {
    clearComponent(&v_outages)
    do {
        var v_site = 0
        while (v_site < 3072) {
            defer { v_site += 1 }
            v_energy[v_site] = ((7 * v_site) % 49)
            v_delivered[v_site] = 0
        }
    }
    var v_checksum = 17
    do {
        var v_tick = 0
        while (v_tick < 72) {
            defer { v_tick += 1 }
            do {
                var v_bus = 0
                while (v_bus < 32) {
                    defer { v_bus += 1 }
                    var v_cloud = ((((7 * v_bus) + (29 * v_tick)) + (3 * (v_tick / 9))) % 73)
                    var v_available = 0
                    do {
                        var v_connection = 0
                        while (v_connection < 96) {
                            defer { v_connection += 1 }
                            var v_site = (v_bus + (32 * v_connection))
                            var v_exposure = ((100 - v_cloud) - ((17 * v_site) % 32))
                            if (v_exposure > 0) {
                                v_available += ((((13 * v_site) % 61) * v_exposure) / 100)
                            }
                            if (v_cloud > 50) {
                                var v_discharge = p_lesser((3 + (v_site % 11)), v_energy[v_site])
                                v_energy[v_site] -= v_discharge
                                v_available += v_discharge
                            }
                        }
                    }
                    do {
                        var v_priority = 0
                        while (v_priority < 2) {
                            defer { v_priority += 1 }
                            do {
                                var v_connection = 0
                                while (v_connection < 96) {
                                    defer { v_connection += 1 }
                                    var v_site = (v_bus + (32 * v_connection))
                                    var v_essential = ((((v_site / 32) % 3) == 0) ? 0 : 1)
                                    if (v_essential == v_priority) {
                                        var v_demand = ((2 + ((7 * v_site) % 31)) + (((7 * v_tick) + v_bus) % 12))
                                        v_delivered[v_site] = p_lesser(v_demand, v_available)
                                        if (v_delivered[v_site] < v_demand) {
                                            v_outages[v_site] += 1
                                        }
                                        v_available -= v_delivered[v_site]
                                    }
                                }
                            }
                        }
                    }
                    do {
                        var v_connection = 0
                        while (v_connection < 96) {
                            defer { v_connection += 1 }
                            var v_site = (v_bus + (32 * v_connection))
                            var v_storage = ((49 + (v_site % 43)) - v_energy[v_site])
                            var v_charge = p_lesser(v_storage, p_lesser((3 + (v_site % 11)), v_available))
                            v_energy[v_site] += v_charge
                            v_available -= v_charge
                        }
                    }
                }
            }
            var v_phase = (17 + v_tick)
            do {
                var v_site = 0
                while (v_site < 3072) {
                    defer { v_site += 1 }
                    v_phase = (((((31 * v_phase) + (13 * v_energy[v_site])) + (17 * v_outages[v_site])) + (7 * v_delivered[v_site])) % 16777213)
                }
            }
            v_checksum = (((31 * v_checksum) + v_phase) % 16777213)
        }
    }
    return v_checksum
}
