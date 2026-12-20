#include "symbolic_chol.h"
#include <stdlib.h>
#include <string.h>

/*
 * Liu's O(nnz * alpha(n)) elimination tree algorithm with path compression.
 * Uses only the upper triangle (row i < col j) of symmetric pattern A.
 */
static void compute_etree(const SparseCSC *A, int32_t *parent) {
    int32_t n = A->n;
    int32_t *ancestor = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    for (int32_t j = 0; j < n; j++) {
        parent[j] = -1;
        ancestor[j] = -1;
        for (int32_t p = A->Ap[j]; p < A->Ap[j + 1]; p++) {
            int32_t i = A->Ai[p];
            if (i >= j) continue; /* only strictly upper triangle */
            int32_t next;
            for (; i != -1 && i < j; i = next) {
                next = ancestor[i];
                ancestor[i] = j; /* path compression */
                if (next == -1) {
                    parent[i] = j;
                }
            }
        }
    }
    free(ancestor);
}

/* Iterative postorder of elimination tree */
static void compute_etree_postorder(int32_t n, const int32_t *parent, int32_t *post) {
    int32_t *head  = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *next  = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *stack = (int32_t *)malloc((size_t)n * sizeof(int32_t));

    for (int32_t i = 0; i < n; i++) {
        head[i] = -1;
        next[i] = -1;
    }
    for (int32_t j = n - 1; j >= 0; j--) {
        int32_t p = parent[j];
        if (p != -1) {
            next[j] = head[p];
            head[p] = j;
        }
    }

    int32_t k = 0;
    for (int32_t j = 0; j < n; j++) {
        if (parent[j] != -1) continue;
        int32_t top = 0;
        stack[top++] = j;
        while (top > 0) {
            int32_t u = stack[top - 1];
            int32_t c = head[u];
            if (c != -1) {
                head[u] = next[c];
                stack[top++] = c;
            } else {
                top--;
                post[k++] = u;
            }
        }
    }

    free(stack);
    free(next);
    free(head);
}

/*
 * Gilbert-Ng-Peyton exact Cholesky column counts using least common ancestors
 * on the postordered elimination tree.
 */
static int32_t lca_leaf(
    int32_t i,
    int32_t j,
    const int32_t *first,
    int32_t *maxfirst,
    int32_t *prevleaf,
    int32_t *ancestor,
    int32_t *jleaf
) {
    *jleaf = 0;
    if (i <= j || first[j] <= maxfirst[i]) return -1;
    maxfirst[i] = first[j];
    int32_t jprev = prevleaf[i];
    prevleaf[i] = j;
    *jleaf = (jprev == -1) ? 1 : 2;
    if (*jleaf == 1) return i;
    int32_t q = jprev;
    while (q != ancestor[q]) {
        q = ancestor[q];
    }
    for (int32_t s = jprev; s != q;) {
        int32_t sparent = ancestor[s];
        ancestor[s] = q;
        s = sparent;
    }
    return q;
}

static void compute_colcounts(
    const SparseCSC *A,
    const int32_t *parent,
    const int32_t *post,
    int32_t *colcount
) {
    int32_t n = A->n;
    int32_t *delta    = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *first    = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *maxfirst = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *prevleaf = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *ancestor = (int32_t *)malloc((size_t)n * sizeof(int32_t));

    for (int32_t i = 0; i < n; i++) {
        first[i] = -1;
        maxfirst[i] = -1;
        prevleaf[i] = -1;
        ancestor[i] = i;
        delta[i] = 0;
    }

    for (int32_t k = 0; k < n; k++) {
        int32_t j = post[k];
        delta[j] = (first[j] == -1) ? 1 : 0; /* 1 if j is a leaf in etree */
        for (; j != -1 && first[j] == -1; j = parent[j]) {
            first[j] = k;
        }
    }

    for (int32_t k = 0; k < n; k++) {
        int32_t j = post[k];
        if (parent[j] != -1) {
            delta[parent[j]]--; /* j is not a root */
        }
        for (int32_t p = A->Ap[j]; p < A->Ap[j + 1]; p++) {
            int32_t i = A->Ai[p];
            if (i <= j) continue; /* strictly lower triangle of A */
            int32_t jleaf = 0;
            int32_t q = lca_leaf(i, j, first, maxfirst, prevleaf, ancestor, &jleaf);
            if (jleaf >= 1) delta[j]++;
            if (jleaf == 2) delta[q]--;
        }
        if (parent[j] != -1) {
            ancestor[j] = parent[j];
        }
    }

    for (int32_t j = 0; j < n; j++) {
        colcount[j] = delta[j];
    }
    for (int32_t j = 0; j < n; j++) {
        if (parent[j] != -1) {
            colcount[parent[j]] += colcount[j];
        }
    }

    free(ancestor);
    free(prevleaf);
    free(maxfirst);
    free(first);
    free(delta);
}

