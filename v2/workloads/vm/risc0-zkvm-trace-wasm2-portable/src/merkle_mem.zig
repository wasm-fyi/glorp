const std = @import("std");

// RISC Zero-inspired Paged Memory + SHA-256 Merkle Tree Commitment in memory64
pub const PAGE_SIZE: usize = 1024;
pub const NUM_PAGES: usize = 128; // 128 KiB guest physical RAM backed by memory64 Merkle pages
pub const RAM_BYTES: usize = PAGE_SIZE * NUM_PAGES;

pub const PagedMemory = struct {
    ram: [RAM_BYTES]u8 align(64) = @splat(0),
    page_hashes: [NUM_PAGES][32]u8 = undefined,
    dirty: [NUM_PAGES]bool = @splat(true),
    merkle_nodes: [NUM_PAGES * 2][32]u8 = undefined,
    total_reads: u64 = 0,
    total_writes: u64 = 0,
    page_rehashes: u64 = 0,

    pub fn reset(self: *PagedMemory) void {
        @memset(&self.ram, 0);
        @memset(&self.dirty, true);
        self.total_reads = 0;
        self.total_writes = 0;
        self.page_rehashes = 0;
    }

    pub fn loadProgram(self: *PagedMemory, base_addr: u32, words: []const u32) void {
        for (words, 0..) |w, i| {
            self.writeU32(base_addr + @as(u32, @intCast(i * 4)), w);
        }
    }

    pub fn readU32(self: *PagedMemory, addr: u32) u32 {
        self.total_reads += 1;
        const off: usize = @intCast(addr % (RAM_BYTES - 4));
        return std.mem.readInt(u32, self.ram[off..][0..4], .little);
    }

    pub fn writeU32(self: *PagedMemory, addr: u32, val: u32) void {
        self.total_writes += 1;
        const off: usize = @intCast(addr % (RAM_BYTES - 4));
        std.mem.writeInt(u32, self.ram[off..][0..4], val, .little);
        const page = off / PAGE_SIZE;
        self.dirty[page] = true;
    }

    pub fn readU8(self: *PagedMemory, addr: u32) u8 {
        self.total_reads += 1;
        const off: usize = @intCast(addr % RAM_BYTES);
        return self.ram[off];
    }

    pub fn writeU8(self: *PagedMemory, addr: u32, val: u8) void {
        self.total_writes += 1;
        const off: usize = @intCast(addr % RAM_BYTES);
        self.ram[off] = val;
        self.dirty[off / PAGE_SIZE] = true;
    }

    // Recomputes SHA-256 digests only for dirty pages and updates the binary Merkle root
    pub fn commitMerkleRoot(self: *PagedMemory) [32]u8 {
        for (0..NUM_PAGES) |p| {
            if (self.dirty[p]) {
                const start = p * PAGE_SIZE;
                std.crypto.hash.sha2.Sha256.hash(self.ram[start .. start + PAGE_SIZE], &self.page_hashes[p], .{});
                self.merkle_nodes[NUM_PAGES + p] = self.page_hashes[p];
                self.dirty[p] = false;
                self.page_rehashes += 1;
            }
        }
        var idx: usize = NUM_PAGES - 1;
        while (idx >= 1) : (idx -= 1) {
            var h = std.crypto.hash.sha2.Sha256.init(.{});
            h.update(&self.merkle_nodes[idx * 2]);
            h.update(&self.merkle_nodes[idx * 2 + 1]);
            h.final(&self.merkle_nodes[idx]);
        }
        return self.merkle_nodes[1];
    }
};
