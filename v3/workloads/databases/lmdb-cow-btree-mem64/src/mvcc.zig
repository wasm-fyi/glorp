const std = @import("std");

pub const MAX_READERS: usize = 64;
pub const NO_TXN: u64 = 0xFFFF_FFFF_FFFF_FFFF;

pub const ReaderSlot = struct {
    txnid: u64,
    active: u32,
    reader_id: u32,
    meta_idx: u8,
    reads_done: u64,
};

/// Lock-free MVCC Reader Slot Table modeled after LMDB's `MDB_txninfo` lockfile table.
/// Allows multiple concurrent historical snapshots to pin past committed meta-pages while
/// the single writer checks `oldestActiveTxnId` via SIMD reduction before reclaiming pages.
pub const MvccReaderTable = struct {
    slots: [MAX_READERS]ReaderSlot,
    next_reader_id: u32,
    total_acquires: u64,
    total_releases: u64,

    pub fn reset(self: *MvccReaderTable) void {
        for (0..MAX_READERS) |i| {
            self.slots[i] = .{
                .txnid = NO_TXN,
                .active = 0,
                .reader_id = 0,
                .meta_idx = 0,
                .reads_done = 0,
            };
        }
        self.next_reader_id = 1;
        self.total_acquires = 0;
        self.total_releases = 0;
    }

    pub fn acquire(self: *MvccReaderTable, txnid: u64, meta_idx: u8) ?usize {
        for (0..MAX_READERS) |i| {
            if (self.slots[i].active == 0) {
                self.slots[i] = .{
                    .txnid = txnid,
                    .active = 1,
                    .reader_id = self.next_reader_id,
                    .meta_idx = meta_idx,
                    .reads_done = 0,
                };
                self.next_reader_id += 1;
                self.total_acquires += 1;
                return i;
            }
        }
        return null;
    }

    pub fn recordRead(self: *MvccReaderTable, slot_idx: usize) void {
        if (slot_idx < MAX_READERS and self.slots[slot_idx].active != 0) {
            self.slots[slot_idx].reads_done += 1;
        }
    }

    pub fn release(self: *MvccReaderTable, slot_idx: usize) void {
        if (slot_idx < MAX_READERS and self.slots[slot_idx].active != 0) {
            self.slots[slot_idx].active = 0;
            self.slots[slot_idx].txnid = NO_TXN;
            self.total_releases += 1;
        }
    }

    pub fn activeCount(self: *const MvccReaderTable) usize {
        var count: usize = 0;
        var i: usize = 0;
        while (i < MAX_READERS) : (i += 4) {
            const v: @Vector(4, u32) = .{
                self.slots[i].active,
                self.slots[i + 1].active,
                self.slots[i + 2].active,
                self.slots[i + 3].active,
            };
            count += @reduce(.Add, v);
        }
        return count;
    }

    /// SIMD 2-wide u64 minimum scan across all 64 reader slots to compute the
    /// MVCC safe reclamation watermark (`oldest_reader_txnid`).
    pub fn oldestActiveTxnId(self: *const MvccReaderTable, fallback_txnid: u64) u64 {
        var vmin: @Vector(2, u64) = @splat(fallback_txnid);
        var i: usize = 0;
        while (i < MAX_READERS) : (i += 2) {
            const t0 = if (self.slots[i].active != 0) self.slots[i].txnid else NO_TXN;
            const t1 = if (self.slots[i + 1].active != 0) self.slots[i + 1].txnid else NO_TXN;
            const v: @Vector(2, u64) = .{ t0, t1 };
            vmin = @min(vmin, v);
        }
        return @min(vmin[0], vmin[1]);
    }
};
