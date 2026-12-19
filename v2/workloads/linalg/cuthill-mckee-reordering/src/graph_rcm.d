module graph_rcm;

@nogc nothrow:

enum int MAX_N = 512;
enum int MAX_NNZ = 5120;

struct CsrGraphMatrix {
    int n;
    int nnz;
    int[MAX_N + 1] row_ptr;
    int[MAX_NNZ] col_idx;
    double[MAX_NNZ] val;
    int[MAX_N] degree;
}

struct BandwidthMetrics {
    int bandwidth;
    long profile;
}

struct RcmWorkspace {
    int[MAX_N] queue;
    int[MAX_N] level;
    int[MAX_N] visited;
    int[MAX_N] nbr_buf;
    int[MAX_N] scramble;
    int[MAX_N] inv_scramble;
}

BandwidthMetrics computeBandwidthMetrics(const(CsrGraphMatrix)* g) {
    BandwidthMetrics m;
    m.bandwidth = 0;
    m.profile = 0;
    for (int i = 0; i < g.n; ++i) {
        int min_col = i;
        for (int k = g.row_ptr[i]; k < g.row_ptr[i + 1]; ++k) {
            int j = g.col_idx[k];
            int d = (i >= j) ? (i - j) : (j - i);
            if (d > m.bandwidth) m.bandwidth = d;
            if (j < min_col) min_col = j;
        }
        m.profile += cast(long)(i - min_col);
    }
    return m;
}

/// Builds a scrambled symmetric SPD FEM/truss graph (gx * gy <= MAX_N).
void buildScrambledMesh(CsrGraphMatrix* g, RcmWorkspace* ws, double* rhs, int gx, int gy, ulong seed) {
    const int n = gx * gy;
    g.n = n;

    // Deterministic Fisher-Yates scramble permutation: perm_map[grid_id] = scrambled_id
    for (int i = 0; i < n; ++i) {
        ws.scramble[i] = i;
    }
    ulong rng = seed;
    for (int i = n - 1; i > 0; --i) {
        rng += 0x9E3779B97F4A7C15UL;
        ulong z = (rng ^ (rng >> 30)) * 0xBF58476D1CE4E5B9UL;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
        z ^= z >> 31;
        int j = cast(int)(z % cast(ulong)(i + 1));
        int tmp = ws.scramble[i];
        ws.scramble[i] = ws.scramble[j];
        ws.scramble[j] = tmp;
    }
    for (int i = 0; i < n; ++i) {
        ws.inv_scramble[ws.scramble[i]] = i;
    }

    int pos = 0;
    for (int s_row = 0; s_row < n; ++s_row) {
        g.row_ptr[s_row] = pos;
        int orig = ws.inv_scramble[s_row];
        int x = orig % gx;
        int y = orig / gx;

        int[9] cols = void;
        double[9] vals = void;
        int cnt = 0;

        for (int dy = -1; dy <= 1; ++dy) {
            int ny = y + dy;
            if (ny < 0 || ny >= gy) continue;
            for (int dx = -1; dx <= 1; ++dx) {
                int nx = x + dx;
                if (nx < 0 || nx >= gx) continue;
                // 7-point triangulated mesh stencil (omit one diagonal pair for anisotropic mesh)
                if ((dx == -1 && dy == 1) || (dx == 1 && dy == -1)) continue;

                int nbr_orig = ny * gx + nx;
                int s_col = ws.scramble[nbr_orig];
                cols[cnt] = s_col;
                if (dx == 0 && dy == 0) {
                    vals[cnt] = 6.5 + 0.1 * cast(double)((x + y) & 3);
                } else if (dx != 0 && dy != 0) {
                    vals[cnt] = -0.45;
                } else {
                    vals[cnt] = -0.95;
                }
                ++cnt;
            }
        }

        // Sort columns ascending within CSR row
        for (int a = 1; a < cnt; ++a) {
            int kc = cols[a];
            double kv = vals[a];
            int b = a - 1;
            while (b >= 0 && cols[b] > kc) {
                cols[b + 1] = cols[b];
                vals[b + 1] = vals[b];
                --b;
            }
            cols[b + 1] = kc;
            vals[b + 1] = kv;
        }

        for (int a = 0; a < cnt; ++a) {
            g.col_idx[pos] = cols[a];
            g.val[pos] = vals[a];
            ++pos;
        }
        g.degree[s_row] = cnt - 1; // off-diagonal adjacency degree
        rhs[s_row] = 1.0 + 0.05 * cast(double)(x - y) + 0.25 * cast(double)((orig & 7) - 3);
    }
    g.row_ptr[n] = pos;
    g.nnz = pos;
}

/// BFS returning max level depth and writing deepest minimum-degree vertex into *deepest_min_deg.
int bfsLevelStructure(const(CsrGraphMatrix)* g, int root, RcmWorkspace* ws, int* deepest_min_deg) {
    const int n = g.n;
    for (int i = 0; i < n; ++i) ws.level[i] = -1;

    int head = 0;
    int tail = 0;
    ws.queue[tail++] = root;
    ws.level[root] = 0;

    int max_lvl = 0;
    while (head < tail) {
        int u = ws.queue[head++];
        int lu = ws.level[u];
        if (lu > max_lvl) max_lvl = lu;
        for (int k = g.row_ptr[u]; k < g.row_ptr[u + 1]; ++k) {
            int v = g.col_idx[k];
            if (ws.level[v] < 0) {
                ws.level[v] = lu + 1;
                ws.queue[tail++] = v;
            }
        }
    }

    int best_v = root;
    int best_deg = 0x7FFFFFFF;
    for (int i = 0; i < tail; ++i) {
        int v = ws.queue[i];
        if (ws.level[v] == max_lvl && g.degree[v] < best_deg) {
            best_deg = g.degree[v];
            best_v = v;
        }
    }
    *deepest_min_deg = best_v;
    return max_lvl;
}

