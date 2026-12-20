#include "amd_order.h"
#include "glorp_shim.h"
#include <stdlib.h>
#include <string.h>
#include <math.h>

#define AMD_EMPTY (-1)
#define AMD_FLIP(i) (-(i) - 2)
#define AMD_UNFLIP(i) ((i) < -1 ? AMD_FLIP(i) : (i))

/*
 * Compact quotient-graph workspace Iw[0..pfree-1] by shifting all live
 * variable and element adjacency lists to the start of Iw.
 *
 * Precondition: every value stored in Iw[0..pfree-1] is >= -1 (node IDs 0..n-1
 * or AMD_EMPTY). Temporarily tags Iw[pe[j]] = AMD_FLIP(j) (< -1) for each live j.
 */
static int32_t amd_garbage_collect(
    int32_t n,
    int32_t pfree,
    int32_t *Iw,
    int32_t *Pe,
    const int32_t *Len
) {
    for (int32_t j = 0; j < n; j++) {
        int32_t p = Pe[j];
        if (p >= 0) {
            if (Len[j] > 0) {
                Pe[j] = Iw[p];
                Iw[p] = AMD_FLIP(j);
            } else {
                Pe[j] = AMD_EMPTY;
            }
        }
    }

    int32_t psrc = 0;
    int32_t pdst = 0;
    while (psrc < pfree) {
        int32_t v = Iw[psrc];
        if (v < -1) {
            int32_t j = AMD_FLIP(v);
            int32_t first_entry = Pe[j];
            int32_t lj = Len[j];
            Pe[j] = pdst;
            Iw[pdst] = first_entry;
            for (int32_t k = 1; k < lj; k++) {
                Iw[pdst + k] = Iw[psrc + k];
            }
            pdst += lj;
            psrc += lj;
        } else {
            psrc++;
        }
    }
    return pdst;
}

static inline void deg_list_insert(
    int32_t i,
    int32_t deg,
    int32_t *Head,
    int32_t *Next,
    int32_t *Last
) {
    int32_t inext = Head[deg];
    if (inext != AMD_EMPTY) {
        Last[inext] = i;
    }
    Next[i] = inext;
    Last[i] = AMD_EMPTY;
    Head[deg] = i;
}

static inline void deg_list_remove(
    int32_t i,
    int32_t deg,
    int32_t *Head,
    int32_t *Next,
    int32_t *Last
) {
    int32_t ilast = Last[i];
    int32_t inext = Next[i];
    if (inext != AMD_EMPTY) {
        Last[inext] = ilast;
    }
    if (ilast != AMD_EMPTY) {
        Next[ilast] = inext;
    } else {
        Head[deg] = inext;
    }
    Next[i] = AMD_EMPTY;
    Last[i] = AMD_EMPTY;
}

/*
 * Iterative assembly-tree postordering with children sorted by ascending
 * subtree front size (fsize) to improve supernode amalgamation.
 */
