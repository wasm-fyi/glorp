const std = @import("std");

pub const BfdState = enum(u2) {
    admin_down = 0,
    down = 1,
    init = 2,
    up = 3,
};

pub const BfdDiag = enum(u5) {
    none = 0,
    ctrl_detect_expired = 1,
    echo_failed = 2,
    neighbor_signaled_down = 3,
    forwarding_reset = 4,
    path_down = 5,
    concatenated_path_down = 6,
    admin_down = 7,
    reverse_concat_path_down = 8,
};

pub const FLAG_POLL: u8 = 1 << 5;
pub const FLAG_FINAL: u8 = 1 << 4;
pub const FLAG_CPI: u8 = 1 << 3;
pub const FLAG_AUTH: u8 = 1 << 2;
pub const FLAG_DEMAND: u8 = 1 << 1;
pub const FLAG_MPOINT: u8 = 1 << 0;

pub const AUTH_SIMPLE_PASS: u8 = 1;
pub const AUTH_KEYED_SHA1: u8 = 4;

pub const BfdPacket = struct {
    version: u3,
    diag: BfdDiag,
    state: BfdState,
    flags: u6,
    detect_mult: u8,
    length: u8,
    my_disc: u32,
    your_disc: u32,
    desired_min_tx_us: u32,
    required_min_rx_us: u32,
    required_min_echo_rx_us: u32,
    auth_type: u8,
    auth_key_id: u8,
    auth_seq: u32,
    auth_digest: [20]u8,
};

pub const ParseError = error{
    Truncated,
    BadVersion,
    BadLength,
    ZeroDetectMult,
    ZeroMyDiscriminator,
    BadAuth,
};

pub fn encodeControlPacket(pkt: *const BfdPacket, out: []u8, key: []const u8) usize {
    const base_len: usize = 24;
    const has_auth = (pkt.flags & FLAG_AUTH) != 0;
    const auth_len: usize = if (!has_auth) 0 else if (pkt.auth_type == AUTH_SIMPLE_PASS) 12 else 28;
    const total_len = base_len + auth_len;

    out[0] = (@as(u8, pkt.version) << 5) | @as(u8, @intFromEnum(pkt.diag));
    out[1] = (@as(u8, @intFromEnum(pkt.state)) << 6) | @as(u8, pkt.flags);
    out[2] = pkt.detect_mult;
    out[3] = @intCast(total_len);
    std.mem.writeInt(u32, out[4..8], pkt.my_disc, .big);
    std.mem.writeInt(u32, out[8..12], pkt.your_disc, .big);
    std.mem.writeInt(u32, out[12..16], pkt.desired_min_tx_us, .big);
    std.mem.writeInt(u32, out[16..20], pkt.required_min_rx_us, .big);
    std.mem.writeInt(u32, out[20..24], pkt.required_min_echo_rx_us, .big);

    if (has_auth) {
        if (pkt.auth_type == AUTH_SIMPLE_PASS) {
            out[24] = AUTH_SIMPLE_PASS;
            out[25] = 12;
            out[26] = pkt.auth_key_id;
            @memset(out[27..36], 0);
            const cpy: usize = @min(key.len, 9);
            @memcpy(out[27 .. 27 + cpy], key[0..cpy]);
        } else {
            out[24] = AUTH_KEYED_SHA1;
            out[25] = 28;
            out[26] = pkt.auth_key_id;
            out[27] = 0;
            std.mem.writeInt(u32, out[28..32], pkt.auth_seq, .big);
            @memset(out[32..52], 0);
            var h = std.crypto.hash.Sha1.init(.{});
            h.update(out[0..32]);
            h.update(key);
            var digest: [20]u8 = undefined;
            h.final(&digest);
            @memcpy(out[32..52], &digest);
        }
    }

    return total_len;
}

