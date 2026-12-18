module plans;

import types;
import btree;
import vdbe;

extern(C) @nogc nothrow:

enum uint TBL_CUSTOMERS   = 0;
enum uint TBL_ORDERS      = 1;
enum uint IDX_ORDERS_CUST = 2;
enum uint TBL_ITEMS       = 3;
enum uint TBL_MAT_JOIN    = 4;
enum uint IDX_MAT_REGION  = 5;

void populate_database(uint num_custs, uint num_orders, uint num_items, ulong seed) {
    arenas_reset();
    btree_store_reset();

    btree_create(TBL_CUSTOMERS, TreeKind.Table);
    btree_create(TBL_ORDERS, TreeKind.Table);
    btree_create(IDX_ORDERS_CUST, TreeKind.Index);
    btree_create(TBL_ITEMS, TreeKind.Table);
    btree_create(TBL_MAT_JOIN, TreeKind.Table);
    btree_create(IDX_MAT_REGION, TreeKind.Index);

    ulong rng = seed;
    Mem[5] cols;
    Mem[3] idx_cols;

    for (uint i = 1; i <= num_custs; i++) {
        long region = cast(long)(splitmix64(&rng) % 6) + 1;
        long tier = cast(long)(splitmix64(&rng) % 4) + 1;
        long credit = cast(long)((splitmix64(&rng) % 900) + 100);
        cols[0] = mem_int(cast(long)i);
        cols[1] = mem_int(region);
        cols[2] = mem_int(tier);
        cols[3] = mem_int(credit);
        RecRef rr = encode_record(&cols[0], 4);
        btree_insert(TBL_CUSTOMERS, cast(long)i, rr);
    }

    for (uint i = 1; i <= num_orders; i++) {
        long cust_id = cast(long)(splitmix64(&rng) % num_custs) + 1;
        long cat = cast(long)(splitmix64(&rng) % 8) + 1;
        long qty = cast(long)(splitmix64(&rng) % 10) + 1;
        long price = cast(long)((splitmix64(&rng) % 250) + 20);
        cols[0] = mem_int(cast(long)i);
        cols[1] = mem_int(cust_id);
        cols[2] = mem_int(cat);
        cols[3] = mem_int(qty);
        cols[4] = mem_int(price);
        RecRef rr = encode_record(&cols[0], 5);
        btree_insert(TBL_ORDERS, cast(long)i, rr);

        idx_cols[0] = mem_int(cust_id);
        idx_cols[1] = mem_int(cast(long)i);
        RecRef ir = encode_record(&idx_cols[0], 2);
        btree_insert(IDX_ORDERS_CUST, cast(long)i, ir);
    }

    for (uint i = 1; i <= num_items; i++) {
        long region = cast(long)(splitmix64(&rng) % 6) + 1;
        long cat = cast(long)(splitmix64(&rng) % 8) + 1;
        long qty = cast(long)(splitmix64(&rng) % 12) + 1;
        long price = cast(long)((splitmix64(&rng) % 400) + 15);
        cols[0] = mem_int(cast(long)i);
        cols[1] = mem_int(region);
        cols[2] = mem_int(cat);
        cols[3] = mem_int(qty);
        cols[4] = mem_int(price);
        RecRef rr = encode_record(&cols[0], 5);
        btree_insert(TBL_ITEMS, cast(long)i, rr);
    }
}

