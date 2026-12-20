#include "mac_grid.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

static float smoothstep_sdf(float sdf, float width) {
    if (sdf <= -width) return 1.0f;
    if (sdf >= width) return 0.0f;
    float t = (width - sdf) / (2.0f * width);
    return t * t * (3.0f - 2.0f * t);
}

static float obstacle_sdf(float x, float y, ObstacleKind obst) {
    if (obst == OBST_CYLINDER) {
        float cx = 1.25f;
        float cy = 1.20f;
        float r = 0.28f;
        float dx = x - cx;
        float dy = y - cy;
        return sqrtf(dx * dx + dy * dy) - r;
    } else {
        /* Streamlined bluff bridge deck box with beveled leading/trailing edges */
        float cx = 1.30f;
        float cy = 1.20f;
        float hx = 0.42f;
        float hy = 0.16f;
        float dx = fabsf(x - cx) - hx;
        float dy = fabsf(y - cy) - hy;
        float ox = dx > 0.0f ? dx : 0.0f;
        float oy = dy > 0.0f ? dy : 0.0f;
        float inner = dx > dy ? dx : dy;
        float box_sdf = sqrtf(ox * ox + oy * oy) + (inner < 0.0f ? inner : 0.0f);
        return box_sdf - 0.03f;
    }
}

void mac_grid_build_obstacle(MacGrid *g, ObstacleKind obst) {
    float dx = g->dx;
    for (int j = 0; j < NY; j++) {
        float yc = ((float)j + 0.5f) * dx;
        for (int i = 0; i <= NX; i++) {
            float xu = (float)i * dx;
            float sdf = obstacle_sdf(xu, yc, obst);
            g->mask_u[j * U_STRIDE + i] = smoothstep_sdf(sdf, 0.75f * dx);
        }
    }
    for (int j = 0; j <= NY; j++) {
        float yv = (float)j * dx;
        for (int i = 0; i < NX; i++) {
            float xc = ((float)i + 0.5f) * dx;
            float sdf = obstacle_sdf(xc, yv, obst);
            g->mask_v[j * NX + i] = smoothstep_sdf(sdf, 0.75f * dx);
        }
    }
}

MacGrid *mac_grid_create(ObstacleKind obst, float reynolds) {
    MacGrid *g = (MacGrid *)glorp_calloc(1, sizeof(MacGrid));
    g->u = (float *)glorp_calloc(U_COUNT, sizeof(float));
    g->v = (float *)glorp_calloc(V_COUNT, sizeof(float));
    g->u_star = (float *)glorp_calloc(U_COUNT, sizeof(float));
    g->v_star = (float *)glorp_calloc(V_COUNT, sizeof(float));
    g->p = (float *)glorp_calloc(CELL_COUNT, sizeof(float));
    g->rhs = (float *)glorp_calloc(CELL_COUNT, sizeof(float));
    g->vort = (float *)glorp_calloc(CELL_COUNT, sizeof(float));
    g->mask_u = (float *)glorp_calloc(U_COUNT, sizeof(float));
    g->mask_v = (float *)glorp_calloc(V_COUNT, sizeof(float));

    g->dx = 0.05f;
    g->inv_dx = 20.0f;
    g->u_in = 1.0f;
    /* Characteristic width D ~ 0.56 m => nu = U_in * D / Re */
    g->nu = (g->u_in * 0.56f) / reynolds;
    g->dt = 0.014f;

    mac_grid_build_obstacle(g, obst);

    /* Initialize potential-like inflow everywhere outside obstacle */
    for (int j = 0; j < NY; j++) {
        float yc = ((float)j + 0.5f) * g->dx;
        float asym = 0.06f * sinf(6.2831853f * yc / ((float)NY * g->dx));
        for (int i = 0; i <= NX; i++) {
            int idx = j * U_STRIDE + i;
            float m = g->mask_u[idx];
            g->u[idx] = (1.0f - m) * g->u_in;
            g->u_star[idx] = g->u[idx];
        }
        if (j < NY) {
            for (int i = 0; i < NX; i++) {
                int idx = j * NX + i;
                /* Tiny initial asymmetric cross-flow behind obstacle to break symmetry cleanly */
                if (i >= 28 && i <= 42) {
                    g->v[idx] = (1.0f - g->mask_v[idx]) * asym;
                }
            }
        }
    }
    return g;
}
