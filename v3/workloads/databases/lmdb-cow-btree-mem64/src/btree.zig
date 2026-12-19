const std = @import("std");
const pg = @import("page.zig");
const pager_mod = @import("pager.zig");

pub const MAX_DEPTH: usize = 12;

pub const PathFrame = struct {
    pgno: u64,
    slot_idx: usize,
};

pub const ScanStats = struct {
    count: u64,
    hash: u64,
};

/// Tail-recursive B+Tree lookup using Wasm 3.0 tail-call (`@call(.always_tail, ...)`).
fn lookupTail(pager: *const pager_mod.Pager, pgno: u64, key: []const u8) ?[]const u8 {
    const p = pager.getPageConst(pgno);
    const kind: pg.PageKind = @enumFromInt(p.headerConst().kind);
    if (kind == .leaf) {
        const res = pg.findSlot(p, key, false);
        if (res.found) {
            return p.leafValAt(res.idx);
        }
        return null;
    }
    // Branch page: slot 0 is the implicit -infinity separator
    const res = pg.findSlot(p, key, true);
    const child_idx = if (res.found) res.idx else (if (res.idx > 0) res.idx - 1 else 0);
    const child_pgno = p.branchChildAt(child_idx);
    return @call(.always_tail, lookupTail, .{ pager, child_pgno, key });
}

pub fn get(pager: *const pager_mod.Pager, db: *const pg.DbRoot, key: []const u8) ?[]const u8 {
    if (db.root_pgno == pg.INVALID_PGNO) return null;
    return lookupTail(pager, db.root_pgno, key);
}