static void sort_col_i32(int32_t *a, int32_t n) {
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

uint64_t symbolic_cholesky_count_nnz(const SparseCSC *A, uint64_t *out_flops) {
    int32_t n = A->n;
    int32_t *parent   = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *post     = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *colcount = (int32_t *)malloc((size_t)n * sizeof(int32_t));

    compute_etree(A, parent);
    compute_etree_postorder(n, parent, post);
    compute_colcounts(A, parent, post, colcount);

    uint64_t total_nnz = 0;
    uint64_t flops = 0;
    for (int32_t j = 0; j < n; j++) {
        uint64_t c = (uint64_t)colcount[j];
        total_nnz += c;
        flops += c * c;
    }
    if (out_flops) *out_flops = flops;

    free(colcount);
    free(post);
    free(parent);
    return total_nnz;
}

SymbolicChol symbolic_cholesky_analyze(const SparseCSC *A) {
    SymbolicChol S;
    memset(&S, 0, sizeof(S));
    int32_t n = A->n;
    S.n = n;

    S.parent   = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    S.post     = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    S.colcount = (int32_t *)malloc((size_t)n * sizeof(int32_t));

    compute_etree(A, S.parent);
    compute_etree_postorder(n, S.parent, S.post);
    compute_colcounts(A, S.parent, S.post, S.colcount);

    S.Lp = (int32_t *)malloc((size_t)(n + 1) * sizeof(int32_t));
    S.Lp[0] = 0;
    int32_t max_front = 0;
    uint64_t flops = 0;
    for (int32_t j = 0; j < n; j++) {
        int32_t c = S.colcount[j];
        S.Lp[j + 1] = S.Lp[j] + c;
        if (c > max_front) max_front = c;
        flops += (uint64_t)c * (uint64_t)c;
    }
    S.lnz = S.Lp[n];
    S.max_front = max_front;
    S.chol_flops = flops;

    /*
     * Construct full CSC pattern of lower triangular factor L by traversing
     * each row k's elimination-tree subtree (reach of strictly upper A(:, k)).
     */
    S.Li = (int32_t *)malloc((size_t)(S.lnz > 0 ? S.lnz : 1) * sizeof(int32_t));
    int32_t *col_cur = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *visited = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *stack   = (int32_t *)malloc((size_t)n * sizeof(int32_t));

    for (int32_t j = 0; j < n; j++) {
        col_cur[j] = S.Lp[j];
        visited[j] = -1;
        /* Diagonal entry (j, j) is always first */
        S.Li[col_cur[j]++] = j;
    }

    for (int32_t k = 0; k < n; k++) {
        visited[k] = k;
        int32_t top = 0;
        for (int32_t p = A->Ap[k]; p < A->Ap[k + 1]; p++) {
            int32_t i = A->Ai[p];
            if (i >= k) continue; /* only row indices < k (upper triangle) */
            for (int32_t u = i; u != -1 && visited[u] != k; u = S.parent[u]) {
                visited[u] = k;
                stack[top++] = u;
            }
        }
        for (int32_t s = 0; s < top; s++) {
            int32_t col = stack[s];
            S.Li[col_cur[col]++] = k;
        }
    }

    /* Verify exact column counts match Gilbert-Ng-Peyton predictions and sort columns */
    int32_t ok = 1;
    for (int32_t j = 0; j < n; j++) {
        if (col_cur[j] != S.Lp[j + 1]) {
            ok = 0;
        }
        int32_t len = S.Lp[j + 1] - S.Lp[j];
        if (len > 1) {
            sort_col_i32(S.Li + S.Lp[j], len);
        }
        if (len < 1 || S.Li[S.Lp[j]] != j) ok = 0;
        for (int32_t p = S.Lp[j] + 1; p < S.Lp[j + 1]; p++) {
            if (S.Li[p] <= S.Li[p - 1]) ok = 0;
        }
    }

    /*
     * Fundamental supernode detection:
     * Column j merges into the supernode of column j-1 iff:
     *   parent[j-1] == j, colcount[j-1] == colcount[j] + 1,
     *   and column j has no other children in the elimination tree.
     */
    int32_t *n_children = (int32_t *)calloc((size_t)n, sizeof(int32_t));
    for (int32_t j = 0; j < n; j++) {
        if (S.parent[j] != -1) n_children[S.parent[j]]++;
    }
    S.snode_start = (int32_t *)malloc((size_t)(n + 1) * sizeof(int32_t));
    int32_t ns = 0;
    S.snode_start[ns++] = 0;
    for (int32_t j = 1; j < n; j++) {
        int32_t can_merge = (S.parent[j - 1] == j) &&
                            (S.colcount[j - 1] == S.colcount[j] + 1) &&
                            (n_children[j] == 1);
        if (!can_merge) {
            S.snode_start[ns++] = j;
        }
    }
    S.snode_start[ns] = n;
    S.n_supernodes = ns;
    S.verified_ok = ok;

    free(n_children);
    free(stack);
    free(visited);
    free(col_cur);
    return S;
}

void symbolic_chol_free(SymbolicChol *S) {
    if (!S) return;
    free(S->parent);
    free(S->post);
    free(S->colcount);
    free(S->Lp);
    free(S->Li);
    free(S->snode_start);
    memset(S, 0, sizeof(*S));
}
