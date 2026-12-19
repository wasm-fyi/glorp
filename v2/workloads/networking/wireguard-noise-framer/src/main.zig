const std = @import("std");
const noise = @import("noise.zig");
const pt = @import("peer_table.zig");
const replay = @import("replay.zig");

var g_server_table: pt.PeerTable = undefined;
var g_client_table: pt.PeerTable = undefined;
var g_pkt_buf: [512]u8 = undefined;
var g_plain_buf: [512]u8 = undefined;
var g_dec_buf: [512]u8 = undefined;

fn deriveTestKeypair(seed: u8) struct { priv: [32]u8, pub_key: [32]u8 } {
    var priv: [32]u8 = undefined;
    for (0..32) |i| {
        priv[i] = seed +% @as(u8, @truncate(i * 17 +% 3));
    }
    const pub_key = std.crypto.dh.X25519.recoverPublicKey(priv);
    return .{ .priv = priv, .pub_key = pub_key };
}

fn simdHashSlice(seed: u64, data: []const u8) u64 {
    var acc: @Vector(4, u32) = .{
        @truncate(seed),
        @truncate(seed >> 32),
        0x9E3779B9,
        0x85EBCA6B,
    };
    const mul: @Vector(4, u32) = @splat(0x01000193);
    var i: usize = 0;
    while (i + 16 <= data.len) : (i += 16) {
        const w: @Vector(4, u32) = @bitCast(data[i..][0..16].*);
        acc = (acc ^ w) *% mul;
    }
    var h = seed ^ (@as(u64, acc[0]) << 32 | acc[1]) ^ (@as(u64, acc[2]) << 32 | acc[3]);
    while (i < data.len) : (i += 1) {
        h = (h ^ data[i]) *% 1099511628211;
    }
    return h;
}

