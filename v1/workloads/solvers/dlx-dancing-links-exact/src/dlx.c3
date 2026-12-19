module dlx;

const uint MAX_COLS = 512;
const uint MAX_NODES = 32768;
const uint MAX_DEPTH = 256;

struct DlxSolver {
    uint[MAX_NODES] left;
    uint[MAX_NODES] right;
    uint[MAX_NODES] up;
    uint[MAX_NODES] down;
    uint[MAX_NODES] col;
    uint[MAX_NODES] row_id;
    uint[MAX_COLS] col_size;
    bool[MAX_COLS] is_primary;

    uint num_cols;
    uint num_primary;
    uint node_count;

    uint[MAX_DEPTH] sol_rows;
    ulong solutions;
    ulong updates;
    ulong sol_hash;
}

fn void init(DlxSolver* d, uint num_primary, uint num_secondary) {
    uint total = num_primary + num_secondary;
    d.num_primary = num_primary;
    d.num_cols = total;
    d.node_count = total + 1;
    d.solutions = 0;
    d.updates = 0;
    d.sol_hash = 14695981039346656037;

    // Root header at index 0 links only primary columns horizontally
    d.left[0] = num_primary;
    d.right[0] = (num_primary > 0) ? 1 : 0;
    d.up[0] = 0;
    d.down[0] = 0;
    d.col[0] = 0;
    d.row_id[0] = 0;

    for (uint c = 1; c <= num_primary; c++) {
        d.left[c] = c - 1;
        d.right[c] = (c == num_primary) ? 0 : c + 1;
        d.up[c] = c;
        d.down[c] = c;
        d.col[c] = c;
        d.row_id[c] = 0;
        d.col_size[c] = 0;
        d.is_primary[c] = true;
    }

    // Secondary columns are self-linked horizontally so they are never selected by MRV,
    // yet can still be covered/uncovered when a row touches them.
    for (uint c = num_primary + 1; c <= total; c++) {
        d.left[c] = c;
        d.right[c] = c;
        d.up[c] = c;
        d.down[c] = c;
        d.col[c] = c;
        d.row_id[c] = 0;
        d.col_size[c] = 0;
        d.is_primary[c] = false;
    }
}

fn void add_row(DlxSolver* d, uint row_id, uint* cols, uint len) {
    if (len == 0) return;
    uint first = d.node_count;
    for (uint k = 0; k < len; k++) {
        uint c = cols[k] + 1; // 1-based column header index
        uint idx = d.node_count++;
        d.col[idx] = c;
        d.row_id[idx] = row_id;

        // Vertical link at bottom of column c
        uint u = d.up[c];
        d.up[idx] = u;
        d.down[idx] = c;
        d.down[u] = idx;
        d.up[c] = idx;
        d.col_size[c]++;

        // Horizontal circular link
        if (k == 0) {
            d.left[idx] = idx;
            d.right[idx] = idx;
        } else {
            uint prev = idx - 1;
            d.left[idx] = prev;
            d.right[idx] = first;
            d.right[prev] = idx;
            d.left[first] = idx;
        }
    }
}

fn void cover(DlxSolver* d, uint c) @inline {
    d.right[d.left[c]] = d.right[c];
    d.left[d.right[c]] = d.left[c];
    d.updates++;

    for (uint i = d.down[c]; i != c; i = d.down[i]) {
        for (uint j = d.right[i]; j != i; j = d.right[j]) {
            d.down[d.up[j]] = d.down[j];
            d.up[d.down[j]] = d.up[j];
            d.col_size[d.col[j]]--;
            d.updates++;
        }
    }
}

fn void uncover(DlxSolver* d, uint c) @inline {
    for (uint i = d.up[c]; i != c; i = d.up[i]) {
        for (uint j = d.left[i]; j != i; j = d.left[j]) {
            d.col_size[d.col[j]]++;
            d.down[d.up[j]] = j;
            d.up[d.down[j]] = j;
        }
    }
    d.right[d.left[c]] = c;
    d.left[d.right[c]] = c;
}

fn void search(DlxSolver* d, uint depth, ulong max_solutions) {
    if (max_solutions != 0 && d.solutions >= max_solutions) return;

    uint first_col = d.right[0];
    if (first_col == 0) {
        d.solutions++;
        // Mix first 16 solutions + every 64th solution into sol_hash
        if (d.solutions <= 16 || (d.solutions & 63) == 0) {
            ulong h = d.sol_hash ^ d.solutions;
            h *= 1099511628211;
            for (uint k = 0; k < depth; k++) {
                h ^= (ulong)d.sol_rows[k];
                h *= 1099511628211;
            }
            d.sol_hash = h;
        }
        return;
    }

    // MRV: choose primary column with minimum remaining rows
    uint best_c = first_col;
    uint min_sz = d.col_size[first_col];
    for (uint c = d.right[first_col]; c != 0; c = d.right[c]) {
        uint csz = d.col_size[c];
        if (csz < min_sz) {
            min_sz = csz;
            best_c = c;
            if (min_sz == 0) break;
        }
    }
    if (min_sz == 0) return;

    cover(d, best_c);
    for (uint r = d.down[best_c]; r != best_c; r = d.down[r]) {
        d.sol_rows[depth] = d.row_id[r];
        for (uint j = d.right[r]; j != r; j = d.right[j]) {
            cover(d, d.col[j]);
        }
        search(d, depth + 1, max_solutions);
        for (uint j = d.left[r]; j != r; j = d.left[j]) {
            uncover(d, d.col[j]);
        }
        if (max_solutions != 0 && d.solutions >= max_solutions) break;
    }
    uncover(d, best_c);
}
