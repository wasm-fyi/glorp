const std = @import("std");
const schema = @import("schema.zig");
const expr = @import("expr.zig");
const memo_mod = @import("memo.zig");

pub const RuleId = enum(u5) {
    // Transformation (Logical -> Logical) rules
    join_commutativity = 0,
    join_assoc_left = 1,
    join_assoc_right = 2,
    filter_pushdown_join = 3,
    filter_pushdown_project = 4,
    filter_merge_pushdown = 5,
    // Implementation (Logical -> Physical) rules
    scan_to_seq_scan = 6,
    scan_to_index_scan = 7,
    filter_scan_to_index_scan = 8,
    filter_to_phys_filter = 9,
    project_to_phys_project = 10,
    join_to_hash_join = 11,
    join_to_merge_join = 12,
    join_to_nested_loop = 13,
    agg_to_hash_agg = 14,
    agg_to_stream_agg = 15,
    sort_to_quick_sort = 16,
    limit_to_phys_limit = 17,
    limit_sort_to_top_n = 18,
};

pub const RuleFn = *const fn (m: *memo_mod.Memo, eid: expr.ExprId) anyerror!u32;

pub const RuleDesc = struct {
    id: RuleId,
    is_transformation: bool,
    promise: u8,
    apply: RuleFn,
};

inline fn ruleBit(id: RuleId) u32 {
    return @as(u32, 1) << @intFromEnum(id);
}

pub fn hasFired(ge: expr.GroupExpr, id: RuleId) bool {
    return (ge.rules_applied & ruleBit(id)) != 0;
}

pub fn markFired(m: *memo_mod.Memo, eid: expr.ExprId, id: RuleId) void {
    m.exprs.items[eid].rules_applied |= ruleBit(id);
}

// 1. Join Commutativity: InnerJoin(A, B, l=r) -> InnerJoin(B, A, r=l)
fn applyJoinCommutativity(m: *memo_mod.Memo, eid: expr.ExprId) !u32 {
    const ge = m.exprs.items[eid];
    const j = switch (ge.op) {
        .logical_join => |spec| spec,
        else => return 0,
    };
    if (j.join_type != .inner) return 0;

    const swapped = expr.Op{ .logical_join = .{
        .join_type = .inner,
        .left_col = j.right_col,
        .right_col = j.left_col,
    } };
    const ch = [2]expr.GroupId{ ge.children[1], ge.children[0] };
    const res = try m.insertExpr(swapped, &ch, ge.group_id, false);
    if (res.is_new) {
        // Prevent immediately commuting back to original
        markFired(m, res.expr_id, .join_commutativity);
        return 1;
    }
    return 0;
}

// 2. Join Associativity Left-to-Right: (A ⋈_1 B) ⋈_2 C -> A ⋈_1 (B ⋈_2 C) when pred2 uses B & C
fn applyJoinAssocLeft(m: *memo_mod.Memo, eid: expr.ExprId) !u32 {
    const ge = m.exprs.items[eid];
    const top_j = switch (ge.op) {
        .logical_join => |spec| spec,
        else => return 0,
    };
    if (top_j.join_type != .inner) return 0;

    const left_gid = ge.children[0];
    const c_gid = ge.children[1];
    const c_cols = m.groups.items[c_gid].props.cols;

    var added: u32 = 0;
    const left_expr_count = m.groups.items[left_gid].exprs.items.len;
    var i: usize = 0;
    while (i < left_expr_count) : (i += 1) {
        const sub_eid = m.groups.items[left_gid].exprs.items[i];
        const sub_ge = m.exprs.items[sub_eid];
        const sub_j = switch (sub_ge.op) {
            .logical_join => |spec| spec,
            else => continue,
        };
        if (sub_j.join_type != .inner) continue;

        const a_gid = sub_ge.children[0];
        const b_gid = sub_ge.children[1];
        const b_cols = m.groups.items[b_gid].props.cols;

        // Check if top_j connects B and C
        if ((b_cols & schema.colBit(top_j.left_col)) != 0 and (c_cols & schema.colBit(top_j.right_col)) != 0) {
            const bc_op = expr.Op{ .logical_join = top_j };
            const bc_ch = [2]expr.GroupId{ b_gid, c_gid };
            const bc = try m.insertExpr(bc_op, &bc_ch, null, false);

            const new_top_op = expr.Op{ .logical_join = sub_j };
            const top_ch = [2]expr.GroupId{ a_gid, bc.group_id };
            const top_res = try m.insertExpr(new_top_op, &top_ch, ge.group_id, false);
            if (top_res.is_new) added += 1;
        }
    }
    return added;
}

