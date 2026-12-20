private var v_pixels = InlineArray<8960, Int>(repeating: 0)
private var v_filtered = InlineArray<8960, Int>(repeating: 0)
private var v_image = InlineArray<8960, Int>(repeating: 0)
private var v_samples = InlineArray<126, Int>(repeating: 0)
private var v_prefix = InlineArray<126, Int>(repeating: 0)
private var v_suffix = InlineArray<126, Int>(repeating: 0)

private func p_select(_ v_a: Int, _ v_b: Int, _ v_open: Int) -> Int {
    if (v_open > 0) {
        return ((v_a > v_b) ? v_a : v_b)
    }
    return ((v_a < v_b) ? v_a : v_b)
}

@_cdecl("benchmark")
public func benchmark() -> Int {
    var v_digest = 17
    do {
        var v_scene = 0
        while (v_scene < 26) {
            defer { v_scene += 1 }
            do {
                var v_row = 0
                while (v_row < 80) {
                    defer { v_row += 1 }
                    do {
                        var v_x = 0
                        while (v_x < 112) {
                            defer { v_x += 1 }
                            var v_gradient = ((((v_row * 7) + (v_x * 3)) + (((v_row / 17) * (v_x / 9)) * 11)) % 181)
                            var v_speck = ((((((v_row * 43) + (v_x * 61)) + (17 * v_scene)) % 53) < 7) ? 61 : 0)
                            v_pixels[((v_row * 112) + v_x)] = ((v_gradient + v_speck) + ((((13 * v_scene) + v_row) + v_x) % 13))
                        }
                    }
                }
            }
            var v_radius = (2 + (v_scene % 6))
            var v_width = ((2 * v_radius) + 1)
            do {
                var v_pass = 0
                while (v_pass < 4) {
                    defer { v_pass += 1 }
                    var v_open = (v_pass / 2)
                    var v_horizontal = (((v_pass % 2) == 0) ? 1 : 0)
                    var v_lines = ((v_horizontal == 1) ? 80 : 112)
                    var v_length = ((v_horizontal == 1) ? 112 : 80)
                    var v_stride = ((v_horizontal == 1) ? 1 : 112)
                    var v_padded = (v_length + (2 * v_radius))
                    do {
                        var v_line = 0
                        while (v_line < v_lines) {
                            defer { v_line += 1 }
                            var v_start = ((v_horizontal == 1) ? (v_line * 112) : v_line)
                            do {
                                var v_i = 0
                                while (v_i < v_padded) {
                                    defer { v_i += 1 }
                                    var v_position = (v_i - v_radius)
                                    if (v_position < 0) {
                                        v_position = 0
                                    }
                                    if (v_position >= v_length) {
                                        v_position = (v_length - 1)
                                    }
                                    var v_path = (v_start + (v_position * v_stride))
                                    if (v_pass == 0) {
                                        v_samples[v_i] = v_pixels[v_path]
                                    } else {
                                        if (v_horizontal == 1) {
                                            v_samples[v_i] = v_image[v_path]
                                        } else {
                                            v_samples[v_i] = v_filtered[v_path]
                                        }
                                    }
                                    v_prefix[v_i] = (((v_i % v_width) == 0) ? v_samples[v_i] : p_select(v_prefix[(v_i - 1)], v_samples[v_i], v_open))
                                }
                            }
                            do {
                                var v_i = (v_padded - 1)
                                while (v_i >= 0) {
                                    defer { v_i -= 1 }
                                    v_suffix[v_i] = (((((v_i + 1) % v_width) == 0) || (v_i == (v_padded - 1))) ? v_samples[v_i] : p_select(v_suffix[(v_i + 1)], v_samples[v_i], v_open))
                                }
                            }
                            do {
                                var v_i = 0
                                while (v_i < v_length) {
                                    defer { v_i += 1 }
                                    var v_result = p_select(v_suffix[v_i], v_prefix[((v_i + v_width) - 1)], v_open)
                                    var v_path = (v_start + (v_i * v_stride))
                                    if (v_horizontal == 1) {
                                        v_filtered[v_path] = v_result
                                    } else {
                                        v_image[v_path] = v_result
                                    }
                                }
                            }
                        }
                    }
                }
            }
            do {
                var v_p = 0
                while v_p < 8960 {
                    let source = SIMD4(Int32(v_pixels[v_p]), Int32(v_pixels[v_p+1]),
                        Int32(v_pixels[v_p+2]), Int32(v_pixels[v_p+3]))
                    let background = SIMD4(Int32(v_image[v_p]), Int32(v_image[v_p+1]),
                        Int32(v_image[v_p+2]), Int32(v_image[v_p+3]))
                    let brightFeatures = source &- background
                    for lane in 0..<4 {
                        v_digest = (31 * v_digest + 11 * Int(brightFeatures[lane]) + (v_p+lane) % 31) % 16777213
                    }
                    v_p += 4
                }
            }
        }
    }
    return v_digest
}
