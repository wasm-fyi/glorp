module btree;

import types;

extern(C) @nogc nothrow:

enum uint BTREE_MAX_KEYS  = 15;
enum uint BTREE_MID       = 8;
enum uint MAX_BTREE_PAGES = 1024;
enum uint MAX_BTREES      = 12;

enum TreeKind : ubyte {
    Table = 0,
    Index = 1,
}

struct BTreeCell {
    long rowid;
    RecRef rec; // Table: full row record; Index: key columns record
}

struct BTreePage {
    bool is_leaf;
    ushort num_keys;
    int parent;
    int prev_leaf;
    int next_leaf;
    // For leaves: cells[0..num_keys-1]
    // For interior: cells[0..num_keys-1] are separator keys, children[0..num_keys] are child page IDs
    BTreeCell[BTREE_MAX_KEYS + 1] cells;
    int[BTREE_MAX_KEYS + 2] children;
}

struct BTree {
    bool used;
    TreeKind kind;
    int root;
    long next_rowid;
    uint count;
}

struct BTreeStore {
    BTreePage[MAX_BTREE_PAGES] pages;
    uint num_pages;
    BTree[MAX_BTREES] trees;
}

__gshared BTreeStore g_bt;

void btree_store_reset() {
    g_bt.num_pages = 0;
    for (uint i = 0; i < MAX_BTREES; i++) {
        g_bt.trees[i].used = false;
        g_bt.trees[i].root = -1;
        g_bt.trees[i].next_rowid = 1;
        g_bt.trees[i].count = 0;
    }
}

private int alloc_page(bool is_leaf) {
    if (g_bt.num_pages >= MAX_BTREE_PAGES) return -1;
    int pid = cast(int)g_bt.num_pages++;
    BTreePage* p = &g_bt.pages[pid];
    p.is_leaf = is_leaf;
    p.num_keys = 0;
    p.parent = -1;
    p.prev_leaf = -1;
    p.next_leaf = -1;
    return pid;
}

int btree_create(uint tree_id, TreeKind kind) {
    if (tree_id >= MAX_BTREES) return -1;
    int root = alloc_page(true);
    if (root < 0) return -1;
    g_bt.trees[tree_id].used = true;
    g_bt.trees[tree_id].kind = kind;
    g_bt.trees[tree_id].root = root;
    g_bt.trees[tree_id].next_rowid = 1;
    g_bt.trees[tree_id].count = 0;
    return cast(int)tree_id;
}

private int cmp_index_cell_vs_probe(const(BTreeCell)* cell, const(Mem)* keys, uint num_keys, long probe_rowid, bool use_rowid) {
    for (uint k = 0; k < num_keys; k++) {
        Mem cm = decode_record_col(cell.rec, k);
        int c = mem_cmp(&cm, &keys[k]);
        if (c != 0) return c;
    }
    if (use_rowid) {
        if (cell.rowid < probe_rowid) return -1;
        if (cell.rowid > probe_rowid) return 1;
    }
    return 0;
}

private int cmp_cells(TreeKind kind, const(BTreeCell)* a, const(BTreeCell)* b) {
    if (kind == TreeKind.Table) {
        if (a.rowid < b.rowid) return -1;
        if (a.rowid > b.rowid) return 1;
        return 0;
    }
    // Index comparison: compare columns of a.rec vs b.rec, then rowid
    const(ubyte)* pa = &g_arenas.rec_buf[a.rec.off];
    uint ncols = cast(uint)pa[0] | (cast(uint)pa[1] << 8);
    for (uint k = 0; k < ncols; k++) {
        Mem ma = decode_record_col(a.rec, k);
        Mem mb = decode_record_col(b.rec, k);
        int c = mem_cmp(&ma, &mb);
        if (c != 0) return c;
    }
    if (a.rowid < b.rowid) return -1;
    if (a.rowid > b.rowid) return 1;
    return 0;
}

