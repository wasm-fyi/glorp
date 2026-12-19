const bfd = @import("bfd.zig");

var g_engine: bfd.BfdEngine = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

export fn benchmark() u64 {
    g_engine.init();

    const auth_key = "BFD-RFC5880-KEY";
    const num_sessions: usize = 64;
    var remote_states: [num_sessions]bfd.BfdState = undefined;
    var remote_tx_us: [num_sessions]u32 = undefined;
    var remote_rx_us: [num_sessions]u32 = undefined;
    var remote_echo_us: [num_sessions]u32 = undefined;
    var remote_seq: [num_sessions]u32 = undefined;

    for (0..num_sessions) |i| {
        const local_disc: u32 = 0x1000_0001 + @as(u32, @intCast(i));
        const tx_us: u32 = 300 + @as(u32, @intCast(i % 4)) * 100;
        const rx_us: u32 = 300 + @as(u32, @intCast(i % 3)) * 100;
        const echo_us: u32 = if (i % 2 == 0) 400 else 0;
        const use_auth = (i % 5 == 0);
        _ = g_engine.createSession(local_disc, tx_us, rx_us, echo_us, 3, use_auth);
        remote_states[i] = .down;
        remote_tx_us[i] = tx_us;
        remote_rx_us[i] = rx_us;
        remote_echo_us[i] = echo_us;
        remote_seq[i] = 1;
    }

    var rng: u64 = 0xBFD0_5880_2026_0001;
    var hash: u64 = 14695981039346656037;
    var pkt_buf: [64]u8 = undefined;
    var tx_buf: [64]u8 = undefined;
    var total_expired: u32 = 0;
    var total_echo_ok: u32 = 0;
    var total_bad_pkts: u32 = 0;

    // Simulate 3,000 ticks (300ms sub-ms BFD operation)
    for (0..3000) |tick| {
        total_expired += g_engine.advanceTick();

        // Process 8 session events per tick
        for (0..8) |k| {
            const idx: usize = (tick * 5 + k * 7) % num_sessions;
            const s = &g_engine.sessions[idx];
            const r_disc = s.local_disc ^ 0xA5A50000;

            // Remote mirrors local state on normal ticks
            if (tick % 3 == 0 or s.state != .up) {
                remote_states[idx] = switch (s.state) {
                    .down => .down,
                    .init => .init,
                    .up => .up,
                    .admin_down => .admin_down,
                };
            }

            // Inject periodic dynamic interval re-negotiation via Poll/Final
            var send_final = false;
            if (tick == 600 + idx * 3 and s.state == .up) {
                g_engine.initiatePoll(@intCast(idx), 200, 200);
                remote_tx_us[idx] = 200;
                remote_rx_us[idx] = 200;
                send_final = true;
            } else if (tick == 1500 + idx * 2 and s.state == .up) {
                g_engine.initiatePoll(@intCast(idx), 500, 500);
                remote_tx_us[idx] = 500;
                remote_rx_us[idx] = 500;
                send_final = true;
            }

            // Simulate transient link drop / recovery
            const drop_ctrl = (tick >= 1100 and tick < 1140 and (idx % 7 == 0));
            const drop_echo = (tick >= 2000 and tick < 2040 and (idx % 6 == 0));

            if (!drop_ctrl) {
                var flags: u6 = bfd.FLAG_CPI;
                if (send_final) flags |= @intCast(bfd.FLAG_FINAL);
                if (s.auth_enabled) flags |= @intCast(bfd.FLAG_AUTH);
                remote_seq[idx] += 1;

                const rpkt = bfd.BfdPacket{
                    .version = 1,
                    .diag = .none,
                    .state = remote_states[idx],
                    .flags = flags,
                    .detect_mult = 3,
                    .length = 24,
                    .my_disc = r_disc,
                    .your_disc = if (s.remote_disc == 0 and tick < 20) 0 else s.local_disc,
                    .desired_min_tx_us = remote_tx_us[idx],
                    .required_min_rx_us = remote_rx_us[idx],
                    .required_min_echo_rx_us = remote_echo_us[idx],
                    .auth_type = if (s.auth_enabled) bfd.AUTH_KEYED_SHA1 else 0,
                    .auth_key_id = 1,
                    .auth_seq = remote_seq[idx],
                    .auth_digest = @splat(0),
                };
                const len = bfd.encodeControlPacket(&rpkt, &pkt_buf, auth_key);
                _ = g_engine.processControlPacket(pkt_buf[0..len], auth_key);
            }

            // Echo mode loopback check
            if (!drop_echo and s.echo_active) {
                if (g_engine.processEchoReturn(s.local_disc, s.local_disc)) {
                    total_echo_ok += 1;
                }
            }

            // Inject occasional malformed / bad-version / bad-auth packet to test cold error paths
            if ((splitmix64(&rng) & 0x3FF) == 0) {
                const tx_len = g_engine.buildTxControlPacket(@intCast(idx), false, &tx_buf, auth_key);
                tx_buf[0] ^= 0x40; // corrupt version bits
                if (!g_engine.processControlPacket(tx_buf[0..tx_len], auth_key)) {
                    total_bad_pkts += 1;
                }
                hash = fnvMix(hash, tx_len);
            }
        }
    }

    hash = fnvMix(hash, total_expired);
    hash = fnvMix(hash, total_echo_ok);
    hash = fnvMix(hash, total_bad_pkts);
    for (0..num_sessions) |i| {
        const s = &g_engine.sessions[i];
        hash = fnvMix(hash, @intFromEnum(s.state));
        hash = fnvMix(hash, @intFromEnum(s.local_diag));
        hash = fnvMix(hash, s.transitions);
        hash = fnvMix(hash, s.rx_count);
        hash = fnvMix(hash, s.echo_rx_count);
        hash = fnvMix(hash, s.desired_min_tx_us);
    }

    return hash;
}
