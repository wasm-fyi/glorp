const std = @import("std");
const schema = @import("schema.zig");
const expr = @import("expr.zig");
const cost = @import("cost.zig");
const opt_mod = @import("optimizer.zig");

// Fixed 4 MiB arena reset on every benchmark() call for strict purity & idempotency
var g_arena_buf: [4 * 1024 * 1024]u8 = undefined;

fn runQueryOptimization(
    allocator: std.mem.Allocator,
    root: *const expr.LogicalNode,
    req: expr.RequiredProps,
) !struct { hash: u64, opt_cost: f64, naive_cost: f64, groups: u32, exprs: u32, pruned: u32 } {
    var opt = opt_mod.Optimizer.init(allocator);
    const naive = opt.naivePlanCost(root, req);

    const root_gid = try opt.memo.insertLogicalTree(root);
    const best_cost = (try opt.optimizeGroup(root_gid, req, std.math.inf(f64))) orelse return error.NoPlanFound;
    const summary = opt.extractBestPlan(root_gid, req, 0);

    if (!std.math.isFinite(best_cost) or summary.node_count == 0) {
        return error.InvalidPlan;
    }
    // Optimizer must never produce a worse plan than the unoptimized naive plan (allow 1% float tolerance)
    if (best_cost > naive.cost * 1.01) {
        return error.SuboptimalPlan;
    }

    var h = summary.plan_hash;
    h = opt_mod.mixU64(h, summary.node_count);
    h = opt_mod.mixU64(h, cost.quantizeCost(best_cost));
    h = opt_mod.mixU64(h, @intCast(opt.memo.groups.items.len));
    h = opt_mod.mixU64(h, @intCast(opt.memo.exprs.items.len));
    h = opt_mod.mixU64(h, opt.stats.rules_fired);
    h = opt_mod.mixU64(h, opt.stats.pruned_branches);
    h = opt_mod.mixU64(h, opt.stats.enforcers_added);
    h = opt_mod.mixU64(h, opt.memo.dedup_hits);

    return .{
        .hash = h,
        .opt_cost = best_cost,
        .naive_cost = naive.cost,
        .groups = @intCast(opt.memo.groups.items.len),
        .exprs = @intCast(opt.memo.exprs.items.len),
        .pruned = opt.stats.pruned_branches,
    };
}