/// Shadow-paged Copy-on-Write B+Tree Put (insert or update).
/// Clones every page along the root-to-leaf path, splits overflowing leaves & branches,
/// and grows tree height when the root splits.
pub fn put(
    pager: *pager_mod.Pager,
    db: *pg.DbRoot,
    txnid: u64,
    key: []const u8,
    val: []const u8,
) void {
    if (db.root_pgno == pg.INVALID_PGNO) {
        const root = pager.allocPage(txnid, .leaf);
        const rp = pager.getPage(root);
        _ = rp.insertAt(0, key, val);
        db.root_pgno = root;
        db.depth = 1;
        db.leaf_pages = 1;
        db.branch_pages = 0;
        db.entries = 1;
        return;
    }

    // 1. Descend from root to leaf, recording path
    var path: [MAX_DEPTH]PathFrame = undefined;
    var depth: usize = 0;
    var cur_pgno = db.root_pgno;

    while (true) {
        const p = pager.getPageConst(cur_pgno);
        const kind: pg.PageKind = @enumFromInt(p.headerConst().kind);
        if (kind == .leaf) {
            const res = pg.findSlot(p, key, false);
            path[depth] = .{ .pgno = cur_pgno, .slot_idx = res.idx };
            depth += 1;
            break;
        } else {
            const res = pg.findSlot(p, key, true);
            const child_idx = if (res.found) res.idx else (if (res.idx > 0) res.idx - 1 else 0);
            path[depth] = .{ .pgno = cur_pgno, .slot_idx = child_idx };
            depth += 1;
            cur_pgno = p.branchChildAt(child_idx);
        }
    }

    // 2. Shadow-copy all pages along the root-to-leaf path (Copy-on-Write!)
    for (0..depth) |i| {
        const new_p = pager.cowPage(path[i].pgno, txnid);
        path[i].pgno = new_p;
        if (i == 0) {
            db.root_pgno = new_p;
        } else {
            const parent = pager.getPage(path[i - 1].pgno);
            parent.setBranchChildAt(path[i - 1].slot_idx, new_p);
        }
    }

    // 3. Insert or update in the shadowed leaf page
    const leaf_pgno = path[depth - 1].pgno;
    const leaf = pager.getPage(leaf_pgno);
    const lres = pg.findSlot(leaf, key, false);

    if (lres.found) {
        if (leaf.updateLeafValAt(lres.idx, key, val)) {
            return;
        }
        // If expanded value overflows leaf, delete old entry and fall through to split-insert
        leaf.deleteAt(lres.idx);
        db.entries -= 1;
    }

    const ins_res = pg.findSlot(leaf, key, false);
    if (leaf.insertAt(ins_res.idx, key, val)) {
        db.entries += 1;
        return;
    }

    // 4. Leaf overflow: split leaf into (left, right) and propagate separator up the shadowed path
    var sep_buf: [pg.MAX_KEY_LEN]u8 = undefined;
    var sep_len: usize = 0;
    var right_pgno = splitLeafAndInsert(pager, db, txnid, leaf_pgno, key, val, &sep_buf, &sep_len);
    db.entries += 1;

    var level: isize = @as(isize, @intCast(depth)) - 2;
    while (level >= 0) : (level -= 1) {
        const lvl: usize = @intCast(level);
        const branch_pgno = path[lvl].pgno;
        const branch = pager.getPage(branch_pgno);
        const ins_slot = path[lvl].slot_idx + 1;

        var child_bytes: [8]u8 = undefined;
        std.mem.writeInt(u64, &child_bytes, right_pgno, .little);

        if (branch.insertAt(ins_slot, sep_buf[0..sep_len], &child_bytes)) {
            return;
        }

        // Branch overflow: split branch and keep propagating!
        var next_sep_buf: [pg.MAX_KEY_LEN]u8 = undefined;
        var next_sep_len: usize = 0;
        right_pgno = splitBranchAndInsert(
            pager,
            db,
            txnid,
            branch_pgno,
            ins_slot,
            sep_buf[0..sep_len],
            right_pgno,
            &next_sep_buf,
            &next_sep_len,
        );
        @memcpy(sep_buf[0..next_sep_len], next_sep_buf[0..next_sep_len]);
        sep_len = next_sep_len;
    }

    // 5. Root split: allocate a brand new branch root page
    const new_root_pgno = pager.allocPage(txnid, .branch);
    const new_root = pager.getPage(new_root_pgno);
    var left_bytes: [8]u8 = undefined;
    var right_bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &left_bytes, db.root_pgno, .little);
    std.mem.writeInt(u64, &right_bytes, right_pgno, .little);
    _ = new_root.insertAt(0, &.{}, &left_bytes);
    _ = new_root.insertAt(1, sep_buf[0..sep_len], &right_bytes);

    db.root_pgno = new_root_pgno;
    db.depth += 1;
    db.branch_pages += 1;
}

fn splitLeafAndInsert(
    pager: *pager_mod.Pager,
    db: *pg.DbRoot,
    txnid: u64,
    left_pgno: u64,
    new_key: []const u8,
    new_val: []const u8,
    sep_buf: *[pg.MAX_KEY_LEN]u8,
    sep_len: *usize,
) u64 {
    const right_pgno = pager.allocPage(txnid, .leaf);
    db.leaf_pages += 1;

    // Copy original leaf into scratch to cleanly partition N+1 entries in sorted order
    var old_copy = pager.getPageConst(left_pgno).*;
    const old_n: usize = old_copy.headerConst().num_keys;
    const ins_pos = pg.findSlot(&old_copy, new_key, false).idx;

    const total = old_n + 1;
    const split_idx = total / 2;

    const left = pager.getPage(left_pgno);
    const right = pager.getPage(right_pgno);
    left.initSlotted(left_pgno, txnid, .leaf);
    right.initSlotted(right_pgno, txnid, .leaf);

    var emitted: usize = 0;
    var old_i: usize = 0;
    var inserted_new = false;
    while (emitted < total) : (emitted += 1) {
        var k: []const u8 = undefined;
        var v: []const u8 = undefined;
        if (!inserted_new and old_i == ins_pos) {
            k = new_key;
            v = new_val;
            inserted_new = true;
        } else {
            k = old_copy.keyAt(old_i);
            v = old_copy.leafValAt(old_i);
            old_i += 1;
        }
        if (emitted < split_idx) {
            _ = left.insertAt(left.headerConst().num_keys, k, v);
        } else {
            if (emitted == split_idx) {
                @memcpy(sep_buf[0..k.len], k);
                sep_len.* = k.len;
            }
            _ = right.insertAt(right.headerConst().num_keys, k, v);
        }
    }
    return right_pgno;
}

