@_extern(c, "fill_bytes")
private func fillBytes(_ destination: UnsafeMutableRawPointer, _ value: Int, _ count: Int)

private func writeBytes<Storage>(_ values: inout Storage, _ byte: Int) {
    withUnsafeMutablePointer(to: &values) { pointer in
        fillBytes(UnsafeMutableRawPointer(pointer), byte, MemoryLayout<Storage>.size)
    }
}

private var v_midi = InlineArray<1792, Int>(repeating: 0)
private var v_begin = InlineArray<128, Int>(repeating: 0)

private func p_encode(_ v_track: Int) -> Int {
    v_midi[0] = 77
    v_midi[1] = 84
    v_midi[2] = 104
    v_midi[3] = 100
    v_midi[4] = 0
    v_midi[5] = 0
    v_midi[6] = 0
    v_midi[7] = 6
    v_midi[8] = 0
    v_midi[9] = 0
    v_midi[10] = 0
    v_midi[11] = 1
    v_midi[12] = 1
    v_midi[13] = 224
    v_midi[14] = 77
    v_midi[15] = 84
    v_midi[16] = 114
    v_midi[17] = 107
    var v_offset = 22
    var v_running = 0
    do {
        var v_note = 0
        while (v_note < 312) {
            defer { v_note += 1 }
            var v_ticks = (1 + ((((41 * v_note) + (27 * v_track)) + (13 * (v_note / 17))) % 183))
            if (v_ticks >= 128) {
                v_midi[v_offset] = (128 + (v_ticks / 128))
                v_offset += 1
            }
            v_midi[v_offset] = (v_ticks % 128)
            v_offset += 1
            var v_status = (((((v_note + (v_note / 13)) + v_track) % 9) < 6) ? 144 : 128)
            if (v_status != v_running) {
                v_midi[v_offset] = v_status
                v_offset += 1
                v_running = v_status
            }
            v_midi[v_offset] = (36 + ((((13 * v_note) + ((v_note / 7) * 7)) + (19 * v_track)) % 51))
            v_midi[(v_offset + 1)] = ((v_status == 144) ? (1 + (((17 * v_note) + (7 * v_track)) % 120)) : 0)
            v_offset += 2
        }
    }
    v_midi[v_offset] = 0
    v_midi[(v_offset + 1)] = 255
    v_midi[(v_offset + 2)] = 47
    v_midi[(v_offset + 3)] = 0
    v_offset += 4
    v_midi[18] = 0
    v_midi[19] = 0
    v_midi[20] = ((v_offset - 22) / 256)
    v_midi[21] = ((v_offset - 22) % 256)
    return v_offset
}

private func p_measure(_ v_length: Int, _ v_seed: Int) -> Int {
    if ((((v_midi[0] != 77) || (v_midi[1] != 84)) || (v_midi[2] != 104)) || (v_midi[3] != 100)) {
        return (-1)
    }
    if (((v_midi[20] * 256) + v_midi[21]) != (v_length - 22)) {
        return (-1)
    }
    writeBytes(&v_begin, -1)
    var v_offset = 22
    var v_clock = 0
    var v_current = 0
    var v_peak = 0
    var v_status = 0
    var v_digest = v_seed
    while (v_offset < v_length) {
        var v_delta = 0
        while ((v_offset < v_length) && (v_midi[v_offset] >= 128)) {
            v_delta = ((v_delta * 128) + (v_midi[v_offset] % 128))
            v_offset += 1
        }
        v_delta = ((v_delta * 128) + (v_midi[v_offset] % 128))
        v_offset += 1
        v_clock += v_delta
        if (v_midi[v_offset] == 255) {
            break
        }
        if (v_midi[v_offset] >= 128) {
            v_status = v_midi[v_offset]
            v_offset += 1
        }
        var v_key = v_midi[v_offset]
        var v_velocity = v_midi[(v_offset + 1)]
        v_offset += 2
        if (v_begin[v_key] >= 0) {
            v_digest = ((((31 * v_digest) + (3 * (v_clock - v_begin[v_key]))) + v_key) % 16777213)
            v_begin[v_key] = (-1)
            v_current -= 1
        }
        if ((v_status == 144) && (v_velocity > 0)) {
            v_begin[v_key] = v_clock
            v_current += 1
            if (v_current > v_peak) {
                v_peak = v_current
            }
        }
    }
    do {
        var v_key = 0
        while (v_key < 128) {
            defer { v_key += 1 }
            if (v_begin[v_key] >= 0) {
                v_digest = ((((31 * v_digest) + (3 * (v_clock - v_begin[v_key]))) + v_key) % 16777213)
            }
        }
    }
    return (((((31 * v_digest) + (11 * v_peak)) + v_length) + v_clock) % 16777213)
}

@_cdecl("benchmark")
public func benchmark() -> Int {
    var v_digest = 17
    do {
        var v_track = 0
        while (v_track < 95) {
            defer { v_track += 1 }
            v_digest = p_measure(p_encode(v_track), v_digest)
        }
    }
    return v_digest
}
