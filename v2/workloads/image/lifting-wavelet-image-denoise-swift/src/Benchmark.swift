private var v_original = InlineArray<3072, Int>(repeating: 0)
private var v_pixels = InlineArray<3072, Int>(repeating: 0)
private var v_even = InlineArray<32, Int>(repeating: 0)
private var v_odd = InlineArray<32, Int>(repeating: 0)

private func p_floorDivision(_ v_a: Int, _ v_b: Int) -> Int {
    return ((v_a >= 0) ? (v_a / v_b) : (((v_a - v_b) + 1) / v_b))
}

private func p_forward(_ v_base: Int, _ v_stride: Int, _ v_size: Int) -> Void {
    var v_half = (v_size / 2)
    do {
        var v_i = 0
        while (v_i < v_half) {
            defer { v_i += 1 }
            v_even[v_i] = v_pixels[(v_base + ((2 * v_i) * v_stride))]
            v_odd[v_i] = v_pixels[(v_base + (((2 * v_i) + 1) * v_stride))]
        }
    }
    do {
        var v_i = 0
        while (v_i < v_half) {
            defer { v_i += 1 }
            var v_right = ((v_i < (v_half - 1)) ? v_even[(v_i + 1)] : v_even[v_i])
            v_odd[v_i] -= p_floorDivision((v_even[v_i] + v_right), 2)
        }
    }
    do {
        var v_i = 0
        while (v_i < v_half) {
            defer { v_i += 1 }
            var v_left = ((v_i > 0) ? v_odd[(v_i - 1)] : v_odd[v_i])
            v_pixels[(v_base + (v_i * v_stride))] = (v_even[v_i] + p_floorDivision(((v_left + v_odd[v_i]) + 2), 4))
            v_pixels[(v_base + ((v_i + v_half) * v_stride))] = v_odd[v_i]
        }
    }
}

private func p_inverse(_ v_base: Int, _ v_stride: Int, _ v_size: Int) -> Void {
    var v_half = (v_size / 2)
    do {
        var v_i = 0
        while (v_i < v_half) {
            defer { v_i += 1 }
            v_odd[v_i] = v_pixels[(v_base + ((v_i + v_half) * v_stride))]
        }
    }
    do {
        var v_i = 0
        while (v_i < v_half) {
            defer { v_i += 1 }
            var v_left = ((v_i > 0) ? v_odd[(v_i - 1)] : v_odd[v_i])
            v_even[v_i] = (v_pixels[(v_base + (v_i * v_stride))] - p_floorDivision(((v_left + v_odd[v_i]) + 2), 4))
        }
    }
    do {
        var v_i = 0
        while (v_i < v_half) {
            defer { v_i += 1 }
            var v_right = ((v_i < (v_half - 1)) ? v_even[(v_i + 1)] : v_even[v_i])
            v_pixels[(v_base + ((2 * v_i) * v_stride))] = v_even[v_i]
            v_pixels[(v_base + (((2 * v_i) + 1) * v_stride))] = (v_odd[v_i] + p_floorDivision((v_even[v_i] + v_right), 2))
        }
    }
}

@_cdecl("benchmark")
public func benchmark() -> Int {
    var v_digest = 17
    do {
        var v_capture = 0
        while (v_capture < 37) {
            defer { v_capture += 1 }
            do {
                var v_row = 0
                while (v_row < 48) {
                    defer { v_row += 1 }
                    do {
                        var v_col = 0
                        while (v_col < 64) {
                            defer { v_col += 1 }
                            var v_signal = (((((13 * (v_row / 6)) + (11 * (v_col / 13))) + ((v_row * v_col) / 19)) + (17 * v_capture)) % 211)
                            var v_noise = (((((31 * v_row) + (53 * v_col)) + (97 * v_capture)) % 33) - 16)
                            var v_pixel = ((v_row * 64) + v_col)
                            v_original[v_pixel] = (v_signal + v_noise)
                            v_pixels[v_pixel] = v_original[v_pixel]
                        }
                    }
                }
            }
            do {
                var v_scale = 1
                while (v_scale < 3) {
                    defer { v_scale += 1 }
                    var v_width = (64 / v_scale)
                    var v_height = (48 / v_scale)
                    do {
                        var v_row = 0
                        while (v_row < v_height) {
                            defer { v_row += 1 }
                            p_forward((v_row * 64), 1, v_width)
                        }
                    }
                    do {
                        var v_col = 0
                        while (v_col < v_width) {
                            defer { v_col += 1 }
                            p_forward(v_col, 64, v_height)
                        }
                    }
                }
            }
            var v_threshold = (5 + (v_capture % 11))
            do {
                var v_row = 0
                while (v_row < 48) {
                    defer { v_row += 1 }
                    do {
                        var v_col = 0
                        while (v_col < 64) {
                            defer { v_col += 1 }
                            if ((v_row >= 12) || (v_col >= 16)) {
                                var v_offset = ((v_row * 64) + v_col)
                                var v_coefficient = v_pixels[v_offset]
                                if (v_coefficient >= v_threshold) {
                                    v_pixels[v_offset] = (v_coefficient - v_threshold)
                                } else {
                                    if (v_coefficient <= (-v_threshold)) {
                                        v_pixels[v_offset] = (v_coefficient + v_threshold)
                                    } else {
                                        v_pixels[v_offset] = 0
                                    }
                                }
                            }
                        }
                    }
                }
            }
            do {
                var v_scale = 2
                while (v_scale > 0) {
                    defer { v_scale -= 1 }
                    var v_width = (64 / v_scale)
                    var v_height = (48 / v_scale)
                    do {
                        var v_col = 0
                        while (v_col < v_width) {
                            defer { v_col += 1 }
                            p_inverse(v_col, 64, v_height)
                        }
                    }
                    do {
                        var v_row = 0
                        while (v_row < v_height) {
                            defer { v_row += 1 }
                            p_inverse((v_row * 64), 1, v_width)
                        }
                    }
                }
            }
            do {
                var pixel = 0
                while pixel < 3072 {
                    let reconstructed = SIMD4(Int32(v_pixels[pixel]), Int32(v_pixels[pixel + 1]),
                                              Int32(v_pixels[pixel + 2]), Int32(v_pixels[pixel + 3]))
                    let original = SIMD4(Int32(v_original[pixel]), Int32(v_original[pixel + 1]),
                                         Int32(v_original[pixel + 2]), Int32(v_original[pixel + 3]))
                    let delta = reconstructed &- original
                    let sign = delta &>> 31
                    let absoluteError = (delta ^ sign) &- sign
                    let scored = reconstructed &+ (absoluteError &* 7)
                    for lane in 0..<4 {
                        v_digest = (31 * v_digest + 256 + Int(scored[lane])) % 16777213
                    }
                    pixel += 4
                }
            }
        }
    }
    return v_digest
}
