const std = @import("std");
const leb = @import("leb128.zig");

/// Automerge RLE encoder for optional unsigned integers (`?u64`):
///   count > 0  => repeat next single uleb128 value `count` times
///   count == 0 => null run, followed by uleb128 null count
///   count < 0  => literal run of `-count` distinct uleb128 values
pub const RleU64Encoder = struct {
    writer: leb.ByteWriter,
    literals: std.ArrayList(u64),
    alloc: std.mem.Allocator,
    state: enum { empty, null_run, rep_run, lit_run } = .empty,
    run_val: u64 = 0,
    run_len: usize = 0,

    pub fn init(alloc: std.mem.Allocator) RleU64Encoder {
        return .{
            .writer = leb.ByteWriter.init(alloc),
            .literals = std.ArrayList(u64).empty,
            .alloc = alloc,
        };
    }

    fn flush(self: *RleU64Encoder) !void {
        switch (self.state) {
            .empty => {},
            .null_run => {
                try self.writer.writeSleb128(0);
                try self.writer.writeUleb128(@intCast(self.run_len));
            },
            .rep_run => {
                try self.writer.writeSleb128(@intCast(self.run_len));
                try self.writer.writeUleb128(self.run_val);
            },
            .lit_run => {
                const neg: i64 = -@as(i64, @intCast(self.literals.items.len));
                try self.writer.writeSleb128(neg);
                for (self.literals.items) |v| {
                    try self.writer.writeUleb128(v);
                }
                self.literals.clearRetainingCapacity();
            },
        }
        self.state = .empty;
        self.run_len = 0;
    }

    pub fn append(self: *RleU64Encoder, val: ?u64) !void {
        if (val) |v| {
            switch (self.state) {
                .empty => {
                    self.state = .rep_run;
                    self.run_val = v;
                    self.run_len = 1;
                },
                .null_run => {
                    try self.flush();
                    self.state = .rep_run;
                    self.run_val = v;
                    self.run_len = 1;
                },
                .rep_run => {
                    if (v == self.run_val) {
                        self.run_len += 1;
                    } else if (self.run_len == 1) {
                        self.state = .lit_run;
                        self.literals.clearRetainingCapacity();
                        try self.literals.append(self.alloc, self.run_val);
                        try self.literals.append(self.alloc, v);
                        self.run_len = 0;
                    } else {
                        try self.flush();
                        self.state = .rep_run;
                        self.run_val = v;
                        self.run_len = 1;
                    }
                },
                .lit_run => {
                    const last = self.literals.items[self.literals.items.len - 1];
                    if (v == last) {
                        _ = self.literals.pop();
                        if (self.literals.items.len > 0) {
                            try self.flush();
                        }
                        self.state = .rep_run;
                        self.run_val = v;
                        self.run_len = 2;
                    } else {
                        try self.literals.append(self.alloc, v);
                    }
                },
            }
        } else {
            switch (self.state) {
                .null_run => self.run_len += 1,
                else => {
                    try self.flush();
                    self.state = .null_run;
                    self.run_len = 1;
                },
            }
        }
    }

    pub fn finish(self: *RleU64Encoder) ![]const u8 {
        try self.flush();
        return self.writer.slice();
    }
};

pub fn decodeRleU64(alloc: std.mem.Allocator, bytes: []const u8, expected: usize) ![]?u64 {
    var out = std.ArrayList(?u64).empty;
    try out.ensureTotalCapacity(alloc, expected);
    var r = leb.ByteReader.init(bytes);
    while (r.remaining() > 0) {
        const count = try r.readSleb128();
        if (count == 0) {
            const n = try r.readUleb128();
            for (0..@intCast(n)) |_| try out.append(alloc, null);
        } else if (count > 0) {
            const v = try r.readUleb128();
            for (0..@intCast(count)) |_| try out.append(alloc, v);
        } else {
            const n: usize = @intCast(-count);
            for (0..n) |_| {
                const v = try r.readUleb128();
                try out.append(alloc, v);
            }
        }
    }
    return out.toOwnedSlice(alloc);
}

