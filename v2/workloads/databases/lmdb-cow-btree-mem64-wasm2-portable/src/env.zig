const std = @import("std");
const pg = @import("page.zig");
const mvcc = @import("mvcc.zig");
const pager_mod = @import("pager.zig");
const btree = @import("btree.zig");

pub const DB_ACCOUNTS: usize = 0;
pub const DB_LEDGER: usize = 1;
pub const DB_SEC_INDEX: usize = 2;

/// LMDB-style MVCC Environment combining Memory64 Pager, Dual Meta-Pages, and Reader Table.
pub const Env = struct {
    pager: pager_mod.Pager,
    readers: mvcc.MvccReaderTable,
    writer_active: bool,

    pub fn reset(self: *Env) void {
        self.pager.reset();
        self.readers.reset();
        self.writer_active = false;
    }

    pub fn beginRead(self: *Env) ReadTxn {
        const meta_idx = self.pager.activeMetaIndex();
        const meta_snap = self.pager.slab[meta_idx].metaConst().*;
        const slot = self.readers.acquire(meta_snap.txnid, meta_idx) orelse @trap();
        return .{
            .env = self,
            .slot_idx = slot,
            .meta = meta_snap,
            .closed = false,
        };
    }

    pub fn beginWrite(self: *Env) WriteTxn {
        if (self.writer_active) @trap();
        self.writer_active = true;

        var staging = self.pager.activeMeta().*;
        staging.txnid += 1;
        const oldest = self.readers.oldestActiveTxnId(staging.txnid);
        const reclaimed = self.pager.beginWrite(oldest);
        staging.reclaimed_total += reclaimed;

        return .{
            .env = self,
            .staging = staging,
            .finished = false,
        };
    }
};

pub const ReadTxn = struct {
    env: *Env,
    slot_idx: usize,
    meta: pg.MetaPage,
    closed: bool,

    pub fn get(self: *ReadTxn, dbi: usize, key: []const u8) ?[]const u8 {
        self.env.readers.recordRead(self.slot_idx);
        return btree.get(&self.env.pager, &self.meta.dbs[dbi], key);
    }

    pub fn rangeScan(self: *ReadTxn, dbi: usize, lo: []const u8, hi: []const u8) btree.ScanStats {
        self.env.readers.recordRead(self.slot_idx);
        return btree.rangeScan(&self.env.pager, &self.meta.dbs[dbi], lo, hi);
    }

    pub fn reverseScan(self: *ReadTxn, dbi: usize, limit: usize) btree.ScanStats {
        self.env.readers.recordRead(self.slot_idx);
        var cur = btree.Cursor.init(&self.env.pager);
        var h = std.hash.XxHash64.init(0xA5A5_5A5A_1234_5678);
        var count: u64 = 0;
        if (cur.last(&self.meta.dbs[dbi])) {
            while (count < limit) {
                h.update(cur.currentKey());
                h.update(cur.currentVal());
                count += 1;
                if (!cur.prev()) break;
            }
        }
        return .{ .count = count, .hash = h.final() };
    }

    pub fn verifyAll(self: *ReadTxn, dbi: usize) btree.ScanStats {
        self.env.readers.recordRead(self.slot_idx);
        return btree.verifyOrderAndHash(&self.env.pager, &self.meta.dbs[dbi]);
    }

    pub fn close(self: *ReadTxn) void {
        if (!self.closed) {
            self.env.readers.release(self.slot_idx);
            self.closed = true;
        }
    }
};

pub const WriteTxn = struct {
    env: *Env,
    staging: pg.MetaPage,
    finished: bool,

    pub fn get(self: *const WriteTxn, dbi: usize, key: []const u8) ?[]const u8 {
        return btree.get(&self.env.pager, &self.staging.dbs[dbi], key);
    }

    pub fn put(self: *WriteTxn, dbi: usize, key: []const u8, val: []const u8) void {
        btree.put(&self.env.pager, &self.staging.dbs[dbi], self.staging.txnid, key, val);
    }

    pub fn del(self: *WriteTxn, dbi: usize, key: []const u8) bool {
        return btree.del(&self.env.pager, &self.staging.dbs[dbi], self.staging.txnid, key);
    }

    pub fn commit(self: *WriteTxn) void {
        if (self.finished) return;
        self.env.pager.commitWrite(&self.staging);
        self.env.writer_active = false;
        self.finished = true;
    }

    pub fn abort(self: *WriteTxn) void {
        if (self.finished) return;
        self.env.pager.abortWrite();
        // Record abort counter cleanly only in env stats without touching committed meta-pages
        self.env.writer_active = false;
        self.finished = true;
    }
};
