const std = @import("std");
const expr = @import("expr.zig");
const cost = @import("cost.zig");
const memo_mod = @import("memo.zig");
const rules = @import("rules.zig");

pub const OptStats = struct {
    rules_fired: u32 = 0,
    exprs_generated: u32 = 0,
    pruned_branches: u32 = 0,
    enforcers_added: u32 = 0,
    memo_hits: u32 = 0,
};

pub const PlanSummary = struct {
    total_cost: f64,
    node_count: u32,
    plan_hash: u64,
};

pub const Optimizer = struct {
    memo: memo_mod.Memo,
    stats: OptStats,
    max_group_exprs: usize,

    pub fn init(allocator: std.mem.Allocator) Optimizer {
        return .{
            .memo = memo_mod.Memo.init(allocator),
            .stats = .{},
            .max_group_exprs = 48,
        };
    }

    // Explore all logical equivalences in a group (bottom-up children then group transformations)
    pub fn exploreGroup(self: *Optimizer, gid: expr.GroupId) !void {
        if (self.memo.groups.items[gid].explored) return;
        self.memo.groups.items[gid].explored = true;

        var pass: u32 = 0;
        while (pass < 3) : (pass += 1) {
            var changed = false;
            var idx: usize = 0;
            while (idx < self.memo.groups.items[gid].exprs.items.len) : (idx += 1) {
                if (self.memo.groups.items[gid].exprs.items.len >= self.max_group_exprs) break;
                const eid = self.memo.groups.items[gid].exprs.items[idx];
                const ge = self.memo.exprs.items[eid];
                if (ge.op.isPhysical()) continue;

                // Explore children first so multi-level rules (associativity, pushdown) see child forms
                var ci: u8 = 0;
                while (ci < ge.num_children) : (ci += 1) {
                    const child_gid = ge.children[ci];
                    if (child_gid != gid) {
                        try self.exploreGroup(child_gid);
                    }
                }

                for (rules.TRANSFORMATION_RULES) |rule| {
                    if (self.memo.groups.items[gid].exprs.items.len >= self.max_group_exprs) break;
                    if (rules.hasFired(self.memo.exprs.items[eid], rule.id)) continue;
                    rules.markFired(&self.memo, eid, rule.id);
                    self.stats.rules_fired += 1;
                    const created = try rule.apply(&self.memo, eid);
                    if (created > 0) {
                        self.stats.exprs_generated += created;
                        changed = true;
                    }
                }
            }
            if (!changed) break;
        }
    }

    // Materialize physical operator candidates for all logical expressions in a group
    fn implementGroup(self: *Optimizer, gid: expr.GroupId) !void {
        const initial_len = self.memo.groups.items[gid].exprs.items.len;
        var idx: usize = 0;
        while (idx < initial_len) : (idx += 1) {
            const eid = self.memo.groups.items[gid].exprs.items[idx];
            if (self.memo.exprs.items[eid].op.isPhysical()) continue;

            for (rules.IMPLEMENTATION_RULES) |rule| {
                if (rules.hasFired(self.memo.exprs.items[eid], rule.id)) continue;
                rules.markFired(&self.memo, eid, rule.id);
                self.stats.rules_fired += 1;
                const created = try rule.apply(&self.memo, eid);
                self.stats.exprs_generated += created;
            }
        }
    }

    // Determine required child properties for a physical operator given parent requirement
    fn childRequiredProps(op: expr.Op, parent_req: expr.RequiredProps) struct { c0: expr.RequiredProps, c1: expr.RequiredProps, satisfies: bool } {
        switch (op) {
            .merge_join => |j| {
                const del = expr.SortOrder{ .col = j.left_col, .asc = true };
                const sat = expr.SortOrder.satisfies(del, parent_req.order);
                return .{
                    .c0 = .{ .order = .{ .col = j.left_col, .asc = true } },
                    .c1 = .{ .order = .{ .col = j.right_col, .asc = true } },
                    .satisfies = sat,
                };
            },
            .stream_agg => |a| {
                const del = expr.SortOrder{ .col = a.group_col, .asc = true };
                const sat = expr.SortOrder.satisfies(del, parent_req.order);
                return .{
                    .c0 = .{ .order = .{ .col = a.group_col, .asc = true } },
                    .c1 = expr.RequiredProps.ANY,
                    .satisfies = sat,
                };
            },
            .quick_sort => |ord| {
                const sat = expr.SortOrder.satisfies(ord, parent_req.order);
                return .{
                    .c0 = expr.RequiredProps.ANY,
                    .c1 = expr.RequiredProps.ANY,
                    .satisfies = sat,
                };
            },
            .top_n => |t| {
                const sat = expr.SortOrder.satisfies(t.order, parent_req.order);
                return .{
                    .c0 = expr.RequiredProps.ANY,
                    .c1 = expr.RequiredProps.ANY,
                    .satisfies = sat,
                };
            },
            .phys_filter, .phys_project, .phys_limit => {
                // Order-preserving operators pass parent's required order straight to their child!
                return .{
                    .c0 = parent_req,
                    .c1 = expr.RequiredProps.ANY,
                    .satisfies = true,
                };
            },
            else => {
                const sat = expr.SortOrder.satisfies(op.deliveredOrder(), parent_req.order);
                return .{
                    .c0 = expr.RequiredProps.ANY,
                    .c1 = expr.RequiredProps.ANY,
                    .satisfies = sat,
                };
            },
        }
    }

    // Cascades top-down branch-and-bound group optimization with property enforcement
    pub fn optimizeGroup(
        self: *Optimizer,
        gid: expr.GroupId,
        req: expr.RequiredProps,
        cost_limit: f64,
    ) anyerror!?f64 {
        // 1. Check memoized winner table
        if (self.memo.groups.items[gid].findWinner(req)) |w| {
            if (w.complete) {
                self.stats.memo_hits += 1;
                if (w.best_expr != null and w.best_cost <= cost_limit) {
                    return w.best_cost;
                }
                self.stats.pruned_branches += 1;
                return null;
            }
            if (w.pruned_limit >= cost_limit) {
                self.stats.pruned_branches += 1;
                return null;
            }
        }

        // 2. Explore logical equivalences and generate physical operators
        try self.exploreGroup(gid);
        try self.implementGroup(gid);

        var best_cost: f64 = cost_limit;
        var best_eid: ?expr.ExprId = null;

        // 3. Evaluate physical expressions in this group
        const out_props = self.memo.groups.items[gid].props;
        const expr_count = self.memo.groups.items[gid].exprs.items.len;
        var idx: usize = 0;
        while (idx < expr_count) : (idx += 1) {
            const eid = self.memo.groups.items[gid].exprs.items[idx];
            const ge = self.memo.exprs.items[eid];
            if (!ge.op.isPhysical() or ge.is_enforcer) continue;

            const req_info = childRequiredProps(ge.op, req);
            if (!req_info.satisfies) continue;

            // Special optimization: QuickSort on a child that already delivers the order has zero sort cost
            if (ge.op == .quick_sort) {
                const ord = ge.op.quick_sort;
                const child_gid = ge.children[0];
                if (try self.optimizeGroup(child_gid, .{ .order = ord }, best_cost)) |zero_sort_cost| {
                    if (zero_sort_cost < best_cost) {
                        best_cost = zero_sort_cost;
                        best_eid = eid;
                    }
                }
            }

            const c0_props: ?expr.LogicalProps = if (ge.num_children >= 1) self.memo.groups.items[ge.children[0]].props else null;
            const c1_props: ?expr.LogicalProps = if (ge.num_children >= 2) self.memo.groups.items[ge.children[1]].props else null;

            const local_c = cost.localOperatorCost(ge.op, out_props, c0_props, c1_props);
            if (local_c >= best_cost) {
                self.stats.pruned_branches += 1;
                continue;
            }

            var total_c = local_c;
            var feasible = true;

            if (ge.num_children >= 1) {
                const rem = best_cost - total_c;
                if (try self.optimizeGroup(ge.children[0], req_info.c0, rem)) |c0_cost| {
                    total_c += c0_cost;
                } else {
                    feasible = false;
                }
            }
            if (feasible and ge.num_children >= 2) {
                const rem = best_cost - total_c;
                if (rem <= 0.0) {
                    feasible = false;
                    self.stats.pruned_branches += 1;
                } else if (try self.optimizeGroup(ge.children[1], req_info.c1, rem)) |c1_cost| {
                    total_c += c1_cost;
                } else {
                    feasible = false;
                }
            }

            if (feasible and total_c < best_cost) {
                best_cost = total_c;
                best_eid = eid;
            }
        }

        // 4. Physical property enforcer: if a specific sort order is required,
        // check if (unordered best plan + QuickSort enforcer) is cheaper!
        if (req.order.col != null) {
            const sort_op = expr.Op{ .quick_sort = req.order };
            const enforce_local = cost.localOperatorCost(sort_op, out_props, out_props, null);
            if (enforce_local < best_cost) {
                const rem = best_cost - enforce_local;
                if (try self.optimizeGroup(gid, expr.RequiredProps.ANY, rem)) |base_cost| {
                    const enforced_total = enforce_local + base_cost;
                    if (enforced_total < best_cost) {
                        const enf_ch = [1]expr.GroupId{gid};
                        const enf_res = try self.memo.insertExpr(sort_op, &enf_ch, gid, true);
                        if (enf_res.is_new) {
                            self.stats.enforcers_added += 1;
                        }
                        best_cost = enforced_total;
                        best_eid = enf_res.expr_id;
                    }
                }
            } else {
                self.stats.pruned_branches += 1;
            }
        }

        const complete = (best_eid != null);
        try self.memo.updateWinner(gid, req, best_eid, best_cost, cost_limit, complete);
        return if (best_eid != null) best_cost else null;
    }

    // Extract winning physical plan tree and compute deterministic structural hash
    pub fn extractBestPlan(
        self: *const Optimizer,
        gid: expr.GroupId,
        req: expr.RequiredProps,
        depth: u32,
    ) PlanSummary {
        if (depth > 32) {
            return .{ .total_cost = std.math.inf(f64), .node_count = 0, .plan_hash = 0xDEAD };
        }
        const g = &self.memo.groups.items[gid];
        const w = g.findWinner(req) orelse return .{ .total_cost = std.math.inf(f64), .node_count = 0, .plan_hash = 0xBEEF };
        const eid = w.best_expr orelse return .{ .total_cost = std.math.inf(f64), .node_count = 0, .plan_hash = 0xCAFE };
        const ge = self.memo.exprs.items[eid];

        var h: u64 = 14695981039346656037;
        h = mixU64(h, ge.op.tagId());
        h = mixU64(h, cost.quantizeCost(w.best_cost));

        // Enforcer wraps unordered winner in the same group
        if (ge.is_enforcer) {
            const inner = self.extractBestPlan(gid, expr.RequiredProps.ANY, depth + 1);
            h = mixU64(h, 0xE4F0);
            h = mixU64(h, inner.plan_hash);
            return .{
                .total_cost = w.best_cost,
                .node_count = inner.node_count + 1,
                .plan_hash = h,
            };
        }

        const req_info = childRequiredProps(ge.op, req);
        var nodes: u32 = 1;
        if (ge.num_children >= 1) {
            const c0 = self.extractBestPlan(ge.children[0], req_info.c0, depth + 1);
            nodes += c0.node_count;
            h = mixU64(h, c0.plan_hash);
        }
        if (ge.num_children >= 2) {
            const c1 = self.extractBestPlan(ge.children[1], req_info.c1, depth + 1);
            nodes += c1.node_count;
            h = mixU64(h, c1.plan_hash);
        }

        return .{
            .total_cost = w.best_cost,
            .node_count = nodes,
            .plan_hash = h,
        };
    }

    pub const NaiveCostResult = struct { cost: f64, props: expr.LogicalProps };

    // Compute unoptimized naive physical plan cost (SeqScan + HashJoin + HashAgg + QuickSort + root order enforcer)
    pub fn naivePlanCost(self: *const Optimizer, node: *const expr.LogicalNode, req: expr.RequiredProps) NaiveCostResult {
        const base = self.naivePlanCostRec(node);
        if (req.order.col != null and !expr.SortOrder.satisfies(node.op.deliveredOrder(), req.order)) {
            const sort_c = cost.localOperatorCost(.{ .quick_sort = req.order }, base.props, base.props, null);
            return .{ .cost = base.cost + sort_c, .props = base.props };
        }
        return base;
    }

    fn naivePlanCostRec(self: *const Optimizer, node: *const expr.LogicalNode) NaiveCostResult {
        var l_cost: f64 = 0.0;
        var r_cost: f64 = 0.0;
        var l_props: ?expr.LogicalProps = null;
        var r_props: ?expr.LogicalProps = null;

        if (node.left) |l| {
            const lr = self.naivePlanCostRec(l);
            l_cost = lr.cost;
            l_props = lr.props;
        }
        if (node.right) |r| {
            const rr = self.naivePlanCostRec(r);
            r_cost = rr.cost;
            r_props = rr.props;
        }

        const phys_op: expr.Op = switch (node.op) {
            .logical_scan => |t| .{ .seq_scan = t },
            .logical_filter => |p| .{ .phys_filter = p },
            .logical_project => |c| .{ .phys_project = c },
            .logical_join => |j| .{ .hash_join = j },
            .logical_agg => |a| .{ .hash_agg = a },
            .logical_sort => |o| .{ .quick_sort = o },
            .logical_limit => |lim| .{ .phys_limit = lim },
            else => node.op,
        };

        // Compute logical props directly for naive node
        const props: expr.LogicalProps = switch (node.op) {
            .logical_scan => |tid| blk: {
                const t = @import("schema.zig").TABLES[tid];
                break :blk .{
                    .rows = t.rows,
                    .cols = @import("schema.zig").tableCols(tid),
                    .tables = @as(u16, 1) << @intCast(tid),
                    .row_width = t.row_width,
                    .profile = .{ 1.0, 1.0, 0.1, @floatFromInt(t.row_width) },
                };
            },
            .logical_filter => |p| blk: {
                const cp = l_props.?;
                const sel = @import("schema.zig").estimateSelectivity(p);
                break :blk .{
                    .rows = @max(1.0, cp.rows * sel),
                    .cols = cp.cols,
                    .tables = cp.tables,
                    .row_width = cp.row_width,
                    .profile = cp.profile * @import("schema.zig").Vec4f{ @floatCast(sel), 1.0, 1.05, 1.0 },
                };
            },
            .logical_project => |cs| blk: {
                const cp = l_props.?;
                const n_cols: u32 = @popCount(cs);
                const w = @max(@as(u32, 8), n_cols * 12);
                break :blk .{
                    .rows = cp.rows,
                    .cols = cs,
                    .tables = cp.tables,
                    .row_width = @min(cp.row_width, w),
                    .profile = .{ cp.profile[0], cp.profile[1], cp.profile[2], @floatFromInt(w) },
                };
            },
            .logical_join => |j| blk: {
                const lp = l_props.?;
                const rp = r_props.?;
                const sc = @import("schema.zig");
                const max_ndv = @max(1.0, @max(sc.COLUMNS[j.left_col].ndv, sc.COLUMNS[j.right_col].ndv));
                const raw = (lp.rows * rp.rows) / max_ndv;
                const rows = switch (j.join_type) {
                    .inner => @max(1.0, raw),
                    .left => @max(lp.rows, raw),
                    .semi => @max(1.0, @min(lp.rows, raw)),
                };
                break :blk .{
                    .rows = rows,
                    .cols = lp.cols | rp.cols,
                    .tables = lp.tables | rp.tables,
                    .row_width = lp.row_width + rp.row_width,
                    .profile = .{ @min(lp.profile[0], rp.profile[0]), 1.0, @max(lp.profile[2], rp.profile[2]) + 0.05, @floatFromInt(lp.row_width + rp.row_width) },
                };
            },
            .logical_agg => |a| blk: {
                const cp = l_props.?;
                const g_ndv = @import("schema.zig").COLUMNS[a.group_col].ndv;
                break :blk .{
                    .rows = @max(1.0, @min(cp.rows, g_ndv)),
                    .cols = @import("schema.zig").colBit(a.group_col) | @import("schema.zig").colBit(a.agg_col),
                    .tables = cp.tables,
                    .row_width = 24,
                    .profile = .{ cp.profile[0], 1.0, 0.2, 24.0 },
                };
            },
            .logical_sort => l_props.?,
            .logical_limit => |lim| blk: {
                var cp = l_props.?;
                cp.rows = @min(cp.rows, @as(f64, @floatFromInt(lim)));
                break :blk cp;
            },
            else => l_props.?,
        };

        const lc = cost.localOperatorCost(phys_op, props, l_props, r_props);
        return .{ .cost = l_cost + r_cost + lc, .props = props };
    }
};

pub fn mixU64(h: u64, v: u64) u64 {
    var acc = h;
    var s: u6 = 0;
    while (true) {
        acc ^= (v >> s) & 0xFF;
        acc *%= 1099511628211;
        if (s == 56) break;
        s += 8;
    }
    return acc;
}
