module main;

import los;
import grid_map;
import theta_star;

los::GridMap g_map;
theta_star::PlannerWorkspace g_ws;

fn ulong mix64(ulong h, ulong v) @inline {
    h ^= v;
    h *= 1099511628211;
    h ^= h >> 33;
    return h;
}

fn ulong hash_plan(ulong h, theta_star::PlannerWorkspace* ws, theta_star::PlanResult res) {
    h = mix64(h, (ulong)res.waypoints);
    h = mix64(h, (ulong)res.expanded);
    h = mix64(h, (ulong)los::round_i64(res.total_length * 10000.0));
    for (int i = 0; i < ws.path_len; i++) {
        h = mix64(h, (ulong)ws.path_x[i]);
        h = mix64(h, (ulong)ws.path_y[i]);
    }
    return h;
}

fn ulong run_query(ulong h, int sx, int sy, int gx, int gy, bool compare_astar) {
    double astar_len = 0.0;
    int astar_wp = 0;
    if (compare_astar) {
        theta_star::PlanResult astar_res = theta_star::plan_grid(&g_map, &g_ws, sx, sy, gx, gy, false);
        if (!astar_res.found) return 0xDEAD0001;
        astar_len = astar_res.total_length;
        astar_wp = astar_res.waypoints;
    }

    theta_star::PlanResult t_res = theta_star::plan_grid(&g_map, &g_ws, sx, sy, gx, gy, true);
    if (!t_res.found) return 0xDEAD0002;
    if (!theta_star::verify_path_los(&g_map, &g_ws)) return 0xDEAD0003;

    if (compare_astar) {
        if (t_res.total_length > astar_len + 1e-4) return 0xDEAD0004;
        if (t_res.waypoints > astar_wp) return 0xDEAD0005;
        h = mix64(h, (ulong)los::round_i64((astar_len - t_res.total_length) * 10000.0));
    }

    return hash_plan(h, &g_ws, t_res);
}

fn ulong benchmark() @export("benchmark") {
    ulong h = 14695981039346656037;

    // 1. Warehouse rack map (96x96)
    grid_map::build_warehouse_map(&g_map);
    h = run_query(h, 4, 4, 91, 91, true);
    if (h >= 0xDEAD0000 && h <= 0xDEAD0010) return h;
    h = run_query(h, 4, 91, 91, 4, false);
    if (h >= 0xDEAD0000 && h <= 0xDEAD0010) return h;

    // 2. Indoor office doorways & pillars (96x96)
    grid_map::build_office_map(&g_map);
    h = run_query(h, 5, 10, 90, 88, true);
    if (h >= 0xDEAD0000 && h <= 0xDEAD0010) return h;
    h = run_query(h, 88, 10, 6, 86, false);
    if (h >= 0xDEAD0000 && h <= 0xDEAD0010) return h;

    // 3. Outdoor boulder field & canyons (128x128)
    grid_map::build_boulder_field(&g_map);
    h = run_query(h, 5, 5, 122, 122, true);
    if (h >= 0xDEAD0000 && h <= 0xDEAD0010) return h;
    h = run_query(h, 5, 122, 122, 5, false);
    if (h >= 0xDEAD0000 && h <= 0xDEAD0010) return h;

    // 4. Multi-chicane robotics test arena (128x128)
    grid_map::build_chicane_arena(&g_map);
    h = run_query(h, 6, 10, 121, 118, true);
    if (h >= 0xDEAD0000 && h <= 0xDEAD0010) return h;
    h = run_query(h, 121, 10, 6, 118, false);
    if (h >= 0xDEAD0000 && h <= 0xDEAD0010) return h;

    return h;
}
