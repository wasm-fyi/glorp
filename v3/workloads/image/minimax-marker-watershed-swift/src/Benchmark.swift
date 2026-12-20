private var v_terrain = InlineArray<2912, Int>(repeating: 0)
private var v_cost = InlineArray<2912, Int>(repeating: 0)
private var v_forward = InlineArray<2912, Int>(repeating: 0)
private var v_backward = InlineArray<2912, Int>(repeating: 0)
private var v_bucketHead = InlineArray<8192, Int>(repeating: 0)

private func p_unlink(_ v_pixel: Int, _ v_rank: Int) -> Void {
    var v_predecessor = v_backward[v_pixel]
    var v_successor = v_forward[v_pixel]
    if (v_predecessor >= 0) {
        v_forward[v_predecessor] = v_successor
    } else {
        v_bucketHead[v_rank] = v_successor
    }
    if (v_successor >= 0) {
        v_backward[v_successor] = v_predecessor
    }
}

private func p_enqueue(_ v_pixel: Int, _ v_rank: Int) -> Void {
    var v_next = v_bucketHead[v_rank]
    if (v_next >= 0) {
        v_backward[v_next] = v_pixel
    }
    v_backward[v_pixel] = (-1)
    v_forward[v_pixel] = v_next
    v_bucketHead[v_rank] = v_pixel
    v_cost[v_pixel] = v_rank
}

private func p_relax(_ v_pixel: Int, _ v_basin: Int, _ v_label: Int) -> Void {
    var v_barrier = ((v_terrain[v_pixel] > v_basin) ? v_terrain[v_pixel] : v_basin)
    var v_trial = ((16 * v_barrier) + v_label)
    var v_previous = v_cost[v_pixel]
    if (v_trial < v_previous) {
        if (v_previous < 8192) {
            p_unlink(v_pixel, v_previous)
        }
        p_enqueue(v_pixel, v_trial)
    }
}

private func p_benchmark() -> Int {
    var v_digest = 17
    do {
        var v_scene = 0
        while (v_scene < 28) {
            defer { v_scene += 1 }
            do {
                var v_bucket = 0
                while (v_bucket < 8192) {
                    defer { v_bucket += 1 }
                    v_bucketHead[v_bucket] = (-1)
                }
            }
            do {
                var v_cell = 0
                while (v_cell < 2912) {
                    defer { v_cell += 1 }
                    var v_y = (v_cell / 56)
                    var v_x = (v_cell % 56)
                    var v_dx = (v_x - (17 + (v_scene % 19)))
                    var v_dy = (v_y - (19 + (v_scene % 11)))
                    v_terrain[v_cell] = ((((((v_dx * v_dx) + (v_dy * v_dy)) + ((v_x * v_y) * 3)) + (v_x * 13)) + (v_y * 17)) % 503)
                    v_cost[v_cell] = 8192
                }
            }
            do {
                var v_label = 1
                while (v_label <= 8) {
                    defer { v_label += 1 }
                    var v_seed = (((v_label * 173) + (v_scene * 37)) % 2912)
                    p_enqueue(v_seed, ((16 * v_terrain[v_seed]) + v_label))
                }
            }
            do {
                var v_rank = 0
                while (v_rank < 8192) {
                    defer { v_rank += 1 }
                    while (v_bucketHead[v_rank] >= 0) {
                        var v_cell = v_bucketHead[v_rank]
                        var v_x = (v_cell % 56)
                        var v_y = (v_cell / 56)
                        var v_basin = (v_rank / 16)
                        var v_label = (v_rank % 16)
                        p_unlink(v_cell, v_rank)
                        if (v_x != 0) {
                            p_relax((v_cell - 1), v_basin, v_label)
                        }
                        if (v_x < 55) {
                            p_relax((v_cell + 1), v_basin, v_label)
                        }
                        if (v_y != 0) {
                            p_relax((v_cell - 56), v_basin, v_label)
                        }
                        if (v_y < 51) {
                            p_relax((v_cell + 56), v_basin, v_label)
                        }
                    }
                }
            }
            var v_boundary = 0
            do {
                var v_cell = 0
                while (v_cell < 2912) {
                    defer { v_cell += 1 }
                    var v_label = (v_cost[v_cell] % 16)
                    if (((v_cell % 56) < 55) && (v_label != (v_cost[(v_cell + 1)] % 16))) {
                        v_boundary += 1
                    }
                    if (((v_cell / 56) < 51) && (v_label != (v_cost[(v_cell + 56)] % 16))) {
                        v_boundary += 1
                    }
                    v_digest = ((((v_digest * 31) + (71 * v_label)) + (v_cost[v_cell] / 16)) % 16777213)
                }
            }
            v_digest = ((((31 * v_digest) + v_boundary) + v_scene) % 16777213)
        }
    }
    return v_digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: p_benchmark())
}
