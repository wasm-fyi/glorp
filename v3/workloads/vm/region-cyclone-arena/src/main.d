module main;

import region_rt;

nothrow @nogc extern(C):

void glorp_heap_reset();
ulong XXH64(const void* input, size_t len, ulong seed);
ulong eval_region_program(ulong seed);

struct TreeNode {
    long key;
    ulong hash;
    TreeNode* left;
    TreeNode* right;
}

private TreeNode* build_temp_tree(uint r_slot, int depth, long base_key) {
    if (depth <= 0) return null;
    TreeNode* node = cast(TreeNode*)rt_ralloc(r_slot, TreeNode.sizeof);
    if (node is null) return null;
    node.key = base_key;
    node.hash = cast(ulong)(base_key * 2654435761L);
    node.left = build_temp_tree(r_slot, depth - 1, base_key * 2 + 1);
    node.right = build_temp_tree(r_slot, depth - 1, base_key * 2 + 2);
    return node;
}

private ulong fold_tree(const TreeNode* node, uint r_cur, uint r_outer) {
    if (node is null) return 0;
    // Verify Tofte-Talpin hierarchy: current node region >= outer region
    int ok = rt_check_outlives(r_cur, r_outer);
    ulong lh = fold_tree(node.left, r_cur, r_outer);
    ulong rh = fold_tree(node.right, r_cur, r_outer);
    return (node.hash ^ (lh * 31UL) ^ (rh * 131UL)) + cast(ulong)ok;
}

private ulong run_nested_region_trees() {
    ulong acc = 0x123456789ABCDEF0UL;
    uint r_outer = rt_letregion_enter();
    ulong* outer_buf = cast(ulong*)rt_ralloc(r_outer, 32 * ulong.sizeof);

    for (uint epoch = 0; epoch < 32; epoch++) {
        uint r_tmp = rt_letregion_enter();
        TreeNode* root = build_temp_tree(r_tmp, 8, cast(long)(epoch + 1)); // 255 nodes per epoch
        ulong tree_sig = fold_tree(root, r_tmp, r_outer);
        if (outer_buf !is null) {
            outer_buf[epoch] = tree_sig;
        }
        acc = (acc * 16777619UL) ^ tree_sig;
        // O(1) drop of entire 255-node tree & all slabs in r_tmp!
        rt_letregion_exit(r_tmp);
    }

    if (outer_buf !is null) {
        acc ^= XXH64(outer_buf, 32 * ulong.sizeof, acc);
    }
    rt_letregion_exit(r_outer);
    return acc;
}

ulong benchmark() {
    glorp_heap_reset();
    rt_reset();

    ulong[9] summary;
    summary[0] = run_nested_region_trees();
    summary[1] = eval_region_program(0xCAFEBABEDEADBEEFUL);
    summary[2] = cast(ulong)rt_get_free_slabs();
    summary[3] = rt_get_stat_pushed();
    summary[4] = rt_get_stat_dropped();
    summary[5] = rt_get_stat_reclaimed();
    summary[6] = rt_get_stat_allocs();
    summary[7] = rt_get_stat_bytes();
    summary[8] = rt_get_stat_checks();

    return XXH64(summary.ptr, summary.sizeof, 0x4359434C4F4E4531UL);
}
