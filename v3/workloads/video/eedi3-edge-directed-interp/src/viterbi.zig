const types = @import("types.zig");
const TrellisWorkspace = types.TrellisWorkspace;
const Eedi3Params = types.Eedi3Params;
const MDIS = types.MDIS;
const TPITCH = types.TPITCH;

// Solves the global scanline disparity optimization via Viterbi Dynamic Programming.
// Enforces non-crossing edge continuity across the full scanline with transitions
// delta in {-2, -1, 0, +1, +2} weighted by EEDI3 smoothness parameter gamma.
pub fn solveScanlineViterbi(
    ws: *TrellisWorkspace,
    w: usize,
    params: Eedi3Params,
) u64 {
    const ccosts = ws.ccosts;
    const pcosts = ws.pcosts;
    const pbackt = ws.pbackt;
    const fpath = ws.fpath;

    const gamma1 = params.gamma;
    const gamma2 = params.gamma * 2.75; // Higher penalty for 2-step disparity jump (occlusion boundary)

    // 1. Initialize column x = 0
    for (0..TPITCH) |d| {
        pcosts[d] = ccosts[d];
        pbackt[d] = 0;
    }

    // 2. Forward Viterbi DP pass over x = 1 .. w-1
    for (1..w) |x| {
        const prev_row = pcosts[(x - 1) * TPITCH .. x * TPITCH];
        const curr_cost = ccosts[x * TPITCH .. (x + 1) * TPITCH];
        const curr_dp = pcosts[x * TPITCH .. (x + 1) * TPITCH];
        const curr_bt = pbackt[x * TPITCH .. (x + 1) * TPITCH];

        for (0..TPITCH) |d| {
            // Stay at same disparity (delta = 0, zero smoothness penalty)
            var best_cost = prev_row[d];
            var best_delta: i8 = 0;

            // Transition from d - 1 (delta = -1)
            if (d >= 1) {
                const c = prev_row[d - 1] + gamma1;
                if (c < best_cost) {
                    best_cost = c;
                    best_delta = -1;
                }
            }

            // Transition from d + 1 (delta = +1)
            if (d + 1 < TPITCH) {
                const c = prev_row[d + 1] + gamma1;
                if (c < best_cost) {
                    best_cost = c;
                    best_delta = 1;
                }
            }

            // Transition from d - 2 (delta = -2)
            if (d >= 2) {
                const c = prev_row[d - 2] + gamma2;
                if (c < best_cost) {
                    best_cost = c;
                    best_delta = -2;
                }
            }

            // Transition from d + 2 (delta = +2)
            if (d + 2 < TPITCH) {
                const c = prev_row[d + 2] + gamma2;
                if (c < best_cost) {
                    best_cost = c;
                    best_delta = 2;
                }
            }

            curr_dp[d] = best_cost + curr_cost[d];
            curr_bt[d] = best_delta;
        }
    }

    // 3. Find minimum terminal cost state at x = w - 1
    const last_row = pcosts[(w - 1) * TPITCH .. w * TPITCH];
    var best_d: usize = MDIS; // prefer d=0 on exact ties
    var min_total: f32 = last_row[MDIS];
    for (0..TPITCH) |d| {
        if (last_row[d] < min_total) {
            min_total = last_row[d];
            best_d = d;
        }
    }

    // 4. Backward Viterbi traceback recovering optimal disparity map fpath[0..w]
    var cur_d: isize = @intCast(best_d);
    var disp_checksum: u64 = 0xcbf29ce484222325;
    var xi: usize = w;
    while (xi > 0) {
        xi -= 1;
        const disp: i16 = @intCast(cur_d - @as(isize, MDIS));
        fpath[xi] = disp;
        disp_checksum = (disp_checksum ^ @as(u64, @intCast(@as(u16, @bitCast(disp))))) *% 0x100000001b3;

        const bt = pbackt[xi * TPITCH + @as(usize, @intCast(cur_d))];
        cur_d += @as(isize, bt);
    }

    return disp_checksum;
}
