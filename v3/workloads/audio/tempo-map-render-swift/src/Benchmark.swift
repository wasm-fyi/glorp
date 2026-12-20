private let v_TICKS_PER_QUARTER: Int = 480
private let v_MODULUS: Int = 16777213
private var v_tempoTicks = InlineArray<73, Int>(repeating: 0)
private var v_tempoValues = InlineArray<73, Int>(repeating: 0)
private var v_eventTicks = InlineArray<369, Int>(repeating: 0)
private var v_eventVoices = InlineArray<369, Int>(repeating: 0)

private func p_benchmark() -> Int {
    var v_digest = 17
    do {
        var v_sequence = 0
        while (v_sequence < 29) {
            defer { v_sequence += 1 }
            v_tempoTicks[0] = 0
            do {
                var v_ratio = 0
                while (v_ratio < 73) {
                    defer { v_ratio += 1 }
                    if (v_ratio > 0) {
                        v_tempoTicks[v_ratio] = ((v_tempoTicks[(v_ratio - 1)] + 41) + (((v_ratio * 151) + (v_sequence * 37)) % 487))
                    }
                    v_tempoValues[v_ratio] = (240000 + (((v_ratio * 6713) + (v_sequence * 11807)) % 700000))
                }
            }
            var v_tick = 0
            do {
                var v_event = 0
                while (v_event < 369) {
                    defer { v_event += 1 }
                    v_tick += (3 + ((((v_event * 17) + (v_sequence * 13)) + ((v_event / 21) * 31)) % 71))
                    v_eventTicks[v_event] = v_tick
                    v_eventVoices[v_event] = (((v_event * 31) + (v_sequence * 17)) % 163)
                }
            }
            var v_tempo = 0
            var v_clockTick = 0
            var v_micros = 0
            var v_fraction = 0
            do {
                var v_event = 0
                while (v_event < 369) {
                    defer { v_event += 1 }
                    var v_target = v_eventTicks[v_event]
                    while (((v_tempo + 1) < 73) && (v_tempoTicks[(v_tempo + 1)] <= v_target)) {
                        var v_boundary = v_tempoTicks[(v_tempo + 1)]
                        var v_scaled = (((v_boundary - v_clockTick) * v_tempoValues[v_tempo]) + v_fraction)
                        v_micros += (v_scaled / v_TICKS_PER_QUARTER)
                        v_fraction = (v_scaled % v_TICKS_PER_QUARTER)
                        v_clockTick = v_boundary
                        v_tempo += 1
                    }
                    var v_scaled = (((v_target - v_clockTick) * v_tempoValues[v_tempo]) + v_fraction)
                    v_micros += (v_scaled / v_TICKS_PER_QUARTER)
                    v_fraction = (v_scaled % v_TICKS_PER_QUARTER)
                    v_clockTick = v_target
                    v_digest = ((((((v_digest * 31) + (v_micros % 100003)) + (7 * v_eventVoices[v_event])) + (13 * v_tempo)) + v_fraction) % v_MODULUS)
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
