module main

__global (
    drawing []u8
    words []u8
)

fn write_page(length int) int {
    mut used := 0
    for offset := 0; offset < length; offset += 4 {
        remainder := length - offset
        count := if remainder >= 4 { 4 } else { remainder }
        mut aggregate := u32(0)
        for i in 0 .. 4 {
            byte := if i < count { u32(drawing[offset + i]) } else { u32(0) }
            aggregate = aggregate * 256 + byte
        }
        if aggregate == 0 && count == 4 {
            words[used] = 122
            used++
        } else {
            mut place := u32(52200625)
            for _ in 0 .. count + 1 {
                words[used] = u8(33 + aggregate / place)
                aggregate %= place
                place /= 85
                used++
            }
        }
    }
    return used
}

@[export: 'benchmark']
fn benchmark() int {
    if drawing.len == 0 {
        drawing = []u8{len: 384, init: 0}
        words = []u8{len: 480, init: 0}
    }
    mut digest := 17
    for page in 0 .. 253 {
        length := 39 + (page * 71 + page / 7 * 29) % 319
        for position in 0 .. length {
            word := position / 4
            blank := (word + page * 3) % 11 < 2
            drawing[position] = if blank { u8(0) } else {
                u8((position * 19 + page * 11 + word * 31) % 256)
            }
        }
        used := write_page(length)
        for index in 0 .. used {
            digest = (digest * 31 + int(words[index]) + index % 17) % 16777213
        }
        digest = (digest * 31 + used) % 16777213
    }
    return digest
}