fn runAllQueries(allocator: std.mem.Allocator) !u64 {
    var total_hash: u64 = 14695981039346656037;

    // Query 1: 3-way join with selective filters above join (exercises filter pushdown + index scan + join reordering)
    {
        const s_cust = expr.LogicalNode{ .op = .{ .logical_scan = schema.TBL_CUSTOMER } };
        const s_ord = expr.LogicalNode{ .op = .{ .logical_scan = schema.TBL_ORDERS } };
        const s_li = expr.LogicalNode{ .op = .{ .logical_scan = schema.TBL_LINEITEM } };
        const j1 = expr.LogicalNode{
            .op = .{ .logical_join = .{ .join_type = .inner, .left_col = schema.COL_C_CUSTKEY, .right_col = schema.COL_O_CUSTKEY } },
            .left = &s_cust,
            .right = &s_ord,
        };
        const j2 = expr.LogicalNode{
            .op = .{ .logical_join = .{ .join_type = .inner, .left_col = schema.COL_O_ORDERKEY, .right_col = schema.COL_L_ORDERKEY } },
            .left = &j1,
            .right = &s_li,
        };
        const f1 = expr.LogicalNode{
            .op = .{ .logical_filter = .{ .col = schema.COL_O_ORDERDATE, .op = .lt, .val_lo = 199406, .val_hi = 0 } },
            .left = &j2,
        };
        const f2 = expr.LogicalNode{
            .op = .{ .logical_filter = .{ .col = schema.COL_C_MKTSEGMENT, .op = .eq, .val_lo = 2, .val_hi = 0 } },
            .left = &f1,
        };
        const r = try runQueryOptimization(allocator, &f2, expr.RequiredProps.ANY);
        if (r.opt_cost >= r.naive_cost) return error.ExpectedImprovementQ1;
        total_hash = opt_mod.mixU64(total_hash, r.hash);
    }

    // Query 2: 4-way chain join region ⋈ nation ⋈ supplier ⋈ partsupp + GROUP BY n_nationkey + ORDER BY n_nationkey
    {
        const s_reg = expr.LogicalNode{ .op = .{ .logical_scan = schema.TBL_REGION } };
        const s_nat = expr.LogicalNode{ .op = .{ .logical_scan = schema.TBL_NATION } };
        const s_sup = expr.LogicalNode{ .op = .{ .logical_scan = schema.TBL_SUPPLIER } };
        const s_ps = expr.LogicalNode{ .op = .{ .logical_scan = schema.TBL_PARTSUPP } };
        const f_reg = expr.LogicalNode{
            .op = .{ .logical_filter = .{ .col = schema.COL_R_REGIONKEY, .op = .eq, .val_lo = 1, .val_hi = 0 } },
            .left = &s_reg,
        };
        const j1 = expr.LogicalNode{
            .op = .{ .logical_join = .{ .join_type = .inner, .left_col = schema.COL_R_REGIONKEY, .right_col = schema.COL_N_REGIONKEY } },
            .left = &f_reg,
            .right = &s_nat,
        };
        const j2 = expr.LogicalNode{
            .op = .{ .logical_join = .{ .join_type = .inner, .left_col = schema.COL_N_NATIONKEY, .right_col = schema.COL_S_NATIONKEY } },
            .left = &j1,
            .right = &s_sup,
        };
        const j3 = expr.LogicalNode{
            .op = .{ .logical_join = .{ .join_type = .inner, .left_col = schema.COL_S_SUPPKEY, .right_col = schema.COL_PS_SUPPKEY } },
            .left = &j2,
            .right = &s_ps,
        };
        const agg = expr.LogicalNode{
            .op = .{ .logical_agg = .{ .group_col = schema.COL_N_NATIONKEY, .agg_col = schema.COL_PS_SUPPLYCOST } },
            .left = &j3,
        };
        const req = expr.RequiredProps{ .order = .{ .col = schema.COL_N_NATIONKEY, .asc = true } };
        const r = try runQueryOptimization(allocator, &agg, req);
        total_hash = opt_mod.mixU64(total_hash, r.hash);
    }

    // Query 3: Orders ⋈ Lineitem with range filter on o_orderdate + ORDER BY o_orderkey LIMIT 25 (TopN & MergeJoin!)
    {
        const s_ord = expr.LogicalNode{ .op = .{ .logical_scan = schema.TBL_ORDERS } };
        const s_li = expr.LogicalNode{ .op = .{ .logical_scan = schema.TBL_LINEITEM } };
        const j = expr.LogicalNode{
            .op = .{ .logical_join = .{ .join_type = .inner, .left_col = schema.COL_O_ORDERKEY, .right_col = schema.COL_L_ORDERKEY } },
            .left = &s_ord,
            .right = &s_li,
        };
        const f = expr.LogicalNode{
            .op = .{ .logical_filter = .{ .col = schema.COL_O_ORDERDATE, .op = .between, .val_lo = 199501, .val_hi = 199506 } },
            .left = &j,
        };
        const sort = expr.LogicalNode{
            .op = .{ .logical_sort = .{ .col = schema.COL_O_ORDERKEY, .asc = true } },
            .left = &f,
        };
        const lim = expr.LogicalNode{
            .op = .{ .logical_limit = 25 },
            .left = &sort,
        };
        const r = try runQueryOptimization(allocator, &lim, expr.RequiredProps.ANY);
        total_hash = opt_mod.mixU64(total_hash, r.hash);
    }

    // Query 4: 3-way join part ⋈ partsupp ⋈ supplier with projection + stacked filters (FilterSwap + FilterPushdownProject)
    {
        const s_part = expr.LogicalNode{ .op = .{ .logical_scan = schema.TBL_PART } };
        const s_ps = expr.LogicalNode{ .op = .{ .logical_scan = schema.TBL_PARTSUPP } };
        const s_sup = expr.LogicalNode{ .op = .{ .logical_scan = schema.TBL_SUPPLIER } };
        const j1 = expr.LogicalNode{
            .op = .{ .logical_join = .{ .join_type = .inner, .left_col = schema.COL_P_PARTKEY, .right_col = schema.COL_PS_PARTKEY } },
            .left = &s_part,
            .right = &s_ps,
        };
        const j2 = expr.LogicalNode{
            .op = .{ .logical_join = .{ .join_type = .inner, .left_col = schema.COL_PS_SUPPKEY, .right_col = schema.COL_S_SUPPKEY } },
            .left = &j1,
            .right = &s_sup,
        };
        const proj = expr.LogicalNode{
            .op = .{ .logical_project = schema.colBit(schema.COL_P_PARTKEY) | schema.colBit(schema.COL_P_SIZE) | schema.colBit(schema.COL_S_NATIONKEY) | schema.colBit(schema.COL_PS_SUPPLYCOST) },
            .left = &j2,
        };
        const f1 = expr.LogicalNode{
            .op = .{ .logical_filter = .{ .col = schema.COL_P_SIZE, .op = .eq, .val_lo = 15, .val_hi = 0 } },
            .left = &proj,
        };
        const f2 = expr.LogicalNode{
            .op = .{ .logical_filter = .{ .col = schema.COL_S_NATIONKEY, .op = .eq, .val_lo = 7, .val_hi = 0 } },
            .left = &f1,
        };
        const r = try runQueryOptimization(allocator, &f2, expr.RequiredProps.ANY);
        total_hash = opt_mod.mixU64(total_hash, r.hash);
    }

    // Query 5: Left outer join customer ⟕ orders + GROUP BY c_custkey + required sort order (StreamAgg + IndexScan)
    {
        const s_cust = expr.LogicalNode{ .op = .{ .logical_scan = schema.TBL_CUSTOMER } };
        const s_ord = expr.LogicalNode{ .op = .{ .logical_scan = schema.TBL_ORDERS } };
        const f_cust = expr.LogicalNode{
            .op = .{ .logical_filter = .{ .col = schema.COL_C_NATIONKEY, .op = .eq, .val_lo = 12, .val_hi = 0 } },
            .left = &s_cust,
        };
        const lj = expr.LogicalNode{
            .op = .{ .logical_join = .{ .join_type = .left, .left_col = schema.COL_C_CUSTKEY, .right_col = schema.COL_O_CUSTKEY } },
            .left = &f_cust,
            .right = &s_ord,
        };
        const agg = expr.LogicalNode{
            .op = .{ .logical_agg = .{ .group_col = schema.COL_C_CUSTKEY, .agg_col = schema.COL_O_TOTALPRICE } },
            .left = &lj,
        };
        const req = expr.RequiredProps{ .order = .{ .col = schema.COL_C_CUSTKEY, .asc = true } };
        const r = try runQueryOptimization(allocator, &agg, req);
        total_hash = opt_mod.mixU64(total_hash, r.hash);
    }

    // Query 6: 4-way analytical join customer ⋈ orders ⋈ lineitem ⋈ part + selective shipdate & partkey + Top 50
    {
        const s_cust = expr.LogicalNode{ .op = .{ .logical_scan = schema.TBL_CUSTOMER } };
        const s_ord = expr.LogicalNode{ .op = .{ .logical_scan = schema.TBL_ORDERS } };
        const s_li = expr.LogicalNode{ .op = .{ .logical_scan = schema.TBL_LINEITEM } };
        const s_part = expr.LogicalNode{ .op = .{ .logical_scan = schema.TBL_PART } };
        const j1 = expr.LogicalNode{
            .op = .{ .logical_join = .{ .join_type = .inner, .left_col = schema.COL_C_CUSTKEY, .right_col = schema.COL_O_CUSTKEY } },
            .left = &s_cust,
            .right = &s_ord,
        };
        const j2 = expr.LogicalNode{
            .op = .{ .logical_join = .{ .join_type = .inner, .left_col = schema.COL_O_ORDERKEY, .right_col = schema.COL_L_ORDERKEY } },
            .left = &j1,
            .right = &s_li,
        };
        const j3 = expr.LogicalNode{
            .op = .{ .logical_join = .{ .join_type = .inner, .left_col = schema.COL_L_PARTKEY, .right_col = schema.COL_P_PARTKEY } },
            .left = &j2,
            .right = &s_part,
        };
        const f1 = expr.LogicalNode{
            .op = .{ .logical_filter = .{ .col = schema.COL_L_SHIPDATE, .op = .between, .val_lo = 199601, .val_hi = 199603 } },
            .left = &j3,
        };
        const f2 = expr.LogicalNode{
            .op = .{ .logical_filter = .{ .col = schema.COL_P_TYPE, .op = .eq, .val_lo = 42, .val_hi = 0 } },
            .left = &f1,
        };
        const sort = expr.LogicalNode{
            .op = .{ .logical_sort = .{ .col = schema.COL_L_ORDERKEY, .asc = false } },
            .left = &f2,
        };
        const lim = expr.LogicalNode{
            .op = .{ .logical_limit = 50 },
            .left = &sort,
        };
        const r = try runQueryOptimization(allocator, &lim, expr.RequiredProps.ANY);
        total_hash = opt_mod.mixU64(total_hash, r.hash);
    }

    return total_hash;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    return runAllQueries(fba.allocator()) catch |err| {
        return 0xDEAD0000 | @as(u64, @intFromError(err));
    };
}
