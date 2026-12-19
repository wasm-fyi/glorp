module main;

import newick;
import day_rf;

const uint NEWICK_BUF_LEN = 8192;

char[NEWICK_BUF_LEN] g_buf1;
char[NEWICK_BUF_LEN] g_buf2;
UnrootedTree g_t1;
UnrootedTree g_t2;
BipartitionSet g_bset;

fn ulong fnv1a64_u32(ulong h, uint v) {
    for (uint s = 0; s < 32; s += 8) {
        h ^= (ulong)((v >> s) & 0xFF);
        h *= 1099511628211;
    }
    return h;
}

fn uint cstr_len(char* s) {
    uint n = 0;
    while (s[n] != '\0') n++;
    return n;
}

fn void copy_cstr(char* dst, char* src, uint n) {
    for (uint i = 0; i < n; i++) dst[i] = src[i];
}

// Procedural Newick generator: builds a binary tree over leaves[0..n-1]
// applying deterministic topological NNI/SPR-like clade permutations at controlled depths.
struct GenNode {
    int left;
    int right;
    int leaf;
}

fn void emit_gen_newick(GenNode* nodes, int u, char* buf, uint* pos, uint cap, uint* rng) {
    if (nodes[u].leaf >= 0) {
        uint id = (uint)nodes[u].leaf;
        if (*pos + 8 < cap) {
            buf[(*pos)++] = 'S';
            buf[(*pos)++] = (char)('0' + (id / 100) % 10);
            buf[(*pos)++] = (char)('0' + (id / 10) % 10);
            buf[(*pos)++] = (char)('0' + (id % 10));
        }
    } else {
        if (*pos < cap) buf[(*pos)++] = '(';
        emit_gen_newick(nodes, nodes[u].left, buf, pos, cap, rng);
        if (*pos < cap) buf[(*pos)++] = ',';
        emit_gen_newick(nodes, nodes[u].right, buf, pos, cap, rng);
        if (*pos < cap) buf[(*pos)++] = ')';
    }
    // Emit branch length :0.0xyz
    if (*pos + 8 < cap) {
        *rng = (*rng) * 1664525 + 1013904223;
        uint d = ((*rng) >> 16) % 900 + 100;
        buf[(*pos)++] = ':';
        buf[(*pos)++] = '0';
        buf[(*pos)++] = '.';
        buf[(*pos)++] = (char)('0' + (d / 100) % 10);
        buf[(*pos)++] = (char)('0' + (d / 10) % 10);
        buf[(*pos)++] = (char)('0' + (d % 10));
    }
}

fn uint build_perturbed_newick(uint n_leaves, uint swaps, uint seed, char* out_buf, uint cap) {
    int[newick::MAX_LEAVES] order;
    for (uint i = 0; i < n_leaves; i++) order[i] = (int)i;

    uint rng = seed;
    for (uint s = 0; s < swaps; s++) {
        rng = rng * 1664525 + 1013904223;
        uint a = (rng >> 8) % n_leaves;
        rng = rng * 1664525 + 1013904223;
        uint b = (rng >> 8) % n_leaves;
        int tmp = order[a];
        order[a] = order[b];
        order[b] = tmp;
    }

    GenNode[newick::MAX_NODES] gnodes;
    int[newick::MAX_LEAVES] active;
    uint gcount = 0;
    for (uint i = 0; i < n_leaves; i++) {
        int id = (int)(gcount++);
        gnodes[id].left = -1;
        gnodes[id].right = -1;
        gnodes[id].leaf = order[i];
        active[i] = id;
    }

    uint rem = n_leaves;
    while (rem > 1) {
        // Pairwise agglomerate deterministic neighbors with slight topology variation
        rng = rng * 1664525 + 1013904223;
        uint idx = (rng >> 12) % (rem - 1);
        int pid = (int)(gcount++);
        gnodes[pid].left = active[idx];
        gnodes[pid].right = active[idx + 1];
        gnodes[pid].leaf = -1;
        active[idx] = pid;
        for (uint k = idx + 1; k + 1 < rem; k++) {
            active[k] = active[k + 1];
        }
        rem--;
    }

    uint pos = 0;
    emit_gen_newick(&gnodes[0], active[0], out_buf, &pos, cap, &rng);
    if (pos < cap) out_buf[pos++] = ';';
    return pos;
}