// 3. Join Associativity Right-to-Left: A ⋈_1 (B ⋈_2 C) -> (A ⋈_1 B) ⋈_2 C when pred1 uses A & B
fn applyJoinAssocRight(m: *memo_mod.Memo, eid: expr.ExprId) !u32 {
    const ge = m.exprs.items[eid];
    const top_j = switch (ge.op) {
        .logical_join => |spec| spec,
        else => return 0,
    };
    if (top_j.join_type != .inner) return 0;

    const a_gid = ge.children[0];
    const right_gid = ge.children[1];
    const a_cols = m.groups.items[a_gid].props.cols;

    var added: u32 = 0;
    const right_expr_count = m.groups.items[right_gid].exprs.items.len;
    var i: usize = 0;
    while (i < right_expr_count) : (i += 1) {
        const sub_eid = m.groups.items[right_gid].exprs.items[i];
        const sub_ge = m.exprs.items[sub_eid];
        const sub_j = switch (sub_ge.op) {
            .logical_join => |spec| spec,
            else => continue,
        };
        if (sub_j.join_type != .inner) continue;

        const b_gid = sub_ge.children[0];
        const c_gid = sub_ge.children[1];
        const b_cols = m.groups.items[b_gid].props.cols;

        if ((a_cols & schema.colBit(top_j.left_col)) != 0 and (b_cols & schema.colBit(top_j.right_col)) != 0) {
            const ab_op = expr.Op{ .logical_join = top_j };
            const ab_ch = [2]expr.GroupId{ a_gid, b_gid };
            const ab = try m.insertExpr(ab_op, &ab_ch, null, false);

            const new_top_op = expr.Op{ .logical_join = sub_j };
            const top_ch = [2]expr.GroupId{ ab.group_id, c_gid };
            const top_res = try m.insertExpr(new_top_op, &top_ch, ge.group_id, false);
            if (top_res.is_new) added += 1;
        }
    }
    return added;
}

// 4. Filter Pushdown through Join: Filter(Join(A, B), p) -> Join(Filter(A, p), B) or Join(A, Filter(B, p))
fn applyFilterPushdownJoin(m: *memo_mod.Memo, eid: expr.ExprId) !u32 {
    const ge = m.exprs.items[eid];
    const pred = switch (ge.op) {
        .logical_filter => |p| p,
        else => return 0,
    };
    const pcol = pred.colSet();
    const child_gid = ge.children[0];
    var added: u32 = 0;

    const child_expr_count = m.groups.items[child_gid].exprs.items.len;
    var i: usize = 0;
    while (i < child_expr_count) : (i += 1) {
        const sub_eid = m.groups.items[child_gid].exprs.items[i];
        const sub_ge = m.exprs.items[sub_eid];
        const j = switch (sub_ge.op) {
            .logical_join => |spec| spec,
            else => continue,
        };

        const l_gid = sub_ge.children[0];
        const r_gid = sub_ge.children[1];
        const l_cols = m.groups.items[l_gid].props.cols;
        const r_cols = m.groups.items[r_gid].props.cols;

        // Safe to push to left side for inner/left/semi
        if ((l_cols & pcol) != 0 and (r_cols & pcol) == 0) {
            const f_ch = [1]expr.GroupId{l_gid};
            const f_res = try m.insertExpr(.{ .logical_filter = pred }, &f_ch, null, false);
            const j_ch = [2]expr.GroupId{ f_res.group_id, r_gid };
            const j_res = try m.insertExpr(.{ .logical_join = j }, &j_ch, ge.group_id, false);
            if (j_res.is_new) added += 1;
        } else if (j.join_type == .inner and (r_cols & pcol) != 0 and (l_cols & pcol) == 0) {
            // Safe to push to right side for inner joins
            const f_ch = [1]expr.GroupId{r_gid};
            const f_res = try m.insertExpr(.{ .logical_filter = pred }, &f_ch, null, false);
            const j_ch = [2]expr.GroupId{ l_gid, f_res.group_id };
            const j_res = try m.insertExpr(.{ .logical_join = j }, &j_ch, ge.group_id, false);
            if (j_res.is_new) added += 1;
        }
    }
    return added;
}