fn splitBranchAndInsert(
    pager: *pager_mod.Pager,
    db: *pg.DbRoot,
    txnid: u64,
    left_pgno: u64,
    ins_slot: usize,
    ins_key: []const u8,
    ins_child: u64,
    sep_buf: *[pg.MAX_KEY_LEN]u8,
    sep_len: *usize,
) u64 {
    const right_pgno = pager.allocPage(txnid, .branch);
    db.branch_pages += 1;

    var old_copy = pager.getPageConst(left_pgno).*;
    const old_n: usize = old_copy.headerConst().num_keys;
    const total = old_n + 1;
    const split_idx = total / 2;

    const left = pager.getPage(left_pgno);
    const right = pager.getPage(right_pgno);
    left.initSlotted(left_pgno, txnid, .branch);
    right.initSlotted(right_pgno, txnid, .branch);

    var emitted: usize = 0;
    var old_i: usize = 0;
    var inserted_new = false;
    while (emitted < total) : (emitted += 1) {
        var k: []const u8 = undefined;
        var child: u64 = undefined;
        if (!inserted_new and old_i == ins_slot) {
            k = ins_key;
            child = ins_child;
            inserted_new = true;
        } else {
            k = old_copy.keyAt(old_i);
            child = old_copy.branchChildAt(old_i);
            old_i += 1;
        }
        var cbytes: [8]u8 = undefined;
        std.mem.writeInt(u64, &cbytes, child, .little);

        if (emitted < split_idx) {
            _ = left.insertAt(left.headerConst().num_keys, k, &cbytes);
        } else if (emitted == split_idx) {
            // Promote split key to parent; right branch slot 0 gets empty sentinel + child
            @memcpy(sep_buf[0..k.len], k);
            sep_len.* = k.len;
            _ = right.insertAt(0, &.{}, &cbytes);
        } else {
            _ = right.insertAt(right.headerConst().num_keys, k, &cbytes);
        }
    }
    return right_pgno;
}