static void amd_postorder_tree(
    int32_t n,
    const int32_t *Parent,
    const int32_t *Nv,
    const int32_t *Fsize,
    int32_t *Order
) {
    int32_t *Child = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *Sibling = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *Stack = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *ChildCount = (int32_t *)calloc((size_t)n, sizeof(int32_t));

    for (int32_t i = 0; i < n; i++) {
        Child[i] = AMD_EMPTY;
        Sibling[i] = AMD_EMPTY;
        Order[i] = AMD_EMPTY;
    }

    /* Build child linked lists sorted by descending fsize so pushing onto LIFO stack visits smallest first */
    for (int32_t j = n - 1; j >= 0; j--) {
        if (Nv[j] == 0) continue; /* skip non-principal supervariables */
        int32_t p = Parent[j];
        if (p != AMD_EMPTY) {
            /* Insertion sort into Child[p] descending by Fsize[j] */
            int32_t prev = AMD_EMPTY;
            int32_t cur = Child[p];
            int32_t fj = Fsize[j];
            while (cur != AMD_EMPTY && Fsize[cur] > fj) {
                prev = cur;
                cur = Sibling[cur];
            }
            Sibling[j] = cur;
            if (prev == AMD_EMPTY) {
                Child[p] = j;
            } else {
                Sibling[prev] = j;
            }
            ChildCount[p]++;
        }
    }

    /* Collect roots in deterministic order (sorted by ascending Fsize) */
    int32_t *Roots = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t n_roots = 0;
    for (int32_t i = 0; i < n; i++) {
        if (Nv[i] > 0 && Parent[i] == AMD_EMPTY) {
            Roots[n_roots++] = i;
        }
    }
    for (int32_t i = 1; i < n_roots; i++) {
        int32_t key = Roots[i];
        int32_t fkey = Fsize[key];
        int32_t j = i - 1;
        while (j >= 0 && (Fsize[Roots[j]] > fkey || (Fsize[Roots[j]] == fkey && Roots[j] > key))) {
            Roots[j + 1] = Roots[j];
            j--;
        }
        Roots[j + 1] = key;
    }

    /* Iterative postorder DFS */
    int32_t k = 0;
    for (int32_t r = 0; r < n_roots; r++) {
        int32_t top = 0;
        Stack[top++] = Roots[r];
        while (top > 0) {
            int32_t head = Stack[top - 1];
            int32_t c = Child[head];
            if (c != AMD_EMPTY) {
                Child[head] = Sibling[c];
                Stack[top++] = c;
            } else {
                top--;
                Order[head] = k++;
            }
        }
    }

    free(Roots);
    free(ChildCount);
    free(Stack);
    free(Sibling);
    free(Child);
}

