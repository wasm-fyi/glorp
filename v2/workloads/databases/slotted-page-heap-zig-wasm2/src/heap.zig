const pg = @import("page.zig");

pub const NUM_PAGES: usize = 16;

pub const Tid = struct {
    page_id: u16,
    slot_id: u16,
};

pub const HeapStats = struct {
    inserts: u64 = 0,
    updates_in_place: u64 = 0,
    updates_in_page: u64 = 0,
    updates_cross_page: u64 = 0,
    deletes: u64 = 0,
    compactions: u64 = 0,
};

pub const SlottedHeap = struct {
    pages: [NUM_PAGES]pg.SlottedPage,
    fsm: [NUM_PAGES]u16,
    scratch: [pg.PAGE_SIZE]u8,
    stats: HeapStats,

    pub fn init(self: *SlottedHeap) void {
        for (&self.pages, 0..) |*p, idx| {
            p.init();
            self.fsm[idx] = @intCast(p.freeTotal());
        }
        self.stats = .{};
    }

    pub fn insert(self: *SlottedHeap, payload: []const u8, hint_page: usize) ?Tid {
        var step: usize = 0;
        while (step < NUM_PAGES) : (step += 1) {
            const pid = (hint_page + step) % NUM_PAGES;
            if (@as(usize, self.fsm[pid]) < payload.len + pg.LINE_PTR_SIZE) continue;
            const before_dead = self.pages[pid].header().dead_bytes;
            if (self.pages[pid].insertTuple(payload, &self.scratch)) |slot| {
                if (self.pages[pid].header().dead_bytes == 0 and before_dead > 0) {
                    self.stats.compactions += 1;
                }
                self.fsm[pid] = @intCast(self.pages[pid].freeTotal());
                self.stats.inserts += 1;
                return .{ .page_id = @intCast(pid), .slot_id = slot };
            }
        }
        return null;
    }

    pub fn read(self: *const SlottedHeap, tid: Tid) ?[]const u8 {
        if (tid.page_id >= NUM_PAGES) return null;
        return self.pages[tid.page_id].readTuple(tid.slot_id);
    }

    pub fn delete(self: *SlottedHeap, tid: Tid) bool {
        if (tid.page_id >= NUM_PAGES) return false;
        if (self.pages[tid.page_id].deleteTuple(tid.slot_id)) {
            self.fsm[tid.page_id] = @intCast(self.pages[tid.page_id].freeTotal());
            self.stats.deletes += 1;
            return true;
        }
        return false;
    }

    pub fn update(self: *SlottedHeap, tid: *Tid, new_payload: []const u8) bool {
        if (tid.page_id >= NUM_PAGES) return false;
        const pid = tid.page_id;
        const before_dead = self.pages[pid].header().dead_bytes;
        switch (self.pages[pid].updateTuple(tid.slot_id, new_payload, &self.scratch)) {
            .updated_in_place => {
                self.fsm[pid] = @intCast(self.pages[pid].freeTotal());
                self.stats.updates_in_place += 1;
                return true;
            },
            .updated_relocated_in_page => {
                if (self.pages[pid].header().dead_bytes == 0 and before_dead > 0) {
                    self.stats.compactions += 1;
                }
                self.fsm[pid] = @intCast(self.pages[pid].freeTotal());
                self.stats.updates_in_page += 1;
                return true;
            },
            .needs_other_page => {
                // Cross-page tuple migration: delete old tuple and insert onto another page
                const new_tid = self.insert(new_payload, (pid + 1) % NUM_PAGES) orelse return false;
                _ = self.pages[pid].deleteTuple(tid.slot_id);
                self.fsm[pid] = @intCast(self.pages[pid].freeTotal());
                tid.* = new_tid;
                self.stats.updates_cross_page += 1;
                return true;
            },
            .invalid_slot => return false,
        }
    }

    pub fn compactAllFragmented(self: *SlottedHeap, min_dead_bytes: u16) void {
        for (&self.pages, 0..) |*p, idx| {
            if (p.header().dead_bytes >= min_dead_bytes) {
                p.compact(&self.scratch);
                p.sealChecksum();
                self.fsm[idx] = @intCast(p.freeTotal());
                self.stats.compactions += 1;
            } else {
                p.sealChecksum();
            }
        }
    }
};