// 5. Filter Pushdown through Project: Filter(Project(X, cols), p) -> Project(Filter(X, p), cols)
fn applyFilterPushdownProject(m: *memo_mod.Memo, eid: expr.ExprId) !u32 {
    const ge = m.exprs.items[eid];
    const pred = switch (ge.op) {
        .logical_filter => |p| p,
        else => return 0,
    };
    const child_gid = ge.children[0];
    var added: u32 = 0;

    const child_expr_count = m.groups.items[child_gid].exprs.items.len;
    var i: usize = 0;
    while (i < child_expr_count) : (i += 1) {
        const sub_eid = m.groups.items[child_gid].exprs.items[i];
        const sub_ge = m.exprs.items[sub_eid];
        const proj_cols = switch (sub_ge.op) {
            .logical_project => |cs| cs,
            else => continue,
        };
        const grand_gid = sub_ge.children[0];
        if ((m.groups.items[grand_gid].props.cols & pred.colSet()) != 0) {
            const f_ch = [1]expr.GroupId{grand_gid};
            const f_res = try m.insertExpr(.{ .logical_filter = pred }, &f_ch, null, false);
            const p_ch = [1]expr.GroupId{f_res.group_id};
            const p_res = try m.insertExpr(.{ .logical_project = proj_cols }, &p_ch, ge.group_id, false);
            if (p_res.is_new) added += 1;
        }
    }
    return added;
}

// 6. Filter Swap (commutative stacked filters): Filter(Filter(X, p2), p1) -> Filter(Filter(X, p1), p2)
// Allows the more selective or index-matching predicate to reach the base scan!
fn applyFilterSwap(m: *memo_mod.Memo, eid: expr.ExprId) !u32 {
    const ge = m.exprs.items[eid];
    const p1 = switch (ge.op) {
        .logical_filter => |p| p,
        else => return 0,
    };
    const child_gid = ge.children[0];
    var added: u32 = 0;

    const child_expr_count = m.groups.items[child_gid].exprs.items.len;
    var i: usize = 0;
    while (i < child_expr_count) : (i += 1) {
        const sub_eid = m.groups.items[child_gid].exprs.items[i];
        const sub_ge = m.exprs.items[sub_eid];
        const p2 = switch (sub_ge.op) {
            .logical_filter => |p| p,
            else => continue,
        };
        if (p1.col == p2.col and p1.op == p2.op) continue;
        const x_gid = sub_ge.children[0];
        const f1_ch = [1]expr.GroupId{x_gid};
        const f1 = try m.insertExpr(.{ .logical_filter = p1 }, &f1_ch, null, false);
        const f2_ch = [1]expr.GroupId{f1.group_id};
        const f2 = try m.insertExpr(.{ .logical_filter = p2 }, &f2_ch, ge.group_id, false);
        if (f2.is_new) {
            markFired(m, f2.expr_id, .filter_merge_pushdown);
            added += 1;
        }
    }
    return added;
}

// 7. LogicalScan -> SeqScan
fn applyScanToSeqScan(m: *memo_mod.Memo, eid: expr.ExprId) !u32 {
    const ge = m.exprs.items[eid];
    const tid = switch (ge.op) {
        .logical_scan => |t| t,
        else => return 0,
    };
    const res = try m.insertExpr(.{ .seq_scan = tid }, &.{}, ge.group_id, false);
    return if (res.is_new) 1 else 0;
}

// 8. LogicalScan -> IndexScan (full index scan delivering index sort order!)
fn applyScanToIndexScan(m: *memo_mod.Memo, eid: expr.ExprId) !u32 {
    const ge = m.exprs.items[eid];
    const tid = switch (ge.op) {
        .logical_scan => |t| t,
        else => return 0,
    };
    var added: u32 = 0;
    for (schema.INDEXES) |idx| {
        if (idx.table_id != tid) continue;
        const op = expr.Op{ .index_scan = .{
            .table_id = tid,
            .index_id = idx.id,
            .has_pred = false,
            .pred = .{ .col = idx.key_col, .op = .eq, .val_lo = 0, .val_hi = 0 },
        } };
        const res = try m.insertExpr(op, &.{}, ge.group_id, false);
        if (res.is_new) added += 1;
    }
    return added;
}

// 9. LogicalFilter(LogicalScan(T), pred) -> Fused IndexScan(T, idx, pred)
fn applyFilterScanToIndexScan(m: *memo_mod.Memo, eid: expr.ExprId) !u32 {
    const ge = m.exprs.items[eid];
    const pred = switch (ge.op) {
        .logical_filter => |p| p,
        else => return 0,
    };
    const child_gid = ge.children[0];
    var added: u32 = 0;

    const child_expr_count = m.groups.items[child_gid].exprs.items.len;
    var i: usize = 0;
    while (i < child_expr_count) : (i += 1) {
        const sub_eid = m.groups.items[child_gid].exprs.items[i];
        const sub_ge = m.exprs.items[sub_eid];
        const tid = switch (sub_ge.op) {
            .logical_scan => |t| t,
            else => continue,
        };
        for (schema.INDEXES) |idx| {
            if (idx.table_id == tid and idx.key_col == pred.col) {
                const op = expr.Op{ .index_scan = .{
                    .table_id = tid,
                    .index_id = idx.id,
                    .has_pred = true,
                    .pred = pred,
                } };
                const res = try m.insertExpr(op, &.{}, ge.group_id, false);
                if (res.is_new) added += 1;
            }
        }
    }
    return added;
}

