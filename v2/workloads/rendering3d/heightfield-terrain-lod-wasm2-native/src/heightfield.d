module heightfield;

import math3d;

@nogc nothrow:

enum int CELLS = 128;
enum int GRID_SIZE = CELLS + 1; // 129
enum int GRID_VERTS = GRID_SIZE * GRID_SIZE; // 16641
enum int HORIZON_DIRS = 8;
enum float CELL_SCALE = 2.0f;
enum float HEIGHT_SCALE = 36.0f;

struct Heightfield {
    float[GRID_VERTS] heights;
    Vec3[GRID_VERTS] normals;
    ubyte[HORIZON_DIRS][GRID_VERTS] horizon_tan; // quantized atan(max_slope) / (PI/2) -> [0..255]
}

private float hash2d(int ix, int iz) {
    uint n = cast(uint)(ix * 374761393 + iz * 668265263);
    n = (n ^ (n >> 13)) * 1274126177u;
    n = n ^ (n >> 16);
    return cast(float)(n & 0xFFFFu) / 65535.0f;
}

private float value_noise(float x, float z) {
    int ix = d_floori(x);
    int iz = d_floori(z);
    float fx = x - cast(float)ix;
    float fz = z - cast(float)iz;
    float ux = fx * fx * (3.0f - 2.0f * fx);
    float uz = fz * fz * (3.0f - 2.0f * fz);

    float a = hash2d(ix, iz);
    float b = hash2d(ix + 1, iz);
    float c = hash2d(ix, iz + 1);
    float d = hash2d(ix + 1, iz + 1);
    return d_lerpf(d_lerpf(a, b, ux), d_lerpf(c, d, ux), uz);
}

private float fbm_ridged(float x, float z) {
    float sum = 0.0f;
    float amp = 0.52f;
    float freq = 1.0f;
    float weight = 1.0f;
    for (int oct = 0; oct < 5; oct++) {
        float n = value_noise(x * freq, z * freq);
        // Ridged multifractal fold
        float ridge = 1.0f - d_fabsf(2.0f * n - 1.0f);
        ridge = ridge * ridge * weight;
        weight = d_clampf(ridge * 1.6f, 0.2f, 1.0f);
        sum += ridge * amp;
        freq *= 2.07f;
        amp *= 0.48f;
    }
    return sum;
}

void generate_heightfield(Heightfield* hf) {
    // 1. Synthesize multi-ridge alpine terrain with central basin & twin peaks
    for (int z = 0; z < GRID_SIZE; z++) {
        float nz = cast(float)z / cast(float)CELLS;
        for (int x = 0; x < GRID_SIZE; x++) {
            float nx = cast(float)x / cast(float)CELLS;
            float base = fbm_ridged(nx * 4.2f + 1.3f, nz * 4.2f + 2.7f);
            float detail = value_noise(nx * 14.0f + 5.1f, nz * 14.0f + 9.4f) * 0.14f;

            // Sculpt two dramatic mountain ridges and a winding valley
            float dx1 = nx - 0.32f;
            float dz1 = nz - 0.35f;
            float peak1 = 0.72f * d_expf(-(dx1 * dx1 + dz1 * dz1) * 14.0f);

            float dx2 = nx - 0.72f;
            float dz2 = nz - 0.68f;
            float peak2 = 0.85f * d_expf(-(dx2 * dx2 + dz2 * dz2) * 11.0f);

            float valley = 0.28f * d_expf(-((nx - 0.5f + 0.18f * d_sinf(nz * 6.0f)) * (nx - 0.5f + 0.18f * d_sinf(nz * 6.0f))) * 22.0f);

            float h = (base * 0.62f + detail + peak1 + peak2 - valley) * HEIGHT_SCALE;
            if (h < 0.5f) h = 0.5f;
            hf.heights[z * GRID_SIZE + x] = h;
        }
    }

    // 2. Compute smooth central-difference surface normals
    for (int z = 0; z < GRID_SIZE; z++) {
        int zm = z > 0 ? z - 1 : 0;
        int zp = z < CELLS ? z + 1 : CELLS;
        float dz_dist = cast(float)(zp - zm) * CELL_SCALE;
        for (int x = 0; x < GRID_SIZE; x++) {
            int xm = x > 0 ? x - 1 : 0;
            int xp = x < CELLS ? x + 1 : CELLS;
            float dx_dist = cast(float)(xp - xm) * CELL_SCALE;
            float hx0 = hf.heights[z * GRID_SIZE + xm];
            float hx1 = hf.heights[z * GRID_SIZE + xp];
            float hz0 = hf.heights[zm * GRID_SIZE + x];
            float hz1 = hf.heights[zp * GRID_SIZE + x];
            float dhdx = (hx1 - hx0) / dx_dist;
            float dhdz = (hz1 - hz0) / dz_dist;
            hf.normals[z * GRID_SIZE + x] = v3_norm(v3(-dhdx, 1.0f, -dhdz));
        }
    }

    // 3. Precompute 8-azimuth horizon-map angles (Max's horizon mapping)
    static immutable int[HORIZON_DIRS] dir_dx = [1, 1, 0, -1, -1, -1, 0, 1];
    static immutable int[HORIZON_DIRS] dir_dz = [0, 1, 1, 1, 0, -1, -1, -1];
    static immutable float[HORIZON_DIRS] dir_step = [
        CELL_SCALE, CELL_SCALE * 1.41421356f,
        CELL_SCALE, CELL_SCALE * 1.41421356f,
        CELL_SCALE, CELL_SCALE * 1.41421356f,
        CELL_SCALE, CELL_SCALE * 1.41421356f
    ];

    enum int HORIZON_RADIUS = 20;
    for (int z = 0; z < GRID_SIZE; z++) {
        for (int x = 0; x < GRID_SIZE; x++) {
            float h0 = hf.heights[z * GRID_SIZE + x];
            int idx = z * GRID_SIZE + x;
            for (int d = 0; d < HORIZON_DIRS; d++) {
                float max_slope = 0.0f;
                int sx = dir_dx[d];
                int sz = dir_dz[d];
                float step_len = dir_step[d];
                for (int k = 1; k <= HORIZON_RADIUS; k++) {
                    int nx = x + sx * k;
                    int nz = z + sz * k;
                    if (nx < 0 || nx > CELLS || nz < 0 || nz > CELLS) break;
                    float dh = hf.heights[nz * GRID_SIZE + nx] - h0;
                    if (dh > 0.0f) {
                        float slope = dh / (cast(float)k * step_len);
                        if (slope > max_slope) max_slope = slope;
                    }
                }
                float angle = d_atanf(max_slope); // [0 .. PI/2]
                float q = d_clampf(angle / HALF_PI_F, 0.0f, 1.0f);
                hf.horizon_tan[idx][d] = cast(ubyte)(q * 255.0f + 0.5f);
            }
        }
    }
}