/// Automerge Delta-RLE encoder for signed deltas of `?i64` counters
pub const DeltaRleEncoder = struct {
    writer: leb.ByteWriter,
    literals: std.ArrayList(i64),
    alloc: std.mem.Allocator,
    abs_state: i64 = 0,
    state: enum { empty, null_run, rep_run, lit_run } = .empty,
    run_delta: i64 = 0,
    run_len: usize = 0,

    pub fn init(alloc: std.mem.Allocator) DeltaRleEncoder {
        return .{
            .writer = leb.ByteWriter.init(alloc),
            .literals = std.ArrayList(i64).empty,
            .alloc = alloc,
        };
    }

    fn flush(self: *DeltaRleEncoder) !void {
        switch (self.state) {
            .empty => {},
            .null_run => {
                try self.writer.writeSleb128(0);
                try self.writer.writeUleb128(@intCast(self.run_len));
            },
            .rep_run => {
                try self.writer.writeSleb128(@intCast(self.run_len));
                try self.writer.writeSleb128(self.run_delta);
            },
            .lit_run => {
                const neg: i64 = -@as(i64, @intCast(self.literals.items.len));
                try self.writer.writeSleb128(neg);
                for (self.literals.items) |d| {
                    try self.writer.writeSleb128(d);
                }
                self.literals.clearRetainingCapacity();
            },
        }
        self.state = .empty;
        self.run_len = 0;
    }

    pub fn append(self: *DeltaRleEncoder, val: ?i64) !void {
        if (val) |v| {
            const delta = v -% self.abs_state;
            self.abs_state = v;
            switch (self.state) {
                .empty => {
                    self.state = .rep_run;
                    self.run_delta = delta;
                    self.run_len = 1;
                },
                .null_run => {
                    try self.flush();
                    self.state = .rep_run;
                    self.run_delta = delta;
                    self.run_len = 1;
                },
                .rep_run => {
                    if (delta == self.run_delta) {
                        self.run_len += 1;
                    } else if (self.run_len == 1) {
                        self.state = .lit_run;
                        self.literals.clearRetainingCapacity();
                        try self.literals.append(self.alloc, self.run_delta);
                        try self.literals.append(self.alloc, delta);
                        self.run_len = 0;
                    } else {
                        try self.flush();
                        self.state = .rep_run;
                        self.run_delta = delta;
                        self.run_len = 1;
                    }
                },
                .lit_run => {
                    const last = self.literals.items[self.literals.items.len - 1];
                    if (delta == last) {
                        _ = self.literals.pop();
                        if (self.literals.items.len > 0) {
                            try self.flush();
                        }
                        self.state = .rep_run;
                        self.run_delta = delta;
                        self.run_len = 2;
                    } else {
                        try self.literals.append(self.alloc, delta);
                    }
                },
            }
        } else {
            switch (self.state) {
                .null_run => self.run_len += 1,
                else => {
                    try self.flush();
                    self.state = .null_run;
                    self.run_len = 1;
                },
            }
        }
    }

    pub fn finish(self: *DeltaRleEncoder) ![]const u8 {
        try self.flush();
        return self.writer.slice();
    }
};

pub fn decodeDeltaRle(alloc: std.mem.Allocator, bytes: []const u8, expected: usize) ![]?i64 {
    var out = std.ArrayList(?i64).empty;
    try out.ensureTotalCapacity(alloc, expected);
    var r = leb.ByteReader.init(bytes);
    var acc: i64 = 0;
    while (r.remaining() > 0) {
        const count = try r.readSleb128();
        if (count == 0) {
            const n = try r.readUleb128();
            for (0..@intCast(n)) |_| try out.append(alloc, null);
        } else if (count > 0) {
            const d = try r.readSleb128();
            for (0..@intCast(count)) |_| {
                acc +%= d;
                try out.append(alloc, acc);
            }
        } else {
            const n: usize = @intCast(-count);
            for (0..n) |_| {
                const d = try r.readSleb128();
                acc +%= d;
                try out.append(alloc, acc);
            }
        }
    }
    return out.toOwnedSlice(alloc);
}

/// Automerge Boolean RLE encoder (alternating false, true, false, ... run lengths)
pub const BoolRleEncoder = struct {
    writer: leb.ByteWriter,
    cur_val: bool = false,
    run_len: u64 = 0,

    pub fn init(alloc: std.mem.Allocator) BoolRleEncoder {
        return .{ .writer = leb.ByteWriter.init(alloc) };
    }

    pub fn append(self: *BoolRleEncoder, b: bool) !void {
        if (b == self.cur_val) {
            self.run_len += 1;
        } else {
            try self.writer.writeUleb128(self.run_len);
            self.cur_val = b;
            self.run_len = 1;
        }
    }

    pub fn finish(self: *BoolRleEncoder) ![]const u8 {
        if (self.run_len > 0) {
            try self.writer.writeUleb128(self.run_len);
        }
        return self.writer.slice();
    }
};

pub fn decodeBoolRle(alloc: std.mem.Allocator, bytes: []const u8, expected: usize) ![]bool {
    var out = std.ArrayList(bool).empty;
    try out.ensureTotalCapacity(alloc, expected);
    var r = leb.ByteReader.init(bytes);
    var cur = false;
    while (r.remaining() > 0) {
        const n = try r.readUleb128();
        for (0..@intCast(n)) |_| try out.append(alloc, cur);
        cur = !cur;
    }
    return out.toOwnedSlice(alloc);
}

/// SIMD-accelerated Bloom filter OR merge & overlap estimation over 256-byte sync filters
pub fn simdBloomOr(dst: *[256]u8, src: *const [256]u8) void {
    const Vec16 = @Vector(16, u8);
    var i: usize = 0;
    while (i < 256) : (i += 16) {
        const a: Vec16 = dst[i..][0..16].*;
        const b: Vec16 = src[i..][0..16].*;
        dst[i..][0..16].* = a | b;
    }
}

pub extern "rle_simd" fn rle_simd_count_runs(ptr: [*]const u32, len: u64) u64;
pub extern "rle_simd" fn rle_simd_column_score(ptr: [*]const u8, len: u64) u64;

/// SIMD + relaxed-SIMD integer dot-product telemetry over columnar buffers (bit-exact across V8/Wasmtime)
pub fn simdColumnScore(bytes: []const u8) u64 {
    if (bytes.len == 0) return 0;
    return rle_simd_column_score(bytes.ptr, @intCast(bytes.len));
}

/// SIMD-accelerated vectorized prefix scan for equal runs in u32 column slices via relaxed_laneselect
pub fn simdCountEqualRuns(col: []const u32) u64 {
    if (col.len == 0) return 0;
    return rle_simd_count_runs(col.ptr, @intCast(col.len));
}