/// George-Liu pseudo-peripheral starting node finder.
int findPseudoPeripheral(const(CsrGraphMatrix)* g, int seed, RcmWorkspace* ws) {
    int cur = seed;
    int next_cand = seed;
    int cur_ecc = bfsLevelStructure(g, cur, ws, &next_cand);

    for (int iter = 0; iter < 12; ++iter) {
        int dummy = next_cand;
        int next_ecc = bfsLevelStructure(g, next_cand, ws, &dummy);
        if (next_ecc > cur_ecc) {
            cur = next_cand;
            cur_ecc = next_ecc;
            next_cand = dummy;
        } else {
            break;
        }
    }
    return cur;
}

/// Computes Reverse Cuthill-McKee permutation: perm[new_idx] = old_idx, inv_perm[old_idx] = new_idx.
void computeRcmPermutation(const(CsrGraphMatrix)* g, RcmWorkspace* ws, int* perm, int* inv_perm) {
    const int n = g.n;
    for (int i = 0; i < n; ++i) ws.visited[i] = 0;

    int out_cnt = 0;

    while (out_cnt < n) {
        // Pick lowest-degree unvisited node as component seed
        int seed = -1;
        int min_deg = 0x7FFFFFFF;
        for (int i = 0; i < n; ++i) {
            if (!ws.visited[i] && g.degree[i] < min_deg) {
                min_deg = g.degree[i];
                seed = i;
            }
        }
        if (seed < 0) break;

        int start_node = findPseudoPeripheral(g, seed, ws);
        int comp_start = out_cnt;
        int head = 0;
        int tail = 0;

        ws.visited[start_node] = 1;
        ws.queue[tail++] = start_node;
        perm[out_cnt++] = start_node;

        while (head < tail) {
            int u = ws.queue[head++];
            int nbr_cnt = 0;
            for (int k = g.row_ptr[u]; k < g.row_ptr[u + 1]; ++k) {
                int v = g.col_idx[k];
                if (!ws.visited[v]) {
                    ws.visited[v] = 1;
                    ws.nbr_buf[nbr_cnt++] = v;
                }
            }

            // Sort unvisited neighbors by ascending degree (tie-break by vertex id)
            for (int a = 1; a < nbr_cnt; ++a) {
                int kv = ws.nbr_buf[a];
                int kd = g.degree[kv];
                int b = a - 1;
                while (b >= 0) {
                    int bv = ws.nbr_buf[b];
                    int bd = g.degree[bv];
                    if (bd > kd || (bd == kd && bv > kv)) {
                        ws.nbr_buf[b + 1] = bv;
                        --b;
                    } else {
                        break;
                    }
                }
                ws.nbr_buf[b + 1] = kv;
            }

            for (int a = 0; a < nbr_cnt; ++a) {
                int v = ws.nbr_buf[a];
                ws.queue[tail++] = v;
                perm[out_cnt++] = v;
            }
        }

        // Reverse component order for Reverse Cuthill-McKee
        int lo = comp_start;
        int hi = out_cnt - 1;
        while (lo < hi) {
            int tmp = perm[lo];
            perm[lo] = perm[hi];
            perm[hi] = tmp;
            ++lo;
            --hi;
        }
    }

    for (int i = 0; i < n; ++i) {
        inv_perm[perm[i]] = i;
    }
}

/// Permutes CSR matrix A_dst = P * A_src * P^T and RHS b_dst = P * b_src.
void permuteCsrMatrix(const(CsrGraphMatrix)* src, const(int)* perm, const(int)* inv_perm,
                      const(double)* b_src, CsrGraphMatrix* dst, double* b_dst) {
    const int n = src.n;
    dst.n = n;
    dst.nnz = src.nnz;

    int pos = 0;
    for (int new_i = 0; new_i < n; ++new_i) {
        int old_i = perm[new_i];
        b_dst[new_i] = b_src[old_i];
        dst.row_ptr[new_i] = pos;

        int start = src.row_ptr[old_i];
        int end = src.row_ptr[old_i + 1];
        int cnt = end - start;

        for (int k = 0; k < cnt; ++k) {
            dst.col_idx[pos + k] = inv_perm[src.col_idx[start + k]];
            dst.val[pos + k] = src.val[start + k];
        }

        // Sort permuted columns ascending
        for (int a = 1; a < cnt; ++a) {
            int kc = dst.col_idx[pos + a];
            double kv = dst.val[pos + a];
            int b = a - 1;
            while (b >= 0 && dst.col_idx[pos + b] > kc) {
                dst.col_idx[pos + b + 1] = dst.col_idx[pos + b];
                dst.val[pos + b + 1] = dst.val[pos + b];
                --b;
            }
            dst.col_idx[pos + b + 1] = kc;
            dst.val[pos + b + 1] = kv;
        }
        dst.degree[new_i] = cnt - 1;
        pos += cnt;
    }
    dst.row_ptr[n] = pos;
}
