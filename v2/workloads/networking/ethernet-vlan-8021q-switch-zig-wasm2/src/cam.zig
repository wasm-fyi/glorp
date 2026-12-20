const std = @import("std");

pub const CAM_BUCKETS: usize = 1024;
pub const CAM_WAYS: usize = 4;
pub const CAM_CAPACITY: usize = CAM_BUCKETS * CAM_WAYS; // 4096 entries

pub const CamKey = struct {
    s_vid: u12,
    c_vid: u12,
    mac: [6]u8,
};

pub const CamEntry = struct {
    valid: bool = false,
    is_static: bool = false,
    s_vid: u12 = 0,
    c_vid: u12 = 0,
    mac: [6]u8 = .{ 0, 0, 0, 0, 0, 0 },
    port: u8 = 0,
    last_seen: u32 = 0,
    move_count: u16 = 0,
};

pub const LearnOutcome = enum(u8) {
    inserted = 0,
    refreshed = 1,
    port_moved = 2,
    evicted_inserted = 3,
    static_locked = 4,
};

pub const MacCamTable = struct {
    entries: [CAM_CAPACITY]CamEntry = @splat(.{}),
    active_count: u32 = 0,
    total_lookups: u64 = 0,
    lookup_hits: u64 = 0,
    port_moves: u64 = 0,
    evictions: u64 = 0,
    aged_out: u64 = 0,

    pub fn reset(self: *MacCamTable) void {
        self.entries = @splat(.{});
        self.active_count = 0;
        self.total_lookups = 0;
        self.lookup_hits = 0;
        self.port_moves = 0;
        self.evictions = 0;
        self.aged_out = 0;
    }

    fn hashKey(key: CamKey) usize {
        var raw: [10]u8 = undefined;
        raw[0] = @truncate(key.s_vid & 0xff);
        raw[1] = @truncate(key.s_vid >> 8);
        raw[2] = @truncate(key.c_vid & 0xff);
        raw[3] = @truncate(key.c_vid >> 8);
        @memcpy(raw[4..10], &key.mac);
        const h = std.hash.Wyhash.hash(0x9e3779b97f4a7c15, &raw);
        return @intCast(h & (CAM_BUCKETS - 1));
    }

    fn matches(e: *const CamEntry, key: CamKey) bool {
        if (!e.valid) return false;
        if (e.s_vid != key.s_vid or e.c_vid != key.c_vid) return false;
        return std.mem.eql(u8, &e.mac, &key.mac);
    }

    pub fn lookup(self: *MacCamTable, key: CamKey) ?u8 {
        self.total_lookups += 1;
        const base = hashKey(key) * CAM_WAYS;
        for (0..CAM_WAYS) |w| {
            const e = &self.entries[base + w];
            if (matches(e, key)) {
                self.lookup_hits += 1;
                return e.port;
            }
        }
        return null;
    }

    pub fn learn(self: *MacCamTable, key: CamKey, port: u8, tick: u32, is_static: bool) LearnOutcome {
        const base = hashKey(key) * CAM_WAYS;
        var empty_idx: ?usize = null;
        var oldest_idx: ?usize = null;
        var oldest_tick: u32 = 0xffff_ffff;

        for (0..CAM_WAYS) |w| {
            const idx = base + w;
            const e = &self.entries[idx];
            if (matches(e, key)) {
                if (e.is_static and e.port != port) {
                    return .static_locked;
                }
                e.last_seen = tick;
                if (e.port != port) {
                    e.port = port;
                    e.move_count +|= 1;
                    self.port_moves += 1;
                    return .port_moved;
                }
                return .refreshed;
            }
            if (!e.valid) {
                if (empty_idx == null) empty_idx = idx;
            } else if (!e.is_static) {
                if (oldest_idx == null or e.last_seen < oldest_tick) {
                    oldest_idx = idx;
                    oldest_tick = e.last_seen;
                }
            }
        }

        if (empty_idx) |idx| {
            self.entries[idx] = .{
                .valid = true,
                .is_static = is_static,
                .s_vid = key.s_vid,
                .c_vid = key.c_vid,
                .mac = key.mac,
                .port = port,
                .last_seen = tick,
                .move_count = 0,
            };
            self.active_count += 1;
            return .inserted;
        }

        const evict_idx = oldest_idx orelse base;
        if (!self.entries[evict_idx].valid) {
            self.active_count += 1;
        } else {
            self.evictions += 1;
        }
        self.entries[evict_idx] = .{
            .valid = true,
            .is_static = is_static,
            .s_vid = key.s_vid,
            .c_vid = key.c_vid,
            .mac = key.mac,
            .port = port,
            .last_seen = tick,
            .move_count = 0,
        };
        return .evicted_inserted;
    }

    pub fn ageOut(self: *MacCamTable, current_tick: u32, max_age: u32) u32 {
        var swept: u32 = 0;
        for (&self.entries) |*e| {
            if (e.valid and !e.is_static) {
                if (current_tick >= e.last_seen and (current_tick - e.last_seen) >= max_age) {
                    e.valid = false;
                    self.active_count -= 1;
                    self.aged_out += 1;
                    swept += 1;
                }
            }
        }
        return swept;
    }
};
