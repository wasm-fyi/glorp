#include "sparse_graph.h"
#include "glorp_shim.h"
#include <stdlib.h>
#include <string.h>

typedef struct {
    int32_t *row;
    int32_t *col;
    int32_t len;
    int32_t cap;
} TripletBuilder;

static void tb_init(TripletBuilder *tb, int32_t cap) {
    tb->len = 0;
    tb->cap = cap > 64 ? cap : 64;
    tb->row = (int32_t *)malloc((size_t)tb->cap * sizeof(int32_t));
    tb->col = (int32_t *)malloc((size_t)tb->cap * sizeof(int32_t));
}

static void tb_free(TripletBuilder *tb) {
    free(tb->row);
    free(tb->col);
    tb->row = NULL;
    tb->col = NULL;
    tb->len = tb->cap = 0;
}

static void tb_push_undirected(TripletBuilder *tb, int32_t u, int32_t v) {
    if (u == v) return;
    if (tb->len + 2 > tb->cap) {
        int32_t ncap = tb->cap * 2;
        tb->row = (int32_t *)realloc(tb->row, (size_t)ncap * sizeof(int32_t));
        tb->col = (int32_t *)realloc(tb->col, (size_t)ncap * sizeof(int32_t));
        tb->cap = ncap;
    }
    tb->row[tb->len] = u;
    tb->col[tb->len] = v;
    tb->len++;
    tb->row[tb->len] = v;
    tb->col[tb->len] = u;
    tb->len++;
}

static void insertion_sort_i32(int32_t *a, int32_t n) {
    for (int32_t i = 1; i < n; i++) {
        int32_t key = a[i];
        int32_t j = i - 1;
        while (j >= 0 && a[j] > key) {
            a[j + 1] = a[j];
            j--;
        }
        a[j + 1] = key;
    }
}

static void sort_i32(int32_t *a, int32_t n) {
    if (n <= 24) {
        insertion_sort_i32(a, n);
        return;
    }
    /* Iterative heapsort for deterministic O(n log n) with O(1) stack */
    for (int32_t start = n / 2 - 1; start >= 0; start--) {
        int32_t root = start;
        while (root * 2 + 1 < n) {
            int32_t child = root * 2 + 1;
            if (child + 1 < n && a[child] < a[child + 1]) child++;
            if (a[root] < a[child]) {
                int32_t t = a[root]; a[root] = a[child]; a[child] = t;
                root = child;
            } else break;
        }
    }
    for (int32_t end = n - 1; end > 0; end--) {
        int32_t t = a[0]; a[0] = a[end]; a[end] = t;
        int32_t root = 0;
        while (root * 2 + 1 < end) {
            int32_t child = root * 2 + 1;
            if (child + 1 < end && a[child] < a[child + 1]) child++;
            if (a[root] < a[child]) {
                int32_t tmp = a[root]; a[root] = a[child]; a[child] = tmp;
                root = child;
            } else break;
        }
    }
}

/* Convert triplet list to deduplicated, sorted symmetric CSC (no diagonal). */
static SparseCSC tb_to_csc(int32_t n, const TripletBuilder *tb) {
    SparseCSC A;
    A.n = n;
    int32_t *counts = (int32_t *)calloc((size_t)n, sizeof(int32_t));
    for (int32_t k = 0; k < tb->len; k++) {
        int32_t r = tb->row[k];
        int32_t c = tb->col[k];
        if (r >= 0 && r < n && c >= 0 && c < n && r != c) {
            counts[c]++;
        }
    }

    int32_t *Ap_raw = (int32_t *)malloc((size_t)(n + 1) * sizeof(int32_t));
    Ap_raw[0] = 0;
    for (int32_t j = 0; j < n; j++) {
        Ap_raw[j + 1] = Ap_raw[j] + counts[j];
        counts[j] = Ap_raw[j];
    }

    int32_t total_raw = Ap_raw[n];
    int32_t *Ai_raw = (int32_t *)malloc((size_t)(total_raw > 0 ? total_raw : 1) * sizeof(int32_t));
    for (int32_t k = 0; k < tb->len; k++) {
        int32_t r = tb->row[k];
        int32_t c = tb->col[k];
        if (r >= 0 && r < n && c >= 0 && c < n && r != c) {
            Ai_raw[counts[c]++] = r;
        }
    }
    free(counts);

    /* Deduplicate and sort each column in-place */
    A.Ap = (int32_t *)malloc((size_t)(n + 1) * sizeof(int32_t));
    int32_t write_pos = 0;
    A.Ap[0] = 0;
    for (int32_t j = 0; j < n; j++) {
        int32_t start = Ap_raw[j];
        int32_t len = Ap_raw[j + 1] - start;
        if (len > 1) {
            sort_i32(Ai_raw + start, len);
        }
        int32_t prev = -1;
        for (int32_t p = start; p < start + len; p++) {
            int32_t r = Ai_raw[p];
            if (r != prev) {
                Ai_raw[write_pos++] = r;
                prev = r;
            }
        }
        A.Ap[j + 1] = write_pos;
    }

    free(Ap_raw);
    A.nnz = write_pos;
    A.Ai = (int32_t *)malloc((size_t)(write_pos > 0 ? write_pos : 1) * sizeof(int32_t));
    if (write_pos > 0) {
        memcpy(A.Ai, Ai_raw, (size_t)write_pos * sizeof(int32_t));
    }
    free(Ai_raw);
    return A;
}