// Plan A: Index Nested-Loop Join + Filter
// SELECT c.cust_id, c.region, o.order_id, (o.qty * o.price)
// FROM Customers c JOIN Orders o ON o.cust_id = c.cust_id
// WHERE c.tier >= min_tier AND (o.qty * o.price) >= min_total
bool compile_and_run_index_join(long min_tier, long min_total) {
    vdbe_reset();

    uint init_op = vdbe_emit(Opcode.Init, 0, 0);
    vdbe_emit(Opcode.OpenRead, 0, TBL_CUSTOMERS);
    vdbe_emit(Opcode.OpenRead, 1, TBL_ORDERS);
    vdbe_emit(Opcode.OpenRead, 2, IDX_ORDERS_CUST);

    uint rew_cust = vdbe_emit(Opcode.Rewind, 0, 0);
    uint cust_loop = vdbe_addr();
    vdbe_emit(Opcode.Column, 0, 2, 1);          // r1 = c.tier
    vdbe_emit(Opcode.Integer, cast(int)min_tier, 2); // r2 = min_tier
    uint br_tier = vdbe_emit(Opcode.Lt, 2, 0, 1); // if r1 < r2 -> next_cust

    vdbe_emit(Opcode.Column, 0, 0, 3);          // r3 = c.cust_id
    uint br_seek = vdbe_emit(Opcode.SeekGE, 2, 0, 3, 1);
    uint idx_loop = vdbe_addr();
    uint br_idxgt = vdbe_emit(Opcode.IdxGT, 2, 0, 3, 1);

    vdbe_emit(Opcode.IdxRowid, 2, 4);           // r4 = order rowid
    uint br_row = vdbe_emit(Opcode.SeekRowid, 1, 0, 4);

    vdbe_emit(Opcode.Column, 1, 3, 5);          // r5 = o.qty
    vdbe_emit(Opcode.Column, 1, 4, 6);          // r6 = o.price
    vdbe_emit(Opcode.Multiply, 5, 6, 7);        // r7 = total
    vdbe_emit(Opcode.Integer, cast(int)min_total, 8);
    uint br_tot = vdbe_emit(Opcode.Lt, 8, 0, 7); // if total < min_total -> next_idx

    vdbe_emit(Opcode.Copy, 3, 10, 0);           // r10 = c.cust_id
    vdbe_emit(Opcode.Column, 0, 1, 11);         // r11 = c.region
    vdbe_emit(Opcode.Column, 1, 0, 12);         // r12 = o.order_id
    vdbe_emit(Opcode.Copy, 7, 13, 0);           // r13 = total
    vdbe_emit(Opcode.ResultRow, 10, 4);

    uint next_idx = vdbe_addr();
    vdbe_emit(Opcode.Next, 2, cast(int)idx_loop);

    uint next_cust = vdbe_addr();
    vdbe_emit(Opcode.Next, 0, cast(int)cust_loop);

    uint halt_pc = vdbe_addr();
    vdbe_emit(Opcode.Halt);

    vdbe_patch_p2(init_op, 1);
    vdbe_patch_p2(rew_cust, cast(int)halt_pc);
    vdbe_patch_p2(br_tier, cast(int)next_cust);
    vdbe_patch_p2(br_seek, cast(int)next_cust);
    vdbe_patch_p2(br_idxgt, cast(int)next_cust);
    vdbe_patch_p2(br_row, cast(int)next_idx);
    vdbe_patch_p2(br_tot, cast(int)next_idx);

    return vdbe_run();
}

