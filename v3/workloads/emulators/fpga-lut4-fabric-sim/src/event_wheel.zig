const std = @import("std");
const fabric = @import("fabric.zig");

pub const WHEEL_SLOTS: usize = 64;
pub const SLOT_CAP: usize = 512;

pub const EventKind = enum(u8) {
    eval_clb = 0,
    clk_edge = 1,
    bram_sync = 2,
};

pub const SimEvent = struct {
    tick: u32,
    kind: EventKind,
    target: u16,
    payload: u8,
};

/// Fixed-capacity timing event wheel for cycle-accurate delta + picosecond delay simulation.
/// Zero dynamic allocations during simulation; resets cleanly between invocations.
pub const EventWheel = struct {
    buckets: [WHEEL_SLOTS][SLOT_CAP]SimEvent,
    counts: [WHEEL_SLOTS]u16,
    current_tick: u32,
    total_events: u64,
    dropped_events: u64,

    pub fn reset(self: *EventWheel) void {
        @memset(&self.counts, 0);
        self.current_tick = 0;
        self.total_events = 0;
        self.dropped_events = 0;
    }

    pub fn push(self: *EventWheel, delay: u32, kind: EventKind, target: u16, payload: u8) void {
        const fire_tick = self.current_tick + delay;
        const slot: usize = fire_tick % WHEEL_SLOTS;
        const c = self.counts[slot];
        if (c < SLOT_CAP) {
            self.buckets[slot][c] = .{
                .tick = fire_tick,
                .kind = kind,
                .target = target,
                .payload = payload,
            };
            self.counts[slot] = c + 1;
            self.total_events += 1;
        } else {
            self.dropped_events += 1;
        }
    }

    /// Pop all events scheduled for `current_tick`, leaving future wrapped events if any.
    pub fn drainCurrent(self: *EventWheel, out: []SimEvent) usize {
        const slot: usize = self.current_tick % WHEEL_SLOTS;
        const n = self.counts[slot];
        if (n == 0) return 0;

        var popped: usize = 0;
        var kept: usize = 0;
        for (0..n) |i| {
            const ev = self.buckets[slot][i];
            if (ev.tick == self.current_tick and popped < out.len) {
                out[popped] = ev;
                popped += 1;
            } else {
                self.buckets[slot][kept] = ev;
                kept += 1;
            }
        }
        self.counts[slot] = @intCast(kept);
        return popped;
    }

    pub fn advance(self: *EventWheel) void {
        self.current_tick += 1;
    }
};

/// Propagate combinational changes through the event wheel with bounded delta depth.
pub fn scheduleFanout(wheel: *EventWheel, fab: *const fabric.Fabric, clb_idx: u16, delay: u32) void {
    const c = &fab.cfg[clb_idx];
    const fc = @min(@as(usize, c.fanout_count), 4);
    for (0..fc) |k| {
        wheel.push(delay, .eval_clb, c.fanout_clb[k], 0);
    }
}
