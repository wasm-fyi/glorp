module main;

import costmap;
import inflator;
import obstacles;

extern(C) @nogc nothrow:

__gshared ubyte[MAP_CELLS] g_static_grid;
__gshared ubyte[MAP_CELLS] g_inflated_grid;
__gshared InflationCache g_cache;

private ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

private uint verify_kats(ref ulong checksum) {
    InflationParams params = InflationParams(
        0.05,   // 5 cm/cell
        0.22,   // inscribed radius (4.4 cells)
        0.34,   // circumscribed radius
        0.75,   // inflation radius (15 cells)
        5.0,    // cost scaling factor
        false
    );
    build_inflation_cache(&g_cache, &params);

    // KAT 1: Cost LUT sanity checks
    if (g_cache.cached_costs[0] != LETHAL_OBSTACLE) return 1;
    if (g_cache.cached_costs[3 * LUT_STRIDE + 3] != INSCRIBED_INFLATED_OBSTACLE) return 2; // sqrt(18)*0.05 = 0.212 <= 0.22
    if (g_cache.cached_costs[5 * LUT_STRIDE + 0] >= INSCRIBED_INFLATED_OBSTACLE) return 3;  // 0.25 > 0.22
    if (g_cache.cached_costs[16 * LUT_STRIDE + 0] != FREE_SPACE) return 4;                 // 0.80 > 0.75

    // KAT 2: Wavefront inflation matches exact Felzenszwalb-Huttenlocher 2D EDT on warehouse map
    build_warehouse_map(g_static_grid.ptr, 0);
    inflate_wavefront(g_static_grid.ptr, g_inflated_grid.ptr, &g_cache, &params);
    compute_edt_exact(g_static_grid.ptr, g_edt_sq.ptr);

    uint cr_sq = g_cache.cell_radius * g_cache.cell_radius;
    for (uint i = 0; i < MAP_CELLS; i++) {
        ubyte orig = g_static_grid[i];
        ubyte wf = g_inflated_grid[i];
        if (orig == NO_INFORMATION) {
            if (wf != NO_INFORMATION) return 5;
            continue;
        }
        uint sq = g_edt_sq[i];
        ubyte expected;
        if (sq == 0) {
            expected = LETHAL_OBSTACLE;
        } else if (sq > cr_sq) {
            expected = FREE_SPACE;
        } else {
            double dist_m = fsqrt_d(cast(double)sq) * params.resolution;
            expected = compute_inflation_cost(dist_m, &params);
        }
        if (wf != expected) {
            return 6;
        }
    }

    // KAT 3: Footprint collision vs free-aisle check
    int free_pose = evaluate_footprint_cost(g_inflated_grid.ptr, 0.80, 1.20, 0.0, 0.28, 0.18, params.resolution);
    int hit_pose = evaluate_footprint_cost(g_inflated_grid.ptr, 1.50, 4.00, 0.3, 0.28, 0.18, params.resolution);
    if (free_pose < 0 || free_pose >= INSCRIBED_INFLATED_OBSTACLE) return 7;
    if (hit_pose != LETHAL_OBSTACLE) return 8;

    checksum = fnv1a64_u64(checksum, cast(ulong)free_pose);
    checksum = fnv1a64_u64(checksum, cast(ulong)hit_pose);
    return 0;
}

ulong benchmark() {
    ulong checksum = 14695981039346656037UL;
    uint kat_err = verify_kats(checksum);
    if (kat_err != 0) {
        return 0xDEAD0000UL | kat_err;
    }

    // Evaluate 10 dynamic inflation frames with varying robot footprints & scaling factors
    for (uint frame = 0; frame < 10; frame++) {
        InflationParams params = InflationParams(
            0.05,
            0.20 + 0.015 * cast(double)(frame % 4),
            0.32 + 0.015 * cast(double)(frame % 4),
            0.65 + 0.05 * cast(double)(frame % 5),
            4.0 + 0.6 * cast(double)(frame % 4),
            (frame & 1) == 1
        );
        build_inflation_cache(&g_cache, &params);
        build_warehouse_map(g_static_grid.ptr, frame);
        inflate_wavefront(g_static_grid.ptr, g_inflated_grid.ptr, &g_cache, &params);

        uint lethal_cnt = 0;
        uint inscribed_cnt = 0;
        uint inflated_cnt = 0;
        ulong grid_sum = 0;

        for (uint i = 0; i < MAP_CELLS; i++) {
            ubyte c = g_inflated_grid[i];
            if (c == LETHAL_OBSTACLE) lethal_cnt++;
            else if (c == INSCRIBED_INFLATED_OBSTACLE) inscribed_cnt++;
            else if (c > FREE_SPACE && c < INSCRIBED_INFLATED_OBSTACLE) inflated_cnt++;
            grid_sum += cast(ulong)c;
            if ((i & 15) == 0) {
                checksum = fnv1a64_u64(checksum, cast(ulong)c);
            }
        }

        // Evaluate candidate poses along doorway corridor
        for (uint p = 0; p < 16; p++) {
            double px = 0.6 + 0.35 * cast(double)p;
            double py = 2.75 + 0.12 * cast(double)(p & 3);
            double yaw = 0.25 * cast(double)(p % 5);
            int fc = evaluate_footprint_cost(
                g_inflated_grid.ptr, px, py, yaw, 0.26, 0.18, params.resolution
            );
            checksum = fnv1a64_u64(checksum, cast(ulong)cast(long)fc);
        }

        checksum = fnv1a64_u64(checksum, (cast(ulong)lethal_cnt << 32) | (cast(ulong)inscribed_cnt << 16) | cast(ulong)inflated_cnt);
        checksum = fnv1a64_u64(checksum, grid_sum);
    }

    return checksum;
}
