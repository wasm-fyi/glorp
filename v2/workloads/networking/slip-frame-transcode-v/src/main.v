module main

__global (
    frame []u8
    encoded []u8
)

fn write_frame(length int) int {
    mut destination := 0
    encoded[destination] = 192
    destination++
    for i in 0 .. length {
        value := frame[i]
        if value == 192 || value == 219 {
            encoded[destination] = 219
            destination++
            encoded[destination] = if value == 192 { u8(220) } else { u8(221) }
        } else {
            encoded[destination] = value
        }
        destination++
    }
    encoded[destination] = 192
    return destination + 1
}

fn decode_frame(size int, digest_before int) int {
    mut cursor := 1
    mut decoded := 0
    mut digest := digest_before
    for cursor < size - 1 {
        mut value := encoded[cursor]
        cursor++
        if value == 219 {
            marker := encoded[cursor]
            cursor++
            if marker == 220 {
                value = 192
            } else if marker == 221 {
                value = 219
            } else {
                return -1
            }
        }
        if frame[decoded] != value {
            return -1
        }
        digest = (digest * 31 + int(value) + decoded % 29) % 16777213
        decoded++
    }
    return (digest * 31 + size * 11 + decoded) % 16777213
}

@[export: 'benchmark']
fn benchmark() int {
    if frame.len == 0 {
        frame = []u8{len: 600, init: 0}
        encoded = []u8{len: 1204, init: 0}
    }
    mut digest := 17
    for packet in 0 .. 321 {
        length := 19 + (packet * 41 + packet / 7 * 13) % 552
        for index in 0 .. length {
            number := (index * 13 + index / 17 * 31 + packet * 7) % 256
            frame[index] = if index % 47 == 7 { u8(192) } else { u8(number) }
        }
        encoded_size := write_frame(length)
        digest = decode_frame(encoded_size, digest)
    }
    return digest
}