fn bool verify_rf_invariants() {
    // 1. Different rootings of the exact same unrooted topology: ((A,B),(C,D),(E,F)) vs (A,(B,((C,D),(E,F)))) -> RF = 0!
    char* s1 = "((A:0.1,B:0.2):0.3,((C:0.1,D:0.2):0.1,(E:0.3,F:0.4):0.2):0.5);";
    char* s2 = "(A:0.1,(B:0.2,((C:0.1,D:0.2):0.1,(E:0.3,F:0.4):0.2):0.8):0.1);";
    uint l1 = cstr_len(s1);
    uint l2 = cstr_len(s2);
    copy_cstr(&g_buf1[0], s1, l1);
    copy_cstr(&g_buf2[0], s2, l2);
    if (!newick::parse_newick(&g_buf1[0], l1, &g_t1)) return false;
    if (!newick::parse_newick(&g_buf2[0], l2, &g_t2)) return false;
    RfResult r0 = day_rf::compute_robinson_foulds(&g_t1, &g_buf1[0], &g_t2, &g_buf2[0], &g_bset);
    if (!r0.valid || r0.rf_dist != 0) return false;

    // 2. Single NNI swap: ((A,B),(C,D),(E,F)) vs ((A,C),(B,D),(E,F)) -> differs by 1 split -> RF = 2!
    char* nni1 = "((A,B),((C,D),(E,F)));";
    char* nni2 = "((A,C),((B,D),(E,F)));";
    uint nl1 = cstr_len(nni1);
    uint nl2 = cstr_len(nni2);
    copy_cstr(&g_buf1[0], nni1, nl1);
    copy_cstr(&g_buf2[0], nni2, nl2);
    if (!newick::parse_newick(&g_buf1[0], nl1, &g_t1)) return false;
    if (!newick::parse_newick(&g_buf2[0], nl2, &g_t2)) return false;
    RfResult r_nni = day_rf::compute_robinson_foulds(&g_t1, &g_buf1[0], &g_t2, &g_buf2[0], &g_bset);
    if (!r_nni.valid || r_nni.rf_dist != 2) return false;

    return true;
}

fn ulong benchmark() @export("benchmark") {
    if (!verify_rf_invariants()) return 0xDEAD0001;

    ulong checksum = 14695981039346656037;
    uint[3] leaf_counts = { 48, 96, 160 };

    for (uint s_idx = 0; s_idx < 3; s_idx++) {
        uint n_leaves = leaf_counts[s_idx];
        uint len_ref = build_perturbed_newick(n_leaves, 0, 0x10203040 + s_idx * 97, &g_buf1[0], NEWICK_BUF_LEN);
        if (!newick::parse_newick(&g_buf1[0], len_ref, &g_t1)) return 0xDEAD0002;

        // Self-comparison must yield RF == 0
        if (!newick::parse_newick(&g_buf1[0], len_ref, &g_t2)) return 0xDEAD0003;
        RfResult self_rf = day_rf::compute_robinson_foulds(&g_t1, &g_buf1[0], &g_t2, &g_buf1[0], &g_bset);
        if (!self_rf.valid || self_rf.rf_dist != 0) return 0xDEAD0004;

        // Compare against 16 perturbed trees with increasing swap counts
        for (uint p = 1; p <= 16; p++) {
            uint len_cmp = build_perturbed_newick(
                n_leaves,
                p * 2,
                0x10203040 + s_idx * 97 + p * 7919,
                &g_buf2[0],
                NEWICK_BUF_LEN
            );
            if (!newick::parse_newick(&g_buf2[0], len_cmp, &g_t2)) return 0xDEAD0005;

            RfResult rf = day_rf::compute_robinson_foulds(&g_t1, &g_buf1[0], &g_t2, &g_buf2[0], &g_bset);
            if (!rf.valid) return 0xDEAD0006;

            checksum = fnv1a64_u32(checksum, rf.internal_1);
            checksum = fnv1a64_u32(checksum, rf.internal_2);
            checksum = fnv1a64_u32(checksum, rf.shared);
            checksum = fnv1a64_u32(checksum, rf.rf_dist);
            checksum = fnv1a64_u32(checksum, rf.norm_rf_ppm);
        }
    }

    return checksum;
}