// 10. LogicalFilter -> PhysFilter
fn applyFilterToPhys(m: *memo_mod.Memo, eid: expr.ExprId) !u32 {
    const ge = m.exprs.items[eid];
    const pred = switch (ge.op) {
        .logical_filter => |p| p,
        else => return 0,
    };
    const ch = [1]expr.GroupId{ge.children[0]};
    const res = try m.insertExpr(.{ .phys_filter = pred }, &ch, ge.group_id, false);
    return if (res.is_new) 1 else 0;
}

// 11. LogicalProject -> PhysProject
fn applyProjectToPhys(m: *memo_mod.Memo, eid: expr.ExprId) !u32 {
    const ge = m.exprs.items[eid];
    const cs = switch (ge.op) {
        .logical_project => |c| c,
        else => return 0,
    };
    const ch = [1]expr.GroupId{ge.children[0]};
    const res = try m.insertExpr(.{ .phys_project = cs }, &ch, ge.group_id, false);
    return if (res.is_new) 1 else 0;
}

// 12. LogicalJoin -> HashJoin
fn applyJoinToHash(m: *memo_mod.Memo, eid: expr.ExprId) !u32 {
    const ge = m.exprs.items[eid];
    const j = switch (ge.op) {
        .logical_join => |spec| spec,
        else => return 0,
    };
    const ch = [2]expr.GroupId{ ge.children[0], ge.children[1] };
    const res = try m.insertExpr(.{ .hash_join = j }, &ch, ge.group_id, false);
    return if (res.is_new) 1 else 0;
}

// 13. LogicalJoin -> MergeJoin
fn applyJoinToMerge(m: *memo_mod.Memo, eid: expr.ExprId) !u32 {
    const ge = m.exprs.items[eid];
    const j = switch (ge.op) {
        .logical_join => |spec| spec,
        else => return 0,
    };
    const ch = [2]expr.GroupId{ ge.children[0], ge.children[1] };
    const res = try m.insertExpr(.{ .merge_join = j }, &ch, ge.group_id, false);
    return if (res.is_new) 1 else 0;
}

// 14. LogicalJoin -> NestedLoopJoin
fn applyJoinToNestedLoop(m: *memo_mod.Memo, eid: expr.ExprId) !u32 {
    const ge = m.exprs.items[eid];
    const j = switch (ge.op) {
        .logical_join => |spec| spec,
        else => return 0,
    };
    // Only consider NLJ when product is not astronomically huge (heuristic promise pruning)
    const lp = m.groups.items[ge.children[0]].props;
    const rp = m.groups.items[ge.children[1]].props;
    if (lp.rows * rp.rows > 5.0e9) return 0;

    const ch = [2]expr.GroupId{ ge.children[0], ge.children[1] };
    const res = try m.insertExpr(.{ .nested_loop_join = j }, &ch, ge.group_id, false);
    return if (res.is_new) 1 else 0;
}

// 15. LogicalAgg -> HashAgg
fn applyAggToHash(m: *memo_mod.Memo, eid: expr.ExprId) !u32 {
    const ge = m.exprs.items[eid];
    const a = switch (ge.op) {
        .logical_agg => |spec| spec,
        else => return 0,
    };
    const ch = [1]expr.GroupId{ge.children[0]};
    const res = try m.insertExpr(.{ .hash_agg = a }, &ch, ge.group_id, false);
    return if (res.is_new) 1 else 0;
}

// 16. LogicalAgg -> StreamAgg
fn applyAggToStream(m: *memo_mod.Memo, eid: expr.ExprId) !u32 {
    const ge = m.exprs.items[eid];
    const a = switch (ge.op) {
        .logical_agg => |spec| spec,
        else => return 0,
    };
    const ch = [1]expr.GroupId{ge.children[0]};
    const res = try m.insertExpr(.{ .stream_agg = a }, &ch, ge.group_id, false);
    return if (res.is_new) 1 else 0;
}

