const std = @import("std");
const t = @import("types.zig");

pub const TTEntry = struct {
    hash: u64 = 0,
    phi: u32 = 1,
    delta: u32 = 1,
    best_move: u32 = 0,
    is_or: bool = false,
    valid: bool = false,
};

pub const TranspositionTable = struct {
    entries: []TTEntry,
    mask: usize,
    hits: u64 = 0,
    stores: u64 = 0,

    pub fn init(alloc: std.mem.Allocator, size_pow2: usize) !TranspositionTable {
        const entries = try alloc.alloc(TTEntry, size_pow2);
        @memset(entries, .{});
        return .{
            .entries = entries,
            .mask = size_pow2 - 1,
        };
    }

    pub fn clear(self: *TranspositionTable) void {
        @memset(self.entries, .{});
        self.hits = 0;
        self.stores = 0;
    }

    pub fn lookup(self: *TranspositionTable, hash: u64, is_or: bool) ?TTEntry {
        const idx0 = @as(usize, @truncate(hash)) & self.mask;
        for (0..4) |probe| {
            const idx = (idx0 + probe) & self.mask;
            const e = self.entries[idx];
            if (!e.valid) return null;
            if (e.hash == hash and e.is_or == is_or) {
                self.hits += 1;
                return e;
            }
        }
        return null;
    }

    pub fn store(self: *TranspositionTable, hash: u64, is_or: bool, phi: u32, delta: u32, best_move: u32) void {
        const idx0 = @as(usize, @truncate(hash)) & self.mask;
        var replace_idx: usize = idx0;
        for (0..4) |probe| {
            const idx = (idx0 + probe) & self.mask;
            const e = self.entries[idx];
            if (!e.valid or (e.hash == hash and e.is_or == is_or)) {
                replace_idx = idx;
                break;
            }
            if (probe == 0 or (e.phi != 0 and e.delta != 0)) {
                replace_idx = idx;
            }
        }
        self.entries[replace_idx] = .{
            .hash = hash,
            .phi = phi,
            .delta = delta,
            .best_move = best_move,
            .is_or = is_or,
            .valid = true,
        };
        self.stores += 1;
    }
};