// Plan B: Sorter + Compare/Jump + AggStep/AggFinal GROUP BY + HAVING
// SELECT region, cat, COUNT(*), SUM(qty*price), MIN(price), MAX(price)
// FROM Items WHERE qty >= min_qty
// GROUP BY region, cat HAVING COUNT(*) >= min_cnt
// ORDER BY region ASC, cat DESC
bool compile_and_run_groupby_agg(long min_qty, long min_cnt) {
    vdbe_reset();

    uint init_op = vdbe_emit(Opcode.Init, 0, 0);
    vdbe_emit(Opcode.Null, 0, 1, 2);            // r1..r2 = prev (region, cat)
    vdbe_emit(Opcode.Integer, 0, 20);           // r20 = has_group flag
    vdbe_emit(Opcode.OpenRead, 0, TBL_ITEMS);
    vdbe_emit(Opcode.SorterOpen, 0, 2, 0, 0b10); // 2 sort keys: col0 ASC, col1 DESC
    vdbe_emit(Opcode.OpenPseudo, 1, 0);

    // Phase 1: scan Items, filter, insert (region, cat, amount, price) into Sorter
    uint br_rew = vdbe_emit(Opcode.Rewind, 0, 0);
    uint scan_loop = vdbe_addr();
    vdbe_emit(Opcode.Column, 0, 3, 25);         // r25 = qty
    vdbe_emit(Opcode.Integer, cast(int)min_qty, 26);
    uint br_qty = vdbe_emit(Opcode.Lt, 26, 0, 25);

    vdbe_emit(Opcode.Column, 0, 1, 30);         // r30 = region
    vdbe_emit(Opcode.Column, 0, 2, 31);         // r31 = cat
    vdbe_emit(Opcode.Column, 0, 4, 33);         // r33 = price
    vdbe_emit(Opcode.Multiply, 25, 33, 32);     // r32 = qty * price (amount)
    vdbe_emit(Opcode.MakeRecord, 30, 4, 34);    // r34 = record
    vdbe_emit(Opcode.SorterInsert, 0, 34);

    uint scan_next = vdbe_addr();
    vdbe_emit(Opcode.Next, 0, cast(int)scan_loop);

    uint sort_pc = vdbe_addr();
    vdbe_emit(Opcode.Close, 0);
    uint br_sort = vdbe_emit(Opcode.SorterSort, 0, 0);

    // Phase 2: iterate sorted rows, Compare/Jump for group boundary, AggStep
    uint grp_loop = vdbe_addr();
    vdbe_emit(Opcode.SorterData, 0, 1);         // pseudo cursor 1 = current sorter row
    vdbe_emit(Opcode.Column, 1, 0, 3);          // r3 = cur region
    vdbe_emit(Opcode.Column, 1, 1, 4);          // r4 = cur cat
    vdbe_emit(Opcode.Compare, 1, 3, 2);
    uint br_jmp = vdbe_emit(Opcode.Jump, 0, 0, 0);

    uint grp_changed = vdbe_addr();
    uint gs_mid = vdbe_emit(Opcode.Gosub, 21, 0);
    vdbe_emit(Opcode.Copy, 3, 1, 1);            // r1..r2 = r3..r4 (cnt = p3+1 = 2)
    vdbe_emit(Opcode.Integer, 1, 20);           // r20 = 1

    uint grp_same = vdbe_addr();
    vdbe_emit(Opcode.Column, 1, 2, 5);          // r5 = amount
    vdbe_emit(Opcode.Column, 1, 3, 6);          // r6 = price
    vdbe_emit(Opcode.AggStep, cast(int)AggFunc.Count, -1, 0);
    vdbe_emit(Opcode.AggStep, cast(int)AggFunc.Sum, 5, 1);
    vdbe_emit(Opcode.AggStep, cast(int)AggFunc.Min, 6, 2);
    vdbe_emit(Opcode.AggStep, cast(int)AggFunc.Max, 6, 3);
    vdbe_emit(Opcode.SorterNext, 0, cast(int)grp_loop);

    uint gs_end = vdbe_emit(Opcode.Gosub, 21, 0);
    uint halt_pc = vdbe_addr();
    vdbe_emit(Opcode.Halt);

    // Subroutine: flush current group if r20 != 0 and COUNT(*) >= min_cnt
    uint flush_sub = vdbe_addr();
    uint br_no_grp = vdbe_emit(Opcode.IfNot, 20, 0);
    vdbe_emit(Opcode.AggFinal, 0, 12, cast(int)AggFunc.Count);
    vdbe_emit(Opcode.AggFinal, 1, 13, cast(int)AggFunc.Sum);
    vdbe_emit(Opcode.AggFinal, 2, 14, cast(int)AggFunc.Min);
    vdbe_emit(Opcode.AggFinal, 3, 15, cast(int)AggFunc.Max);
    vdbe_emit(Opcode.Integer, cast(int)min_cnt, 22);
    uint br_having = vdbe_emit(Opcode.Lt, 22, 0, 12); // if count < min_cnt -> skip ResultRow
    vdbe_emit(Opcode.Copy, 1, 10, 1);           // r10=region, r11=cat
    vdbe_emit(Opcode.ResultRow, 10, 6);
    uint flush_ret = vdbe_addr();
    vdbe_emit(Opcode.Return, 21);

    vdbe_patch_p2(init_op, 1);
    vdbe_patch_p2(br_rew, cast(int)sort_pc);
    vdbe_patch_p2(br_qty, cast(int)scan_next);
    vdbe_patch_p2(br_sort, cast(int)halt_pc);
    vdbe_patch_p1(br_jmp, cast(int)grp_changed);
    vdbe_patch_p2(br_jmp, cast(int)grp_same);
    vdbe_patch_p3(br_jmp, cast(int)grp_changed);
    vdbe_patch_p2(gs_mid, cast(int)flush_sub);
    vdbe_patch_p2(gs_end, cast(int)flush_sub);
    vdbe_patch_p2(br_no_grp, cast(int)flush_ret);
    vdbe_patch_p2(br_having, cast(int)flush_ret);

    return vdbe_run();
}