pub fn decodeControlPacket(raw: []const u8, key: []const u8) ParseError!BfdPacket {
    if (raw.len < 24) {
        @branchHint(.unlikely);
        return ParseError.Truncated;
    }
    const ver: u3 = @intCast(raw[0] >> 5);
    if (ver != 1) {
        @branchHint(.unlikely);
        return ParseError.BadVersion;
    }
    const diag_raw: u5 = @intCast(raw[0] & 0x1F);
    const diag: BfdDiag = switch (diag_raw) {
        0 => .none,
        1 => .ctrl_detect_expired,
        2 => .echo_failed,
        3 => .neighbor_signaled_down,
        4 => .forwarding_reset,
        5 => .path_down,
        6 => .concatenated_path_down,
        7 => .admin_down,
        8 => .reverse_concat_path_down,
        else => .none,
    };
    const sta: BfdState = @enumFromInt(@as(u2, @intCast(raw[1] >> 6)));
    const flags: u6 = @intCast(raw[1] & 0x3F);
    const detect_mult = raw[2];
    const length = raw[3];

    if (detect_mult == 0) {
        @branchHint(.unlikely);
        return ParseError.ZeroDetectMult;
    }
    if (length < 24 or length > raw.len) {
        @branchHint(.unlikely);
        return ParseError.BadLength;
    }

    const my_disc = std.mem.readInt(u32, raw[4..8], .big);
    if (my_disc == 0) {
        @branchHint(.unlikely);
        return ParseError.ZeroMyDiscriminator;
    }

    var pkt = BfdPacket{
        .version = ver,
        .diag = diag,
        .state = sta,
        .flags = flags,
        .detect_mult = detect_mult,
        .length = length,
        .my_disc = my_disc,
        .your_disc = std.mem.readInt(u32, raw[8..12], .big),
        .desired_min_tx_us = std.mem.readInt(u32, raw[12..16], .big),
        .required_min_rx_us = std.mem.readInt(u32, raw[16..20], .big),
        .required_min_echo_rx_us = std.mem.readInt(u32, raw[20..24], .big),
        .auth_type = 0,
        .auth_key_id = 0,
        .auth_seq = 0,
        .auth_digest = @splat(0),
    };

    if ((flags & FLAG_AUTH) != 0) {
        if (length < 28) {
            @branchHint(.unlikely);
            return ParseError.BadAuth;
        }
        pkt.auth_type = raw[24];
        const alen = raw[25];
        pkt.auth_key_id = raw[26];
        if (24 + alen > length) {
            @branchHint(.unlikely);
            return ParseError.BadAuth;
        }
        if (pkt.auth_type == AUTH_SIMPLE_PASS) {
            if (alen < 4) return ParseError.BadAuth;
            const cpy: usize = @min(key.len, alen - 3);
            if (!std.mem.eql(u8, raw[27 .. 27 + cpy], key[0..cpy])) {
                return ParseError.BadAuth;
            }
        } else if (pkt.auth_type == AUTH_KEYED_SHA1) {
            if (alen != 28) return ParseError.BadAuth;
            pkt.auth_seq = std.mem.readInt(u32, raw[28..32], .big);
            var hdr_copy: [32]u8 = undefined;
            @memcpy(&hdr_copy, raw[0..32]);
            var h = std.crypto.hash.Sha1.init(.{});
            h.update(&hdr_copy);
            h.update(key);
            var expected: [20]u8 = undefined;
            h.final(&expected);
            if (!std.mem.eql(u8, raw[32..52], &expected)) {
                return ParseError.BadAuth;
            }
            @memcpy(&pkt.auth_digest, raw[32..52]);
        }
    }

    return pkt;
}

pub const BfdSession = struct {
    occupied: bool,
    local_disc: u32,
    remote_disc: u32,
    state: BfdState,
    remote_state: BfdState,
    local_diag: BfdDiag,
    desired_min_tx_us: u32,
    required_min_rx_us: u32,
    required_min_echo_rx_us: u32,
    remote_desired_min_tx_us: u32,
    remote_min_rx_us: u32,
    remote_min_echo_rx_us: u32,
    detect_mult: u8,
    remote_detect_mult: u8,
    poll_active: bool,
    demand_mode: bool,
    echo_active: bool,
    auth_enabled: bool,
    last_rx_tick: u32,
    last_echo_tick: u32,
    detect_deadline_tick: u32,
    echo_deadline_tick: u32,
    wheel_next: u16,
    wheel_prev: u16,
    wheel_slot: u16,
    transitions: u32,
    rx_count: u32,
    echo_rx_count: u32,
};