float sample_height_bilinear(const Heightfield* hf, float wx, float wz) {
    float gx = d_clampf(wx / CELL_SCALE, 0.0f, cast(float)CELLS);
    float gz = d_clampf(wz / CELL_SCALE, 0.0f, cast(float)CELLS);
    int x0 = cast(int)gx;
    int z0 = cast(int)gz;
    int x1 = x0 < CELLS ? x0 + 1 : CELLS;
    int z1 = z0 < CELLS ? z0 + 1 : CELLS;
    float fx = gx - cast(float)x0;
    float fz = gz - cast(float)z0;
    float h00 = hf.heights[z0 * GRID_SIZE + x0];
    float h10 = hf.heights[z0 * GRID_SIZE + x1];
    float h01 = hf.heights[z1 * GRID_SIZE + x0];
    float h11 = hf.heights[z1 * GRID_SIZE + x1];
    return d_lerpf(d_lerpf(h00, h10, fx), d_lerpf(h01, h11, fx), fz);
}

float sample_horizon_shadow(const Heightfield* hf, float wx, float wz, Vec3 sun_dir) {
    float gx = d_clampf(wx / CELL_SCALE, 0.0f, cast(float)CELLS);
    float gz = d_clampf(wz / CELL_SCALE, 0.0f, cast(float)CELLS);
    int x0 = cast(int)gx;
    int z0 = cast(int)gz;
    int x1 = x0 < CELLS ? x0 + 1 : CELLS;
    int z1 = z0 < CELLS ? z0 + 1 : CELLS;
    float fx = gx - cast(float)x0;
    float fz = gz - cast(float)z0;

    // Azimuth angle in [0, 2*PI) matching dir_dx/dir_dz
    float az = d_atan2f(sun_dir.z, sun_dir.x);
    if (az < 0.0f) az += TWO_PI_F;
    float dir_f = (az / TWO_PI_F) * cast(float)HORIZON_DIRS;
    int d0 = cast(int)dir_f & 7;
    int d1 = (d0 + 1) & 7;
    float fd = dir_f - cast(float)(cast(int)dir_f);

    float h00 = d_lerpf(
        cast(float)hf.horizon_tan[z0 * GRID_SIZE + x0][d0],
        cast(float)hf.horizon_tan[z0 * GRID_SIZE + x0][d1], fd);
    float h10 = d_lerpf(
        cast(float)hf.horizon_tan[z0 * GRID_SIZE + x1][d0],
        cast(float)hf.horizon_tan[z0 * GRID_SIZE + x1][d1], fd);
    float h01 = d_lerpf(
        cast(float)hf.horizon_tan[z1 * GRID_SIZE + x0][d0],
        cast(float)hf.horizon_tan[z1 * GRID_SIZE + x0][d1], fd);
    float h11 = d_lerpf(
        cast(float)hf.horizon_tan[z1 * GRID_SIZE + x1][d0],
        cast(float)hf.horizon_tan[z1 * GRID_SIZE + x1][d1], fd);

    float horizon_q = d_lerpf(d_lerpf(h00, h10, fx), d_lerpf(h01, h11, fx), fz) / 255.0f;
    float horizon_angle = horizon_q * HALF_PI_F;
    float horiz_len = d_sqrtf(sun_dir.x * sun_dir.x + sun_dir.z * sun_dir.z);
    float sun_elev = d_atan2f(sun_dir.y, horiz_len);

    // Smooth penumbra around horizon crossing
    return d_smoothstep(horizon_angle - 0.09f, horizon_angle + 0.09f, sun_elev);
}
