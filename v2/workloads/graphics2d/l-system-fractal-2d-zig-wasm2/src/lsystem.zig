const std = @import("std");

pub const SymbolKind = enum(u8) {
    forward, // F(len, width): draw segment
    turn_left, // +(deg): rotate CCW
    turn_right, // -(deg): rotate CW
    push, // [: push turtle state
    pop, // ]: pop turtle state
    apex, // A(len, width): parametric growing tip
    stem, // S(len, width): parametric internode
    leaf, // L(size, tint): draw botanical leaf
};

pub const Symbol = struct {
    kind: SymbolKind,
    p1: f32 = 0.0,
    p2: f32 = 0.0,
};

pub const DoubleBuffer = struct {
    buf_a: []Symbol,
    buf_b: []Symbol,
    len_a: usize,
    len_b: usize,
    active_a: bool,

    pub fn init(allocator: std.mem.Allocator, cap: usize) !DoubleBuffer {
        const a = try allocator.alloc(Symbol, cap);
        const b = try allocator.alloc(Symbol, cap);
        return .{
            .buf_a = a,
            .buf_b = b,
            .len_a = 0,
            .len_b = 0,
            .active_a = true,
        };
    }

    pub fn clear(self: *DoubleBuffer) void {
        self.len_a = 0;
        self.len_b = 0;
        self.active_a = true;
    }

    pub fn src(self: *const DoubleBuffer) []const Symbol {
        return if (self.active_a) self.buf_a[0..self.len_a] else self.buf_b[0..self.len_b];
    }

    pub fn pushSrc(self: *DoubleBuffer, sym: Symbol) void {
        if (self.active_a) {
            if (self.len_a < self.buf_a.len) {
                self.buf_a[self.len_a] = sym;
                self.len_a += 1;
            }
        } else {
            if (self.len_b < self.buf_b.len) {
                self.buf_b[self.len_b] = sym;
                self.len_b += 1;
            }
        }
    }

    pub fn beginWrite(self: *DoubleBuffer) void {
        if (self.active_a) {
            self.len_b = 0;
        } else {
            self.len_a = 0;
        }
    }

    pub fn emit(self: *DoubleBuffer, sym: Symbol) void {
        if (self.active_a) {
            if (self.len_b < self.buf_b.len) {
                self.buf_b[self.len_b] = sym;
                self.len_b += 1;
            }
        } else {
            if (self.len_a < self.buf_a.len) {
                self.buf_a[self.len_a] = sym;
                self.len_a += 1;
            }
        }
    }

    pub fn swap(self: *DoubleBuffer) void {
        self.active_a = !self.active_a;
    }
};

pub const Preset = enum(u8) {
    stochastic_fern,
    parametric_canopy,
    barnsley_shrub,
};

pub fn splitMix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn randUnit(rng: *u64) f32 {
    const bits = splitMix64(rng) >> 40; // 24-bit integer
    return @as(f32, @floatFromInt(bits)) / 16777216.0;
}

pub fn seedAxiom(db: *DoubleBuffer, preset: Preset) void {
    db.clear();
    switch (preset) {
        .stochastic_fern => {
            db.pushSrc(.{ .kind = .apex, .p1 = 22.0, .p2 = 2.4 });
        },
        .parametric_canopy => {
            db.pushSrc(.{ .kind = .stem, .p1 = 28.0, .p2 = 3.0 });
            db.pushSrc(.{ .kind = .apex, .p1 = 22.0, .p2 = 2.2 });
        },
        .barnsley_shrub => {
            db.pushSrc(.{ .kind = .forward, .p1 = 16.0, .p2 = 2.2 });
            db.pushSrc(.{ .kind = .apex, .p1 = 18.0, .p2 = 1.9 });
        },
    }
}

