const std = @import("std");

pub const DelayLine = struct {
    buf: []f32,
    write_idx: usize,

    pub fn init(alloc: std.mem.Allocator, capacity: usize) !DelayLine {
        const cap = @max(capacity, 4);
        const buf = try alloc.alloc(f32, cap);
        @memset(buf, 0.0);
        return .{
            .buf = buf,
            .write_idx = 0,
        };
    }

    pub fn write(self: *DelayLine, sample: f32) void {
        self.buf[self.write_idx] = sample;
        self.write_idx += 1;
        if (self.write_idx >= self.buf.len) {
            self.write_idx = 0;
        }
    }

    pub fn readTap(self: *const DelayLine, delay_samples: usize) f32 {
        const len = self.buf.len;
        const d = @min(delay_samples, len - 1);
        const idx = if (self.write_idx >= d) self.write_idx - d else self.write_idx + len - d;
        return self.buf[idx];
    }

    pub fn readTapFrac(self: *const DelayLine, delay_samples: f32) f32 {
        const len = self.buf.len;
        const max_d: f32 = @floatFromInt(len - 2);
        const d = std.math.clamp(delay_samples, 1.0, max_d);
        const id: usize = @intFromFloat(d);
        const frac = d - @as(f32, @floatFromInt(id));
        const idx0 = if (self.write_idx >= id) self.write_idx - id else self.write_idx + len - id;
        const idx1 = if (idx0 == 0) len - 1 else idx0 - 1;
        return self.buf[idx0] * (1.0 - frac) + self.buf[idx1] * frac;
    }
};

pub const AllPassDiffuser = struct {
    delay: DelayLine,
    delay_samples: usize,
    gain: f32,

    pub fn init(alloc: std.mem.Allocator, delay_samples: usize, gain: f32) !AllPassDiffuser {
        const d = @max(delay_samples, 2);
        return .{
            .delay = try DelayLine.init(alloc, d + 4),
            .delay_samples = d,
            .gain = gain,
        };
    }

    pub fn process(self: *AllPassDiffuser, x: f32) f32 {
        const delayed = self.delay.readTap(self.delay_samples);
        const v = x - self.gain * delayed;
        self.delay.write(v);
        return delayed + self.gain * v;
    }
};

pub const ModAllPassDiffuser = struct {
    delay: DelayLine,
    base_delay: f32,
    excursion: f32,
    gain: f32,

    pub fn init(alloc: std.mem.Allocator, base_delay: f32, excursion: f32, gain: f32) !ModAllPassDiffuser {
        const cap: usize = @as(usize, @intFromFloat(@ceil(base_delay + excursion))) + 8;
        return .{
            .delay = try DelayLine.init(alloc, cap),
            .base_delay = base_delay,
            .excursion = excursion,
            .gain = gain,
        };
    }

    pub fn process(self: *ModAllPassDiffuser, x: f32, lfo_val: f32) f32 {
        const mod_d = self.base_delay + self.excursion * lfo_val;
        const delayed = self.delay.readTapFrac(mod_d);
        const v = x - self.gain * delayed;
        self.delay.write(v);
        return delayed + self.gain * v;
    }
};

pub const OnePoleFilter = struct {
    z1: f32,
    coeff: f32,

    pub fn init(coeff: f32) OnePoleFilter {
        return .{ .z1 = 0.0, .coeff = std.math.clamp(coeff, 0.0, 1.0) };
    }

    pub fn process(self: *OnePoleFilter, x: f32) f32 {
        self.z1 = self.z1 + self.coeff * (x - self.z1);
        return self.z1;
    }
};
