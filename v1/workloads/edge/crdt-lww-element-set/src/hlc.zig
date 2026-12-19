// 64-bit Hybrid Logical Clock (HLC):
//   bits [63..24] (40 bits): physical time (ms)
//   bits [23..8]  (16 bits): logical counter
//   bits [7..0]   (8 bits):  replica node ID (deterministic tie-breaker)

pub const HlcTimestamp = u64;

pub fn pack(phys_ms: u64, logical: u16, node_id: u8) HlcTimestamp {
    const p: u64 = phys_ms & 0xFF_FFFF_FFFF;
    return (p << 24) | (@as(u64, logical) << 8) | @as(u64, node_id);
}

pub fn physOf(ts: HlcTimestamp) u64 {
    return (ts >> 24) & 0xFF_FFFF_FFFF;
}

pub fn logicalOf(ts: HlcTimestamp) u16 {
    return @truncate((ts >> 8) & 0xFFFF);
}

pub fn nodeOf(ts: HlcTimestamp) u8 {
    return @truncate(ts & 0xFF);
}

pub const HlcClock = struct {
    last_phys: u64,
    last_logical: u16,
    node_id: u8,

    pub fn init(node_id: u8, initial_ms: u64) HlcClock {
        return .{
            .last_phys = initial_ms & 0xFF_FFFF_FFFF,
            .last_logical = 0,
            .node_id = node_id,
        };
    }

    pub fn tickLocal(self: *HlcClock, wall_ms: u64) HlcTimestamp {
        const pt = wall_ms & 0xFF_FFFF_FFFF;
        if (pt > self.last_phys) {
            self.last_phys = pt;
            self.last_logical = 0;
        } else {
            self.last_logical +%= 1;
        }
        return pack(self.last_phys, self.last_logical, self.node_id);
    }

    pub fn receiveRemote(self: *HlcClock, remote_ts: HlcTimestamp, wall_ms: u64) HlcTimestamp {
        const pt = wall_ms & 0xFF_FFFF_FFFF;
        const r_phys = physOf(remote_ts);
        const r_log = logicalOf(remote_ts);

        const prev_phys = self.last_phys;
        const next_phys = @max(prev_phys, @max(r_phys, pt));

        if (next_phys == prev_phys and next_phys == r_phys) {
            self.last_logical = @max(self.last_logical, r_log) +% 1;
        } else if (next_phys == prev_phys) {
            self.last_logical +%= 1;
        } else if (next_phys == r_phys) {
            self.last_logical = r_log +% 1;
        } else {
            self.last_logical = 0;
        }
        self.last_phys = next_phys;
        return pack(self.last_phys, self.last_logical, self.node_id);
    }
};