int amd_order_csc(
    const SparseCSC *A,
    const AmdControl *ctrl,
    int32_t *P,
    int32_t *Pinv,
    AmdStats *stats
) {
    if (!A || !P || !Pinv || A->n <= 0) return 0;

    int32_t n = A->n;
    double alpha = (ctrl && ctrl->dense_alpha > 0.0) ? ctrl->dense_alpha : 10.0;
    int32_t aggressive = ctrl ? ctrl->aggressive : 1;

    memset(stats, 0, sizeof(AmdStats));
    stats->n = n;

    /* Dense row threshold: max(16, floor(alpha * sqrt(n))) */
    int32_t dense = (int32_t)(alpha * sqrt((double)n));
    if (dense < 16) dense = 16;
    if (dense > n - 2) dense = n - 2;

    /* Allocate quotient graph state arrays */
    int32_t *Pe     = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *Len    = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *Elen   = (int32_t *)calloc((size_t)n, sizeof(int32_t));
    int32_t *Nv     = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *Degree = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *Head   = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *Next   = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *Last   = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *W      = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *Hhead  = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *Hnext  = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *Hbucket= (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *Tag    = (int32_t *)calloc((size_t)n, sizeof(int32_t));
    int32_t *Tmp    = (int32_t *)malloc((size_t)(n + 4) * sizeof(int32_t));
    uint8_t *IsDense= (uint8_t *)calloc((size_t)n, sizeof(uint8_t));

    /* Deliberately tight initial workspace (1.25*nnz + n + 64) to exercise GC compaction */
    int32_t iwlen = A->nnz + (A->nnz >> 2) + n + 64;
    int32_t *Iw = (int32_t *)malloc((size_t)iwlen * sizeof(int32_t));

    for (int32_t i = 0; i < n; i++) {
        Head[i] = AMD_EMPTY;
        Next[i] = AMD_EMPTY;
        Last[i] = AMD_EMPTY;
        Hhead[i] = AMD_EMPTY;
        Hnext[i] = AMD_EMPTY;
        Hbucket[i] = AMD_EMPTY;
        Nv[i] = 1;
        W[i] = 1;
    }

    /* Identify dense vertices */
    int32_t n_dense = 0;
    for (int32_t j = 0; j < n; j++) {
        int32_t deg = A->Ap[j + 1] - A->Ap[j];
        if (deg > dense) {
            IsDense[j] = 1;
            n_dense++;
        }
    }
    stats->n_dense = n_dense;

    /* Copy non-dense adjacency lists into Iw, stripping dense neighbors */
    int32_t pfree = 0;
    int32_t nel = 0;
    int32_t mindeg = n;

    for (int32_t j = 0; j < n; j++) {
        if (IsDense[j]) {
            Pe[j] = AMD_EMPTY;
            Len[j] = 0;
            Elen[j] = AMD_EMPTY;
            Degree[j] = 0;
            W[j] = 0;
            continue;
        }
        int32_t start = pfree;
        for (int32_t p = A->Ap[j]; p < A->Ap[j + 1]; p++) {
            int32_t i = A->Ai[p];
            if (i != j && !IsDense[i]) {
                Iw[pfree++] = i;
            }
        }
        int32_t deg = pfree - start;
        Len[j] = deg;
        Degree[j] = deg;
        if (deg == 0) {
            /* Isolated variable: eliminate immediately as a 1-node root */
            Pe[j] = AMD_EMPTY;
            Elen[j] = AMD_FLIP(nel);
            W[j] = 0;
            nel++;
        } else {
            Pe[j] = start;
            deg_list_insert(j, deg, Head, Next, Last);
            if (deg < mindeg) mindeg = deg;
        }
    }

    int32_t target_nel = n - n_dense;
    int32_t wflg = 2;
    int32_t tag_gen = 1;
    int32_t dmax = 0;

    /* =====================================================================
     * Main AMD Quotient-Graph Elimination Loop
     * ===================================================================== */
    while (nel < target_nel) {
        /* 1. Select pivot supervariable me with minimum approximate degree */
        while (mindeg < n && Head[mindeg] == AMD_EMPTY) {
            mindeg++;
        }
        if (mindeg >= n) break;

        int32_t me = Head[mindeg];
        deg_list_remove(me, mindeg, Head, Next, Last);

        int32_t elenme = Elen[me];
        int32_t nvk = Nv[me];
        int32_t nel_before = nel;
        nel += nvk;

        /* Ensure workspace has at least n free slots for new element Le */
        if (pfree + n > iwlen) {
            pfree = amd_garbage_collect(n, pfree, Iw, Pe, Len);
            stats->n_cmpa++;
            if (pfree + n > iwlen) {
                iwlen = pfree + n + (iwlen >> 1) + 64;
                Iw = (int32_t *)realloc(Iw, (size_t)iwlen * sizeof(int32_t));
            }
        }

        /* Temporarily mark pivot me as negative so it is never re-added */
        Nv[me] = -nvk;

        /* 2. Construct new element Le = (U_{e in E_me} L_e) U A_me \ {me} */
        int32_t pme1 = pfree;
        int32_t pme2 = pfree;
        int32_t degme = 0;

        int32_t p_me_start = Pe[me];
        int32_t p_me_elen_end = p_me_start + elenme;
        int32_t p_me_end = p_me_start + Len[me];

        /* 2a. Absorb elements adjacent to me */
        for (int32_t p = p_me_start; p < p_me_elen_end; p++) {
            int32_t e = Iw[p];
            if (W[e] == 0) continue; /* already absorbed */
            int32_t pe_e = Pe[e];
            int32_t pe_e_end = pe_e + Len[e];
            for (int32_t q = pe_e; q < pe_e_end; q++) {
                int32_t i = Iw[q];
                int32_t nvi = Nv[i];
                if (nvi > 0) {
                    degme += nvi;
                    Nv[i] = -nvi;
                    Iw[pme2++] = i;
                    deg_list_remove(i, Degree[i], Head, Next, Last);
                }
            }
            /* Absorb element e into me */
            Pe[e] = AMD_FLIP(me);
            W[e] = 0;
            stats->n_absorbed++;
        }

        /* 2b. Scan direct variable neighbors of me */
        for (int32_t p = p_me_elen_end; p < p_me_end; p++) {
            int32_t i = Iw[p];
            int32_t nvi = Nv[i];
            if (nvi > 0) {
                degme += nvi;
                Nv[i] = -nvi;
                Iw[pme2++] = i;
                deg_list_remove(i, Degree[i], Head, Next, Last);
            }
        }

        /* Mark me's old list as dead; attach new element Le to me */
        int32_t lnme = pme2 - pme1;
        pfree = pme2;
        if (pfree > stats->iw_peak) stats->iw_peak = pfree;

        Pe[me] = (lnme > 0) ? pme1 : AMD_EMPTY;
        Len[me] = lnme;
        Elen[me] = AMD_FLIP(nel_before);
        Degree[me] = degme;
        Nv[me] = nvk; /* restore positive multiplicity for assembly tree */
        W[me] = (lnme > 0) ? 1 : 0; /* live element if non-empty */

        /* Track symbolic fill-in & Cholesky FLOP estimates */
        if (degme + nvk > dmax) dmax = degme + nvk;
        uint64_t f = (uint64_t)nvk;
        uint64_t r = (uint64_t)degme;
        stats->est_lnz += f * r + (f * (f - 1u)) / 2u;
        stats->est_chol_flops += f * r * r + r * f * (f - 1u) + (f * (f - 1u) * (2u * f - 1u)) / 6u;

        if (lnme == 0) {
            continue;
        }

        /* 3. Compute w[e] = |L_e \ L_me| + wflg for all live elements e adjacent to Le */
        if (wflg > 1073741824 - n - 4) {
            for (int32_t x = 0; x < n; x++) {
                if (W[x] > 0) W[x] = 1;
            }
            wflg = 2;
        }

        for (int32_t p = pme1; p < pme2; p++) {
            int32_t i = Iw[p];
            int32_t nvi = -Nv[i];
            int32_t pi_start = Pe[i];
            int32_t pi_elen_end = pi_start + Elen[i];
            for (int32_t q = pi_start; q < pi_elen_end; q++) {
                int32_t e = Iw[q];
                int32_t we = W[e];
                if (we > 0) {
                    if (we < wflg) {
                        we = Degree[e] + wflg;
                    }
                    W[e] = we - nvi;
                }
            }
        }

        /* 4. Update adjacency lists of i in Le, apply aggressive absorption,
         *    compute approximate external degree, and insert into hash buckets */
        int32_t n_touched_buckets = 0;
        for (int32_t idx = 0; idx < lnme; idx++) {
            int32_t i = Iw[pme1 + idx];
            int32_t nvi = -Nv[i];
            int32_t pi_start = Pe[i];
            int32_t old_len = Len[i];
            int32_t old_elen = Elen[i];
            int32_t pi_elen_end = pi_start + old_elen;
            int32_t pi_end = pi_start + old_len;

            int32_t tmp_cnt = 0;
            int32_t d = 0;
            uint32_t hval = 0;

            /* Always insert pivot element me first in i's element list */
            Tmp[tmp_cnt++] = me;
            hval += (uint32_t)me;

            /* Compact i's surviving elements & perform aggressive absorption */
            for (int32_t q = pi_start; q < pi_elen_end; q++) {
                int32_t e = Iw[q];
                int32_t we = W[e];
                if (we == 0) continue;
                int32_t diff = (we >= wflg) ? (we - wflg) : Degree[e];
                if (aggressive && diff == 0) {
                    /* Aggressive absorption: L_e subset of L_me */
                    Pe[e] = AMD_FLIP(me);
                    W[e] = 0;
                    stats->n_aggr_absorbed++;
                } else {
                    d += diff;
                    Tmp[tmp_cnt++] = e;
                    hval += (uint32_t)e;
                }
            }
            int32_t new_elen = tmp_cnt;

            /* Compact i's direct variable neighbors (exclude Le, me, merged vars) */
            for (int32_t q = pi_elen_end; q < pi_end; q++) {
                int32_t j = Iw[q];
                if (j == me) continue;
                int32_t nvj = Nv[j];
                if (nvj > 0) {
                    d += nvj;
                    Tmp[tmp_cnt++] = j;
                    hval += (uint32_t)j;
                }
            }

            /* Write compacted list back into Iw (in-place when <= old_len) */
            if (tmp_cnt <= old_len) {
                memcpy(Iw + pi_start, Tmp, (size_t)tmp_cnt * sizeof(int32_t));
            } else {
                if (pfree + tmp_cnt > iwlen) {
                    pfree = amd_garbage_collect(n, pfree, Iw, Pe, Len);
                    stats->n_cmpa++;
                    pme1 = Pe[me];
                    pme2 = pme1 + lnme;
                    if (pfree + tmp_cnt > iwlen) {
                        iwlen = pfree + tmp_cnt + (iwlen >> 1) + 64;
                        Iw = (int32_t *)realloc(Iw, (size_t)iwlen * sizeof(int32_t));
                    }
                }
                Pe[i] = pfree;
                memcpy(Iw + pfree, Tmp, (size_t)tmp_cnt * sizeof(int32_t));
                pfree += tmp_cnt;
                if (pfree > stats->iw_peak) stats->iw_peak = pfree;
            }
            Len[i] = tmp_cnt;
            Elen[i] = new_elen;

            /* Amestoy-Davis-Duff approximate external degree bound */
            int32_t d1 = d + degme - nvi;
            int32_t d2 = Degree[i] + degme - nvi;
            int32_t d3 = target_nel - nel - nvi;
            int32_t deg_new = d1;
            if (d2 < deg_new) deg_new = d2;
            if (d3 < deg_new) deg_new = d3;
            if (deg_new < 0) deg_new = 0;
            if (deg_new >= n) deg_new = n - 1;
            Degree[i] = deg_new;

            /* Insert into structural hash bucket for supervariable detection */
            int32_t h = (int32_t)(hval % (uint32_t)n);
            if (Hhead[h] == AMD_EMPTY) {
                Hbucket[n_touched_buckets++] = h;
            }
            Hnext[i] = Hhead[h];
            Hhead[h] = i;
        }

        /* Advance wflg past all touched element sizes */
        wflg += degme + 2;

        /* 5. Supervariable detection & mass merging within hash buckets */
        for (int32_t bi = 0; bi < n_touched_buckets; bi++) {
            int32_t h = Hbucket[bi];
            int32_t j = Hhead[h];
            Hhead[h] = AMD_EMPTY;

            while (j != AMD_EMPTY) {
                int32_t j_next = Hnext[j];
                if (Nv[j] == 0) {
                    j = j_next;
                    continue;
                }
                int32_t j_len = Len[j];
                int32_t j_elen = Elen[j];
                int32_t pj = Pe[j];

                int32_t prev = j;
                int32_t k = j_next;
                int32_t marked = 0;

                while (k != AMD_EMPTY) {
                    int32_t kn = Hnext[k];
                    if (Nv[k] != 0 && Len[k] == j_len && Elen[k] == j_elen) {
                        if (!marked) {
                            tag_gen++;
                            if (tag_gen >= 1073741824) {
                                memset(Tag, 0, (size_t)n * sizeof(int32_t));
                                tag_gen = 1;
                            }
                            for (int32_t q = 0; q < j_len; q++) {
                                Tag[Iw[pj + q]] = tag_gen;
                            }
                            marked = 1;
                        }
                        int32_t pk = Pe[k];
                        int32_t match = 1;
                        for (int32_t q = 0; q < j_len; q++) {
                            if (Tag[Iw[pk + q]] != tag_gen) {
                                match = 0;
                                break;
                            }
                        }
                        if (match) {
                            /* Merge supervariable k into principal j */
                            int32_t nvk_merge = -Nv[k];
                            Nv[j] -= nvk_merge; /* both negative */
                            Nv[k] = 0;
                            Pe[k] = AMD_FLIP(j);
                            Len[k] = 0;
                            Elen[k] = AMD_EMPTY;
                            Degree[j] -= nvk_merge;
                            if (Degree[j] < 0) Degree[j] = 0;
                            stats->n_supervars++;
                            Hnext[prev] = kn;
                            k = kn;
                            continue;
                        }
                    }
                    prev = k;
                    k = kn;
                }
                j = Hnext[j];
            }
        }

        /* 6. Compact Le (remove merged supervariables) and re-insert principals into degree lists */
        int32_t p_write = pme1;
        for (int32_t p = pme1; p < pme2; p++) {
            int32_t i = Iw[p];
            int32_t nvi = -Nv[i];
            if (nvi <= 0) continue; /* was merged into another supervariable */
            Nv[i] = nvi;
            int32_t deg = Degree[i];
            if (deg > target_nel - nel - nvi) {
                deg = target_nel - nel - nvi;
                if (deg < 0) deg = 0;
                Degree[i] = deg;
            }
            deg_list_insert(i, deg, Head, Next, Last);
            if (deg < mindeg) mindeg = deg;
            Iw[p_write++] = i;
        }
        Len[me] = p_write - pme1;
        if (Len[me] == 0) {
            Pe[me] = AMD_EMPTY;
            W[me] = 0;
        }
    }

    stats->n_dmax = dmax;

    /* =====================================================================
     * 7. Assembly Tree Extraction & Postordering
     * ===================================================================== */
    int32_t *Parent = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *Fsize  = (int32_t *)calloc((size_t)n, sizeof(int32_t));
    int32_t *Order  = (int32_t *)malloc((size_t)n * sizeof(int32_t));

    for (int32_t i = 0; i < n; i++) {
        if (IsDense[i]) {
            Parent[i] = AMD_EMPTY;
            Fsize[i] = 1;
        } else if (Nv[i] == 0) {
            /* Non-principal supervariable: compress path to its principal */
            int32_t p = AMD_UNFLIP(Pe[i]);
            while (Nv[p] == 0) {
                p = AMD_UNFLIP(Pe[p]);
            }
            Parent[i] = p;
        } else if (Pe[i] < -1) {
            /* Absorbed element: parent is absorbing pivot element */
            Parent[i] = AMD_UNFLIP(Pe[i]);
            Fsize[i] = Degree[i] + Nv[i];
        } else {
            /* Root element */
            Parent[i] = AMD_EMPTY;
            Fsize[i] = Degree[i] + Nv[i];
        }
    }

    /* Postorder principal assembly-tree nodes (excluding dense nodes, placed last) */
    int32_t *Nv_nondense = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    for (int32_t i = 0; i < n; i++) {
        Nv_nondense[i] = IsDense[i] ? 0 : Nv[i];
    }
    amd_postorder_tree(n, Parent, Nv_nondense, Fsize, Order);

    /* Group non-principal supervariables by their principal node */
    int32_t *SubHead = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *SubNext = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    for (int32_t i = 0; i < n; i++) {
        SubHead[i] = AMD_EMPTY;
        SubNext[i] = AMD_EMPTY;
    }
    for (int32_t i = n - 1; i >= 0; i--) {
        if (!IsDense[i] && Nv[i] == 0) {
            int32_t p = Parent[i];
            SubNext[i] = SubHead[p];
            SubHead[p] = i;
        }
    }

    /* Invert postorder of principals to emit final permutation P[0..n-1] */
    int32_t n_principals = 0;
    for (int32_t i = 0; i < n; i++) {
        if (Order[i] != AMD_EMPTY) n_principals++;
    }
    int32_t *InvOrder = (int32_t *)malloc((size_t)(n_principals > 0 ? n_principals : 1) * sizeof(int32_t));
    for (int32_t i = 0; i < n; i++) {
        if (Order[i] != AMD_EMPTY) {
            InvOrder[Order[i]] = i;
        }
    }

    int32_t pos = 0;
    for (int32_t r = 0; r < n_principals; r++) {
        int32_t p = InvOrder[r];
        P[pos++] = p;
        for (int32_t sub = SubHead[p]; sub != AMD_EMPTY; sub = SubNext[sub]) {
            P[pos++] = sub;
        }
    }
    /* Append dense variables at the very end */
    for (int32_t i = 0; i < n; i++) {
        if (IsDense[i]) {
            P[pos++] = i;
        }
    }

    for (int32_t k = 0; k < n; k++) {
        Pinv[P[k]] = k;
    }

    free(InvOrder);
    free(SubNext);
    free(SubHead);
    free(Nv_nondense);
    free(Order);
    free(Fsize);
    free(Parent);
    free(Iw);
    free(IsDense);
    free(Tmp);
    free(Tag);
    free(Hbucket);
    free(Hnext);
    free(Hhead);
    free(W);
    free(Last);
    free(Next);
    free(Head);
    free(Degree);
    free(Nv);
    free(Elen);
    free(Len);
    free(Pe);

    return (pos == n) ? 1 : 0;
}
