#include <stdlib.h>
#include "hdbscan.h"

typedef struct {
    int32_t parent;
    int32_t child;
    double lambda_val;
    int32_t child_size;
} CondEntry;

static int32_t uf_find(int32_t *uf_parent, int32_t x) {
    int32_t root = x;
    while (uf_parent[root] != root) {
        root = uf_parent[root];
    }
    while (uf_parent[x] != root) {
        int32_t nxt = uf_parent[x];
        uf_parent[x] = root;
        x = nxt;
    }
    return root;
}

static void collect_leaves_fallout(
    const LinkageNode *dendro,
    int32_t n,
    int32_t node_id,
    int32_t parent_cid,
    double lambda_val,
    int32_t *point_cid,
    double *point_lambda
) {
    int32_t *stack = (int32_t *)malloc((size_t)(2 * n) * sizeof(int32_t));
    int32_t sp = 0;
    stack[sp++] = node_id;

    while (sp > 0) {
        int32_t cur = stack[--sp];
        if (cur < n) {
            point_cid[cur] = parent_cid;
            point_lambda[cur] = lambda_val;
        } else {
            stack[sp++] = dendro[cur].left;
            stack[sp++] = dendro[cur].right;
        }
    }

    free(stack);
}

HdbscanResult run_hdbscan(
    const double *pts,
    int32_t n,
    int32_t dims,
    int32_t min_samples,
    int32_t min_cluster_size
) {
    HdbscanResult res;
    res.num_points = n;
    res.num_clusters = 0;
    res.noise_count = 0;
    res.num_condensed_clusters = 0;

    res.core_dists = (double *)malloc((size_t)n * sizeof(double));
    res.labels = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    res.probs = (double *)calloc((size_t)n, sizeof(double));
    res.outlier_scores = (double *)calloc((size_t)n, sizeof(double));

    compute_core_distances(pts, n, dims, min_samples, res.core_dists);

    MstEdge *mst = (MstEdge *)malloc((size_t)(n - 1) * sizeof(MstEdge));
    res.mst_total_weight = prim_mutual_reachability_mst(pts, n, dims, res.core_dists, mst);
    sort_mst_edges(mst, n - 1);

    /* 1. Build single-linkage binary merge dendrogram (nodes 0..n-1 leaves, n..2n-2 internal) */
    int32_t total_nodes = 2 * n - 1;
    LinkageNode *dendro = (LinkageNode *)malloc((size_t)total_nodes * sizeof(LinkageNode));
    int32_t *uf_parent = (int32_t *)malloc((size_t)total_nodes * sizeof(int32_t));
    int32_t *uf_size = (int32_t *)malloc((size_t)total_nodes * sizeof(int32_t));

    for (int32_t i = 0; i < n; i++) {
        dendro[i].left = -1;
        dendro[i].right = -1;
        dendro[i].size = 1;
        dendro[i].lambda = 1e12;
        uf_parent[i] = i;
        uf_size[i] = 1;
    }

    for (int32_t e = 0; e < n - 1; e++) {
        int32_t ru = uf_find(uf_parent, mst[e].u);
        int32_t rv = uf_find(uf_parent, mst[e].v);
        int32_t nid = n + e;
        double w = mst[e].weight;
        double lam = (w > 1e-12) ? (1.0 / w) : 1e12;

        dendro[nid].left = ru;
        dendro[nid].right = rv;
        dendro[nid].size = uf_size[ru] + uf_size[rv];
        dendro[nid].lambda = lam;

        uf_parent[ru] = nid;
        uf_parent[rv] = nid;
        uf_parent[nid] = nid;
        uf_size[nid] = dendro[nid].size;
    }

    /* 2. Condense dendrogram using min_cluster_size */
    int32_t root = total_nodes - 1;
    int32_t max_clusters = n + 2;
    double *cluster_birth = (double *)calloc((size_t)max_clusters, sizeof(double));
    double *cluster_stability = (double *)calloc((size_t)max_clusters, sizeof(double));
    double *cluster_max_lam = (double *)calloc((size_t)max_clusters, sizeof(double));
    int32_t *cluster_parent = (int32_t *)malloc((size_t)max_clusters * sizeof(int32_t));
    for (int32_t i = 0; i < max_clusters; i++) cluster_parent[i] = -1;

    int32_t *point_cid = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    double *point_lam = (double *)malloc((size_t)n * sizeof(double));

    CondEntry *cond_edges = (CondEntry *)malloc((size_t)(2 * n) * sizeof(CondEntry));
    int32_t n_cond_edges = 0;

    int32_t *q_node = (int32_t *)malloc((size_t)total_nodes * sizeof(int32_t));
    int32_t *q_cid = (int32_t *)malloc((size_t)total_nodes * sizeof(int32_t));
    int32_t qh = 0;
    int32_t qt = 0;

    int32_t next_cid = 1;
    cluster_birth[0] = 0.0;
    q_node[qt] = root;
    q_cid[qt] = 0;
    qt++;

    while (qh < qt) {
        int32_t nid = q_node[qh];
        int32_t cid = q_cid[qh];
        qh++;

        if (nid < n) {
            point_cid[nid] = cid;
            point_lam[nid] = cluster_birth[cid];
            continue;
        }

        int32_t l = dendro[nid].left;
        int32_t r = dendro[nid].right;
        double lam = dendro[nid].lambda;
        bool l_big = dendro[l].size >= min_cluster_size;
        bool r_big = dendro[r].size >= min_cluster_size;

        if (l_big && r_big) {
            int32_t l_cid = next_cid++;
            int32_t r_cid = next_cid++;
            cluster_birth[l_cid] = lam;
            cluster_birth[r_cid] = lam;
            cluster_parent[l_cid] = cid;
            cluster_parent[r_cid] = cid;

            cond_edges[n_cond_edges++] = (CondEntry){cid, l_cid, lam, dendro[l].size};
            cond_edges[n_cond_edges++] = (CondEntry){cid, r_cid, lam, dendro[r].size};

            q_node[qt] = l;
            q_cid[qt] = l_cid;
            qt++;
            q_node[qt] = r;
            q_cid[qt] = r_cid;
            qt++;
        } else if (!l_big && !r_big) {
            collect_leaves_fallout(dendro, n, l, cid, lam, point_cid, point_lam);
            collect_leaves_fallout(dendro, n, r, cid, lam, point_cid, point_lam);
        } else if (!l_big) {
            collect_leaves_fallout(dendro, n, l, cid, lam, point_cid, point_lam);
            q_node[qt] = r;
            q_cid[qt] = cid;
            qt++;
        } else {
            collect_leaves_fallout(dendro, n, r, cid, lam, point_cid, point_lam);
            q_node[qt] = l;
            q_cid[qt] = cid;
            qt++;
        }
    }

    int32_t n_clusters = next_cid;
    res.num_condensed_clusters = n_clusters;

    /* 3. Compute cluster stabilities & max lambda per cluster */
    for (int32_t i = 0; i < n; i++) {
        int32_t cid = point_cid[i];
        double lam = point_lam[i];
        double contrib = lam - cluster_birth[cid];
        if (contrib > 0.0) {
            cluster_stability[cid] += contrib;
        }
        if (lam > cluster_max_lam[cid]) {
            cluster_max_lam[cid] = lam;
        }
    }
    /* Add child split lambda contributions to parent clusters: (lam_split - birth[parent]) * child_size */
    for (int32_t e = 0; e < n_cond_edges; e++) {
        int32_t p = cond_edges[e].parent;
        double contrib = (cond_edges[e].lambda_val - cluster_birth[p]) * (double)cond_edges[e].child_size;
        if (contrib > 0.0) {
            cluster_stability[p] += contrib;
        }
        if (cond_edges[e].lambda_val > cluster_max_lam[p]) {
            cluster_max_lam[p] = cond_edges[e].lambda_val;
        }
    }

    /* 4. Excess-of-Mass (EoM) bottom-up DP selection (exclude root cluster 0 when splits exist) */
    uint8_t *selected = (uint8_t *)calloc((size_t)n_clusters, sizeof(uint8_t));
    double *subtree_opt = (double *)calloc((size_t)n_clusters, sizeof(double));
    double *child_sum = (double *)calloc((size_t)n_clusters, sizeof(double));

    for (int32_t c = n_clusters - 1; c >= 0; c--) {
        if (c == 0 && n_clusters > 1) {
            /* Root cannot be selected when child clusters exist */
            selected[0] = 0;
            subtree_opt[0] = child_sum[0];
            continue;
        }
        if (cluster_stability[c] > child_sum[c]) {
            selected[c] = 1;
            subtree_opt[c] = cluster_stability[c];
        } else {
            selected[c] = 0;
            subtree_opt[c] = child_sum[c];
        }
        int32_t p = cluster_parent[c];
        if (p >= 0) {
            child_sum[p] += subtree_opt[c];
        }
    }

    /* If any ancestor is selected, deselect all its descendants */
    for (int32_t c = 0; c < n_clusters; c++) {
        int32_t p = cluster_parent[c];
        bool anc_selected = false;
        while (p >= 0) {
            if (selected[p]) {
                anc_selected = true;
                break;
            }
            p = cluster_parent[p];
        }
        if (anc_selected) selected[c] = 0;
    }

    int32_t *cid_to_label = (int32_t *)malloc((size_t)n_clusters * sizeof(int32_t));
    int32_t final_k = 0;
    for (int32_t c = 0; c < n_clusters; c++) {
        if (selected[c]) {
            cid_to_label[c] = final_k++;
        } else {
            cid_to_label[c] = -1;
        }
    }
    res.num_clusters = final_k;

    /* 5. Assign final labels, membership probabilities, and GLOSH outlier scores */
    for (int32_t i = 0; i < n; i++) {
        int32_t c = point_cid[i];
        int32_t sel_c = -1;
        int32_t cur = c;
        while (cur >= 0) {
            if (selected[cur]) {
                sel_c = cur;
                break;
            }
            cur = cluster_parent[cur];
        }

        double max_leaf_lam = cluster_max_lam[c] > 1e-12 ? cluster_max_lam[c] : 1.0;
        double glosh = 1.0 - (point_lam[i] / max_leaf_lam);
        if (glosh < 0.0) glosh = 0.0;
        if (glosh > 1.0) glosh = 1.0;
        res.outlier_scores[i] = glosh;

        if (sel_c < 0) {
            res.labels[i] = -1;
            res.probs[i] = 0.0;
            res.noise_count++;
        } else {
            res.labels[i] = cid_to_label[sel_c];
            double max_c_lam = cluster_max_lam[sel_c] > 1e-12 ? cluster_max_lam[sel_c] : 1.0;
            double prob = point_lam[i] / max_c_lam;
            if (prob > 1.0) prob = 1.0;
            if (prob < 0.0) prob = 0.0;
            res.probs[i] = prob;
        }
    }

    free(mst);
    free(dendro);
    free(uf_parent);
    free(uf_size);
    free(cluster_birth);
    free(cluster_stability);
    free(cluster_max_lam);
    free(cluster_parent);
    free(point_cid);
    free(point_lam);
    free(cond_edges);
    free(q_node);
    free(q_cid);
    free(selected);
    free(subtree_opt);
    free(child_sum);
    free(cid_to_label);

    return res;
}
