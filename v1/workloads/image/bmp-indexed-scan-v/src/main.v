module main


__global (
    bitmap []u8
)

fn write16(position int, value u16) {
    bitmap[position] = u8(value)
    bitmap[position + 1] = u8(value >> 8)
}

fn write32(position int, value u32) {
    bitmap[position] = u8(value)
    bitmap[position + 1] = u8(value >> 8)
    bitmap[position + 2] = u8(value >> 16)
    bitmap[position + 3] = u8(value >> 24)
}

fn read16(position int) u16 {
    return u16(bitmap[position]) | (u16(bitmap[position + 1]) << 8)
}

fn read32(position int) u32 {
    return u32(bitmap[position]) | (u32(bitmap[position + 1]) << 8) | (u32(bitmap[position + 2]) << 16) | (u32(bitmap[position + 3]) << 24)
}

fn encode(width int, height int, scene int) {
    stride := (width + 3) / 4 * 4
    data_offset := 54 + 64 * 4
    write16(0, 0x4d42)
    write32(2, u32(data_offset + stride * height))
    write32(10, u32(data_offset))
    write32(14, 40)
    write32(18, u32(width))
    orientation := if scene % 2 == 0 { -height } else { height }
    write32(22, u32(orientation))
    write16(26, 1)
    write16(28, 8)
    write32(46, 64)
    for index in 0 .. 64 {
        offset := 54 + 4 * index
        bitmap[offset] = u8((index * 23 + scene * 17) % 256)
        bitmap[offset + 1] = u8((index * 13 + scene * 11) % 256)
        bitmap[offset + 2] = u8((index * 19 + scene * 7) % 256)
    }

    for y in 0 .. height {
        storage_row := if orientation < 0 { y } else { height - 1 - y }
        pixel := data_offset + stride * storage_row
        for x in 0 .. width {
            bitmap[pixel + x] = u8((x / 7 * 13 + y / 5 * 19 + x * y + scene * 5) % 64)
        }
    }
}

fn scan(input_digest int) int {
    if read16(0) != 0x4d42 ||
        read16(28) != 8 {
        return -1
    }
    width := int(read32(18))
    rows := int(i32(read32(22)))
    offset := int(read32(10))
    base := 14 + int(read32(14))
    stride := (width + 3) / 4 * 4
    height := if rows < 0 { -rows } else { rows }
    mut digest := input_digest
    for y in 0 .. height {
        storage_row := if rows < 0 { y } else { height - 1 - y }
        start := offset + stride * storage_row
        for x in 0 .. width {
            palette := base + 4 * int(bitmap[start + x])
            luminance := (29 * int(bitmap[palette]) + 150 * int(bitmap[palette + 1]) +
                77 * int(bitmap[palette + 2]) + 128) / 256
            digest = (digest * 31 + luminance + (x + 2 * y) % 37) % 16777213
        }
    }
    return digest
}

@[export: 'benchmark']
fn benchmark() int {
    if bitmap.len == 0 {
        bitmap = []u8{len: 12000, init: 0}
    }
    mut digest := 17
    for scene in 0 .. 47 {
        encode(29 + scene * 17 % 91, 37 + scene * 11 % 49, scene)
        digest = scan(digest)
    }
    return digest
}
