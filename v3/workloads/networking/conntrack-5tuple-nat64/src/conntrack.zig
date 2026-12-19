const std = @import("std");
const nat64 = @import("nat64.zig");
const tw = @import("timing_wheel.zig");

pub const MAX_FLOWS: usize = 1 << 20;      // 1,048,576 flow slots in memory64
pub const HASH_BUCKETS: usize = 1 << 21;   // 2,097,152 buckets (50% max load)
pub const INVALID_FLOW: u32 = tw.INVALID_FLOW;

pub const TcpState = enum(u4) {
    free = 0,
    syn_sent = 1,
    syn_recv = 2,
    established = 3,
    fin_wait = 4,
    time_wait = 5,
    udp_active = 6,
    icmp_active = 7,
};

/// 64-byte compact flow entry (1M entries = 64 MiB in memory64)
pub const FlowEntry = extern struct {
    src_v6: [16]u8,
    dst_v6: [16]u8,
    xlate_src_v4: u32,
    xlate_dst_v4: u32,
    src_port: u16,
    dst_port: u16,
    xlate_port: u16,
    proto: u8,
    flags_state: u8, // low 4 bits: TcpState, bit 4: in_wheel, bits 5..6: wheel_lvl
    wheel_next: u32,
    wheel_prev: u32,
    expire_tick: u32,
    pkt_bytes: u32,
};

comptime {
    if (@sizeOf(FlowEntry) != 64) @compileError("FlowEntry must be 64 bytes");
}

