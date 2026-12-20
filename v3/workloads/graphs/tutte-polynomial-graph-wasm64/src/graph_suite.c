#include "tutte.h"

static void add_cycle(MultiGraph *g, uint8_t start, uint8_t len) {
    for (uint8_t i = 0; i < len; i++) {
        mg_add_edge(g, (uint8_t)(start + i), (uint8_t)(start + ((i + 1u) % len)));
    }
}

uint32_t build_tutte_suite(TutteCase *cases, uint32_t max_cases) {
    uint32_t cnt = 0;

    /* 0: Complete graph K5 (n=5, m=10, trees=125) */
    if (cnt < max_cases) {
        TutteCase *c = &cases[cnt++];
        c->name = "K5";
        mg_init(&c->g, 5);
        for (uint8_t i = 0; i < 5; i++)
            for (uint8_t j = i + 1; j < 5; j++) mg_add_edge(&c->g, i, j);
        c->expected_spanning_trees = 125;
    }

    /* 1: Complete graph K6 (n=6, m=15, trees=1296) */
    if (cnt < max_cases) {
        TutteCase *c = &cases[cnt++];
        c->name = "K6";
        mg_init(&c->g, 6);
        for (uint8_t i = 0; i < 6; i++)
            for (uint8_t j = i + 1; j < 6; j++) mg_add_edge(&c->g, i, j);
        c->expected_spanning_trees = 1296;
    }

    /* 2: Complete bipartite K3,3 (n=6, m=9, trees=81) */
    if (cnt < max_cases) {
        TutteCase *c = &cases[cnt++];
        c->name = "K3_3";
        mg_init(&c->g, 6);
        for (uint8_t i = 0; i < 3; i++)
            for (uint8_t j = 3; j < 6; j++) mg_add_edge(&c->g, i, j);
        c->expected_spanning_trees = 81;
    }

    /* 3: Cube graph Q3 (n=8, m=12, trees=384) */
    if (cnt < max_cases) {
        TutteCase *c = &cases[cnt++];
        c->name = "Q3_cube";
        mg_init(&c->g, 8);
        for (uint8_t u = 0; u < 8; u++) {
            for (uint8_t b = 0; b < 3; b++) {
                uint8_t v = u ^ (1u << b);
                if (u < v) mg_add_edge(&c->g, u, v);
            }
        }
        c->expected_spanning_trees = 384;
    }

    /* 4: Petersen graph (n=10, m=15, trees=2000) */
    if (cnt < max_cases) {
        TutteCase *c = &cases[cnt++];
        c->name = "Petersen";
        mg_init(&c->g, 10);
        add_cycle(&c->g, 0, 5);
        for (uint8_t i = 0; i < 5; i++) {
            mg_add_edge(&c->g, i, (uint8_t)(5 + i));
            mg_add_edge(&c->g, (uint8_t)(5 + i), (uint8_t)(5 + ((i + 2) % 5)));
        }
        c->expected_spanning_trees = 2000;
    }

    /* 5: Octahedron K_{2,2,2} (n=6, m=12, trees=384) */
    if (cnt < max_cases) {
        TutteCase *c = &cases[cnt++];
        c->name = "Octahedron";
        mg_init(&c->g, 6);
        for (uint8_t i = 0; i < 6; i++) {
            for (uint8_t j = i + 1; j < 6; j++) {
                if ((i / 2) != (j / 2)) mg_add_edge(&c->g, i, j);
            }
        }
        c->expected_spanning_trees = 384;
    }

    /* 6: Wheel W7 (hub + C7, n=8, m=14) */
    if (cnt < max_cases) {
        TutteCase *c = &cases[cnt++];
        c->name = "Wheel_W7";
        mg_init(&c->g, 8);
        add_cycle(&c->g, 0, 7);
        for (uint8_t i = 0; i < 7; i++) mg_add_edge(&c->g, 7, i);
        c->expected_spanning_trees = 841; /* L_7 - 2 = 29^2 = 841 */
    }

    /* 7: Triangular prism + parallel/bridge/loop decorated multigraph (n=9, m=18) */
    if (cnt < max_cases) {
        TutteCase *c = &cases[cnt++];
        c->name = "Decorated_Prism";
        mg_init(&c->g, 9);
        add_cycle(&c->g, 0, 3);
        add_cycle(&c->g, 3, 3);
        for (uint8_t i = 0; i < 3; i++) mg_add_edge(&c->g, i, (uint8_t)(3 + i));
        mg_add_edge(&c->g, 0, 1); /* parallel edge */
        mg_add_edge(&c->g, 2, 6); /* bridge */
        add_cycle(&c->g, 6, 3);
        mg_add_edge(&c->g, 7, 7); /* self-loop */
        c->expected_spanning_trees = -1;
    }

    /* 8: Wagner Mobius ladder M4 (n=8, m=12, trees=392) */
    if (cnt < max_cases) {
        TutteCase *c = &cases[cnt++];
        c->name = "Wagner_M4";
        mg_init(&c->g, 8);
        add_cycle(&c->g, 0, 8);
        for (uint8_t i = 0; i < 4; i++) mg_add_edge(&c->g, i, (uint8_t)(i + 4));
        c->expected_spanning_trees = 392;
    }

    return cnt;
}