/// Shadow-paged Copy-on-Write B+Tree Delete with sibling merge & root collapse.
pub fn del(
    pager: *pager_mod.Pager,
    db: *pg.DbRoot,
    txnid: u64,
    key: []const u8,
) bool {
    if (db.root_pgno == pg.INVALID_PGNO) return false;

    // 1. Descend to leaf and verify key exists before shadowing anything!
    var path: [MAX_DEPTH]PathFrame = undefined;
    var depth: usize = 0;
    var cur_pgno = db.root_pgno;

    while (true) {
        const p = pager.getPageConst(cur_pgno);
        const kind: pg.PageKind = @enumFromInt(p.headerConst().kind);
        if (kind == .leaf) {
            const res = pg.findSlot(p, key, false);
            if (!res.found) return false;
            path[depth] = .{ .pgno = cur_pgno, .slot_idx = res.idx };
            depth += 1;
            break;
        } else {
            const res = pg.findSlot(p, key, true);
            const child_idx = if (res.found) res.idx else (if (res.idx > 0) res.idx - 1 else 0);
            path[depth] = .{ .pgno = cur_pgno, .slot_idx = child_idx };
            depth += 1;
            cur_pgno = p.branchChildAt(child_idx);
        }
    }

    // 2. Shadow-copy root-to-leaf path
    for (0..depth) |i| {
        const new_p = pager.cowPage(path[i].pgno, txnid);
        path[i].pgno = new_p;
        if (i == 0) {
            db.root_pgno = new_p;
        } else {
            const parent = pager.getPage(path[i - 1].pgno);
            parent.setBranchChildAt(path[i - 1].slot_idx, new_p);
        }
    }

    // 3. Delete entry from shadowed leaf
    const leaf = pager.getPage(path[depth - 1].pgno);
    leaf.deleteAt(path[depth - 1].slot_idx);
    db.entries -= 1;

    // 4. Rebalance / merge underflowing nodes bottom-up
    var lvl: usize = depth - 1;
    while (lvl > 0) : (lvl -= 1) {
        const child_pgno = path[lvl].pgno;
        const child = pager.getPage(child_pgno);
        const child_kind: pg.PageKind = @enumFromInt(child.headerConst().kind);
        const parent = pager.getPage(path[lvl - 1].pgno);
        const pslot = path[lvl - 1].slot_idx;
        const pkeys: usize = parent.headerConst().num_keys;

        // If leaf became empty, remove it from parent directly
        if (child_kind == .leaf and child.headerConst().num_keys == 0) {
            pager.retirePage(child_pgno);
            db.leaf_pages -= 1;
            removeBranchSlot(parent, pslot);
            continue;
        }

        // Try merging with right sibling if combined live payload fits comfortably (< 75% page)
        if (child.usedBytes() < pg.PAGE_SIZE / 3 and pslot + 1 < pkeys) {
            const right_orig = parent.branchChildAt(pslot + 1);
            const right_const = pager.getPageConst(right_orig);
            if (child.usedBytes() + right_const.usedBytes() - pg.HEADER_SIZE < (pg.PAGE_SIZE * 3) / 4) {
                const right_pgno = pager.cowPage(right_orig, txnid);
                const right = pager.getPage(right_pgno);

                if (child_kind == .leaf) {
                    const rn: usize = right.headerConst().num_keys;
                    for (0..rn) |i| {
                        _ = child.insertAt(child.headerConst().num_keys, right.keyAt(i), right.leafValAt(i));
                    }
                    db.leaf_pages -= 1;
                } else {
                    // Branch merge: pull separator from parent into child before right's remaining slots
                    var sep_tmp: [pg.MAX_KEY_LEN]u8 = undefined;
                    const psep = parent.keyAt(pslot + 1);
                    @memcpy(sep_tmp[0..psep.len], psep);
                    var c0_bytes: [8]u8 = undefined;
                    std.mem.writeInt(u64, &c0_bytes, right.branchChildAt(0), .little);
                    _ = child.insertAt(child.headerConst().num_keys, sep_tmp[0..psep.len], &c0_bytes);

                    const rn: usize = right.headerConst().num_keys;
                    for (1..rn) |i| {
                        var cb: [8]u8 = undefined;
                        std.mem.writeInt(u64, &cb, right.branchChildAt(i), .little);
                        _ = child.insertAt(child.headerConst().num_keys, right.keyAt(i), &cb);
                    }
                    db.branch_pages -= 1;
                }
                pager.retirePage(right_pgno);
                parent.deleteAt(pslot + 1);
                continue;
            }
        }
        break;
    }

    // 5. Collapse root if branch has only 1 child or leaf is completely empty
    while (db.root_pgno != pg.INVALID_PGNO) {
        const root = pager.getPageConst(db.root_pgno);
        const rkind: pg.PageKind = @enumFromInt(root.headerConst().kind);
        const rn: usize = root.headerConst().num_keys;
        if (rkind == .leaf and rn == 0) {
            pager.retirePage(db.root_pgno);
            db.root_pgno = pg.INVALID_PGNO;
            db.depth = 0;
            db.leaf_pages = 0;
            break;
        } else if (rkind == .branch and rn == 1) {
            const only_child = root.branchChildAt(0);
            pager.retirePage(db.root_pgno);
            db.root_pgno = only_child;
            db.depth -= 1;
            db.branch_pages -= 1;
        } else {
            break;
        }
    }
    return true;
}