pub const ConntrackTable = struct {
    flows: [MAX_FLOWS]FlowEntry,
    fwd_buckets: [HASH_BUCKETS]u32,
    rev_buckets: [HASH_BUCKETS]u32,
    wheel: tw.TimingWheel,
    alloc_cursor: u32,
    free_head: u32,
    active_count: u32,
    total_inserted: u64,
    total_expired: u64,
    next_nat_port: u16,

    pub fn init(self: *ConntrackTable) void {
        @memset(&self.fwd_buckets, INVALID_FLOW);
        @memset(&self.rev_buckets, INVALID_FLOW);
        self.wheel.init();
        self.alloc_cursor = 0;
        self.free_head = INVALID_FLOW;
        self.active_count = 0;
        self.total_inserted = 0;
        self.total_expired = 0;
        self.next_nat_port = 1024;
    }

    inline fn getState(e: *const FlowEntry) TcpState {
        return @enumFromInt(@as(u4, @intCast(e.flags_state & 0x0F)));
    }

    inline fn setState(e: *FlowEntry, st: TcpState) void {
        e.flags_state = (e.flags_state & 0xF0) | @as(u8, @intFromEnum(st));
    }

    inline fn hashFwd(src_v6: *const [16]u8, dst_v6: *const [16]u8, sport: u16, dport: u16, proto: u8) u32 {
        var key: [37]u8 = undefined;
        @memcpy(key[0..16], src_v6);
        @memcpy(key[16..32], dst_v6);
        key[32] = @intCast(sport & 0xFF);
        key[33] = @intCast(sport >> 8);
        key[34] = @intCast(dport & 0xFF);
        key[35] = @intCast(dport >> 8);
        key[36] = proto;
        return @intCast(std.hash.Wyhash.hash(0x6052_6464, &key) & (HASH_BUCKETS - 1));
    }

    inline fn hashRev(src_v4: u32, dst_v4: u32, xport: u16, dport: u16, proto: u8) u32 {
        var x: u64 = (@as(u64, src_v4) << 32) | @as(u64, dst_v4);
        x ^= (@as(u64, xport) << 40) | (@as(u64, dport) << 16) | @as(u64, proto);
        x *%= 0x9e3779b97f4a7c15;
        x ^= x >> 31;
        x *%= 0xbf58476d1ce4e5b9;
        return @intCast(x & (HASH_BUCKETS - 1));
    }

    fn wheelDetach(self: *ConntrackTable, idx: u32) void {
        const e = &self.flows[idx];
        if ((e.flags_state & 0x10) == 0) return;
        const b = tw.TimingWheel.bucketFor(self.wheel.current_tick, e.expire_tick);
        const lvl = (e.flags_state >> 5) & 0x03;
        _ = b;
        // Search slot from stored expire_tick
        const slot: usize = switch (lvl) {
            0 => @intCast(e.expire_tick & tw.WHEEL_MASK),
            1 => @intCast((e.expire_tick >> 8) & tw.WHEEL_MASK),
            2 => @intCast((e.expire_tick >> 16) & tw.WHEEL_MASK),
            else => @intCast((e.expire_tick >> 24) & tw.WHEEL_MASK),
        };
        if (e.wheel_prev != INVALID_FLOW) {
            self.flows[e.wheel_prev].wheel_next = e.wheel_next;
        } else {
            self.wheel.heads[lvl][slot] = e.wheel_next;
        }
        if (e.wheel_next != INVALID_FLOW) {
            self.flows[e.wheel_next].wheel_prev = e.wheel_prev;
        }
        e.wheel_next = INVALID_FLOW;
        e.wheel_prev = INVALID_FLOW;
        e.flags_state &= 0x0F;
    }

    fn wheelAttach(self: *ConntrackTable, idx: u32, expire_tick: u32) void {
        self.wheelDetach(idx);
        const b = tw.TimingWheel.bucketFor(self.wheel.current_tick, expire_tick);
        const head = self.wheel.heads[b.lvl][b.slot];
        const e = &self.flows[idx];
        e.expire_tick = expire_tick;
        e.wheel_prev = INVALID_FLOW;
        e.wheel_next = head;
        e.flags_state = (e.flags_state & 0x0F) | 0x10 | (b.lvl << 5);
        if (head != INVALID_FLOW) {
            self.flows[head].wheel_prev = idx;
        }
        self.wheel.heads[b.lvl][b.slot] = idx;
    }

    pub fn lookupForward(
        self: *const ConntrackTable,
        src_v6: *const [16]u8,
        dst_v6: *const [16]u8,
        sport: u16,
        dport: u16,
        proto: u8,
    ) ?u32 {
        var b = hashFwd(src_v6, dst_v6, sport, dport, proto);
        for (0..64) |_| {
            const idx = self.fwd_buckets[b];
            if (idx == INVALID_FLOW) return null;
            if (idx != INVALID_FLOW - 1) {
                const e = &self.flows[idx];
                if (getState(e) != .free and e.src_port == sport and e.dst_port == dport and e.proto == proto) {
                    if (std.mem.eql(u8, &e.src_v6, src_v6) and std.mem.eql(u8, &e.dst_v6, dst_v6)) {
                        return idx;
                    }
                }
            }
            b = (b + 1) & @as(u32, HASH_BUCKETS - 1);
        }
        return null;
    }

    pub fn lookupReverse(
        self: *const ConntrackTable,
        src_v4: u32,
        dst_v4: u32,
        xport: u16,
        dport: u16,
        proto: u8,
    ) ?u32 {
        var b = hashRev(src_v4, dst_v4, xport, dport, proto);
        for (0..64) |_| {
            const idx = self.rev_buckets[b];
            if (idx == INVALID_FLOW) return null;
            if (idx != INVALID_FLOW - 1) {
                const e = &self.flows[idx];
                if (getState(e) != .free and e.xlate_src_v4 == src_v4 and e.xlate_dst_v4 == dst_v4 and e.xlate_port == xport and e.dst_port == dport and e.proto == proto) {
                    return idx;
                }
            }
            b = (b + 1) & @as(u32, HASH_BUCKETS - 1);
        }
        return null;
    }

    fn allocSlot(self: *ConntrackTable) ?u32 {
        if (self.free_head != INVALID_FLOW) {
            const idx = self.free_head;
            self.free_head = self.flows[idx].wheel_next;
            return idx;
        }
        if (self.alloc_cursor < MAX_FLOWS) {
            const idx = self.alloc_cursor;
            self.alloc_cursor += 1;
            return idx;
        }
        return null;
    }

    pub fn insertFlow(
        self: *ConntrackTable,
        src_v6: *const [16]u8,
        dst_v6: *const [16]u8,
        xlate_src_v4: u32,
        xlate_dst_v4: u32,
        sport: u16,
        dport: u16,
        proto: u8,
        ttl_ticks: u32,
        pkt_len: u32,
    ) ?u32 {
        const idx = self.allocSlot() orelse return null;
        const xport = self.next_nat_port;
        self.next_nat_port = if (self.next_nat_port == 65534) 1024 else self.next_nat_port + 1;

        const init_state: TcpState = switch (proto) {
            6 => .syn_sent,
            17 => .udp_active,
            else => .icmp_active,
        };

        self.flows[idx] = .{
            .src_v6 = src_v6.*,
            .dst_v6 = dst_v6.*,
            .xlate_src_v4 = xlate_src_v4,
            .xlate_dst_v4 = xlate_dst_v4,
            .src_port = sport,
            .dst_port = dport,
            .xlate_port = xport,
            .proto = proto,
            .flags_state = @intFromEnum(init_state),
            .wheel_next = INVALID_FLOW,
            .wheel_prev = INVALID_FLOW,
            .expire_tick = 0,
            .pkt_bytes = pkt_len,
        };

        // Insert into forward table
        var fb = hashFwd(src_v6, dst_v6, sport, dport, proto);
        for (0..64) |_| {
            if (self.fwd_buckets[fb] == INVALID_FLOW or self.fwd_buckets[fb] == INVALID_FLOW - 1) {
                self.fwd_buckets[fb] = idx;
                break;
            }
            fb = (fb + 1) & @as(u32, HASH_BUCKETS - 1);
        }

        // Insert into reverse table
        var rb = hashRev(xlate_src_v4, xlate_dst_v4, xport, dport, proto);
        for (0..64) |_| {
            if (self.rev_buckets[rb] == INVALID_FLOW or self.rev_buckets[rb] == INVALID_FLOW - 1) {
                self.rev_buckets[rb] = idx;
                break;
            }
            rb = (rb + 1) & @as(u32, HASH_BUCKETS - 1);
        }

        self.wheelAttach(idx, self.wheel.current_tick + ttl_ticks);
        self.active_count += 1;
        self.total_inserted += 1;
        return idx;
    }

    pub fn transitionFlow(self: *ConntrackTable, idx: u32, tcp_flags: u8, bytes: u32, ttl_ticks: u32) void {
        const e = &self.flows[idx];
        e.pkt_bytes +%= bytes;
        if (e.proto == 6) {
            const st = getState(e);
            if ((tcp_flags & 0x04) != 0) { // RST
                setState(e, .time_wait);
            } else if ((tcp_flags & 0x01) != 0) { // FIN
                setState(e, if (st == .established) .fin_wait else .time_wait);
            } else if ((tcp_flags & 0x10) != 0 and st == .syn_sent) { // ACK
                setState(e, .established);
            }
        }
        self.wheelAttach(idx, self.wheel.current_tick + ttl_ticks);
    }

    fn expireEntry(self: *ConntrackTable, idx: u32) void {
        const e = &self.flows[idx];
        // Tombstone forward & reverse hash entries
        var fb = hashFwd(&e.src_v6, &e.dst_v6, e.src_port, e.dst_port, e.proto);
        for (0..64) |_| {
            if (self.fwd_buckets[fb] == idx) {
                self.fwd_buckets[fb] = INVALID_FLOW - 1;
                break;
            }
            if (self.fwd_buckets[fb] == INVALID_FLOW) break;
            fb = (fb + 1) & @as(u32, HASH_BUCKETS - 1);
        }

        var rb = hashRev(e.xlate_src_v4, e.xlate_dst_v4, e.xlate_port, e.dst_port, e.proto);
        for (0..64) |_| {
            if (self.rev_buckets[rb] == idx) {
                self.rev_buckets[rb] = INVALID_FLOW - 1;
                break;
            }
            if (self.rev_buckets[rb] == INVALID_FLOW) break;
            rb = (rb + 1) & @as(u32, HASH_BUCKETS - 1);
        }

        e.flags_state = @intFromEnum(TcpState.free);
        e.wheel_next = self.free_head;
        e.wheel_prev = INVALID_FLOW;
        self.free_head = idx;
        self.active_count -= 1;
        self.total_expired += 1;
    }

    pub fn advanceTick(self: *ConntrackTable) u32 {
        self.wheel.current_tick += 1;
        const tick = self.wheel.current_tick;
        var expired: u32 = 0;

        // Cascade higher wheel levels on rollover
        if ((tick & tw.WHEEL_MASK) == 0) {
            for (1..tw.NUM_LEVELS) |lvl| {
                const shift: u5 = @intCast(lvl * 8);
                const slot: usize = @intCast((tick >> shift) & tw.WHEEL_MASK);
                var cur = self.wheel.heads[lvl][slot];
                self.wheel.heads[lvl][slot] = INVALID_FLOW;
                while (cur != INVALID_FLOW) {
                    const next = self.flows[cur].wheel_next;
                    self.flows[cur].flags_state &= 0x0F;
                    if (self.flows[cur].expire_tick <= tick) {
                        self.expireEntry(cur);
                        expired += 1;
                    } else {
                        self.wheelAttach(cur, self.flows[cur].expire_tick);
                    }
                    cur = next;
                }
                if (slot != 0) break;
            }
        }

        const slot0: usize = @intCast(tick & tw.WHEEL_MASK);
        var cur = self.wheel.heads[0][slot0];
        self.wheel.heads[0][slot0] = INVALID_FLOW;
        while (cur != INVALID_FLOW) {
            const next = self.flows[cur].wheel_next;
            self.flows[cur].flags_state &= 0x0F;
            self.expireEntry(cur);
            expired += 1;
            cur = next;
        }
        return expired;
    }
};
