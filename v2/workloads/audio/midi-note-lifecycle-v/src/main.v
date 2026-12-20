module main

__global (
    midi []u8
    begin_at []int
)

fn big32(offset int, value u32) {
    midi[offset] = u8(value >> 24)
    midi[offset + 1] = u8(value >> 16)
    midi[offset + 2] = u8(value >> 8)
    midi[offset + 3] = u8(value)
}

fn encode(track int) int {
    big32(0, 0x4d546864)
    big32(4, 6)
    big32(8, 1)
    midi[12] = 1
    midi[13] = 224
    big32(14, 0x4d54726b)
    mut offset := 22
    mut prev_status := 0
    for entry in 0 .. 312 {
        ticks := 1 + (entry * 41 + track * 27 + entry / 17 * 13) % 183
        if ticks >= 128 {
            midi[offset] = u8(128 | (ticks >> 7))
            offset++
        }
        midi[offset] = u8(ticks & 127)
        offset++
        status := if (entry + entry / 13 + track) % 9 < 6 { 144 } else { 128 }
        if status != prev_status {
            midi[offset] = u8(status)
            offset++
            prev_status = status
        }
        midi[offset] = u8(36 + (entry * 13 + entry / 7 * 7 + track * 19) % 51)
        midi[offset + 1] = u8(if status == 144 { 1 + (entry * 17 + track * 7) % 120 } else { 0 })
        offset += 2
    }
    midi[offset] = 0
    midi[offset + 1] = 255
    midi[offset + 2] = 47
    midi[offset + 3] = 0
    offset += 4
    big32(18, u32(offset - 22))
    return offset
}

fn measure(length int, input_digest int) int {
    if midi[0] != 77 || midi[1] != 84 || midi[2] != 104 || midi[3] != 100 {
        return -1
    }
    expected := (int(midi[18]) << 24) | (int(midi[19]) << 16) |
        (int(midi[20]) << 8) | int(midi[21])
    if expected != length - 22 {
        return -1
    }
    for key in 0 .. begin_at.len {
        begin_at[key] = -1
    }
    mut offset := 22
    mut time := 0
    mut active := 0
    mut peak := 0
    mut status := 0
    mut digest := input_digest
    for offset < length {
        mut delay := 0
        for offset < length {
            byte := int(midi[offset])
            offset++
            delay = delay * 128 + (byte & 127)
            if byte < 128 {
                break
            }
        }
        time += delay
        if midi[offset] == 255 {
            break
        }
        if midi[offset] >= 128 {
            status = int(midi[offset])
            offset++
        }
        key := int(midi[offset])
        velocity := int(midi[offset + 1])
        offset += 2
        if begin_at[key] != -1 {
            held := time - begin_at[key]
            digest = (digest * 31 + held * 3 + key) % 16777213
            begin_at[key] = -1
            active--
        }
        if status == 144 && velocity > 0 {
            begin_at[key] = time
            active++
            if active > peak {
                peak = active
            }
        }
    }
    for key in 0 .. begin_at.len {
        if begin_at[key] >= 0 {
            digest = (digest * 31 + (time - begin_at[key]) * 3 + key) % 16777213
        }
    }
    return (digest * 31 + peak * 11 + length + time) % 16777213
}

@[export: 'benchmark']
fn benchmark() int {
    if midi.len == 0 {
        midi = []u8{len: 1792, init: 0}
        begin_at = []int{len: 128, init: 0}
    }
    mut digest := 17
    for track in 0 .. 95 {
        length := encode(track)
        digest = measure(length, digest)
    }
    return digest
}
