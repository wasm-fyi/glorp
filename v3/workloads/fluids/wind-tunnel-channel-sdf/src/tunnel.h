#ifndef TUNNEL_H
#define TUNNEL_H

#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

#define XXH_INLINE_ALL 0
#include "xxhash.h"

#define NX 48
#define NY 24
#define NZ 24
#define NCELLS (NX * NY * NZ)
#define NU ((NX + 1) * NY * NZ)
#define NV (NX * (NY + 1) * NZ)
#define NW (NX * NY * (NZ + 1))

typedef struct {
    float u[NU];
    float v[NV];
    float w[NW];
    float u_tmp[NU];
    float v_tmp[NV];
    float w_tmp[NW];
    float p[NCELLS];
    float div[NCELLS];
    float phi[NCELLS];       /* 3D Signed Distance Field of CAD vehicle */
    float vol_frac[NCELLS];  /* Fluid volume fraction in cell [0, 1] */
    float ax[NU];            /* Cut-cell x-face fluid aperture [0, 1] */
    float ay[NV];            /* Cut-cell y-face fluid aperture [0, 1] */
    float az[NW];            /* Cut-cell z-face fluid aperture [0, 1] */
    float surf_nx[NCELLS];
    float surf_ny[NCELLS];
    float surf_nz[NCELLS];
    float surf_area[NCELLS];
} TunnelGrid;

typedef struct {
    double cd;
    double cl;
    double front_p_max;
    double rear_p_min;
    double wake_tke;
} AeroResult;

void build_vehicle_sdf(TunnelGrid *g, float fastback_deg, float spoiler_height);
void run_wind_tunnel(TunnelGrid *g, int steps, AeroResult *res);

#endif