private int find_leaf(uint tree_id, const(BTreeCell)* key) {
    BTree* t = &g_bt.trees[tree_id];
    int pid = t.root;
    while (pid >= 0 && !g_bt.pages[pid].is_leaf) {
        BTreePage* p = &g_bt.pages[pid];
        // Binary search separator keys: if key < cells[i], go children[i]
        uint lo = 0;
        uint hi = p.num_keys;
        while (lo < hi) {
            uint mid = (lo + hi) >> 1;
            if (cmp_cells(t.kind, key, &p.cells[mid]) < 0) {
                hi = mid;
            } else {
                lo = mid + 1;
            }
        }
        pid = p.children[lo];
    }
    return pid;
}

private void insert_into_parent(uint tree_id, int left_pid, BTreeCell sep, int right_pid) {
    BTree* t = &g_bt.trees[tree_id];
    int parent_pid = g_bt.pages[left_pid].parent;
    if (parent_pid < 0) {
        int new_root = alloc_page(false);
        if (new_root < 0) return;
        BTreePage* nr = &g_bt.pages[new_root];
        nr.num_keys = 1;
        nr.cells[0] = sep;
        nr.children[0] = left_pid;
        nr.children[1] = right_pid;
        g_bt.pages[left_pid].parent = new_root;
        g_bt.pages[right_pid].parent = new_root;
        t.root = new_root;
        return;
    }

    BTreePage* par = &g_bt.pages[parent_pid];
    // Find child slot for left_pid
    uint idx = 0;
    while (idx <= par.num_keys && par.children[idx] != left_pid) idx++;

    // Shift keys & children right
    for (int j = cast(int)par.num_keys; j > cast(int)idx; j--) {
        par.cells[j] = par.cells[j - 1];
        par.children[j + 1] = par.children[j];
    }
    par.cells[idx] = sep;
    par.children[idx + 1] = right_pid;
    par.num_keys++;
    g_bt.pages[right_pid].parent = parent_pid;

    if (par.num_keys <= BTREE_MAX_KEYS) return;

    // Split interior node
    int new_par_pid = alloc_page(false);
    if (new_par_pid < 0) return;
    BTreePage* rpar = &g_bt.pages[new_par_pid];
    uint split = BTREE_MID;
    BTreeCell promote = par.cells[split];

    uint rcount = par.num_keys - (split + 1);
    for (uint j = 0; j < rcount; j++) {
        rpar.cells[j] = par.cells[split + 1 + j];
        rpar.children[j] = par.children[split + 1 + j];
        g_bt.pages[rpar.children[j]].parent = new_par_pid;
    }
    rpar.children[rcount] = par.children[par.num_keys];
    g_bt.pages[rpar.children[rcount]].parent = new_par_pid;
    rpar.num_keys = cast(ushort)rcount;
    par.num_keys = cast(ushort)split;
    rpar.parent = par.parent;

    insert_into_parent(tree_id, parent_pid, promote, new_par_pid);
}

bool btree_insert(uint tree_id, long rowid, RecRef rec) {
    if (tree_id >= MAX_BTREES || !g_bt.trees[tree_id].used) return false;
    BTree* t = &g_bt.trees[tree_id];
    BTreeCell cell;
    cell.rowid = rowid;
    cell.rec = rec;

    int leaf_pid = find_leaf(tree_id, &cell);
    if (leaf_pid < 0) return false;
    BTreePage* leaf = &g_bt.pages[leaf_pid];

    // Binary search insertion position
    uint lo = 0;
    uint hi = leaf.num_keys;
    while (lo < hi) {
        uint mid = (lo + hi) >> 1;
        int c = cmp_cells(t.kind, &leaf.cells[mid], &cell);
        if (c == 0) {
            // Update in place
            leaf.cells[mid] = cell;
            return true;
        }
        if (c < 0) lo = mid + 1;
        else hi = mid;
    }

    for (int j = cast(int)leaf.num_keys; j > cast(int)lo; j--) {
        leaf.cells[j] = leaf.cells[j - 1];
    }
    leaf.cells[lo] = cell;
    leaf.num_keys++;
    t.count++;
    if (rowid >= t.next_rowid) t.next_rowid = rowid + 1;

    if (leaf.num_keys <= BTREE_MAX_KEYS) return true;

    // Split leaf
    int right_pid = alloc_page(true);
    if (right_pid < 0) return false;
    BTreePage* rleaf = &g_bt.pages[right_pid];
    uint split = BTREE_MID;
    uint rcount = leaf.num_keys - split;
    for (uint j = 0; j < rcount; j++) {
        rleaf.cells[j] = leaf.cells[split + j];
    }
    rleaf.num_keys = cast(ushort)rcount;
    leaf.num_keys = cast(ushort)split;

    rleaf.next_leaf = leaf.next_leaf;
    rleaf.prev_leaf = leaf_pid;
    if (leaf.next_leaf >= 0) {
        g_bt.pages[leaf.next_leaf].prev_leaf = right_pid;
    }
    leaf.next_leaf = right_pid;
    rleaf.parent = leaf.parent;

    insert_into_parent(tree_id, leaf_pid, rleaf.cells[0], right_pid);
    return true;
}

