module main;

import mem;
import sc_types;
import lagrange;
import instances;

sc_types::SetCoverWorkspace g_ws;

fn ulong hash_solution(ulong h, sc_types::SetCoverWorkspace* ws) {
    h = mem::mix64(h, (ulong)mem::round_i64(ws.best_primal * 100.0));
    h = mem::mix64(h, (ulong)mem::round_i64(ws.best_dual * 1000.0));
    h = mem::mix64(h, (ulong)ws.subgrad_iters);
    h = mem::mix64(h, (ulong)ws.greedy_runs);
    h = mem::mix64(h, (ulong)ws.redundancies_removed);
    for (int j = 0; j < ws.prob.n_cols; j++) {
        if (ws.best_x[j] != 0) {
            h = mem::mix64(h, (ulong)(j + 1));
        }
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    g_ws = {};
    ulong h = 14695981039346656037;

    // 0. Analytical self-check (exact optimum = 11.0)
    instances::build_selfcheck(&g_ws.prob);
    lagrange::solve_set_cover_cft(&g_ws, 100);
    if (!instances::verify_cover(&g_ws)) return 0xDEAD0001;
    if (mem::round_i64(g_ws.best_primal) != 11) return 0xDEAD0002;
    h = hash_solution(h, &g_ws);

    // 1. Crew-pairing style sparse Set Cover (96 rows, 320 cols)
    instances::build_synthetic_scp(&g_ws.prob, 96, 320, 4, 9, 0x1122334455667788);
    lagrange::solve_set_cover_cft(&g_ws, 140);
    if (!instances::verify_cover(&g_ws)) return 0xDEAD0010;
    h = hash_solution(h, &g_ws);

    // 2. Facility-location Set Cover (140 rows, 480 cols)
    instances::build_synthetic_scp(&g_ws.prob, 140, 480, 5, 11, 0x99AABBCCDDEEFF01);
    lagrange::solve_set_cover_cft(&g_ws, 150);
    if (!instances::verify_cover(&g_ws)) return 0xDEAD0020;
    h = hash_solution(h, &g_ws);

    // 3. SCP6-style Set Cover (180 rows, 640 cols)
    instances::build_synthetic_scp(&g_ws.prob, 180, 640, 6, 14, 0xCAFEBABE12345678);
    lagrange::solve_set_cover_cft(&g_ws, 150);
    if (!instances::verify_cover(&g_ws)) return 0xDEAD0030;
    h = hash_solution(h, &g_ws);

    // 4. Large crew-rostering Set Cover (220 rows, 800 cols)
    instances::build_synthetic_scp(&g_ws.prob, 220, 800, 7, 16, 0xDEADBEEF87654321);
    lagrange::solve_set_cover_cft(&g_ws, 160);
    if (!instances::verify_cover(&g_ws)) return 0xDEAD0040;
    h = hash_solution(h, &g_ws);

    return h;
}