pub const MAX_SESSIONS: usize = 128;
pub const HASH_CAP: usize = 256;
pub const WHEEL_SLOTS: usize = 256;
pub const TICK_US: u32 = 100; // 100 microseconds per wheel tick
pub const INVALID_IDX: u16 = 0xFFFF;

pub const BfdEngine = struct {
    sessions: [MAX_SESSIONS]BfdSession,
    session_count: usize,
    disc_hash: [HASH_CAP]u16,
    wheel_heads: [WHEEL_SLOTS]u16,
    current_tick: u32,

    pub fn init(self: *BfdEngine) void {
        self.session_count = 0;
        self.current_tick = 0;
        @memset(&self.disc_hash, INVALID_IDX);
        @memset(&self.wheel_heads, INVALID_IDX);
        for (&self.sessions) |*s| {
            s.occupied = false;
            s.wheel_next = INVALID_IDX;
            s.wheel_prev = INVALID_IDX;
            s.wheel_slot = INVALID_IDX;
        }
    }

    fn hashDisc(d: u32) usize {
        var x = d *% 0x9e3779b1;
        x ^= x >> 16;
        return @intCast(x & (HASH_CAP - 1));
    }

    pub fn createSession(
        self: *BfdEngine,
        local_disc: u32,
        desired_tx_us: u32,
        required_rx_us: u32,
        echo_rx_us: u32,
        detect_mult: u8,
        auth_enabled: bool,
    ) ?u16 {
        if (self.session_count >= MAX_SESSIONS) return null;
        const idx: u16 = @intCast(self.session_count);
        self.session_count += 1;

        self.sessions[idx] = .{
            .occupied = true,
            .local_disc = local_disc,
            .remote_disc = 0,
            .state = .down,
            .remote_state = .down,
            .local_diag = .none,
            .desired_min_tx_us = desired_tx_us,
            .required_min_rx_us = required_rx_us,
            .required_min_echo_rx_us = echo_rx_us,
            .remote_desired_min_tx_us = 1_000_000,
            .remote_min_rx_us = 1,
            .remote_min_echo_rx_us = 0,
            .detect_mult = detect_mult,
            .remote_detect_mult = detect_mult,
            .poll_active = false,
            .demand_mode = false,
            .echo_active = false,
            .auth_enabled = auth_enabled,
            .last_rx_tick = 0,
            .last_echo_tick = 0,
            .detect_deadline_tick = 0,
            .echo_deadline_tick = 0,
            .wheel_next = INVALID_IDX,
            .wheel_prev = INVALID_IDX,
            .wheel_slot = INVALID_IDX,
            .transitions = 0,
            .rx_count = 0,
            .echo_rx_count = 0,
        };

        var slot = hashDisc(local_disc);
        while (self.disc_hash[slot] != INVALID_IDX) {
            slot = (slot + 1) & (HASH_CAP - 1);
        }
        self.disc_hash[slot] = idx;
        return idx;
    }

    pub fn lookupByDisc(self: *const BfdEngine, disc: u32) ?u16 {
        var slot = hashDisc(disc);
        for (0..HASH_CAP) |_| {
            const idx = self.disc_hash[slot];
            if (idx == INVALID_IDX) return null;
            if (self.sessions[idx].local_disc == disc) {
                @branchHint(.likely);
                return idx;
            }
            slot = (slot + 1) & (HASH_CAP - 1);
        }
        return null;
    }

    fn wheelDetach(self: *BfdEngine, idx: u16) void {
        const s = &self.sessions[idx];
        if (s.wheel_slot == INVALID_IDX) return;
        if (s.wheel_prev != INVALID_IDX) {
            self.sessions[s.wheel_prev].wheel_next = s.wheel_next;
        } else {
            self.wheel_heads[s.wheel_slot] = s.wheel_next;
        }
        if (s.wheel_next != INVALID_IDX) {
            self.sessions[s.wheel_next].wheel_prev = s.wheel_prev;
        }
        s.wheel_next = INVALID_IDX;
        s.wheel_prev = INVALID_IDX;
        s.wheel_slot = INVALID_IDX;
    }

    fn wheelSchedule(self: *BfdEngine, idx: u16, deadline_tick: u32) void {
        self.wheelDetach(idx);
        const slot: u16 = @intCast(deadline_tick & (WHEEL_SLOTS - 1));
        const head = self.wheel_heads[slot];
        self.sessions[idx].wheel_slot = slot;
        self.sessions[idx].wheel_prev = INVALID_IDX;
        self.sessions[idx].wheel_next = head;
        if (head != INVALID_IDX) {
            self.sessions[head].wheel_prev = idx;
        }
        self.wheel_heads[slot] = idx;
    }

    fn recomputeDetectDeadline(self: *BfdEngine, idx: u16) void {
        const s = &self.sessions[idx];
        if (s.state == .down or s.state == .admin_down) {
            self.wheelDetach(idx);
            return;
        }
        const neg_interval_us = @max(s.required_min_rx_us, s.remote_desired_min_tx_us);
        const detect_us = neg_interval_us * @as(u32, s.remote_detect_mult);
        const ticks = @max(1, (detect_us + TICK_US - 1) / TICK_US);
        s.detect_deadline_tick = self.current_tick + ticks;

        var earliest = s.detect_deadline_tick;
        if (s.echo_active and s.required_min_echo_rx_us > 0) {
            const echo_us = @max(s.required_min_echo_rx_us, s.remote_min_echo_rx_us) * @as(u32, s.detect_mult);
            const eticks = @max(1, (echo_us + TICK_US - 1) / TICK_US);
            s.echo_deadline_tick = s.last_echo_tick + eticks;
            if (s.echo_deadline_tick < earliest) earliest = s.echo_deadline_tick;
        }
        self.wheelSchedule(idx, earliest);
    }

    /// RFC 5880 Section 6.8.6 Receive BFD Control Packet FSM
    pub fn processControlPacket(self: *BfdEngine, raw: []const u8, key: []const u8) bool {
        const pkt = decodeControlPacket(raw, key) catch {
            @branchHint(.unlikely);
            return false;
        };

        const idx = if (pkt.your_disc != 0)
            self.lookupByDisc(pkt.your_disc)
        else blk: {
            // Initial bootstrap lookup by remote discriminator hint
            var found: ?u16 = null;
            for (0..self.session_count) |i| {
                if (self.sessions[i].remote_disc == pkt.my_disc or self.sessions[i].remote_disc == 0) {
                    if (self.sessions[i].local_disc == (pkt.my_disc ^ 0xA5A50000)) {
                        found = @intCast(i);
                        break;
                    }
                }
            }
            break :blk found;
        };

        const s_idx = idx orelse return false;
        const s = &self.sessions[s_idx];
        s.rx_count += 1;
        s.last_rx_tick = self.current_tick;
        s.remote_disc = pkt.my_disc;
        s.remote_state = pkt.state;
        s.remote_desired_min_tx_us = pkt.desired_min_tx_us;
        s.remote_min_rx_us = pkt.required_min_rx_us;
        s.remote_min_echo_rx_us = pkt.required_min_echo_rx_us;
        s.remote_detect_mult = pkt.detect_mult;
        s.demand_mode = (pkt.flags & FLAG_DEMAND) != 0 and s.state == .up and pkt.state == .up;

        if ((pkt.flags & FLAG_FINAL) != 0 and s.poll_active) {
            s.poll_active = false;
        }

        const old_state = s.state;
        if (s.state == .admin_down) {
            return true;
        }

        if (pkt.state == .admin_down) {
            if (s.state != .down) {
                s.local_diag = .neighbor_signaled_down;
                s.state = .down;
            }
        } else {
            switch (s.state) {
                .down => {
                    if (pkt.state == .down) {
                        s.state = .init;
                    } else if (pkt.state == .init) {
                        s.state = .up;
                    }
                },
                .init => {
                    if (pkt.state == .init or pkt.state == .up) {
                        s.state = .up;
                    }
                },
                .up => {
                    if (pkt.state == .down) {
                        s.local_diag = .neighbor_signaled_down;
                        s.state = .down;
                    }
                },
                .admin_down => {},
            }
        }

        if (s.state != old_state) {
            s.transitions += 1;
            if (s.state == .up) {
                s.last_echo_tick = self.current_tick;
                s.echo_active = (s.required_min_echo_rx_us > 0 and pkt.required_min_echo_rx_us > 0);
            } else {
                s.echo_active = false;
            }
        }

        self.recomputeDetectDeadline(s_idx);
        return true;
    }

    pub fn processEchoReturn(self: *BfdEngine, local_disc: u32, payload_disc: u32) bool {
        if (local_disc != payload_disc) {
            @branchHint(.unlikely);
            return false;
        }
        const idx = self.lookupByDisc(local_disc) orelse return false;
        const s = &self.sessions[idx];
        if (s.state != .up or !s.echo_active) return false;
        s.last_echo_tick = self.current_tick;
        s.echo_rx_count += 1;
        self.recomputeDetectDeadline(idx);
        return true;
    }

    pub fn initiatePoll(self: *BfdEngine, idx: u16, new_tx_us: u32, new_rx_us: u32) void {
        const s = &self.sessions[idx];
        s.desired_min_tx_us = new_tx_us;
        s.required_min_rx_us = new_rx_us;
        s.poll_active = true;
    }

    pub fn buildTxControlPacket(self: *const BfdEngine, idx: u16, final_reply: bool, out: []u8, key: []const u8) usize {
        const s = &self.sessions[idx];
        var flags: u6 = FLAG_CPI;
        if (s.poll_active) flags |= @intCast(FLAG_POLL);
        if (final_reply) flags |= @intCast(FLAG_FINAL);
        if (s.demand_mode) flags |= @intCast(FLAG_DEMAND);
        if (s.auth_enabled) flags |= @intCast(FLAG_AUTH);

        const pkt = BfdPacket{
            .version = 1,
            .diag = s.local_diag,
            .state = s.state,
            .flags = flags,
            .detect_mult = s.detect_mult,
            .length = 24,
            .my_disc = s.local_disc,
            .your_disc = s.remote_disc,
            .desired_min_tx_us = s.desired_min_tx_us,
            .required_min_rx_us = s.required_min_rx_us,
            .required_min_echo_rx_us = s.required_min_echo_rx_us,
            .auth_type = if (s.auth_enabled) AUTH_KEYED_SHA1 else 0,
            .auth_key_id = 1,
            .auth_seq = s.rx_count + 1,
            .auth_digest = @splat(0),
        };
        return encodeControlPacket(&pkt, out, key);
    }

    pub fn advanceTick(self: *BfdEngine) u32 {
        self.current_tick += 1;
        const slot: usize = @intCast(self.current_tick & (WHEEL_SLOTS - 1));
        var expired: u32 = 0;

        var cur = self.wheel_heads[slot];
        while (cur != INVALID_IDX) {
            const next = self.sessions[cur].wheel_next;
            const s = &self.sessions[cur];

            if (s.state == .init or s.state == .up) {
                if (self.current_tick >= s.detect_deadline_tick) {
                    s.local_diag = .ctrl_detect_expired;
                    s.state = .down;
                    s.echo_active = false;
                    s.transitions += 1;
                    self.wheelDetach(cur);
                    expired += 1;
                } else if (s.echo_active and self.current_tick >= s.echo_deadline_tick) {
                    s.local_diag = .echo_failed;
                    s.state = .down;
                    s.echo_active = false;
                    s.transitions += 1;
                    self.wheelDetach(cur);
                    expired += 1;
                } else {
                    // Re-bucket if deadline is more than WHEEL_SLOTS away
                    var earliest = s.detect_deadline_tick;
                    if (s.echo_active and s.echo_deadline_tick < earliest) earliest = s.echo_deadline_tick;
                    self.wheelSchedule(cur, earliest);
                }
            } else {
                self.wheelDetach(cur);
            }
            cur = next;
        }
        return expired;
    }
};
