private var v_heights = InlineArray<2576, Int>(repeating: 0)
private var v_cuts = InlineArray<4, Int>(repeating: 0)

private func p_interpolate(_ v_start: Int, _ v_finish: Int, _ v_threshold: Int) -> Int {
    if (v_start == v_finish) {
        return 0
    }
    return (((v_threshold - v_start) * 64) / (v_finish - v_start))
}

private func p_addSegment(_ v_digest: Int, _ v_start: Int, _ v_finish: Int, _ v_cell: Int) -> Int {
    return (((((v_digest * 31) + (v_start * 13)) + (v_finish * 17)) + v_cell) % 16777213)
}

private func p_benchmark() -> Int {
    var v_digest = 17
    do {
        var v_map = 0
        while (v_map < 39) {
            defer { v_map += 1 }
            do {
                var v_y = 0
                while (v_y < 46) {
                    defer { v_y += 1 }
                    do {
                        var v_x = 0
                        while (v_x < 56) {
                            defer { v_x += 1 }
                            var v_basin = (((v_x - 20) * (v_x - 20)) + ((v_y - 29) * (v_y - 29)))
                            var v_ridge = ((((v_x * 11) + (v_y * 17)) + (v_map * 19)) % 61)
                            var v_terrain = ((((v_basin + (v_y * 31)) + ((v_x * v_y) * 2)) + (v_map * 29)) % 317)
                            v_heights[((v_y * 56) + v_x)] = ((v_terrain - 100) + v_ridge)
                        }
                    }
                }
            }
            do {
                var v_level = 0
                while (v_level < 7) {
                    defer { v_level += 1 }
                    var v_threshold = (((-24) + (v_level * 41)) + (v_map % 11))
                    do {
                        var v_y = 0
                        while (v_y < 45) {
                            defer { v_y += 1 }
                            do {
                                var v_x = 0
                                while (v_x < 55) {
                                    defer { v_x += 1 }
                                    var v_cell = ((v_y * 56) + v_x)
                                    var v_topLeft = v_heights[v_cell]
                                    var v_topRight = v_heights[(v_cell + 1)]
                                    var v_bottomLeft = v_heights[(v_cell + 56)]
                                    var v_bottomRight = v_heights[(v_cell + 57)]
                                    var v_count = 0
                                    if ((v_topLeft >= v_threshold) != (v_topRight >= v_threshold)) {
                                        v_cuts[v_count] = p_interpolate(v_topLeft, v_topRight, v_threshold)
                                        v_count += 1
                                    }
                                    if ((v_topRight >= v_threshold) != (v_bottomRight >= v_threshold)) {
                                        v_cuts[v_count] = (65 + p_interpolate(v_topRight, v_bottomRight, v_threshold))
                                        v_count += 1
                                    }
                                    if ((v_bottomRight >= v_threshold) != (v_bottomLeft >= v_threshold)) {
                                        v_cuts[v_count] = (130 + p_interpolate(v_bottomRight, v_bottomLeft, v_threshold))
                                        v_count += 1
                                    }
                                    if ((v_bottomLeft >= v_threshold) != (v_topLeft >= v_threshold)) {
                                        v_cuts[v_count] = (195 + p_interpolate(v_bottomLeft, v_topLeft, v_threshold))
                                        v_count += 1
                                    }
                                    if (v_count == 2) {
                                        v_digest = p_addSegment(v_digest, v_cuts[0], v_cuts[1], v_cell)
                                    } else {
                                        if (v_count == 4) {
                                            var v_interiorHigh = ((((v_topLeft + v_topRight) + v_bottomLeft) + v_bottomRight) >= (4 * v_threshold))
                                            if (v_interiorHigh == (v_topLeft >= v_threshold)) {
                                                v_digest = p_addSegment(v_digest, v_cuts[0], v_cuts[1], v_cell)
                                                v_digest = p_addSegment(v_digest, v_cuts[2], v_cuts[3], v_cell)
                                            } else {
                                                v_digest = p_addSegment(v_digest, v_cuts[0], v_cuts[3], v_cell)
                                                v_digest = p_addSegment(v_digest, v_cuts[1], v_cuts[2], v_cell)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    v_digest = ((((31 * v_digest) + v_threshold) + 100) % 16777213)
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