fn removeBranchSlot(parent: *pg.RawPage, slot: usize) void {
    const n: usize = parent.headerConst().num_keys;
    if (slot >= n) return;
    if (slot == 0 and n > 1) {
        // Promote slot 1's child to slot 0 with empty sentinel key
        const next_child = parent.branchChildAt(1);
        parent.deleteAt(0);
        parent.deleteAt(0);
        var cb: [8]u8 = undefined;
        std.mem.writeInt(u64, &cb, next_child, .little);
        _ = parent.insertAt(0, &.{}, &cb);
    } else {
        parent.deleteAt(slot);
    }
}

/// Read-only MVCC B+Tree Cursor supporting forward and reverse range scans on any snapshot!
pub const Cursor = struct {
    pager: *const pager_mod.Pager,
    stack: [MAX_DEPTH]PathFrame,
    depth: usize,
    valid: bool,

    pub fn init(pager: *const pager_mod.Pager) Cursor {
        return .{
            .pager = pager,
            .stack = undefined,
            .depth = 0,
            .valid = false,
        };
    }

    pub fn first(self: *Cursor, db: *const pg.DbRoot) bool {
        self.depth = 0;
        self.valid = false;
        if (db.root_pgno == pg.INVALID_PGNO) return false;
        var cur = db.root_pgno;
        while (true) {
            const p = self.pager.getPageConst(cur);
            const kind: pg.PageKind = @enumFromInt(p.headerConst().kind);
            if (p.headerConst().num_keys == 0) return false;
            self.stack[self.depth] = .{ .pgno = cur, .slot_idx = 0 };
            self.depth += 1;
            if (kind == .leaf) {
                self.valid = true;
                return true;
            }
            cur = p.branchChildAt(0);
        }
    }

    pub fn last(self: *Cursor, db: *const pg.DbRoot) bool {
        self.depth = 0;
        self.valid = false;
        if (db.root_pgno == pg.INVALID_PGNO) return false;
        var cur = db.root_pgno;
        while (true) {
            const p = self.pager.getPageConst(cur);
            const kind: pg.PageKind = @enumFromInt(p.headerConst().kind);
            const n: usize = p.headerConst().num_keys;
            if (n == 0) return false;
            self.stack[self.depth] = .{ .pgno = cur, .slot_idx = n - 1 };
            self.depth += 1;
            if (kind == .leaf) {
                self.valid = true;
                return true;
            }
            cur = p.branchChildAt(n - 1);
        }
    }

    pub fn seekGe(self: *Cursor, db: *const pg.DbRoot, key: []const u8) bool {
        self.depth = 0;
        self.valid = false;
        if (db.root_pgno == pg.INVALID_PGNO) return false;
        var cur = db.root_pgno;
        while (true) {
            const p = self.pager.getPageConst(cur);
            const kind: pg.PageKind = @enumFromInt(p.headerConst().kind);
            if (kind == .leaf) {
                const res = pg.findSlot(p, key, false);
                if (res.idx < p.headerConst().num_keys) {
                    self.stack[self.depth] = .{ .pgno = cur, .slot_idx = res.idx };
                    self.depth += 1;
                    self.valid = true;
                    return true;
                }
                // Advance to next leaf
                self.stack[self.depth] = .{ .pgno = cur, .slot_idx = p.headerConst().num_keys };
                self.depth += 1;
                self.valid = true;
                return self.next();
            } else {
                const res = pg.findSlot(p, key, true);
                const cidx = if (res.found) res.idx else (if (res.idx > 0) res.idx - 1 else 0);
                self.stack[self.depth] = .{ .pgno = cur, .slot_idx = cidx };
                self.depth += 1;
                cur = p.branchChildAt(cidx);
            }
        }
    }

    pub fn currentKey(self: *const Cursor) []const u8 {
        const f = self.stack[self.depth - 1];
        return self.pager.getPageConst(f.pgno).keyAt(f.slot_idx);
    }

    pub fn currentVal(self: *const Cursor) []const u8 {
        const f = self.stack[self.depth - 1];
        return self.pager.getPageConst(f.pgno).leafValAt(f.slot_idx);
    }

    pub fn next(self: *Cursor) bool {
        if (!self.valid or self.depth == 0) return false;
        var lvl = self.depth - 1;
        while (true) {
            const p = self.pager.getPageConst(self.stack[lvl].pgno);
            const n: usize = p.headerConst().num_keys;
            if (self.stack[lvl].slot_idx + 1 < n) {
                self.stack[lvl].slot_idx += 1;
                // Descend leftmost from here down to leaf
                while (lvl + 1 < self.depth) {
                    const parent = self.pager.getPageConst(self.stack[lvl].pgno);
                    const child = parent.branchChildAt(self.stack[lvl].slot_idx);
                    lvl += 1;
                    self.stack[lvl] = .{ .pgno = child, .slot_idx = 0 };
                }
                return true;
            }
            if (lvl == 0) {
                self.valid = false;
                return false;
            }
            lvl -= 1;
        }
    }

    pub fn prev(self: *Cursor) bool {
        if (!self.valid or self.depth == 0) return false;
        var lvl = self.depth - 1;
        while (true) {
            if (self.stack[lvl].slot_idx > 0) {
                self.stack[lvl].slot_idx -= 1;
                // Descend rightmost from here down to leaf
                while (lvl + 1 < self.depth) {
                    const parent = self.pager.getPageConst(self.stack[lvl].pgno);
                    const child = parent.branchChildAt(self.stack[lvl].slot_idx);
                    const cp = self.pager.getPageConst(child);
                    lvl += 1;
                    self.stack[lvl] = .{ .pgno = child, .slot_idx = cp.headerConst().num_keys - 1 };
                }
                return true;
            }
            if (lvl == 0) {
                self.valid = false;
                return false;
            }
            lvl -= 1;
        }
    }
};