pub export fn benchmark() u64 {
    g_server_table = pt.PeerTable.init();
    g_client_table = pt.PeerTable.init();

    const server_kp = deriveTestKeypair(0x5A);
    var hash: u64 = 14695981039346656037;

    // 1. Provision 6 peers and run full Noise_IKpsk2 handshakes + cookie replies
    for (0..6) |p| {
        const peer_kp = deriveTestKeypair(@as(u8, @truncate(0x10 + p * 7)));
        var psk: [32]u8 = undefined;
        for (0..32) |k| psk[k] = @truncate(0xC0 +% p * 11 +% k);

        const c_idx: u32 = @intCast(0x1000 + p);
        const s_idx: u32 = @intCast(0x2000 + p);

        const c_slot = g_client_table.addPeer(.{
            .peer_id = @intCast(p),
            .local_index = c_idx,
            .remote_index = 0,
            .static_priv = peer_kp.priv,
            .static_pub = peer_kp.pub_key,
            .remote_static_pub = server_kp.pub_key,
            .psk = psk,
        }) orelse return 0xBAD00001;

        const s_slot = g_server_table.addPeer(.{
            .peer_id = @intCast(p),
            .local_index = s_idx,
            .remote_index = 0,
            .static_priv = server_kp.priv,
            .static_pub = server_kp.pub_key,
            .remote_static_pub = peer_kp.pub_key,
            .psk = psk,
        }) orelse return 0xBAD00002;

        const ephem_c = deriveTestKeypair(@as(u8, @truncate(0x80 + p * 5)));
        const ephem_s = deriveTestKeypair(@as(u8, @truncate(0xA0 + p * 5)));
        const tai64n: [12]u8 = .{ 0x40, 0, 0, 0, 0x67, 0x12, 0x34, @truncate(p), 0, 0, 0, 1 };

        var init_msg: [noise.INITIATION_LEN]u8 = undefined;
        const init_state = noise.createInitiation(
            c_idx,
            &peer_kp.priv,
            &peer_kp.pub_key,
            &server_kp.pub_key,
            &ephem_c.priv,
            &tai64n,
            null,
            &init_msg,
        ) catch return 0xBAD00003;

        // Server verifies MAC1 + decrypts Initiation
        const decoded_init = noise.processInitiation(&init_msg, &server_kp.priv, &server_kp.pub_key) catch return 0xBAD00004;
        const s_peer = g_server_table.findByRemoteStatic(&decoded_init.initiator_static_pub) orelse return 0xBAD00005;
        s_peer.remote_index = decoded_init.sender_index;

        // Test Cookie Reply (Type 3) under simulated congestion
        var cookie_msg: [noise.COOKIE_REPLY_LEN]u8 = undefined;
        const cookie_val: [16]u8 = @splat(@as(u8, @truncate(0x55 + p)));
        const nonce24: [24]u8 = @splat(@as(u8, @truncate(0x33 + p)));
        noise.createCookieReply(decoded_init.sender_index, &nonce24, &cookie_val, &decoded_init.mac1, &peer_kp.pub_key, &cookie_msg);

        var recovered_cookie: [16]u8 = undefined;
        const cookie_target = noise.decryptCookieReply(&cookie_msg, &decoded_init.mac1, &peer_kp.pub_key, &recovered_cookie) catch return 0xBAD00006;
        if (cookie_target != c_idx or !noise.simdEq16(&cookie_val, &recovered_cookie)) return 0xBAD00007;

        // Server sends Response (Type 2)
        var resp_msg: [noise.RESPONSE_LEN]u8 = undefined;
        const s_keys = noise.createResponse(
            s_idx,
            decoded_init.sender_index,
            &ephem_s.priv,
            &decoded_init.state,
            &decoded_init.initiator_static_pub,
            &s_peer.psk,
            &resp_msg,
        ) catch return 0xBAD00008;

        s_peer.send_key = s_keys.send_key;
        s_peer.recv_key = s_keys.recv_key;
        s_peer.handshake_complete = true;

        // Client verifies Response & derives matching transport keys
        const c_keys = noise.processResponse(
            &resp_msg,
            &init_state,
            &peer_kp.priv,
            &peer_kp.pub_key,
            &g_client_table.peers[c_slot].psk,
        ) catch return 0xBAD00009;

        g_client_table.peers[c_slot].remote_index = s_idx;
        g_client_table.peers[c_slot].send_key = c_keys.send_key;
        g_client_table.peers[c_slot].recv_key = c_keys.recv_key;
        g_client_table.peers[c_slot].handshake_complete = true;
        _ = s_slot;

        hash = simdHashSlice(hash, &s_keys.send_key);
        hash = simdHashSlice(hash, &c_keys.recv_key);
    }

    // 2. Multiplexed Transport Data (Type 4) with OOO bursts, large jumps, replays, and stale packets
    const counters_pattern = [_]u64{
        0, 5, 2, 1, 4, 3, 2, 63, 64, 60, 65, 128, 65, 500, 490, 500,
        2600, 2599, 500, 2601, 2048, 600, 5000, 2952, 4999, 5000,
    };

    for (0..g_client_table.peer_count) |p| {
        const c_peer = &g_client_table.peers[p];
        for (counters_pattern, 0..) |ctr, step| {
            const plen: usize = 64 + ((p * 17 + step * 13) % 128);
            for (0..plen) |b| {
                g_plain_buf[b] = @truncate((ctr *% 31 +% b *% 11 +% p) & 0xFF);
            }
            const pkt_len = noise.sealTransportPacket(c_peer.remote_index, ctr, g_plain_buf[0..plen], &c_peer.send_key, &g_pkt_buf);

            // Multiplex on server by receiver_index
            const recv_idx = std.mem.readInt(u32, g_pkt_buf[4..8], .little);
            const s_peer = g_server_table.findByIndex(recv_idx) orelse return 0xBAD0000A;

            // Pre-check replay before AEAD decrypt (fast drop) or verify AEAD then commit
            const pre = s_peer.window.checkOnly(ctr);
            if (pre == .accepted) {
                const opened = noise.openTransportPacket(g_pkt_buf[0..pkt_len], &s_peer.recv_key, &g_dec_buf) catch return 0xBAD0000B;
                const commit_res = s_peer.window.commit(opened.counter);
                if (commit_res == .accepted) {
                    s_peer.rx_bytes += opened.plain_len;
                    hash = simdHashSlice(hash, g_dec_buf[0..opened.plain_len]);
                }
            } else {
                _ = s_peer.window.commit(ctr);
            }
        }

        // Inject a corrupted transport packet (tampered ciphertext byte) -> must fail AEAD
        const bad_len = noise.sealTransportPacket(c_peer.remote_index, 9001, g_plain_buf[0..48], &c_peer.send_key, &g_pkt_buf);
        g_pkt_buf[20] ^= 0x80;
        const s_peer = g_server_table.findByIndex(c_peer.remote_index) orelse return 0xBAD0000C;
        if (noise.openTransportPacket(g_pkt_buf[0..bad_len], &s_peer.recv_key, &g_dec_buf)) |_| {
            return 0xBAD0000D;
        } else |_| {
            hash = (hash ^ 0xA5A5) *% 1099511628211;
        }

        hash = (hash ^ s_peer.window.accepted_count) *% 1099511628211;
        hash = (hash ^ s_peer.window.duplicate_count) *% 1099511628211;
        hash = (hash ^ s_peer.window.too_old_count) *% 1099511628211;
        hash = (hash ^ @as(u64, s_peer.window.popcount())) *% 1099511628211;
        hash = (hash ^ s_peer.rx_bytes) *% 1099511628211;
    }

    return hash;
}