void sparse_csc_free(SparseCSC *A) {
    if (!A) return;
    free(A->Ap);
    free(A->Ai);
    A->Ap = NULL;
    A->Ai = NULL;
    A->n = 0;
    A->nnz = 0;
}

SparseCSC sparse_symmetrize_pattern(const SparseCSC *A) {
    int32_t n = A->n;
    TripletBuilder tb;
    tb_init(&tb, A->nnz * 2 + 16);
    for (int32_t j = 0; j < n; j++) {
        for (int32_t p = A->Ap[j]; p < A->Ap[j + 1]; p++) {
            int32_t i = A->Ai[p];
            if (i != j) {
                tb_push_undirected(&tb, i, j);
            }
        }
    }
    SparseCSC S = tb_to_csc(n, &tb);
    tb_free(&tb);
    return S;
}

SparseCSC sparse_permute_symmetric(const SparseCSC *A, const int32_t *Pinv) {
    int32_t n = A->n;
    SparseCSC B;
    B.n = n;
    B.nnz = A->nnz;
    B.Ap = (int32_t *)malloc((size_t)(n + 1) * sizeof(int32_t));
    B.Ai = (int32_t *)malloc((size_t)(A->nnz > 0 ? A->nnz : 1) * sizeof(int32_t));
    int32_t *counts = (int32_t *)calloc((size_t)n, sizeof(int32_t));

    for (int32_t old_j = 0; old_j < n; old_j++) {
        int32_t new_j = Pinv[old_j];
        counts[new_j] = A->Ap[old_j + 1] - A->Ap[old_j];
    }
    B.Ap[0] = 0;
    for (int32_t j = 0; j < n; j++) {
        B.Ap[j + 1] = B.Ap[j] + counts[j];
    }
    for (int32_t old_j = 0; old_j < n; old_j++) {
        int32_t new_j = Pinv[old_j];
        int32_t dst = B.Ap[new_j];
        int32_t cnt = 0;
        for (int32_t p = A->Ap[old_j]; p < A->Ap[old_j + 1]; p++) {
            B.Ai[dst + cnt] = Pinv[A->Ai[p]];
            cnt++;
        }
        if (cnt > 1) {
            sort_i32(B.Ai + dst, cnt);
        }
    }
    free(counts);
    return B;
}

SparseCSC sparse_gen_fem2d_9pt(int32_t nx, int32_t ny, uint64_t seed) {
    int32_t n = nx * ny;
    TripletBuilder tb;
    tb_init(&tb, n * 10);
    for (int32_t y = 0; y < ny; y++) {
        for (int32_t x = 0; x < nx; x++) {
            int32_t u = y * nx + x;
            if (x + 1 < nx) tb_push_undirected(&tb, u, u + 1);
            if (y + 1 < ny) tb_push_undirected(&tb, u, u + nx);
            if (x + 1 < nx && y + 1 < ny) tb_push_undirected(&tb, u, u + nx + 1);
            if (x > 0 && y + 1 < ny) tb_push_undirected(&tb, u, u + nx - 1);
        }
    }
    /* Add deterministic multi-scale boundary / defect cross-couplings */
    uint64_t rng = seed;
    for (int32_t k = 0; k < nx * 2; k++) {
        int32_t u = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)n);
        int32_t dx = (int32_t)(glorp_splitmix64(&rng) % 7u) - 3;
        int32_t dy = (int32_t)(glorp_splitmix64(&rng) % 7u) - 3;
        int32_t x = (u % nx) + dx;
        int32_t y = (u / nx) + dy;
        if (x >= 0 && x < nx && y >= 0 && y < ny) {
            tb_push_undirected(&tb, u, y * nx + x);
        }
    }
    SparseCSC A = tb_to_csc(n, &tb);
    tb_free(&tb);
    return A;
}

SparseCSC sparse_gen_mesh3d(int32_t nx, int32_t ny, int32_t nz) {
    int32_t n = nx * ny * nz;
    TripletBuilder tb;
    tb_init(&tb, n * 12);
    for (int32_t z = 0; z < nz; z++) {
        for (int32_t y = 0; y < ny; y++) {
            for (int32_t x = 0; x < nx; x++) {
                int32_t u = (z * ny + y) * nx + x;
                if (x + 1 < nx) tb_push_undirected(&tb, u, u + 1);
                if (y + 1 < ny) tb_push_undirected(&tb, u, u + nx);
                if (z + 1 < nz) tb_push_undirected(&tb, u, u + nx * ny);
                /* Add hex face diagonals on alternating cells to create rich cliques */
                if (((x + y + z) & 1) == 0) {
                    if (x + 1 < nx && y + 1 < ny) tb_push_undirected(&tb, u, u + nx + 1);
                    if (y + 1 < ny && z + 1 < nz) tb_push_undirected(&tb, u, u + nx * ny + nx);
                }
            }
        }
    }
    SparseCSC A = tb_to_csc(n, &tb);
    tb_free(&tb);
    return A;
}