// 17. LogicalSort -> QuickSort
fn applySortToQuickSort(m: *memo_mod.Memo, eid: expr.ExprId) !u32 {
    const ge = m.exprs.items[eid];
    const ord = switch (ge.op) {
        .logical_sort => |o| o,
        else => return 0,
    };
    const ch = [1]expr.GroupId{ge.children[0]};
    const res = try m.insertExpr(.{ .quick_sort = ord }, &ch, ge.group_id, false);
    return if (res.is_new) 1 else 0;
}

// 18. LogicalLimit -> PhysLimit
fn applyLimitToPhys(m: *memo_mod.Memo, eid: expr.ExprId) !u32 {
    const ge = m.exprs.items[eid];
    const lim = switch (ge.op) {
        .logical_limit => |l| l,
        else => return 0,
    };
    const ch = [1]expr.GroupId{ge.children[0]};
    const res = try m.insertExpr(.{ .phys_limit = lim }, &ch, ge.group_id, false);
    return if (res.is_new) 1 else 0;
}

// 19. LogicalLimit(LogicalSort(X, ord), lim) -> Physical TopN(X, ord, lim)
fn applyLimitSortToTopN(m: *memo_mod.Memo, eid: expr.ExprId) !u32 {
    const ge = m.exprs.items[eid];
    const lim = switch (ge.op) {
        .logical_limit => |l| l,
        else => return 0,
    };
    const child_gid = ge.children[0];
    var added: u32 = 0;

    const child_expr_count = m.groups.items[child_gid].exprs.items.len;
    var i: usize = 0;
    while (i < child_expr_count) : (i += 1) {
        const sub_eid = m.groups.items[child_gid].exprs.items[i];
        const sub_ge = m.exprs.items[sub_eid];
        const ord = switch (sub_ge.op) {
            .logical_sort => |o| o,
            else => continue,
        };
        const x_gid = sub_ge.children[0];
        const ch = [1]expr.GroupId{x_gid};
        const res = try m.insertExpr(.{ .top_n = .{ .order = ord, .limit = lim } }, &ch, ge.group_id, false);
        if (res.is_new) added += 1;
    }
    return added;
}

// Function-pointer rule registry (exercises Wasm 2.0 reference-types table dispatch!)
pub const TRANSFORMATION_RULES = [_]RuleDesc{
    .{ .id = .filter_pushdown_join, .is_transformation = true, .promise = 9, .apply = applyFilterPushdownJoin },
    .{ .id = .filter_pushdown_project, .is_transformation = true, .promise = 8, .apply = applyFilterPushdownProject },
    .{ .id = .filter_merge_pushdown, .is_transformation = true, .promise = 7, .apply = applyFilterSwap },
    .{ .id = .join_commutativity, .is_transformation = true, .promise = 6, .apply = applyJoinCommutativity },
    .{ .id = .join_assoc_left, .is_transformation = true, .promise = 5, .apply = applyJoinAssocLeft },
    .{ .id = .join_assoc_right, .is_transformation = true, .promise = 5, .apply = applyJoinAssocRight },
};

pub const IMPLEMENTATION_RULES = [_]RuleDesc{
    .{ .id = .filter_scan_to_index_scan, .is_transformation = false, .promise = 10, .apply = applyFilterScanToIndexScan },
    .{ .id = .limit_sort_to_top_n, .is_transformation = false, .promise = 10, .apply = applyLimitSortToTopN },
    .{ .id = .scan_to_index_scan, .is_transformation = false, .promise = 9, .apply = applyScanToIndexScan },
    .{ .id = .scan_to_seq_scan, .is_transformation = false, .promise = 8, .apply = applyScanToSeqScan },
    .{ .id = .join_to_merge_join, .is_transformation = false, .promise = 8, .apply = applyJoinToMerge },
    .{ .id = .join_to_hash_join, .is_transformation = false, .promise = 7, .apply = applyJoinToHash },
    .{ .id = .join_to_nested_loop, .is_transformation = false, .promise = 4, .apply = applyJoinToNestedLoop },
    .{ .id = .agg_to_stream_agg, .is_transformation = false, .promise = 8, .apply = applyAggToStream },
    .{ .id = .agg_to_hash_agg, .is_transformation = false, .promise = 7, .apply = applyAggToHash },
    .{ .id = .filter_to_phys_filter, .is_transformation = false, .promise = 6, .apply = applyFilterToPhys },
    .{ .id = .project_to_phys_project, .is_transformation = false, .promise = 6, .apply = applyProjectToPhys },
    .{ .id = .sort_to_quick_sort, .is_transformation = false, .promise = 5, .apply = applySortToQuickSort },
    .{ .id = .limit_to_phys_limit, .is_transformation = false, .promise = 5, .apply = applyLimitToPhys },
};
