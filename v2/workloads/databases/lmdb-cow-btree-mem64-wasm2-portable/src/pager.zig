const std = @import("std");
const pg = @import("page.zig");

pub const MAX_PAGES: usize = 4096; // 16 MiB memory64 page slab
pub const MAX_DIRTY_PER_TXN: usize = 1024;
pub const MAX_FREED_PER_TXN: usize = 1024;
pub const MAX_PENDING_FREE: usize = 8192;

pub const PendingFree = struct {
    freed_txnid: u64,
    pgno: u64,
};

/// Memory64 Shadow-Page Allocator & MVCC-Aware Freelist Reclaimer.
/// Page 0 and Page 1 are the dual alternating meta-pages; Pages 2..MAX_PAGES-1 are B+Tree slabs.
pub const Pager = struct {
    slab: [MAX_PAGES]pg.RawPage,

    // Ready-to-reuse freed page stack
    free_stack: [MAX_PAGES]u64,
    free_top: usize,

    // MVCC deferred reclamation ring/list (pages freed by committed txns still visible to old readers)
    pending: [MAX_PENDING_FREE]PendingFree,
    pending_len: usize,

    // Active write-transaction state (reset on commit/abort)
    dirty_list: [MAX_DIRTY_PER_TXN]u64,
    dirty_len: usize,
    dirty_bits: [MAX_PAGES / 64]u64,

    txn_freed: [MAX_FREED_PER_TXN]u64,
    txn_freed_len: usize,

    next_alloc_pgno: u64,
    saved_next_alloc_pgno: u64,
    saved_free_top: usize,
    cow_copies: u64,
    in_place_reuses: u64,

    pub fn reset(self: *Pager) void {
        // Initialize MetaPage 0 (txnid = 1) and MetaPage 1 (txnid = 0)
        @memset(&self.slab[0].bytes, 0);
        @memset(&self.slab[1].bytes, 0);

        const m0 = self.slab[0].meta();
        m0.magic = pg.META_MAGIC;
        m0.txnid = 1;
        m0.last_pgno = 1;
        m0.reclaimed_total = 0;
        m0.committed_txns = 0;
        m0.aborted_txns = 0;
        for (0..pg.NUM_DBS) |i| m0.dbs[i] = pg.DbRoot.empty();
        m0.computeChecksums();

        const m1 = self.slab[1].meta();
        m1.magic = pg.META_MAGIC;
        m1.txnid = 0;
        m1.last_pgno = 1;
        m1.reclaimed_total = 0;
        m1.committed_txns = 0;
        m1.aborted_txns = 0;
        for (0..pg.NUM_DBS) |i| m1.dbs[i] = pg.DbRoot.empty();
        m1.computeChecksums();

        self.free_top = 0;
        self.pending_len = 0;
        self.dirty_len = 0;
        @memset(&self.dirty_bits, 0);
        self.txn_freed_len = 0;
        self.next_alloc_pgno = 2;
        self.saved_next_alloc_pgno = 2;
        self.saved_free_top = 0;
        self.cow_copies = 0;
        self.in_place_reuses = 0;
    }

    pub inline fn getPage(self: *Pager, pgno: u64) *pg.RawPage {
        return &self.slab[@intCast(pgno)];
    }

    pub inline fn getPageConst(self: *const Pager, pgno: u64) *const pg.RawPage {
        return &self.slab[@intCast(pgno)];
    }

    /// Selects the valid alternating meta-page (0 or 1) with the highest committed txnid.
    pub fn activeMetaIndex(self: *const Pager) u8 {
        const m0 = self.slab[0].metaConst();
        const m1 = self.slab[1].metaConst();
        const v0 = m0.verify();
        const v1 = m1.verify();
        if (v0 and v1) {
            return if (m0.txnid >= m1.txnid) 0 else 1;
        }
        if (v0) return 0;
        if (v1) return 1;
        @trap();
    }

    pub fn activeMeta(self: *const Pager) *const pg.MetaPage {
        return self.slab[self.activeMetaIndex()].metaConst();
    }

    pub inline fn isDirty(self: *const Pager, pgno: u64) bool {
        const idx: usize = @intCast(pgno);
        const word = idx >> 6;
        const bit: u6 = @truncate(idx & 63);
        return (self.dirty_bits[word] & (@as(u64, 1) << bit)) != 0;
    }

    inline fn markDirty(self: *Pager, pgno: u64) void {
        const idx: usize = @intCast(pgno);
        const word = idx >> 6;
        const bit: u6 = @truncate(idx & 63);
        const mask = @as(u64, 1) << bit;
        if ((self.dirty_bits[word] & mask) == 0) {
            self.dirty_bits[word] |= mask;
            if (self.dirty_len < MAX_DIRTY_PER_TXN) {
                self.dirty_list[self.dirty_len] = pgno;
                self.dirty_len += 1;
            }
        }
    }

    pub fn beginWrite(self: *Pager, oldest_reader_txnid: u64) u64 {
        self.dirty_len = 0;
        self.txn_freed_len = 0;

        // Reclaim all pending freed pages strictly older than oldest active MVCC reader!
        var reclaimed: u64 = 0;
        var write_idx: usize = 0;
        for (0..self.pending_len) |i| {
            const entry = self.pending[i];
            if (entry.freed_txnid < oldest_reader_txnid and self.free_top < MAX_PAGES) {
                self.free_stack[self.free_top] = entry.pgno;
                self.free_top += 1;
                reclaimed += 1;
            } else {
                self.pending[write_idx] = entry;
                write_idx += 1;
            }
        }
        self.pending_len = write_idx;

        // Snapshot allocation high-water marks in case the write transaction aborts
        self.saved_next_alloc_pgno = self.next_alloc_pgno;
        self.saved_free_top = self.free_top;
        return reclaimed;
    }

    pub fn allocPage(self: *Pager, txnid: u64, kind: pg.PageKind) u64 {
        var pgno: u64 = undefined;
        if (self.free_top > 0) {
            self.free_top -= 1;
            pgno = self.free_stack[self.free_top];
        } else {
            if (self.next_alloc_pgno >= MAX_PAGES) @trap();
            pgno = self.next_alloc_pgno;
            self.next_alloc_pgno += 1;
        }
        const p = self.getPage(pgno);
        p.initSlotted(pgno, txnid, kind);
        self.markDirty(pgno);
        return pgno;
    }

    /// Copy-on-Write page checkout:
    /// - If `pgno` was already dirtied in the current write transaction, reuses it in place.
    /// - Otherwise shadows it into a freshly allocated page (bulk copy), marks the new page
    ///   dirty, and queues the old `pgno` for MVCC-safe deferred reclamation on commit.
    pub fn cowPage(self: *Pager, old_pgno: u64, txnid: u64) u64 {
        if (self.isDirty(old_pgno)) {
            self.in_place_reuses += 1;
            return old_pgno;
        }
        var new_pgno: u64 = undefined;
        if (self.free_top > 0) {
            self.free_top -= 1;
            new_pgno = self.free_stack[self.free_top];
        } else {
            if (self.next_alloc_pgno >= MAX_PAGES) @trap();
            new_pgno = self.next_alloc_pgno;
            self.next_alloc_pgno += 1;
        }

        // Bulk-memory copy entire 4 KiB page
        @memcpy(&self.slab[@intCast(new_pgno)].bytes, &self.slab[@intCast(old_pgno)].bytes);
        const h = self.slab[@intCast(new_pgno)].header();
        h.pgno = new_pgno;
        h.txnid = txnid;
        self.markDirty(new_pgno);
        self.retirePage(old_pgno);
        self.cow_copies += 1;
        return new_pgno;
    }

    /// Retires a page no longer reachable in the new transaction.
    /// If it was allocated during THIS transaction (dirty), it can be recycled immediately on commit;
    /// if clean (reachable by past snapshots), it enters the MVCC deferred reclamation list.
    pub fn retirePage(self: *Pager, pgno: u64) void {
        if (pgno < 2 or pgno == pg.INVALID_PGNO) return;
        if (self.txn_freed_len < MAX_FREED_PER_TXN) {
            self.txn_freed[self.txn_freed_len] = pgno;
            self.txn_freed_len += 1;
        }
    }

    pub fn commitWrite(self: *Pager, staging_meta: *pg.MetaPage) void {
        // 1. Stamp CRC32 checksums on every dirty page and clear dirty bitmap
        for (0..self.dirty_len) |i| {
            const pno = self.dirty_list[i];
            self.slab[@intCast(pno)].updateChecksum();
            const idx: usize = @intCast(pno);
            self.dirty_bits[idx >> 6] &= ~(@as(u64, 1) << @truncate(idx & 63));
        }
        self.dirty_len = 0;

        // 2. Append retired pages to MVCC pending reclamation queue tagged with new txnid
        for (0..self.txn_freed_len) |i| {
            if (self.pending_len < MAX_PENDING_FREE) {
                self.pending[self.pending_len] = .{
                    .freed_txnid = staging_meta.txnid,
                    .pgno = self.txn_freed[i],
                };
                self.pending_len += 1;
            }
        }
        self.txn_freed_len = 0;

        // 3. Atomically write alternating MetaPage (txnid & 1) with CRC32 + XxHash64
        staging_meta.last_pgno = self.next_alloc_pgno - 1;
        staging_meta.committed_txns += 1;
        staging_meta.computeChecksums();

        const target_slot: usize = @intCast(staging_meta.txnid & 1);
        self.slab[target_slot].meta().* = staging_meta.*;
    }

    pub fn abortWrite(self: *Pager) void {
        // Clear dirty bitmap and return all dirty pages from this aborted txn back to free_stack
        for (0..self.dirty_len) |i| {
            const pno = self.dirty_list[i];
            const idx: usize = @intCast(pno);
            self.dirty_bits[idx >> 6] &= ~(@as(u64, 1) << @truncate(idx & 63));
        }
        // Roll back allocations by restoring high-water marks; any popped free_stack entries are
        // still intact in free_stack[free_top..saved_free_top] because nothing overwrote them!
        self.next_alloc_pgno = self.saved_next_alloc_pgno;
        self.free_top = self.saved_free_top;
        self.dirty_len = 0;
        self.txn_freed_len = 0;
    }
};
