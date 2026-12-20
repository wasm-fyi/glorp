private func palette(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ channel: Int) -> SIMD4<Int32> {
    SIMD4(Int32(v_bitmap[a+channel]), Int32(v_bitmap[b+channel]),
        Int32(v_bitmap[c+channel]), Int32(v_bitmap[d+channel]))
}

private var v_bitmap = InlineArray<12000, Int>(repeating: 0)

private func p_write16(_ v_pos: Int, _ v_value: Int) -> Void {
    v_bitmap[v_pos] = (v_value % 256)
    v_bitmap[(v_pos + 1)] = (v_value / 256)
}

private func p_write32(_ v_pos: Int, _ v_value: Int) -> Void {
    var v_low = (v_value % 65536)
    if (v_low < 0) {
        v_low += 65536
    }
    var v_high = ((v_value - v_low) / 65536)
    if (v_high < 0) {
        v_high += 65536
    }
    p_write16(v_pos, v_low)
    p_write16((v_pos + 2), v_high)
}

private func p_read16(_ v_pos: Int) -> Int {
    return (v_bitmap[v_pos] + (256 * v_bitmap[(v_pos + 1)]))
}

private func p_read32(_ v_pos: Int) -> Int {
    var v_high = p_read16((v_pos + 2))
    if (v_high > 32767) {
        v_high -= 65536
    }
    return (p_read16(v_pos) + (65536 * v_high))
}

private func p_encode(_ v_width: Int, _ v_height: Int, _ v_scene: Int) -> Void {
    var v_stride = (((v_width + 3) / 4) * 4)
    var v_offset = 310
    p_write16(0, 19778)
    p_write32(2, (v_offset + (v_stride * v_height)))
    p_write32(10, v_offset)
    p_write32(14, 40)
    p_write32(18, v_width)
    var v_signedRows = (((v_scene % 2) == 0) ? (-v_height) : v_height)
    p_write32(22, v_signedRows)
    p_write16(26, 1)
    p_write16(28, 8)
    p_write32(46, 64)
    do {
        var v_color = 0
        while (v_color < 64) {
            defer { v_color += 1 }
            var v_entry = (54 + (4 * v_color))
            v_bitmap[v_entry] = (((v_color * 23) + (v_scene * 17)) % 256)
            v_bitmap[(v_entry + 1)] = (((v_color * 13) + (v_scene * 11)) % 256)
            v_bitmap[(v_entry + 2)] = (((v_color * 19) + (v_scene * 7)) % 256)
        }
    }
    do {
        var v_y = 0
        while (v_y < v_height) {
            defer { v_y += 1 }
            var v_physical = ((v_signedRows < 0) ? v_y : ((v_height - 1) - v_y))
            var v_row = (v_offset + (v_stride * v_physical))
            do {
                var v_x = 0
                while (v_x < v_width) {
                    defer { v_x += 1 }
                    v_bitmap[(v_row + v_x)] = ((((((v_x / 7) * 13) + ((v_y / 5) * 19)) + (v_x * v_y)) + (5 * v_scene)) % 64)
                }
            }
        }
    }
}

private func p_scan(_ v_seed: Int) -> Int {
    if ((p_read16(0) != 19778) || (p_read16(28) != 8)) {
        return (-1)
    }
    var v_width = p_read32(18)
    var v_rows = p_read32(22)
    var v_index = p_read32(10)
    var v_base = (14 + p_read32(14))
    var v_stride = (((v_width + 3) / 4) * 4)
    var v_height = ((v_rows < 0) ? (-v_rows) : v_rows)
    var v_digest = v_seed
    do {
        var v_y = 0
        while (v_y < v_height) {
            defer { v_y += 1 }
            var v_physical = ((v_rows < 0) ? v_y : ((v_height - 1) - v_y))
            var v_row = (v_index + (v_stride * v_physical))
            do {
                var v_x = 0
                while v_x + 4 <= v_width {
                    let first = v_base + 4 * v_bitmap[v_row + v_x]
                    let second = v_base + 4 * v_bitmap[v_row + v_x + 1]
                    let third = v_base + 4 * v_bitmap[v_row + v_x + 2]
                    let last = v_base + 4 * v_bitmap[v_row + v_x + 3]
                    let blue = palette(first, second, third, last, 0)
                    let green = palette(first, second, third, last, 1)
                    let red = palette(first, second, third, last, 2)
                    let weighted = blue &* SIMD4(repeating: 29) &+ green &* SIMD4(repeating: 150)
                        &+ red &* SIMD4(repeating: 77) &+ SIMD4(repeating: 128)
                    for lane in 0..<4 {
                        v_digest = (31 * v_digest + Int(weighted[lane]) / 256 + (v_x + lane + 2 * v_y) % 37) % 16777213
                    }
                    v_x += 4
                }
                while v_x < v_width {
                    defer { v_x += 1 }
                    var v_color = (v_base + (4 * v_bitmap[(v_row + v_x)]))
                    var v_light = (((((29 * v_bitmap[v_color]) + (150 * v_bitmap[(v_color + 1)])) + (77 * v_bitmap[(v_color + 2)])) + 128) / 256)
                    v_digest = ((((31 * v_digest) + v_light) + ((v_x + (2 * v_y)) % 37)) % 16777213)
                }
            }
        }
    }
    return v_digest
}

@_cdecl("benchmark")
public func benchmark() -> Int {
    var v_digest = 17
    do {
        var v_scene = 0
        while (v_scene < 47) {
            defer { v_scene += 1 }
            p_encode((29 + ((17 * v_scene) % 91)), (37 + ((11 * v_scene) % 49)), v_scene)
            v_digest = p_scan(v_digest)
        }
    }
    return v_digest
}