SparseCSC sparse_gen_power_grid(int32_t grid_n, int32_t n_hubs, uint64_t seed) {
    int32_t base = grid_n * grid_n;
    int32_t n = base + n_hubs;
    TripletBuilder tb;
    tb_init(&tb, n * 14);
    /* Regional 2D transmission mesh with occasional missing lines */
    uint64_t rng = seed;
    for (int32_t y = 0; y < grid_n; y++) {
        for (int32_t x = 0; x < grid_n; x++) {
            int32_t u = y * grid_n + x;
            if (x + 1 < grid_n) tb_push_undirected(&tb, u, u + 1);
            if (y + 1 < grid_n) tb_push_undirected(&tb, u, u + grid_n);
            if (x + 2 < grid_n && (glorp_splitmix64(&rng) & 7u) == 0u) {
                tb_push_undirected(&tb, u, u + 2);
            }
            if (y + 2 < grid_n && (glorp_splitmix64(&rng) & 7u) == 0u) {
                tb_push_undirected(&tb, u, u + 2 * grid_n);
            }
        }
    }
    /* High-voltage long-distance feeder lines */
    for (int32_t k = 0; k < grid_n * 3; k++) {
        int32_t u = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)base);
        int32_t v = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)base);
        tb_push_undirected(&tb, u, v);
    }
    /* Dense substation busbars (triggers AMD dense-row detection & delayed elimination) */
    for (int32_t h = 0; h < n_hubs; h++) {
        int32_t hub = base + h;
        int32_t stride = (h < 2) ? 3 : 9;
        for (int32_t v = h; v < base; v += stride) {
            tb_push_undirected(&tb, hub, v);
        }
        for (int32_t h2 = h + 1; h2 < n_hubs; h2++) {
            tb_push_undirected(&tb, hub, base + h2);
        }
    }
    SparseCSC A = tb_to_csc(n, &tb);
    tb_free(&tb);
    return A;
}

SparseCSC sparse_gen_block_fem_arrow(int32_t n_blocks, int32_t block_dof, int32_t n_border, uint64_t seed) {
    int32_t n_fem = n_blocks * block_dof;
    int32_t n = n_fem + n_border;
    TripletBuilder tb;
    tb_init(&tb, n * (block_dof * 3 + 4));

    /* Each block is a clique of block_dof indistinguishable DOFs (tests mass supervariable merging) */
    int32_t side = 1;
    while (side * side < n_blocks) side++;

    for (int32_t b = 0; b < n_blocks; b++) {
        int32_t off_b = b * block_dof;
        for (int32_t d1 = 0; d1 < block_dof; d1++) {
            for (int32_t d2 = d1 + 1; d2 < block_dof; d2++) {
                tb_push_undirected(&tb, off_b + d1, off_b + d2);
            }
        }
        /* Couple block b to its 2D neighbor blocks identically across all DOFs */
        int32_t bx = b % side;
        int32_t by = b / side;
        int32_t neighbors[3];
        int32_t nc = 0;
        if (bx + 1 < side && b + 1 < n_blocks) neighbors[nc++] = b + 1;
        if (by + 1 < side && b + side < n_blocks) neighbors[nc++] = b + side;
        if (bx + 1 < side && by + 1 < side && b + side + 1 < n_blocks) neighbors[nc++] = b + side + 1;
        for (int32_t ni = 0; ni < nc; ni++) {
            int32_t off_nb = neighbors[ni] * block_dof;
            for (int32_t d1 = 0; d1 < block_dof; d1++) {
                for (int32_t d2 = 0; d2 < block_dof; d2++) {
                    tb_push_undirected(&tb, off_b + d1, off_nb + d2);
                }
            }
        }
    }

    /* Lagrange multiplier / global constraint arrow border coupled to selected blocks */
    uint64_t rng = seed;
    for (int32_t c = 0; c < n_border; c++) {
        int32_t row = n_fem + c;
        for (int32_t k = 0; k < 18; k++) {
            int32_t b = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)n_blocks);
            int32_t off_b = b * block_dof;
            for (int32_t d = 0; d < block_dof; d++) {
                tb_push_undirected(&tb, row, off_b + d);
            }
        }
        if (c + 1 < n_border) {
            tb_push_undirected(&tb, row, row + 1);
        }
    }

    SparseCSC A = tb_to_csc(n, &tb);
    tb_free(&tb);
    return A;
}