// Plan C: Materialize Join via VDBE Insert/IdxInsert + Composite Index Range Scan + Agg
bool compile_and_run_materialize_and_range(long target_region, long min_total, long max_total) {
    vdbe_reset();

    uint init_op = vdbe_emit(Opcode.Init, 0, 0);
    vdbe_emit(Opcode.OpenRead, 0, TBL_CUSTOMERS);
    vdbe_emit(Opcode.OpenRead, 1, TBL_ORDERS);
    vdbe_emit(Opcode.OpenRead, 2, IDX_ORDERS_CUST);
    vdbe_emit(Opcode.OpenWrite, 3, TBL_MAT_JOIN);
    vdbe_emit(Opcode.OpenWrite, 4, IDX_MAT_REGION);

    // Phase 1: Join Customers x Orders -> Insert into TBL_MAT_JOIN & IDX_MAT_REGION
    uint br_rew = vdbe_emit(Opcode.Rewind, 0, 0);
    uint cust_loop = vdbe_addr();
    vdbe_emit(Opcode.Column, 0, 0, 1);          // r1 = c.cust_id
    vdbe_emit(Opcode.Column, 0, 1, 2);          // r2 = c.region
    uint br_seek = vdbe_emit(Opcode.SeekGE, 2, 0, 1, 1);
    uint idx_loop = vdbe_addr();
    uint br_idxgt = vdbe_emit(Opcode.IdxGT, 2, 0, 1, 1);
    vdbe_emit(Opcode.IdxRowid, 2, 3);
    uint br_row = vdbe_emit(Opcode.SeekRowid, 1, 0, 3);

    vdbe_emit(Opcode.Column, 1, 0, 4);          // r4 = order_id
    vdbe_emit(Opcode.Column, 1, 3, 5);          // r5 = qty
    vdbe_emit(Opcode.Column, 1, 4, 6);          // r6 = price
    vdbe_emit(Opcode.Multiply, 5, 6, 7);        // r7 = total

    // Table row: (cust_id=r10, region=r11, order_id=r12, total=r13)
    vdbe_emit(Opcode.Copy, 1, 10, 0);
    vdbe_emit(Opcode.Copy, 2, 11, 0);
    vdbe_emit(Opcode.Copy, 4, 12, 0);
    vdbe_emit(Opcode.Copy, 7, 13, 0);
    vdbe_emit(Opcode.NewRowid, 3, 14);
    vdbe_emit(Opcode.MakeRecord, 10, 4, 15);
    vdbe_emit(Opcode.Insert, 3, 15, 14);

    // Index row: (region=r16, total=r17) + rowid=r14
    vdbe_emit(Opcode.Copy, 2, 16, 0);
    vdbe_emit(Opcode.Copy, 7, 17, 0);
    vdbe_emit(Opcode.MakeRecord, 16, 2, 18);
    vdbe_emit(Opcode.IdxInsert, 4, 18, 14);

    uint next_idx = vdbe_addr();
    vdbe_emit(Opcode.Next, 2, cast(int)idx_loop);
    uint next_cust = vdbe_addr();
    vdbe_emit(Opcode.Next, 0, cast(int)cust_loop);

    // Phase 2: Range scan IDX_MAT_REGION for (region == target_region AND min_total <= total <= max_total)
    uint phase2 = vdbe_addr();
    vdbe_emit(Opcode.Close, 3);
    vdbe_emit(Opcode.Close, 4);
    vdbe_emit(Opcode.OpenRead, 3, TBL_MAT_JOIN);
    vdbe_emit(Opcode.OpenRead, 4, IDX_MAT_REGION);

    vdbe_emit(Opcode.Integer, cast(int)target_region, 20);
    vdbe_emit(Opcode.Integer, cast(int)min_total, 21);
    vdbe_emit(Opcode.Integer, cast(int)target_region, 22);
    vdbe_emit(Opcode.Integer, cast(int)max_total, 23);

    uint br_rseek = vdbe_emit(Opcode.SeekGE, 4, 0, 20, 2);
    uint range_loop = vdbe_addr();
    uint br_rgt = vdbe_emit(Opcode.IdxGT, 4, 0, 22, 2);
    vdbe_emit(Opcode.IdxRowid, 4, 24);
    uint br_rrow = vdbe_emit(Opcode.SeekRowid, 3, 0, 24);
    vdbe_emit(Opcode.Column, 3, 3, 25);         // total
    vdbe_emit(Opcode.AggStep, cast(int)AggFunc.Count, -1, 0);
    vdbe_emit(Opcode.AggStep, cast(int)AggFunc.Sum, 25, 1);
    vdbe_emit(Opcode.AggStep, cast(int)AggFunc.Avg, 25, 2);
    vdbe_emit(Opcode.ResultRow, 24, 2);          // emit (rowid, total)
    uint range_next = vdbe_addr();
    vdbe_emit(Opcode.Next, 4, cast(int)range_loop);

    uint phase2_done = vdbe_addr();
    vdbe_emit(Opcode.AggFinal, 0, 30, cast(int)AggFunc.Count);
    vdbe_emit(Opcode.AggFinal, 1, 31, cast(int)AggFunc.Sum);
    vdbe_emit(Opcode.AggFinal, 2, 32, cast(int)AggFunc.Avg);
    vdbe_emit(Opcode.ResultRow, 30, 3);
    vdbe_emit(Opcode.Halt);

    vdbe_patch_p2(init_op, 1);
    vdbe_patch_p2(br_rew, cast(int)phase2);
    vdbe_patch_p2(br_seek, cast(int)next_cust);
    vdbe_patch_p2(br_idxgt, cast(int)next_cust);
    vdbe_patch_p2(br_row, cast(int)next_idx);
    vdbe_patch_p2(br_rseek, cast(int)phase2_done);
    vdbe_patch_p2(br_rgt, cast(int)phase2_done);
    vdbe_patch_p2(br_rrow, cast(int)range_next);

    return vdbe_run();
}
