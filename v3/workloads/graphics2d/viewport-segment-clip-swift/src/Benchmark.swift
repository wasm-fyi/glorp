private var v_endpoints = InlineArray<1920, Int>(repeating: 0)

private func p_clip(_ v_x0: Int, _ v_y0: Int, _ v_x1: Int, _ v_y1: Int) -> Int {
    var v_dx = (v_x1 - v_x0)
    var v_dy = (v_y1 - v_y0)
    var v_lower_n = 0
    var v_lower_d = 1
    var v_upper_n = 1
    var v_upper_d = 1
    do {
        var v_edge = 0
        while (v_edge < 4) {
            defer { v_edge += 1 }
            var v_direction = 0
            var v_capacity = 0
            if (v_edge == 0) {
                v_direction = (-v_dx)
                v_capacity = v_x0
            } else {
                if (v_edge == 1) {
                    v_direction = v_dx
                    v_capacity = (191 - v_x0)
                } else {
                    if (v_edge == 2) {
                        v_direction = (-v_dy)
                        v_capacity = v_y0
                    } else {
                        v_direction = v_dy
                        v_capacity = (127 - v_y0)
                    }
                }
            }
            if (v_direction == 0) {
                if (v_capacity < 0) {
                    return 0
                }
                continue
            }
            if (v_direction < 0) {
                var v_divisor = (-v_direction)
                var v_numerator = (-v_capacity)
                if ((v_numerator * v_lower_d) > (v_lower_n * v_divisor)) {
                    v_lower_n = v_numerator
                    v_lower_d = v_divisor
                }
            } else {
                if ((v_capacity * v_upper_d) < (v_upper_n * v_direction)) {
                    v_upper_n = v_capacity
                    v_upper_d = v_direction
                }
            }
        }
    }
    if ((v_lower_n * v_upper_d) > (v_upper_n * v_lower_d)) {
        return 0
    }
    var v_ax = (((v_x0 * v_lower_d) + (v_dx * v_lower_n)) / v_lower_d)
    var v_ay = (((v_y0 * v_lower_d) + (v_dy * v_lower_n)) / v_lower_d)
    var v_bx = (((v_x0 * v_upper_d) + (v_dx * v_upper_n)) / v_upper_d)
    var v_by = (((v_y0 * v_upper_d) + (v_dy * v_upper_n)) / v_upper_d)
    return ((((1 + (13 * v_ax)) + (17 * v_ay)) + (23 * v_bx)) + (31 * v_by))
}

private func p_benchmark() -> Int {
    var v_digest = 17
    do {
        var v_view = 0
        while (v_view < 63) {
            defer { v_view += 1 }
            do {
                var v_line = 0
                while (v_line < (1920 / 4)) {
                    defer { v_line += 1 }
                    var v_offset = (v_line * 4)
                    v_endpoints[v_offset] = (((((v_line * 61) + (v_view * 17)) + ((v_line / 37) * 11)) % 339) - 76)
                    v_endpoints[(v_offset + 1)] = ((((v_line * 19) + (v_view * 31)) % 281) - 70)
                    v_endpoints[(v_offset + 2)] = (((((v_line * 23) + (v_view * 47)) + ((v_line / 17) * 3)) % 340) - 75)
                    v_endpoints[(v_offset + 3)] = ((((v_line * 53) + (v_view * 11)) % 278) - 67)
                }
            }
            do {
                var v_line = 0
                while (v_line < (1920 / 4)) {
                    defer { v_line += 1 }
                    var v_offset = (v_line * 4)
                    var v_measured = p_clip(v_endpoints[v_offset], v_endpoints[(v_offset + 1)], v_endpoints[(v_offset + 2)], v_endpoints[(v_offset + 3)])
                    v_digest = ((((v_digest * 31) + v_measured) + (v_line % 11)) % 16777213)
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
