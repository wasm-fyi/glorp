#include <stdlib.h>
#include <math.h>
#include "hdbscan.h"

static double euclidean_dist(const double *a, const double *b, int32_t dims) {
    double s = 0.0;
    for (int32_t d = 0; d < dims; d++) {
        double diff = a[d] - b[d];
        s += diff * diff;
    }
    return sqrt(s);
}

/* Computes exact k-th nearest neighbor distance (k = min_samples - 1 excluding self, or min_samples including self). */
void compute_core_distances(const double *pts, int32_t n, int32_t dims, int32_t min_samples, double *core_out) {
    int32_t k = min_samples;
    if (k < 1) k = 1;
    if (k > n) k = n;

    double *knn = (double *)malloc((size_t)k * sizeof(double));

    for (int32_t i = 0; i < n; i++) {
        for (int32_t m = 0; m < k; m++) knn[m] = 1e300;
        const double *pi = &pts[i * dims];

        for (int32_t j = 0; j < n; j++) {
            double d = euclidean_dist(pi, &pts[j * dims], dims);
            if (d < knn[k - 1]) {
                int32_t pos = k - 1;
                while (pos > 0 && knn[pos - 1] > d) {
                    knn[pos] = knn[pos - 1];
                    pos--;
                }
                knn[pos] = d;
            }
        }
        core_out[i] = knn[k - 1];
    }

    free(knn);
}

/* Exact O(N^2) Prim's MST over dense mutual-reachability metric: max(core[u], core[v], d(u, v)). */
double prim_mutual_reachability_mst(const double *pts, int32_t n, int32_t dims, const double *core, MstEdge *mst_edges) {
    uint8_t *in_tree = (uint8_t *)calloc((size_t)n, sizeof(uint8_t));
    double *best_w = (double *)malloc((size_t)n * sizeof(double));
    int32_t *parent = (int32_t *)malloc((size_t)n * sizeof(int32_t));

    for (int32_t i = 0; i < n; i++) {
        best_w[i] = 1e300;
        parent[i] = -1;
    }

    in_tree[0] = 1;
    const double *p0 = &pts[0];
    double c0 = core[0];
    for (int32_t v = 1; v < n; v++) {
        double d = euclidean_dist(p0, &pts[v * dims], dims);
        double mr = d > c0 ? d : c0;
        if (core[v] > mr) mr = core[v];
        best_w[v] = mr;
        parent[v] = 0;
    }

    double total_w = 0.0;
    for (int32_t step = 0; step < n - 1; step++) {
        int32_t u = -1;
        double min_w = 1e300;
        for (int32_t i = 1; i < n; i++) {
            if (!in_tree[i] && best_w[i] < min_w) {
                min_w = best_w[i];
                u = i;
            }
        }
        if (u < 0) break;

        in_tree[u] = 1;
        mst_edges[step].u = parent[u];
        mst_edges[step].v = u;
        mst_edges[step].weight = min_w;
        total_w += min_w;

        const double *pu = &pts[u * dims];
        double cu = core[u];
        for (int32_t v = 1; v < n; v++) {
            if (in_tree[v]) continue;
            double d = euclidean_dist(pu, &pts[v * dims], dims);
            double mr = d > cu ? d : cu;
            if (core[v] > mr) mr = core[v];
            if (mr < best_w[v]) {
                best_w[v] = mr;
                parent[v] = u;
            }
        }
    }

    free(in_tree);
    free(best_w);
    free(parent);
    return total_w;
}

static void quicksort_edges(MstEdge *arr, int32_t left, int32_t right) {
    if (left >= right) return;
    int32_t i = left;
    int32_t j = right;
    double pivot = arr[left + (right - left) / 2].weight;
    while (i <= j) {
        while (arr[i].weight < pivot) i++;
        while (arr[j].weight > pivot) j--;
        if (i <= j) {
            MstEdge tmp = arr[i];
            arr[i] = arr[j];
            arr[j] = tmp;
            i++;
            j--;
        }
    }
    if (left < j) quicksort_edges(arr, left, j);
    if (i < right) quicksort_edges(arr, i, right);
}

void sort_mst_edges(MstEdge *edges, int32_t count) {
    if (count > 1) {
        quicksort_edges(edges, 0, count - 1);
    }
}