pub fn rewriteGeneration(db: *DoubleBuffer, preset: Preset, rng: *u64) void {
    const input = db.src();
    db.beginWrite();

    for (input) |sym| {
        switch (preset) {
            .stochastic_fern => switch (sym.kind) {
                .apex => {
                    const r = randUnit(rng);
                    const jitter = (randUnit(rng) - 0.5) * 6.0;
                    const len = sym.p1;
                    const w = sym.p2;
                    if (r < 0.45) {
                        // Asymmetric left-right fork with central continuation
                        db.emit(.{ .kind = .forward, .p1 = len * 0.65, .p2 = w });
                        db.emit(.{ .kind = .push });
                        db.emit(.{ .kind = .turn_left, .p1 = 26.0 + jitter });
                        db.emit(.{ .kind = .apex, .p1 = len * 0.72, .p2 = w * 0.72 });
                        db.emit(.{ .kind = .pop });
                        db.emit(.{ .kind = .forward, .p1 = len * 0.45, .p2 = w * 0.85 });
                        db.emit(.{ .kind = .push });
                        db.emit(.{ .kind = .turn_right, .p1 = 28.0 - jitter });
                        db.emit(.{ .kind = .apex, .p1 = len * 0.68, .p2 = w * 0.70 });
                        db.emit(.{ .kind = .pop });
                        db.emit(.{ .kind = .leaf, .p1 = 3.2, .p2 = r });
                    } else if (r < 0.82) {
                        // Curved continuation + side pinna
                        db.emit(.{ .kind = .forward, .p1 = len * 0.70, .p2 = w });
                        db.emit(.{ .kind = .turn_right, .p1 = 7.0 + jitter * 0.5 });
                        db.emit(.{ .kind = .push });
                        db.emit(.{ .kind = .turn_left, .p1 = 32.0 });
                        db.emit(.{ .kind = .apex, .p1 = len * 0.62, .p2 = w * 0.68 });
                        db.emit(.{ .kind = .pop });
                        db.emit(.{ .kind = .apex, .p1 = len * 0.80, .p2 = w * 0.78 });
                    } else {
                        // Terminal frond cluster
                        db.emit(.{ .kind = .forward, .p1 = len * 0.60, .p2 = w });
                        db.emit(.{ .kind = .leaf, .p1 = 4.0, .p2 = r });
                        db.emit(.{ .kind = .turn_left, .p1 = 14.0 });
                        db.emit(.{ .kind = .apex, .p1 = len * 0.75, .p2 = w * 0.74 });
                    }
                },
                .forward => {
                    // Slight internode elongation
                    db.emit(.{ .kind = .forward, .p1 = sym.p1 * 1.04, .p2 = sym.p2 });
                },
                else => db.emit(sym),
            },
            .parametric_canopy => switch (sym.kind) {
                .apex => {
                    const r = randUnit(rng);
                    const len = sym.p1;
                    const w = sym.p2;
                    const a1 = 22.0 + (r - 0.5) * 10.0;
                    const a2 = 27.0 - (r - 0.5) * 10.0;
                    db.emit(.{ .kind = .forward, .p1 = len, .p2 = w });
                    db.emit(.{ .kind = .push });
                    db.emit(.{ .kind = .turn_left, .p1 = a1 });
                    db.emit(.{ .kind = .apex, .p1 = len * 0.76, .p2 = w * 0.70 });
                    db.emit(.{ .kind = .pop });
                    db.emit(.{ .kind = .push });
                    db.emit(.{ .kind = .turn_right, .p1 = a2 });
                    db.emit(.{ .kind = .apex, .p1 = len * 0.71, .p2 = w * 0.68 });
                    db.emit(.{ .kind = .pop });
                    db.emit(.{ .kind = .leaf, .p1 = 3.5, .p2 = r });
                },
                .stem => {
                    db.emit(.{ .kind = .forward, .p1 = sym.p1 * 1.08, .p2 = sym.p2 });
                },
                else => db.emit(sym),
            },
            .barnsley_shrub => switch (sym.kind) {
                .apex => {
                    const r = randUnit(rng);
                    const len = sym.p1;
                    const w = sym.p2;
                    db.emit(.{ .kind = .forward, .p1 = len * 0.78, .p2 = w });
                    db.emit(.{ .kind = .push });
                    db.emit(.{ .kind = .turn_left, .p1 = 24.0 + r * 8.0 });
                    db.emit(.{ .kind = .forward, .p1 = len * 0.52, .p2 = w * 0.72 });
                    db.emit(.{ .kind = .leaf, .p1 = 3.6, .p2 = r });
                    db.emit(.{ .kind = .apex, .p1 = len * 0.68, .p2 = w * 0.66 });
                    db.emit(.{ .kind = .pop });
                    db.emit(.{ .kind = .turn_right, .p1 = 16.0 - r * 5.0 });
                    db.emit(.{ .kind = .push });
                    db.emit(.{ .kind = .turn_right, .p1 = 22.0 });
                    db.emit(.{ .kind = .apex, .p1 = len * 0.64, .p2 = w * 0.66 });
                    db.emit(.{ .kind = .pop });
                    db.emit(.{ .kind = .leaf, .p1 = 2.9, .p2 = 1.0 - r });
                },
                else => db.emit(sym),
            },
        }
    }

    db.swap();
}
