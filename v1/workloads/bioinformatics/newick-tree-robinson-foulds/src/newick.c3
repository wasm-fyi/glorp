module newick;

const uint MAX_LEAVES = 256;
const uint MAX_NODES  = 520;
const uint MAX_DEGREE = 16;

struct TreeNode {
    int[MAX_DEGREE] nbr;
    uint degree;
    int leaf_idx;      // >= 0 for leaf, -1 for internal
    uint name_off;
    uint name_len;
    ulong name_hash;
}

struct UnrootedTree {
    TreeNode[MAX_NODES] nodes;
    uint num_nodes;
    uint num_leaves;
    int[MAX_LEAVES] leaf_node; // maps leaf_idx -> node_id
}

fn ulong hash_bytes(char* s, uint len) {
    ulong h = 14695981039346656037;
    for (uint i = 0; i < len; i++) {
        h ^= (ulong)s[i];
        h *= 1099511628211;
    }
    return h;
}

fn void add_undirected_edge(UnrootedTree* t, int u, int v) {
    if (u < 0 || v < 0) return;
    if (t.nodes[u].degree < MAX_DEGREE) {
        t.nodes[u].nbr[t.nodes[u].degree++] = v;
    }
    if (t.nodes[v].degree < MAX_DEGREE) {
        t.nodes[v].nbr[t.nodes[v].degree++] = u;
    }
}

fn bool is_delim(char c) @inline {
    return c == ',' || c == ')' || c == '(' || c == ':' || c == ';' || c == ' ' || c == '\n' || c == '\r' || c == '\t';
}

// Parses a Newick tree string into an unrooted tree (suppressing degree-2 Newick root if present).
fn bool parse_newick(char* buf, uint len, UnrootedTree* t) {
    t.num_nodes = 0;
    t.num_leaves = 0;

    // Temporary parent-children stack during recursive-free Newick parse
    int[MAX_NODES] parent_arr;
    int[MAX_NODES] first_child;
    int[MAX_NODES] next_sib;
    uint[MAX_NODES] child_cnt;
    for (uint i = 0; i < MAX_NODES; i++) {
        t.nodes[i].degree = 0;
        t.nodes[i].leaf_idx = -1;
        t.nodes[i].name_off = 0;
        t.nodes[i].name_len = 0;
        t.nodes[i].name_hash = 0;
        parent_arr[i] = -1;
        first_child[i] = -1;
        next_sib[i] = -1;
        child_cnt[i] = 0;
    }

    int[MAX_NODES] stack;
    uint sp = 0;
    uint pos = 0;

    while (pos < len && (buf[pos] == ' ' || buf[pos] == '\n' || buf[pos] == '\r' || buf[pos] == '\t')) {
        pos++;
    }
    if (pos >= len) return false;

    int root = (int)(t.num_nodes++);
    stack[sp++] = root;

    // Iterative Newick parser
    // Wait: a node is created on '(' (internal) or on a leaf token; handle standard Newick grammar cleanly
    // Reset and build via explicit active node stack:
    t.num_nodes = 0;
    sp = 0;
    root = -1;

    while (pos < len) {
        char c = buf[pos];
        if (c == ' ' || c == '\n' || c == '\r' || c == '\t') {
            pos++;
            continue;
        }
        if (c == ';') {
            pos++;
            break;
        }
        if (c == '(') {
            if (t.num_nodes >= MAX_NODES) return false;
            int nd = (int)(t.num_nodes++);
            if (sp > 0) {
                int p = stack[sp - 1];
                parent_arr[nd] = p;
                next_sib[nd] = first_child[p];
                first_child[p] = nd;
                child_cnt[p]++;
            } else {
                root = nd;
            }
            stack[sp++] = nd;
            pos++;
        } else if (c == ',') {
            pos++;
        } else if (c == ')') {
            if (sp == 0) return false;
            int closed = stack[--sp];
            pos++;
            // Optional internal node label
            uint loff = pos;
            while (pos < len && !is_delim(buf[pos])) pos++;
            t.nodes[closed].name_off = loff;
            t.nodes[closed].name_len = pos - loff;
            // Optional :branch_length
            while (pos < len && (buf[pos] == ' ' || buf[pos] == '\t')) pos++;
            if (pos < len && buf[pos] == ':') {
                pos++;
                while (pos < len && !is_delim(buf[pos])) pos++;
            }
        } else if (c == ':') {
            pos++;
            while (pos < len && !is_delim(buf[pos])) pos++;
        } else {
            // Leaf label
            if (t.num_nodes >= MAX_NODES || t.num_leaves >= MAX_LEAVES) return false;
            int lf = (int)(t.num_nodes++);
            uint loff = pos;
            while (pos < len && !is_delim(buf[pos])) pos++;
            uint llen = pos - loff;
            if (llen == 0) return false;

            int lidx = (int)(t.num_leaves++);
            t.nodes[lf].leaf_idx = lidx;
            t.nodes[lf].name_off = loff;
            t.nodes[lf].name_len = llen;
            t.nodes[lf].name_hash = hash_bytes(buf + loff, llen);
            t.leaf_node[lidx] = lf;

            if (sp > 0) {
                int p = stack[sp - 1];
                parent_arr[lf] = p;
                next_sib[lf] = first_child[p];
                first_child[p] = lf;
                child_cnt[p]++;
            } else {
                root = lf;
            }
            // Optional :branch_length
            while (pos < len && (buf[pos] == ' ' || buf[pos] == '\t')) pos++;
            if (pos < len && buf[pos] == ':') {
                pos++;
                while (pos < len && !is_delim(buf[pos])) pos++;
            }
        }
    }

    if (root < 0 || t.num_leaves < 3) return false;

    // Convert rooted parse tree to unrooted tree, suppressing degree-2 Newick root
    if (child_cnt[root] == 2) {
        int c1 = first_child[root];
        int c2 = next_sib[c1];
        add_undirected_edge(t, c1, c2);
        for (int u = 0; u < (int)t.num_nodes; u++) {
            if (u == root) continue;
            int p = parent_arr[u];
            if (p >= 0 && p != root) {
                add_undirected_edge(t, p, u);
            }
        }
    } else {
        for (int u = 0; u < (int)t.num_nodes; u++) {
            int p = parent_arr[u];
            if (p >= 0) {
                add_undirected_edge(t, p, u);
            }
        }
    }
    return true;
}
