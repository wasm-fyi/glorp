const std = @import("std");
const schema = @import("schema.zig");
const expr = @import("expr.zig");

pub const Winner = struct {
    req: expr.RequiredProps,
    best_expr: ?expr.ExprId,
    best_cost: f64,
    pruned_limit: f64,
    complete: bool,
};

pub const Group = struct {
    id: expr.GroupId,
    props: expr.LogicalProps,
    exprs: std.ArrayListUnmanaged(expr.ExprId),
    winners: std.ArrayListUnmanaged(Winner),
    explored: bool,

    pub fn findWinner(self: *Group, req: expr.RequiredProps) ?*Winner {
        for (self.winners.items) |*w| {
            if (expr.RequiredProps.eql(w.req, req)) return w;
        }
        return null;
    }
};

pub const Memo = struct {
    allocator: std.mem.Allocator,
    groups: std.ArrayListUnmanaged(Group),
    exprs: std.ArrayListUnmanaged(expr.GroupExpr),
    dedup: std.AutoHashMapUnmanaged(expr.ExprKey, expr.ExprId),
    dedup_hits: u32,

    pub fn init(allocator: std.mem.Allocator) Memo {
        return .{
            .allocator = allocator,
            .groups = .empty,
            .exprs = .empty,
            .dedup = .empty,
            .dedup_hits = 0,
        };
    }

    pub fn computeLogicalProps(self: *const Memo, op: expr.Op, children: []const expr.GroupId) expr.LogicalProps {
        switch (op) {
            .logical_scan, .seq_scan => |tid| {
                const t = schema.TABLES[tid];
                return .{
                    .rows = t.rows,
                    .cols = schema.tableCols(tid),
                    .tables = @as(u16, 1) << @intCast(tid),
                    .row_width = t.row_width,
                    .profile = .{ 1.0, 1.0, 0.1, @floatFromInt(t.row_width) },
                };
            },
            .index_scan => |s| {
                const t = schema.TABLES[s.table_id];
                const sel = if (s.has_pred) schema.estimateSelectivity(s.pred) else 1.0;
                return .{
                    .rows = @max(1.0, t.rows * sel),
                    .cols = schema.tableCols(s.table_id),
                    .tables = @as(u16, 1) << @intCast(s.table_id),
                    .row_width = t.row_width,
                    .profile = .{ @floatCast(sel), 1.0, 0.15, @floatFromInt(t.row_width) },
                };
            },
            .logical_filter, .phys_filter => |pred| {
                const cp = self.groups.items[children[0]].props;
                const sel = schema.estimateSelectivity(pred);
                return .{
                    .rows = @max(1.0, cp.rows * sel),
                    .cols = cp.cols,
                    .tables = cp.tables,
                    .row_width = cp.row_width,
                    .profile = cp.profile * schema.Vec4f{ @floatCast(sel), 1.0, 1.05, 1.0 },
                };
            },
            .logical_project, .phys_project => |cols| {
                const cp = self.groups.items[children[0]].props;
                const n_cols: u32 = @popCount(cols);
                const w = @max(@as(u32, 8), n_cols * 12);
                return .{
                    .rows = cp.rows,
                    .cols = cols,
                    .tables = cp.tables,
                    .row_width = @min(cp.row_width, w),
                    .profile = .{ cp.profile[0], cp.profile[1], cp.profile[2], @floatFromInt(w) },
                };
            },
            .logical_join, .hash_join, .merge_join, .nested_loop_join => |j| {
                const lp = self.groups.items[children[0]].props;
                const rp = self.groups.items[children[1]].props;
                const ndv_l = schema.COLUMNS[j.left_col].ndv;
                const ndv_r = schema.COLUMNS[j.right_col].ndv;
                const max_ndv = @max(1.0, @max(ndv_l, ndv_r));
                const raw_rows = (lp.rows * rp.rows) / max_ndv;
                const rows = switch (j.join_type) {
                    .inner => @max(1.0, raw_rows),
                    .left => @max(lp.rows, raw_rows),
                    .semi => @max(1.0, @min(lp.rows, raw_rows)),
                };
                const cols = switch (j.join_type) {
                    .semi => lp.cols,
                    else => lp.cols | rp.cols,
                };
                const width = switch (j.join_type) {
                    .semi => lp.row_width,
                    else => lp.row_width + rp.row_width,
                };
                const fanout: f32 = @floatCast(@min(100.0, rows / @max(1.0, @min(lp.rows, rp.rows))));
                return .{
                    .rows = rows,
                    .cols = cols,
                    .tables = lp.tables | rp.tables,
                    .row_width = width,
                    .profile = .{
                        @min(lp.profile[0], rp.profile[0]),
                        fanout,
                        @max(lp.profile[2], rp.profile[2]) + 0.05,
                        @floatFromInt(width),
                    },
                };
            },
            .logical_agg, .hash_agg, .stream_agg => |a| {
                const cp = self.groups.items[children[0]].props;
                const g_ndv = schema.COLUMNS[a.group_col].ndv;
                const rows = @max(1.0, @min(cp.rows, g_ndv));
                return .{
                    .rows = rows,
                    .cols = schema.colBit(a.group_col) | schema.colBit(a.agg_col),
                    .tables = cp.tables,
                    .row_width = 24,
                    .profile = .{ cp.profile[0], 1.0, 0.2, 24.0 },
                };
            },
            .logical_sort, .quick_sort => {
                return self.groups.items[children[0]].props;
            },
            .logical_limit, .phys_limit => |lim| {
                var cp = self.groups.items[children[0]].props;
                cp.rows = @min(cp.rows, @as(f64, @floatFromInt(lim)));
                return cp;
            },
            .top_n => |t| {
                var cp = self.groups.items[children[0]].props;
                cp.rows = @min(cp.rows, @as(f64, @floatFromInt(t.limit)));
                return cp;
            },
        }
    }

    pub const InsertOutcome = struct {
        expr_id: expr.ExprId,
        group_id: expr.GroupId,
        is_new: bool,
    };

    pub fn insertExpr(
        self: *Memo,
        op: expr.Op,
        children: []const expr.GroupId,
        target_group: ?expr.GroupId,
        is_enforcer: bool,
    ) !InsertOutcome {
        const key = expr.ExprKey.from(op, children);
        if (self.dedup.get(key)) |existing_id| {
            self.dedup_hits += 1;
            const existing = self.exprs.items[existing_id];
            return .{
                .expr_id = existing_id,
                .group_id = existing.group_id,
                .is_new = false,
            };
        }

        const gid: expr.GroupId = if (target_group) |tg| tg else blk: {
            const new_gid: expr.GroupId = @intCast(self.groups.items.len);
            const props = self.computeLogicalProps(op, children);
            try self.groups.append(self.allocator, .{
                .id = new_gid,
                .props = props,
                .exprs = .empty,
                .winners = .empty,
                .explored = false,
            });
            break :blk new_gid;
        };

        var ch_arr = [2]expr.GroupId{ expr.INVALID_GROUP, expr.INVALID_GROUP };
        for (children, 0..) |c, i| {
            ch_arr[i] = c;
        }

        const eid: expr.ExprId = @intCast(self.exprs.items.len);
        try self.exprs.append(self.allocator, .{
            .id = eid,
            .group_id = gid,
            .op = op,
            .children = ch_arr,
            .num_children = @intCast(children.len),
            .rules_applied = 0,
            .is_enforcer = is_enforcer,
        });
        try self.groups.items[gid].exprs.append(self.allocator, eid);
        try self.dedup.put(self.allocator, key, eid);

        return .{
            .expr_id = eid,
            .group_id = gid,
            .is_new = true,
        };
    }

    pub fn insertLogicalTree(self: *Memo, node: *const expr.LogicalNode) !expr.GroupId {
        var ch: [2]expr.GroupId = .{ expr.INVALID_GROUP, expr.INVALID_GROUP };
        var n: usize = 0;
        if (node.left) |l| {
            ch[n] = try self.insertLogicalTree(l);
            n += 1;
        }
        if (node.right) |r| {
            ch[n] = try self.insertLogicalTree(r);
            n += 1;
        }
        const out = try self.insertExpr(node.op, ch[0..n], null, false);
        return out.group_id;
    }

    pub fn updateWinner(
        self: *Memo,
        gid: expr.GroupId,
        req: expr.RequiredProps,
        best_expr: ?expr.ExprId,
        best_cost: f64,
        limit: f64,
        complete: bool,
    ) !void {
        const g = &self.groups.items[gid];
        if (g.findWinner(req)) |w| {
            if (best_expr != null and best_cost < w.best_cost) {
                w.best_expr = best_expr;
                w.best_cost = best_cost;
            }
            if (complete) {
                w.complete = true;
            }
            if (limit > w.pruned_limit) {
                w.pruned_limit = limit;
            }
            return;
        }
        try g.winners.append(self.allocator, .{
            .req = req,
            .best_expr = best_expr,
            .best_cost = best_cost,
            .pruned_limit = limit,
            .complete = complete,
        });
    }
};
