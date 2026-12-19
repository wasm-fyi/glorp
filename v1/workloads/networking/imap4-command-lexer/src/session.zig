const std = @import("std");
const types = @import("types.zig");

pub const MAX_MESSAGES: usize = 64;

pub const MessageMeta = struct {
    uid: u32 = 0,
    size: u32 = 0,
    flags: types.FlagBits = .{},
    subject_hash: u64 = 0,
    from_hash: u64 = 0,
    body_hash: u64 = 0,
    exists: bool = false,
};

pub const ImapSession = struct {
    state: types.SessionState = .not_authenticated,
    idling: bool = false,
    utf8_enabled: bool = false,
    selected_readonly: bool = false,
    uid_next: u32 = 1001,
    msgs: [MAX_MESSAGES]MessageMeta = @splat(.{}),
    msg_count: usize = 0,
    ok_responses: u32 = 0,
    no_responses: u32 = 0,
    bad_responses: u32 = 0,
    result_acc: u64 = 0xcbf29ce484222325,

    pub fn reset(self: *ImapSession) void {
        self.state = .not_authenticated;
        self.idling = false;
        self.utf8_enabled = false;
        self.selected_readonly = false;
        self.uid_next = 1001;
        self.msg_count = 0;
        self.ok_responses = 0;
        self.no_responses = 0;
        self.bad_responses = 0;
        self.result_acc = 0xcbf29ce484222325;

        // Seed 24 deterministic mailbox messages
        const subj_samples = [_][]const u8{
            "Quarterly Report",
            "Build Failed",
            "RFC 9051 Review",
            "Security Alert",
        };
        const from_samples = [_][]const u8{
            "alice@example.com",
            "ci@build.local",
            "bob@ietf.org",
            "ops@infra.net",
        };
        for (0..24) |i| {
            self.msgs[i] = .{
                .uid = self.uid_next,
                .size = @intCast(512 + i * 384),
                .flags = .{
                    .seen = (i % 3) != 0,
                    .answered = (i % 5) == 0,
                    .flagged = (i % 4) == 1,
                    .deleted = false,
                    .draft = (i % 7) == 0,
                },
                .subject_hash = types.hashSliceCi(subj_samples[i & 3]),
                .from_hash = types.hashSliceCi(from_samples[i & 3]),
                .body_hash = 0x1000 +% @as(u64, i),
                .exists = true,
            };
            self.uid_next += 1;
            self.msg_count += 1;
        }
    }

    fn mix(self: *ImapSession, v: u64) void {
        self.result_acc = (self.result_acc ^ v) *% 0x100000001b3;
    }

    fn evalSearch(self: *const ImapSession, plan: *const types.SearchPlan, node_idx: u16, seq_num: u32, m: *const MessageMeta) bool {
        if (node_idx == 0) return false;
        const node = &plan.nodes[@intCast(node_idx - 1)];
        return switch (node.op) {
            .all => true,
            .answered => m.flags.answered,
            .deleted => m.flags.deleted,
            .draft => m.flags.draft,
            .flagged => m.flags.flagged,
            .seen => m.flags.seen,
            .unseen => !m.flags.seen,
            .unanswered => !m.flags.answered,
            .undeleted => !m.flags.deleted,
            .unflagged => !m.flags.flagged,
            .larger => m.size > node.num_arg,
            .smaller => m.size < node.num_arg,
            .subject => m.subject_hash == node.str1_hash,
            .from_addr => m.from_hash == node.str1_hash,
            .header, .body_text, .before, .since => true,
            .seq_set => node.seq.matches(seq_num, @intCast(self.msg_count)),
            .uid_set => node.seq.matches(m.uid, self.uid_next - 1),
            .not_op => !self.evalSearch(plan, node.left, seq_num, m),
            .or_op => self.evalSearch(plan, node.left, seq_num, m) or self.evalSearch(plan, node.right, seq_num, m),
            .and_op => self.evalSearch(plan, node.left, seq_num, m) and self.evalSearch(plan, node.right, seq_num, m),
        };
    }

    fn applyStoreFlags(dst: *types.FlagBits, spec: types.StoreSpec) void {
        switch (spec.mode) {
            .replace => dst.* = spec.flags,
            .add => {
                const a: u8 = @bitCast(dst.*);
                const b: u8 = @bitCast(spec.flags);
                dst.* = @bitCast(a | b);
            },
            .remove => {
                const a: u8 = @bitCast(dst.*);
                const b: u8 = @bitCast(spec.flags);
                dst.* = @bitCast(a & ~b);
            },
        }
    }

    pub fn execute(self: *ImapSession, cmd: *const types.TaggedCommand) void {
        self.mix(@intFromEnum(cmd.kind));
        self.mix(types.hashSlice(cmd.tagSlice()));

        if (self.idling) {
            if (cmd.kind == .done) {
                self.idling = false;
                self.ok_responses += 1;
                self.mix(0xD04E);
            } else {
                self.bad_responses += 1;
            }
            return;
        }

        switch (cmd.kind) {
            .capability, .noop => {
                self.ok_responses += 1;
            },
            .logout => {
                self.state = .logout;
                self.ok_responses += 1;
            },
            .starttls, .login, .authenticate => {
                if (self.state != .not_authenticated) {
                    self.bad_responses += 1;
                    return;
                }
                if (cmd.kind == .login or cmd.kind == .authenticate) {
                    self.state = .authenticated;
                }
                self.ok_responses += 1;
            },
            .enable => {
                if (self.state != .authenticated) {
                    self.bad_responses += 1;
                    return;
                }
                self.utf8_enabled = true;
                self.ok_responses += 1;
            },
            .select, .examine => {
                if (self.state != .authenticated and self.state != .selected) {
                    self.bad_responses += 1;
                    return;
                }
                self.state = .selected;
                self.selected_readonly = (cmd.kind == .examine);
                self.ok_responses += 1;
            },
            .list, .namespace, .status, .create, .delete_mbx, .rename, .subscribe, .unsubscribe => {
                if (self.state != .authenticated and self.state != .selected) {
                    self.bad_responses += 1;
                    return;
                }
                self.ok_responses += 1;
                self.mix(cmd.arg1_hash ^ cmd.status_mask ^ cmd.list_ret_flags);
            },
            .append => {
                if (self.state != .authenticated and self.state != .selected) {
                    self.bad_responses += 1;
                    return;
                }
                if (cmd.literal_count > 0 and self.msg_count < MAX_MESSAGES) {
                    self.msgs[self.msg_count] = .{
                        .uid = self.uid_next,
                        .size = cmd.literals[0].length,
                        .flags = cmd.store_spec.flags,
                        .subject_hash = cmd.arg1_hash,
                        .from_hash = cmd.arg2_hash,
                        .body_hash = cmd.literals[0].digest,
                        .exists = true,
                    };
                    self.uid_next += 1;
                    self.msg_count += 1;
                    self.mix(cmd.literals[0].digest);
                }
                self.ok_responses += 1;
            },
            .idle => {
                if (self.state != .authenticated and self.state != .selected) {
                    self.bad_responses += 1;
                    return;
                }
                self.idling = true;
            },
            .close, .unselect => {
                if (self.state != .selected) {
                    self.bad_responses += 1;
                    return;
                }
                self.state = .authenticated;
                self.ok_responses += 1;
            },
            .expunge => {
                if (self.state != .selected or self.selected_readonly) {
                    self.no_responses += 1;
                    return;
                }
                var write_i: usize = 0;
                for (0..self.msg_count) |i| {
                    const m = &self.msgs[i];
                    const uid_ok = !cmd.uid_mode or cmd.seq_set.matches(m.uid, self.uid_next - 1);
                    if (m.flags.deleted and uid_ok) {
                        self.mix(m.uid);
                    } else {
                        self.msgs[write_i] = m.*;
                        write_i += 1;
                    }
                }
                self.msg_count = write_i;
                self.ok_responses += 1;
            },
            .search => {
                if (self.state != .selected) {
                    self.bad_responses += 1;
                    return;
                }
                var hits: u64 = 0;
                for (0..self.msg_count) |i| {
                    const m = &self.msgs[i];
                    if (self.evalSearch(&cmd.search_plan, cmd.search_plan.root, @intCast(i + 1), m)) {
                        hits += 1;
                        self.mix(if (cmd.uid_mode) m.uid else @as(u64, i + 1));
                    }
                }
                self.mix(hits);
                self.ok_responses += 1;
            },
            .fetch => {
                if (self.state != .selected) {
                    self.bad_responses += 1;
                    return;
                }
                const max_v: u32 = if (cmd.uid_mode) self.uid_next - 1 else @intCast(self.msg_count);
                for (0..self.msg_count) |i| {
                    const m = &self.msgs[i];
                    const id: u32 = if (cmd.uid_mode) m.uid else @intCast(i + 1);
                    if (cmd.seq_set.matches(id, max_v)) {
                        for (cmd.fetch_att.items[0..cmd.fetch_att.len]) |it| {
                            self.mix(@intFromEnum(it.kind));
                            self.mix(@intFromEnum(it.section));
                            self.mix(it.header_fields_hash ^ it.partial_offset ^ it.partial_count);
                        }
                        self.mix(m.uid ^ m.size ^ @as(u8, @bitCast(m.flags)));
                    }
                }
                self.ok_responses += 1;
            },
            .store => {
                if (self.state != .selected or self.selected_readonly) {
                    self.no_responses += 1;
                    return;
                }
                const max_v: u32 = if (cmd.uid_mode) self.uid_next - 1 else @intCast(self.msg_count);
                for (0..self.msg_count) |i| {
                    const m = &self.msgs[i];
                    const id: u32 = if (cmd.uid_mode) m.uid else @intCast(i + 1);
                    if (cmd.seq_set.matches(id, max_v)) {
                        applyStoreFlags(&m.flags, cmd.store_spec);
                        self.mix(m.uid ^ @as(u8, @bitCast(m.flags)));
                    }
                }
                self.ok_responses += 1;
            },
            .copy, .move => {
                if (self.state != .selected) {
                    self.bad_responses += 1;
                    return;
                }
                const max_v: u32 = if (cmd.uid_mode) self.uid_next - 1 else @intCast(self.msg_count);
                var moved: u32 = 0;
                for (0..self.msg_count) |i| {
                    const m = &self.msgs[i];
                    const id: u32 = if (cmd.uid_mode) m.uid else @intCast(i + 1);
                    if (cmd.seq_set.matches(id, max_v)) {
                        moved += 1;
                        self.mix(m.uid);
                    }
                }
                self.mix(moved ^ cmd.arg1_hash);
                self.ok_responses += 1;
            },
            .done, .unknown => {
                self.bad_responses += 1;
            },
        }
    }
};
