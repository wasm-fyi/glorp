//! Isolated WAL (Write-Ahead Log) slab with CRC32 record framing,
//! isolated Undo buffer for multi-statement ACID rollback, and crash-recovery
//! WAL replay verification against the live RowGroup + ART engine.

const std = @import("std");
const Crc32 = std.hash.Crc32;
const art_mod = @import("art.zig");
const rg_mod = @import("rowgroup.zig");

const ArtIndex = art_mod.ArtIndex;
const ColumnarTable = rg_mod.ColumnarTable;
const Row = rg_mod.Row;

pub const WAL_BUF_CAP: usize = 512 * 1024; // 512 KiB isolated WAL slab
pub const MAX_UNDO_ENTRIES: usize = 2048;

pub const WalOp = enum(u8) {
    begin_tx = 1,
    insert_row = 2,
    update_row = 3,
    delete_row = 4,
    commit_tx = 5,
    abort_tx = 6,
};

pub const UndoKind = enum(u8) {
    undo_insert = 1,
    undo_update = 2,
    undo_delete = 3,
};

pub const UndoEntry = struct {
    kind: UndoKind,
    row_id: u32,
    old_row: Row,
};

pub const TxError = error{
    DuplicatePrimaryKey,
    KeyNotFound,
    WalFull,
    UndoFull,
};