pub fn rangeScan(
    pager: *const pager_mod.Pager,
    db: *const pg.DbRoot,
    lo_key: []const u8,
    hi_key: []const u8,
) ScanStats {
    var cur = Cursor.init(pager);
    var count: u64 = 0;
    var h = std.hash.XxHash64.init(0x517C_C1B7_2722_0A95);
    if (cur.seekGe(db, lo_key)) {
        while (true) {
            const k = cur.currentKey();
            if (pg.compareKeys(k, hi_key) == .gt) break;
            h.update(k);
            h.update(cur.currentVal());
            count += 1;
            if (!cur.next()) break;
        }
    }
    return .{ .count = count, .hash = h.final() };
}

pub fn verifyOrderAndHash(pager: *const pager_mod.Pager, db: *const pg.DbRoot) ScanStats {
    var cur = Cursor.init(pager);
    var count: u64 = 0;
    var h = std.hash.XxHash64.init(0x243F_6A88_85A3_08D3);
    var prev_buf: [pg.MAX_KEY_LEN]u8 = undefined;
    var prev_len: usize = 0;
    var has_prev = false;

    if (cur.first(db)) {
        while (true) {
            const k = cur.currentKey();
            const v = cur.currentVal();
            if (has_prev) {
                if (pg.compareKeys(prev_buf[0..prev_len], k) != .lt) {
                    @trap(); // Strict B+Tree key ordering invariant violation!
                }
            }
            @memcpy(prev_buf[0..k.len], k);
            prev_len = k.len;
            has_prev = true;
            h.update(k);
            h.update(v);
            count += 1;
            if (!cur.next()) break;
        }
    }
    return .{ .count = count, .hash = h.final() };
}
