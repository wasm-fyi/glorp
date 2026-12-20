const std = @import("std");
const rbtree = @import("rbtree.zig");
const IntervalTree = rbtree.IntervalTree;
const NIL = rbtree.NIL;

pub inline fn intervalsOverlap(a_low: i64, a_high: i64, b_low: i64, b_high: i64) bool {
    return a_low <= b_high and b_low <= a_high;
}

pub fn overlapAny(tree: *const IntervalTree, q_low: i64, q_high: i64) ?u32 {
    var cur = tree.root;
    while (cur != NIL) {
        const n = &tree.nodes[cur];
        if (intervalsOverlap(n.low, n.high, q_low, q_high)) {
            return n.id;
        }
        if (n.left != NIL and tree.nodes[n.left].max_high >= q_low) {
            cur = n.left;
        } else {
            cur = n.right;
        }
    }
    return null;
}

pub fn overlapAll(
    tree: *const IntervalTree,
    q_low: i64,
    q_high: i64,
    out_ids: []u32,
    stack_buf: []u32,
    nodes_visited: *u64,
) usize {
    if (tree.root == NIL or out_ids.len == 0) return 0;

    var sp: usize = 0;
    var count: usize = 0;
    stack_buf[sp] = tree.root;
    sp += 1;

    while (sp > 0) {
        sp -= 1;
        const idx = stack_buf[sp];
        if (idx == NIL) continue;
        nodes_visited.* += 1;

        const n = &tree.nodes[idx];
        if (n.max_high < q_low) continue;

        if (intervalsOverlap(n.low, n.high, q_low, q_high)) {
            if (count < out_ids.len) {
                out_ids[count] = n.id;
                count += 1;
            }
        }

        // Right subtree can only overlap if n.low <= q_high (since all right.low >= n.low)
        if (n.right != NIL and n.low <= q_high and tree.nodes[n.right].max_high >= q_low) {
            stack_buf[sp] = n.right;
            sp += 1;
        }
        // Left subtree can only overlap if left.max_high >= q_low
        if (n.left != NIL and tree.nodes[n.left].max_high >= q_low) {
            stack_buf[sp] = n.left;
            sp += 1;
        }
    }
    return count;
}

pub fn stabbingAll(
    tree: *const IntervalTree,
    point: i64,
    out_ids: []u32,
    stack_buf: []u32,
    nodes_visited: *u64,
) usize {
    return overlapAll(tree, point, point, out_ids, stack_buf, nodes_visited);
}
