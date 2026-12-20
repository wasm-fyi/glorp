private var v_x = InlineArray<12, Int>(repeating: 0)
private var v_y = InlineArray<12, Int>(repeating: 0)
private var v_crossing = InlineArray<12, Int>(repeating: 0)
private var v_raster = InlineArray<4608, Int>(repeating: 0)

private func p_blend(_ v_asset: Int, _ v_layer: Int) -> Void {
    var v_cx = (38 + (((v_asset * 7) + (v_layer * 3)) % 18))
    var v_cy = (18 + (((v_asset * 7) + (v_layer * 5)) % 12))
    var v_outer = (10 + (((v_asset * 11) + (v_layer * 7)) % 17))
    var v_inner = (4 + (((v_asset * 13) + (v_layer * 2)) % 8))
    v_x[0] = (v_cx - v_outer)
    v_y[0] = (v_cy - 2)
    v_x[1] = (v_cx - v_inner)
    v_y[1] = (v_cy - 4)
    v_x[2] = (v_cx - ((v_outer * 2) / 3))
    v_y[2] = (v_cy - ((v_outer * 2) / 3))
    v_x[3] = v_cx
    v_y[3] = (v_cy - v_inner)
    v_x[4] = (v_cx + ((v_outer * 2) / 3))
    v_y[4] = (v_cy - ((v_outer * 2) / 3))
    v_x[5] = (v_cx + v_inner)
    v_y[5] = (v_cy - 3)
    v_x[6] = (v_cx + v_outer)
    v_y[6] = v_cy
    v_x[7] = (v_cx + v_inner)
    v_y[7] = (v_cy + 3)
    v_x[8] = (v_cx + ((v_outer * 2) / 3))
    v_y[8] = (v_cy + ((v_outer * 2) / 3))
    v_x[9] = v_cx
    v_y[9] = (v_cy + v_inner)
    v_x[10] = (v_cx - ((v_outer * 2) / 3))
    v_y[10] = (v_cy + ((v_outer * 2) / 3))
    v_x[11] = (v_cx - v_inner)
    v_y[11] = (v_cy + 4)
    var v_opacity = (47 + (((v_asset * 5) + (v_layer * 23)) % 128))
    var v_foreground = (64 + (((v_asset * 13) + (v_layer * 31)) % 192))
    do {
        var v_row = 0
        while (v_row < 48) {
            defer { v_row += 1 }
            var v_hits = 0
            var v_ordinate = ((v_row * 2) + 1)
            do {
                var v_edge = 0
                while (v_edge < 12) {
                    defer { v_edge += 1 }
                    var v_next = ((v_edge + 1) % 12)
                    var v_lower = v_edge
                    var v_upper = v_next
                    if (v_y[v_lower] > v_y[v_upper]) {
                        v_lower = v_next
                        v_upper = v_edge
                    }
                    if (((2 * v_y[v_lower]) <= v_ordinate) && (v_ordinate < (2 * v_y[v_upper]))) {
                        var v_height = (2 * (v_y[v_upper] - v_y[v_lower]))
                        var v_numerator = (((2 * v_x[v_lower]) * v_height) + ((2 * (v_x[v_upper] - v_x[v_lower])) * (v_ordinate - (2 * v_y[v_lower]))))
                        var v_boundary = (((v_numerator + v_height) - 1) / (2 * v_height))
                        var v_spot = v_hits
                        while ((v_spot > 0) && (v_boundary < v_crossing[(v_spot - 1)])) {
                            v_crossing[v_spot] = v_crossing[(v_spot - 1)]
                            v_spot -= 1
                        }
                        v_crossing[v_spot] = v_boundary
                        v_hits += 1
                    }
                }
            }
            var v_leftEdge = 0
            while ((v_leftEdge + 1) < v_hits) {
                do {
                    var v_column = v_crossing[v_leftEdge]
                    let boundary = v_crossing[v_leftEdge + 1]
                    // Four covered pixels apply the same layer opacity.
                    let background = SIMD4<Int32>(repeating: Int32(255 - v_opacity))
                    let foreground = SIMD4<Int32>(repeating: Int32(v_foreground * v_opacity + 127))
                    while v_column + 4 <= boundary {
                        let cell = v_row * 96 + v_column
                        let pixels = SIMD4(Int32(v_raster[cell]), Int32(v_raster[cell + 1]),
                            Int32(v_raster[cell + 2]), Int32(v_raster[cell + 3]))
                        let blended = pixels &* background &+ foreground
                        for lane in 0..<4 {
                            v_raster[cell + lane] = Int(blended[lane]) / 255
                        }
                        v_column += 4
                    }
                    while v_column < boundary {
                        defer { v_column += 1 }
                        var v_cell = ((v_row * 96) + v_column)
                        v_raster[v_cell] = ((((v_raster[v_cell] * (255 - v_opacity)) + (v_foreground * v_opacity)) + 127) / 255)
                    }
                }
                v_leftEdge += 2
            }
        }
    }
}

@_cdecl("benchmark")
public func benchmark() -> Int {
    var v_digest = 17
    do {
        var v_asset = 0
        while (v_asset < 31) {
            defer { v_asset += 1 }
            do {
                var v_cell = 0
                while (v_cell < 4608) {
                    defer { v_cell += 1 }
                    v_raster[v_cell] = (((((v_cell % 96) * 3) + ((v_cell / 96) * 7)) + (v_asset * 13)) % 53)
                }
            }
            do {
                var v_layer = 0
                while (v_layer < 8) {
                    defer { v_layer += 1 }
                    p_blend(v_asset, v_layer)
                }
            }
            do {
                var v_cell = 0
                while (v_cell < 4608) {
                    defer { v_cell += 1 }
                    v_digest = ((((v_digest * 31) + v_raster[v_cell]) + (v_cell % 17)) % 16777213)
                }
            }
        }
    }
    return v_digest
}