struct BTreeCursor {
    bool is_open;
    int tree_id;
    int page_id;
    int slot;
    bool eof;
}

void cursor_rewind(BTreeCursor* cur) {
    if (!cur.is_open || cur.tree_id < 0) {
        cur.eof = true;
        return;
    }
    int pid = g_bt.trees[cur.tree_id].root;
    while (pid >= 0 && !g_bt.pages[pid].is_leaf) {
        pid = g_bt.pages[pid].children[0];
    }
    while (pid >= 0 && g_bt.pages[pid].num_keys == 0) {
        pid = g_bt.pages[pid].next_leaf;
    }
    if (pid < 0) {
        cur.page_id = -1;
        cur.slot = 0;
        cur.eof = true;
        return;
    }
    cur.page_id = pid;
    cur.slot = 0;
    cur.eof = false;
}

void cursor_last(BTreeCursor* cur) {
    if (!cur.is_open || cur.tree_id < 0) {
        cur.eof = true;
        return;
    }
    int pid = g_bt.trees[cur.tree_id].root;
    while (pid >= 0 && !g_bt.pages[pid].is_leaf) {
        pid = g_bt.pages[pid].children[g_bt.pages[pid].num_keys];
    }
    while (pid >= 0 && g_bt.pages[pid].num_keys == 0) {
        pid = g_bt.pages[pid].prev_leaf;
    }
    if (pid < 0) {
        cur.page_id = -1;
        cur.slot = 0;
        cur.eof = true;
        return;
    }
    cur.page_id = pid;
    cur.slot = cast(int)g_bt.pages[pid].num_keys - 1;
    cur.eof = false;
}

void cursor_next(BTreeCursor* cur) {
    if (!cur.is_open || cur.eof || cur.page_id < 0) {
        cur.eof = true;
        return;
    }
    BTreePage* p = &g_bt.pages[cur.page_id];
    cur.slot++;
    if (cur.slot < cast(int)p.num_keys) return;
    int np = p.next_leaf;
    while (np >= 0 && g_bt.pages[np].num_keys == 0) {
        np = g_bt.pages[np].next_leaf;
    }
    if (np < 0) {
        cur.page_id = -1;
        cur.slot = 0;
        cur.eof = true;
        return;
    }
    cur.page_id = np;
    cur.slot = 0;
}

void cursor_prev(BTreeCursor* cur) {
    if (!cur.is_open || cur.eof || cur.page_id < 0) {
        cur.eof = true;
        return;
    }
    cur.slot--;
    if (cur.slot >= 0) return;
    int pp = g_bt.pages[cur.page_id].prev_leaf;
    while (pp >= 0 && g_bt.pages[pp].num_keys == 0) {
        pp = g_bt.pages[pp].prev_leaf;
    }
    if (pp < 0) {
        cur.page_id = -1;
        cur.slot = 0;
        cur.eof = true;
        return;
    }
    cur.page_id = pp;
    cur.slot = cast(int)g_bt.pages[pp].num_keys - 1;
}

