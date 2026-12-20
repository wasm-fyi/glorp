module main;

import types;
import btree;
import vdbe;
import plans;

extern(C) @nogc nothrow:

private long cursor_col_int(const(BTreeCursor)* c, uint col) {
    Mem m = cursor_column(c, col);
    return mem_as_int(&m);
}

// Independent reference verifier for Plan A (Index Nested-Loop Join)
private bool verify_plan_a_reference(long min_tier, long min_total, uint got_rows, long got_sum) {
    uint exp_rows = 0;
    long exp_sum = 0;
    BTreeCursor cc;
    cc.is_open = true;
    cc.tree_id = TBL_CUSTOMERS;
    cursor_rewind(&cc);
    while (!cc.eof) {
        long cid = cursor_col_int(&cc, 0);
        long tier = cursor_col_int(&cc, 2);
        if (tier >= min_tier) {
            BTreeCursor co;
            co.is_open = true;
            co.tree_id = TBL_ORDERS;
            cursor_rewind(&co);
            while (!co.eof) {
                long ocid = cursor_col_int(&co, 1);
                if (ocid == cid) {
                    long qty = cursor_col_int(&co, 3);
                    long price = cursor_col_int(&co, 4);
                    long tot = qty * price;
                    if (tot >= min_total) {
                        exp_rows++;
                        exp_sum += tot;
                    }
                }
                cursor_next(&co);
            }
        }
        cursor_next(&cc);
    }
    return exp_rows == got_rows && exp_sum == got_sum;
}

ulong benchmark() {
    ulong acc = 14695981039346656037UL;

    // 1. Golden verification dataset with exact reference cross-check
    populate_database(60, 320, 400, 0xCAFE_BABE_1234_5678UL);
    if (!compile_and_run_index_join(2, 500)) return 0xDEAD0001UL;
    if (!verify_plan_a_reference(2, 500, g_vdbe.rows_out, g_vdbe.sum_col_acc)) {
        return 0xDEAD0002UL;
    }
    acc = fnv1a64_u64(acc, g_vdbe.result_hash);
    acc = fnv1a64_u64(acc, cast(ulong)g_vdbe.rows_out);
    acc = fnv1a64_u64(acc, cast(ulong)g_vdbe.steps);

    if (!compile_and_run_groupby_agg(2, 3)) return 0xDEAD0003UL;
    if (g_vdbe.rows_out == 0) return 0xDEAD0004UL;
    acc = fnv1a64_u64(acc, g_vdbe.result_hash);
    acc = fnv1a64_u64(acc, cast(ulong)g_vdbe.rows_out);
    acc = fnv1a64_u64(acc, cast(ulong)g_vdbe.steps);

    if (!compile_and_run_materialize_and_range(3, 300, 1200)) return 0xDEAD0005UL;
    if (g_vdbe.rows_out == 0) return 0xDEAD0006UL;
    acc = fnv1a64_u64(acc, g_vdbe.result_hash);
    acc = fnv1a64_u64(acc, cast(ulong)g_vdbe.rows_out);
    acc = fnv1a64_u64(acc, cast(ulong)g_vdbe.last_row_col0);
    acc = fnv1a64_u64(acc, cast(ulong)g_vdbe.last_row_col1);

    // 2. Multi-dataset relational VDBE workload
    for (uint round = 0; round < 4; round++) {
        ulong seed = 0x9e3779b97f4a7c15UL ^ (cast(ulong)round * 0xbf58476d1ce4e5b9UL);
        populate_database(120 + round * 25, 650 + round * 100, 900 + round * 100, seed);

        if (!compile_and_run_index_join(2 + cast(long)(round % 2), 450 + cast(long)round * 100)) {
            return 0xDEAD0010UL + round;
        }
        acc = fnv1a64_u64(acc, g_vdbe.result_hash);
        acc = fnv1a64_u64(acc, cast(ulong)g_vdbe.sum_col_acc);

        if (!compile_and_run_groupby_agg(2 + cast(long)(round % 3), 4)) {
            return 0xDEAD0020UL + round;
        }
        acc = fnv1a64_u64(acc, g_vdbe.result_hash);
        acc = fnv1a64_u64(acc, cast(ulong)g_vdbe.rows_out);

        long reg = 1 + cast(long)(round % 5);
        if (!compile_and_run_materialize_and_range(reg, 250, 1400)) {
            return 0xDEAD0030UL + round;
        }
        acc = fnv1a64_u64(acc, g_vdbe.result_hash);
        acc = fnv1a64_u64(acc, cast(ulong)g_bt.num_pages);
    }

    return acc;
}