pub const TxManager = struct {
    table: *ColumnarTable,
    pk_index: *ArtIndex,

    next_tx_id: u32,
    active_tx: u32,
    in_tx: bool,

    // Isolated WAL byte slab (separate region from RowGroups & Undo buffer)
    wal_buf: [WAL_BUF_CAP]u8,
    wal_len: usize,
    wal_records: u32,

    // Isolated Undo buffer (per-transaction before-image stack)
    undo_stack: [MAX_UNDO_ENTRIES]UndoEntry,
    undo_len: usize,

    // Transaction telemetry
    committed_txs: u32,
    aborted_txs: u32,
    pk_conflicts: u32,

    pub fn reset(self: *TxManager, table: *ColumnarTable, pk_index: *ArtIndex) void {
        self.table = table;
        self.pk_index = pk_index;
        self.next_tx_id = 1;
        self.active_tx = 0;
        self.in_tx = false;
        self.wal_len = 0;
        self.wal_records = 0;
        self.undo_len = 0;
        self.committed_txs = 0;
        self.aborted_txs = 0;
        self.pk_conflicts = 0;
    }

    /// Append a CRC32-protected binary frame to the isolated WAL slab:
    /// [op:1][tx_id:4][payload_len:2][payload:N][crc32:4]
    fn appendWalFrame(self: *TxManager, op: WalOp, tx_id: u32, payload: []const u8) TxError!void {
        const frame_len = 1 + 4 + 2 + payload.len + 4;
        if (self.wal_len + frame_len > WAL_BUF_CAP) return TxError.WalFull;

        const base = self.wal_len;
        self.wal_buf[base] = @intFromEnum(op);
        std.mem.writeInt(u32, self.wal_buf[base + 1 ..][0..4], tx_id, .little);
        std.mem.writeInt(u16, self.wal_buf[base + 5 ..][0..2], @intCast(payload.len), .little);
        if (payload.len > 0) {
            @memcpy(self.wal_buf[base + 7 .. base + 7 + payload.len], payload);
        }
        const crc = Crc32.hash(self.wal_buf[base .. base + 7 + payload.len]);
        std.mem.writeInt(u32, self.wal_buf[base + 7 + payload.len ..][0..4], crc, .little);

        self.wal_len += frame_len;
        self.wal_records += 1;
    }

    fn encodeRow(r: Row, out: *[23]u8) void {
        std.mem.writeInt(u64, out[0..8], r.pk, .little);
        std.mem.writeInt(i32, out[8..12], r.cust_id, .little);
        std.mem.writeInt(u16, out[12..14], r.category, .little);
        std.mem.writeInt(i64, out[14..22], r.amount, .little);
        out[22] = r.region;
    }

    fn decodeRow(in: *const [23]u8) Row {
        return .{
            .pk = std.mem.readInt(u64, in[0..8], .little),
            .cust_id = std.mem.readInt(i32, in[8..12], .little),
            .category = std.mem.readInt(u16, in[12..14], .little),
            .amount = std.mem.readInt(i64, in[14..22], .little),
            .region = in[22],
        };
    }

    pub fn begin(self: *TxManager) TxError!u32 {
        const tx = self.next_tx_id;
        self.next_tx_id += 1;
        self.active_tx = tx;
        self.in_tx = true;
        self.undo_len = 0;
        try self.appendWalFrame(.begin_tx, tx, &.{});
        return tx;
    }

    pub fn insertRow(self: *TxManager, r: Row) TxError!u32 {
        if (self.undo_len >= MAX_UNDO_ENTRIES) return TxError.UndoFull;

        // First probe & insert into ART primary-key index (strict uniqueness check!)
        const provisional_row_id: u32 = blk: {
            if (self.table.num_rowgroups == 0) break :blk 0;
            const last_rg = self.table.num_rowgroups - 1;
            if (self.table.rowgroups[last_rg].count >= rg_mod.ROWGROUP_CAP) {
                break :blk self.table.num_rowgroups * @as(u32, rg_mod.ROWGROUP_CAP);
            }
            break :blk last_rg * @as(u32, rg_mod.ROWGROUP_CAP) + self.table.rowgroups[last_rg].count;
        };

        self.pk_index.insert(r.pk, provisional_row_id) catch |err| switch (err) {
            error.DuplicateKey => {
                self.pk_conflicts += 1;
                return TxError.DuplicatePrimaryKey;
            },
            error.PoolExhausted => unreachable,
        };

        const actual_row_id = self.table.appendRow(r);
        if (actual_row_id != provisional_row_id) unreachable;

        self.undo_stack[self.undo_len] = .{
            .kind = .undo_insert,
            .row_id = actual_row_id,
            .old_row = r,
        };
        self.undo_len += 1;

        var payload: [23]u8 = undefined;
        encodeRow(r, &payload);
        try self.appendWalFrame(.insert_row, self.active_tx, &payload);
        return actual_row_id;
    }

    pub fn updateByPk(self: *TxManager, pk: u64, new_cust: i32, new_cat: u16, new_amount: i64, new_region: u8) TxError!void {
        if (self.undo_len >= MAX_UNDO_ENTRIES) return TxError.UndoFull;
        const row_id = self.pk_index.lookup(pk) orelse return TxError.KeyNotFound;
        const old_row = self.table.getRow(row_id);

        const updated: Row = .{
            .pk = pk,
            .cust_id = new_cust,
            .category = new_cat,
            .amount = new_amount,
            .region = new_region,
        };

        self.undo_stack[self.undo_len] = .{
            .kind = .undo_update,
            .row_id = row_id,
            .old_row = old_row,
        };
        self.undo_len += 1;

        self.table.updateRow(row_id, updated);

        var payload: [23]u8 = undefined;
        encodeRow(updated, &payload);
        try self.appendWalFrame(.update_row, self.active_tx, &payload);
    }

    pub fn deleteByPk(self: *TxManager, pk: u64) TxError!void {
        if (self.undo_len >= MAX_UNDO_ENTRIES) return TxError.UndoFull;
        const row_id = self.pk_index.delete(pk) orelse return TxError.KeyNotFound;
        const old_row = self.table.getRow(row_id);

        self.undo_stack[self.undo_len] = .{
            .kind = .undo_delete,
            .row_id = row_id,
            .old_row = old_row,
        };
        self.undo_len += 1;

        self.table.setRowLive(row_id, false);

        var payload: [8]u8 = undefined;
        std.mem.writeInt(u64, &payload, pk, .little);
        try self.appendWalFrame(.delete_row, self.active_tx, &payload);
    }

    pub fn commit(self: *TxManager) TxError!void {
        try self.appendWalFrame(.commit_tx, self.active_tx, &.{});
        self.undo_len = 0;
        self.in_tx = false;
        self.committed_txs += 1;
    }

    /// Roll back all mutations performed by the active transaction in LIFO Undo order.
    pub fn abort(self: *TxManager) TxError!void {
        var i: usize = self.undo_len;
        while (i > 0) {
            i -= 1;
            const u = self.undo_stack[i];
            switch (u.kind) {
                .undo_insert => {
                    _ = self.pk_index.delete(u.old_row.pk);
                    self.table.setRowLive(u.row_id, false);
                },
                .undo_update => {
                    self.table.updateRow(u.row_id, u.old_row);
                },
                .undo_delete => {
                    self.pk_index.insert(u.old_row.pk, u.row_id) catch unreachable;
                    self.table.setRowLive(u.row_id, true);
                },
            }
        }
        try self.appendWalFrame(.abort_tx, self.active_tx, &.{});
        self.undo_len = 0;
        self.in_tx = false;
        self.aborted_txs += 1;
    }

    /// Crash-recovery verifier: scans the isolated WAL slab, validates every CRC32
    /// frame, identifies committed transactions, and replays committed records into
    /// an independent recovery replica (table + ART) to assert 100% state equivalence.
    pub fn verifyWalAndReplay(
        self: *const TxManager,
        shadow_table: *ColumnarTable,
        shadow_art: *ArtIndex,
        committed_bitmap: []u8,
    ) u64 {
        shadow_table.reset();
        shadow_art.reset();
        @memset(committed_bitmap, 0);

        // Pass 1: Validate every WAL frame CRC32 and mark committed transaction IDs
        var pos: usize = 0;
        var frame_count: u32 = 0;
        var wal_crc_mix: u64 = 0xcbf29ce484222325;

        while (pos < self.wal_len) {
            const op: WalOp = @enumFromInt(self.wal_buf[pos]);
            const tx_id = std.mem.readInt(u32, self.wal_buf[pos + 1 ..][0..4], .little);
            const plen = std.mem.readInt(u16, self.wal_buf[pos + 5 ..][0..2], .little);
            const expected_crc = std.mem.readInt(u32, self.wal_buf[pos + 7 + plen ..][0..4], .little);
            const actual_crc = Crc32.hash(self.wal_buf[pos .. pos + 7 + plen]);
            if (actual_crc != expected_crc) unreachable;

            wal_crc_mix = (wal_crc_mix ^ actual_crc) *% 0x100000001b3;
            if (op == .commit_tx) {
                committed_bitmap[tx_id >> 3] |= @as(u8, 1) << @as(u3, @intCast(tx_id & 7));
            }
            pos += 7 + plen + 4;
            frame_count += 1;
        }
        if (frame_count != self.wal_records) unreachable;

        // Pass 2: Redo all operations belonging to committed transactions
        pos = 0;
        while (pos < self.wal_len) {
            const op: WalOp = @enumFromInt(self.wal_buf[pos]);
            const tx_id = std.mem.readInt(u32, self.wal_buf[pos + 1 ..][0..4], .little);
            const plen = std.mem.readInt(u16, self.wal_buf[pos + 5 ..][0..2], .little);
            const payload = self.wal_buf[pos + 7 .. pos + 7 + plen];
            pos += 7 + plen + 4;

            const is_committed = ((committed_bitmap[tx_id >> 3] >> @as(u3, @intCast(tx_id & 7))) & 1) != 0;
            if (!is_committed) continue;

            switch (op) {
                .insert_row => {
                    const r = decodeRow(payload[0..23]);
                    const rid = shadow_table.appendRow(r);
                    shadow_art.insert(r.pk, rid) catch unreachable;
                },
                .update_row => {
                    const r = decodeRow(payload[0..23]);
                    const rid = shadow_art.lookup(r.pk) orelse unreachable;
                    shadow_table.updateRow(rid, r);
                },
                .delete_row => {
                    const pk = std.mem.readInt(u64, payload[0..8], .little);
                    const rid = shadow_art.delete(pk) orelse unreachable;
                    shadow_table.setRowLive(rid, false);
                },
                else => {},
            }
        }

        // Assert recovered ART & RowGroup replica matches live engine row-for-row!
        if (shadow_art.live_keys != self.pk_index.live_keys) unreachable;

        var live_sum: i64 = 0;
        var shadow_sum: i64 = 0;
        for (0..self.table.num_rowgroups) |rg_idx| {
            const rg = &self.table.rowgroups[rg_idx];
            for (0..rg.count) |i| {
                if (!rg.isLive(i)) continue;
                const pk = rg.pk[i];
                live_sum +%= rg.amount[i];
                const s_rid = shadow_art.lookup(pk) orelse unreachable;
                const s_row = shadow_table.getRow(s_rid);
                if (s_row.cust_id != rg.cust_id[i] or
                    s_row.category != rg.category[i] or
                    s_row.amount != rg.amount[i] or
                    s_row.region != rg.region[i])
                {
                    unreachable;
                }
                shadow_sum +%= s_row.amount;
            }
        }
        if (live_sum != shadow_sum) unreachable;

        return (wal_crc_mix ^ @as(u64, @bitCast(shadow_sum))) *% 0x100000001b3;
    }
};