bool cursor_seek_rowid(BTreeCursor* cur, long rowid, bool exact_only) {
    if (!cur.is_open || cur.tree_id < 0) {
        cur.eof = true;
        return false;
    }
    BTreeCell probe;
    probe.rowid = rowid;
    probe.rec.off = 0;
    probe.rec.len = 0;
    int pid = find_leaf(cast(uint)cur.tree_id, &probe);
    if (pid < 0) {
        cur.eof = true;
        return false;
    }
    BTreePage* p = &g_bt.pages[pid];
    uint lo = 0;
    uint hi = p.num_keys;
    while (lo < hi) {
        uint mid = (lo + hi) >> 1;
        if (p.cells[mid].rowid < rowid) lo = mid + 1;
        else hi = mid;
    }
    if (lo < p.num_keys) {
        cur.page_id = pid;
        cur.slot = cast(int)lo;
        cur.eof = false;
        if (exact_only) return p.cells[lo].rowid == rowid;
        return true;
    }
    int np = p.next_leaf;
    while (np >= 0 && g_bt.pages[np].num_keys == 0) np = g_bt.pages[np].next_leaf;
    if (np < 0) {
        cur.page_id = -1;
        cur.slot = 0;
        cur.eof = true;
        return false;
    }
    cur.page_id = np;
    cur.slot = 0;
    cur.eof = false;
    if (exact_only) return g_bt.pages[np].cells[0].rowid == rowid;
    return true;
}

// SeekGE / SeekGT on Index B-Tree using composite key prefix keys[0..num_keys-1]
bool cursor_seek_index(BTreeCursor* cur, const(Mem)* keys, uint num_keys, bool strict_gt) {
    if (!cur.is_open || cur.tree_id < 0) {
        cur.eof = true;
        return false;
    }
    int pid = g_bt.trees[cur.tree_id].root;
    while (pid >= 0 && !g_bt.pages[pid].is_leaf) {
        BTreePage* p = &g_bt.pages[pid];
        uint lo = 0;
        uint hi = p.num_keys;
        while (lo < hi) {
            uint mid = (lo + hi) >> 1;
            int cmp = cmp_index_cell_vs_probe(&p.cells[mid], keys, num_keys, 0, false);
            bool go_left = strict_gt ? (cmp > 0) : (cmp >= 0);
            if (go_left) hi = mid;
            else lo = mid + 1;
        }
        pid = p.children[lo];
    }
    if (pid < 0) {
        cur.eof = true;
        return false;
    }
    BTreePage* leaf = &g_bt.pages[pid];
    uint lo = 0;
    uint hi = leaf.num_keys;
    while (lo < hi) {
        uint mid = (lo + hi) >> 1;
        int cmp = cmp_index_cell_vs_probe(&leaf.cells[mid], keys, num_keys, 0, false);
        bool ge_or_gt = strict_gt ? (cmp > 0) : (cmp >= 0);
        if (ge_or_gt) hi = mid;
        else lo = mid + 1;
    }
    if (lo < leaf.num_keys) {
        cur.page_id = pid;
        cur.slot = cast(int)lo;
        cur.eof = false;
        return true;
    }
    int np = leaf.next_leaf;
    while (np >= 0 && g_bt.pages[np].num_keys == 0) np = g_bt.pages[np].next_leaf;
    if (np < 0) {
        cur.page_id = -1;
        cur.slot = 0;
        cur.eof = true;
        return false;
    }
    cur.page_id = np;
    cur.slot = 0;
    cur.eof = false;
    return true;
}

int cursor_cmp_index(const(BTreeCursor)* cur, const(Mem)* keys, uint num_keys) {
    if (!cur.is_open || cur.eof || cur.page_id < 0) return 1;
    const(BTreeCell)* cell = &g_bt.pages[cur.page_id].cells[cur.slot];
    return cmp_index_cell_vs_probe(cell, keys, num_keys, 0, false);
}

long cursor_rowid(const(BTreeCursor)* cur) {
    if (!cur.is_open || cur.eof || cur.page_id < 0) return 0;
    return g_bt.pages[cur.page_id].cells[cur.slot].rowid;
}

Mem cursor_column(const(BTreeCursor)* cur, uint col_idx) {
    if (!cur.is_open || cur.eof || cur.page_id < 0) return mem_null();
    return decode_record_col(g_bt.pages[cur.page_id].cells[cur.slot].rec, col_idx);
}
