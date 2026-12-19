#include "wl.hpp"
#include "glorp_shim.h"

namespace wl {

Graph *build_cycle_graph(int32_t n) {
    int32_t *u = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *v = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    for (int32_t i = 0; i < n; i++) {
        u[i] = i;
        v[i] = (i + 1) % n;
    }
    return create_graph(n, u, v, n, nullptr);
}

Graph *build_disjoint_triangles(int32_t num_tri) {
    int32_t n = num_tri * 3;
    int32_t m = num_tri * 3;
    int32_t *u = (int32_t *)glorp_malloc((size_t)m * sizeof(int32_t));
    int32_t *v = (int32_t *)glorp_malloc((size_t)m * sizeof(int32_t));
    int32_t idx = 0;
    for (int32_t t = 0; t < num_tri; t++) {
        int32_t b = t * 3;
        u[idx] = b;     v[idx] = b + 1; idx++;
        u[idx] = b + 1; v[idx] = b + 2; idx++;
        u[idx] = b + 2; v[idx] = b;     idx++;
    }
    return create_graph(n, u, v, m, nullptr);
}

Graph *build_petersen(void) {
    int32_t u[15] = {
        0, 1, 2, 3, 4,
        5, 6, 7, 8, 9,
        0, 1, 2, 3, 4
    };
    int32_t v[15] = {
        1, 2, 3, 4, 0,
        7, 8, 9, 5, 6,
        5, 6, 7, 8, 9
    };
    return create_graph(10, u, v, 15, nullptr);
}

Graph *build_prism_c5(void) {
    int32_t u[15] = {
        0, 1, 2, 3, 4,
        5, 6, 7, 8, 9,
        0, 1, 2, 3, 4
    };
    int32_t v[15] = {
        1, 2, 3, 4, 0,
        6, 7, 8, 9, 5,
        5, 6, 7, 8, 9
    };
    return create_graph(10, u, v, 15, nullptr);
}

Graph *build_hypercube_q3(void) {
    int32_t u[12];
    int32_t v[12];
    int32_t idx = 0;
    for (int32_t x = 0; x < 8; x++) {
        for (int32_t b = 0; b < 3; b++) {
            int32_t y = x ^ (1 << b);
            if (x < y) {
                u[idx] = x;
                v[idx] = y;
                idx++;
            }
        }
    }
    return create_graph(8, u, v, idx, nullptr);
}

Graph *build_wagner_m4(void) {
    int32_t u[12] = {0, 1, 2, 3, 4, 5, 6, 7, 0, 1, 2, 3};
    int32_t v[12] = {1, 2, 3, 4, 5, 6, 7, 0, 4, 5, 6, 7};
    return create_graph(8, u, v, 12, nullptr);
}

Graph *build_regular_circulant(int32_t n, const int32_t *steps, int32_t num_steps) {
    int32_t max_m = n * num_steps;
    int32_t *u = (int32_t *)glorp_malloc((size_t)max_m * sizeof(int32_t));
    int32_t *v = (int32_t *)glorp_malloc((size_t)max_m * sizeof(int32_t));
    uint8_t *seen = (uint8_t *)glorp_calloc((size_t)(n * n), sizeof(uint8_t));
    int32_t m = 0;
    for (int32_t i = 0; i < n; i++) {
        for (int32_t s = 0; s < num_steps; s++) {
            int32_t j = (i + steps[s]) % n;
            if (i != j && !seen[i * n + j]) {
                seen[i * n + j] = 1;
                seen[j * n + i] = 1;
                u[m] = i;
                v[m] = j;
                m++;
            }
        }
    }
    return create_graph(n, u, v, m, nullptr);
}

Graph *build_random_graph(int32_t n, int32_t avg_deg, uint64_t seed) {
    uint64_t rng = seed;
    int32_t max_m = n * avg_deg + n;
    int32_t *u = (int32_t *)glorp_malloc((size_t)max_m * sizeof(int32_t));
    int32_t *v = (int32_t *)glorp_malloc((size_t)max_m * sizeof(int32_t));
    uint32_t *labels = (uint32_t *)glorp_malloc((size_t)n * sizeof(uint32_t));
    uint8_t *seen = (uint8_t *)glorp_calloc((size_t)(n * n), sizeof(uint8_t));

    for (int32_t i = 0; i < n; i++) {
        labels[i] = 1u + (uint32_t)(glorp_splitmix64(&rng) % 5u);
    }

    int32_t m = 0;
    // Connected backbone
    for (int32_t i = 0; i + 1 < n; i++) {
        u[m] = i;
        v[m] = i + 1;
        seen[i * n + (i + 1)] = 1;
        seen[(i + 1) * n + i] = 1;
        m++;
    }

    int32_t target_m = (n * avg_deg) / 2;
    while (m < target_m) {
        int32_t a = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)n);
        int32_t b = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)n);
        if (a != b && !seen[a * n + b]) {
            seen[a * n + b] = 1;
            seen[b * n + a] = 1;
            u[m] = a;
            v[m] = b;
            m++;
        }
    }

    return create_graph(n, u, v, m, labels);
}

} // namespace wl
