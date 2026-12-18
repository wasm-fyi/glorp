module main;

import aa_tree;

AATree g_tree;

fn ulong fnv64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xff;
        h *= 1099511628211;
    }
    return h;
}

fn ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn void hash_inorder(AATree* t, uint node, ulong* h) {
    if (node == 0) return;
    hash_inorder(t, t.nodes[node].left, h);
    *h = fnv64(*h, ((ulong)t.nodes[node].key << 32) ^ t.nodes[node].val ^ (ulong)t.nodes[node].level);
    hash_inorder(t, t.nodes[node].right, h);
}

fn ulong benchmark() @export("benchmark") {
    aa_tree::init(&g_tree);
    ulong h = 14695981039346656037;
    ulong rng = 0xAA73EE00B2031234;

    // Phase 1: Ascending + descending insertion stress (adversarial for unbalanced BSTs)
    for (uint i = 1; i <= 600; i++) {
        aa_tree::insert(&g_tree, i * 3, (ulong)i * 101);
    }
    for (uint i = 600; i >= 1; i--) {
        aa_tree::insert(&g_tree, i * 3 + 1, (ulong)i * 211);
    }
    if (!aa_tree::verify_invariants(&g_tree)) return 0xDEAD0001;
    h = fnv64(h, (ulong)g_tree.count);
    h = fnv64(h, (ulong)g_tree.nodes[g_tree.root].level);

    // Phase 2: Mixed pseudo-random insertions, updates, lower_bound, and deletions
    for (uint step = 0; step < 2400; step++) {
        ulong r = splitmix64(&rng);
        uint k = (uint)(r % 2500) + 1;
        uint op = (uint)((r >> 32) % 10);

        if (op < 5) {
            aa_tree::insert(&g_tree, k, r ^ ((ulong)step << 12));
        } else if (op < 7) {
            aa_tree::erase(&g_tree, k);
        } else if (op < 9) {
            ulong v = 0;
            if (aa_tree::find(&g_tree, k, &v)) {
                h = fnv64(h, v);
            } else {
                h = fnv64(h, (ulong)k ^ 0x5555);
            }
        } else {
            uint lbk = 0;
            ulong lbv = 0;
            if (aa_tree::lower_bound(&g_tree, k, &lbk, &lbv)) {
                h = fnv64(h, ((ulong)lbk << 32) ^ lbv);
            }
        }

        if ((step & 127) == 127) {
            if (!aa_tree::verify_invariants(&g_tree)) return 0xDEAD0002 ^ (ulong)step;
        }
    }

    if (!aa_tree::verify_invariants(&g_tree)) return 0xDEAD0003;
    hash_inorder(&g_tree, g_tree.root, &h);
    h = fnv64(h, (ulong)g_tree.count);
    return h;
}
