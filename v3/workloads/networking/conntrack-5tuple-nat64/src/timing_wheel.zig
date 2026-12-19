pub const WHEEL_BITS: u5 = 8;
pub const WHEEL_SIZE: usize = 1 << WHEEL_BITS; // 256
pub const WHEEL_MASK: u32 = WHEEL_SIZE - 1;
pub const NUM_LEVELS: usize = 4;
pub const INVALID_FLOW: u32 = 0xFFFF_FFFF;

pub const TimingWheel = struct {
    heads: [NUM_LEVELS][WHEEL_SIZE]u32,
    current_tick: u32,

    pub fn init(self: *TimingWheel) void {
        self.current_tick = 0;
        for (0..NUM_LEVELS) |lvl| {
            @memset(&self.heads[lvl], INVALID_FLOW);
        }
    }

    pub fn bucketFor(current_tick: u32, expire_tick: u32) struct { lvl: u8, slot: u8 } {
        const delta = if (expire_tick > current_tick) expire_tick - current_tick else 1;
        if (delta < WHEEL_SIZE) {
            return .{ .lvl = 0, .slot = @intCast(expire_tick & WHEEL_MASK) };
        } else if (delta < (1 << 16)) {
            return .{ .lvl = 1, .slot = @intCast((expire_tick >> 8) & WHEEL_MASK) };
        } else if (delta < (1 << 24)) {
            return .{ .lvl = 2, .slot = @intCast((expire_tick >> 16) & WHEEL_MASK) };
        } else {
            return .{ .lvl = 3, .slot = @intCast((expire_tick >> 24) & WHEEL_MASK) };
        }
    }
};
