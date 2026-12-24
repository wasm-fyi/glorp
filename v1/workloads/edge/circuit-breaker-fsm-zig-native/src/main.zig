const UPSTREAMS: usize = 32;
const WIN: usize = 16;

// States: 0 = Closed, 1 = Open, 2 = HalfOpen
var state: [UPSTREAMS]u8 = undefined;
var open_until: [UPSTREAMS]u32 = undefined;
var half_ok: [UPSTREAMS]u8 = undefined;
var err_ring: [UPSTREAMS * WIN]u8 = undefined;
var ring_pos: [UPSTREAMS]u8 = undefined;
var state_snap: [UPSTREAMS]u8 = undefined;

fn nextRand(s: *u32) u32 {
    s.* ^= s.* << 13;
    s.* ^= s.* >> 17;
    s.* ^= s.* << 5;
    return s.*;
}

export fn benchmark() u32 {
    for (0..UPSTREAMS) |u| {
        state[u] = 0;
        open_until[u] = 0;
        half_ok[u] = 0;
        ring_pos[u] = 0;
        for (0..WIN) |w| {
            err_ring[u * WIN + w] = 0;
        }
    }

    var rng: u32 = 0x2468ace1;
    var transitions: u32 = 0;
    var admitted: u32 = 0;
    var rejected: u32 = 0;

    for (0..4096) |tick| {
        const t: u32 = @intCast(tick);
        const u: usize = @intCast(nextRand(&rng) % UPSTREAMS);
        const r = nextRand(&rng);
        // Periodic fault bursts on a subset of upstreams.
        const burst = ((tick >> 7) & 3) == (u & 3);
        const is_err: u8 = if (burst) (if ((r & 3) != 0) 1 else 0) else (if ((r & 15) == 0) 1 else 0);

        if (state[u] == 1) {
            if (t >= open_until[u]) {
                state[u] = 2;
                half_ok[u] = 0;
                transitions +%= 1;
            } else {
                rejected +%= 1;
                continue;
            }
        }

        admitted +%= 1;
        const pos: usize = ring_pos[u];
        err_ring[u * WIN + pos] = is_err;
        ring_pos[u] = @intCast((pos + 1) & (WIN - 1));

        if (state[u] == 2) {
            if (is_err == 1) {
                state[u] = 1;
                open_until[u] = t +% 40;
                transitions +%= 1;
            } else {
                half_ok[u] +%= 1;
                if (half_ok[u] >= 3) {
                    state[u] = 0;
                    transitions +%= 1;
                }
            }
        } else {
            var errs: u32 = 0;
            for (0..WIN) |w| {
                errs +%= err_ring[u * WIN + w];
            }
            if (errs >= 9) {
                state[u] = 1;
                open_until[u] = t +% 32;
                transitions +%= 1;
            }
        }
    }

    @memcpy(state_snap[0..UPSTREAMS], state[0..UPSTREAMS]);
    var h: u32 = (transitions *% 2654435761) ^ (admitted *% 40503) ^ rejected;
    for (0..UPSTREAMS) |u| {
        h = (h *% 31) +% @as(u32, state_snap[u]) +% @as(u32, ring_pos[u]);
    }
    return h;
}
