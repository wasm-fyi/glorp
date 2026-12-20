module main;
import types;
import grid;
import bk;

BKGraph g_bk;

fn bool verify_known_cut() {
    // 2x2 grid: 0 (S=100), 1 (T=10), 2 (S=10), 3 (T=100)
    // edges (0,1)=5, (2,3)=5, (0,2)=20, (1,3)=20 => min cut separates {0,2} from {1,3}
    // cut cost: T(2)=0, T(0)=0, S(1)=0, S(3)=0, edge(0,1)=5, edge(2,3)=5 => cut = 10
    grid::bk_init_graph(&g_bk, 4);
    grid::bk_add_tweights(&g_bk, 0, 100, 0);
    grid::bk_add_tweights(&g_bk, 1, 0, 10);
    grid::bk_add_tweights(&g_bk, 2, 10, 0);
    grid::bk_add_tweights(&g_bk, 3, 0, 100);
    grid::bk_add_edge(&g_bk, 0, 1, 5, 5);
    grid::bk_add_edge(&g_bk, 2, 3, 5, 5);
    grid::bk_add_edge(&g_bk, 0, 2, 20, 20);
    grid::bk_add_edge(&g_bk, 1, 3, 20, 20);

    long flow = bk::solve_boykov_kolmogorov(&g_bk);
    int s_cnt = 0;
    long cut = bk::compute_verified_cut_capacity(&g_bk, &s_cnt);
    if (flow != 10 || cut != 10 || s_cnt != 2) return false;
    if (g_bk.tree[0] != types::TREE_S || g_bk.tree[2] != types::TREE_S) return false;
    if (g_bk.tree[1] == types::TREE_S || g_bk.tree[3] == types::TREE_S) return false;
    return true;
}

fn ulong benchmark() @export("benchmark") {
    if (!verify_known_cut()) {
        return 0xDEAD0001UL;
    }

    ulong checksum = types::FNV_OFFSET;

    SceneSpec[4] scenes;
    scenes[0] = (SceneSpec) { 48, 48, false, 0x1111222233334444UL, 90 };
    scenes[1] = (SceneSpec) { 48, 48, true,  0x5555666677778888UL, 110 };
    scenes[2] = (SceneSpec) { 64, 64, false, 0x9999AAAABBBBCCCCUL, 120 };
    scenes[3] = (SceneSpec) { 64, 64, true,  0xDDDDEEEEFFFF0001UL, 100 };

    for (int i = 0; i < 4; i++) {
        grid::build_segmentation_grid(&g_bk, scenes[i]);
        long flow = bk::solve_boykov_kolmogorov(&g_bk);
        int s_cnt = 0;
        long cut = bk::compute_verified_cut_capacity(&g_bk, &s_cnt);

        // Max-Flow == Min-Cut theorem verification!
        if (flow != cut || s_cnt <= 0 || s_cnt >= g_bk.num_nodes) {
            return 0xDEAD0010UL + (ulong)i;
        }

        checksum = types::fnv1a_mix(checksum, (ulong)flow);
        checksum = types::fnv1a_mix(checksum, (ulong)s_cnt);
        checksum = types::fnv1a_mix(checksum, g_bk.augment_count);
        checksum = types::fnv1a_mix(checksum, g_bk.orphan_count);
        checksum = types::fnv1a_mix(checksum, g_bk.adoption_relocations);

        // Hash segmented foreground mask in 64-bit chunks
        ulong word = 0;
        for (int v = 0; v < g_bk.num_nodes; v++) {
            int bit = v & 63;
            if (g_bk.tree[v] == types::TREE_S) {
                word |= (1UL << bit);
            }
            if (bit == 63 || v == g_bk.num_nodes - 1) {
                checksum = types::fnv1a_mix(checksum, word);
                word = 0;
            }
        }
    }

    return checksum;
}
