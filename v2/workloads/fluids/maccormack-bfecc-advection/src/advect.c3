module advect;

const int NX = 64;
const int NY = 64;
const int NCELLS = NX * NY;

struct FluidGrid
{
    float[NCELLS] u;
    float[NCELLS] v;
    float[NCELLS] u_tmp;
    float[NCELLS] v_tmp;
    float[NCELLS] phi;
    float[NCELLS] phi_fwd;
    float[NCELLS] phi_bwd;
    float[NCELLS] div;
    float[NCELLS] press;
    float[NCELLS] curl;
}

fn float clampf(float x, float lo, float hi) @inline
{
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

fn float fabsf_c3(float x) @inline
{
    return x < 0.0 ? -x : x;
}

fn float[<4>] vec_min4(float[<4>] a, float[<4>] b) @inline
{
    float[<4>] out;
    for (int i = 0; i < 4; i++) out[i] = a[i] < b[i] ? a[i] : b[i];
    return out;
}

fn float[<4>] vec_max4(float[<4>] a, float[<4>] b) @inline
{
    float[<4>] out;
    for (int i = 0; i < 4; i++) out[i] = a[i] > b[i] ? a[i] : b[i];
    return out;
}

fn float sample_bilinear(float* f, float x, float y, float* out_min, float* out_max) @inline
{
    float cx = clampf(x, 0.5f, (float)(NX - 1) - 0.5f);
    float cy = clampf(y, 0.5f, (float)(NY - 1) - 0.5f);
    int x0 = (int)cx;
    int y0 = (int)cy;
    if (x0 >= NX - 1) x0 = NX - 2;
    if (y0 >= NY - 1) y0 = NY - 2;
    int x1 = x0 + 1;
    int y1 = y0 + 1;
    float tx = cx - (float)x0;
    float ty = cy - (float)y0;

    float f00 = f[y0 * NX + x0];
    float f10 = f[y0 * NX + x1];
    float f01 = f[y1 * NX + x0];
    float f11 = f[y1 * NX + x1];

    float mn = f00;
    if (f10 < mn) mn = f10;
    if (f01 < mn) mn = f01;
    if (f11 < mn) mn = f11;
    *out_min = mn;

    float mx = f00;
    if (f10 > mx) mx = f10;
    if (f01 > mx) mx = f01;
    if (f11 > mx) mx = f11;
    *out_max = mx;

    float top = f00 + tx * (f10 - f00);
    float bot = f01 + tx * (f11 - f01);
    return top + ty * (bot - top);
}

fn void semi_lagrangian(float* src, float* u, float* v, float* dst, float dt)
{
    float mn, mx;
    for (int y = 0; y < NY; y++)
    {
        for (int x = 0; x < NX; x++)
        {
            int idx = y * NX + x;
            float px = (float)x - dt * u[idx];
            float py = (float)y - dt * v[idx];
            dst[idx] = sample_bilinear(src, px, py, &mn, &mx);
        }
    }
}

fn void maccormack_advect(float* src, float* fwd, float* bwd, float* u, float* v, float* dst, float dt)
{
    // Step 1: Forward semi-Lagrangian prediction
    semi_lagrangian(src, u, v, fwd, dt);
    // Step 2: Backward semi-Lagrangian reconstruction
    semi_lagrangian(fwd, u, v, bwd, -dt);

    // Step 3: Error correction using 4-lane SIMD vectors, then donor-cell extrema clamp
    float[<4>] half_v = { 0.5f, 0.5f, 0.5f, 0.5f };
    for (int idx = 0; idx < NCELLS; idx += 4)
    {
        float[<4>] s0 = { src[idx], src[idx + 1], src[idx + 2], src[idx + 3] };
        float[<4>] f1 = { fwd[idx], fwd[idx + 1], fwd[idx + 2], fwd[idx + 3] };
        float[<4>] b0 = { bwd[idx], bwd[idx + 1], bwd[idx + 2], bwd[idx + 3] };
        float[<4>] corr = f1 + half_v * (s0 - b0);
        dst[idx]     = corr[0];
        dst[idx + 1] = corr[1];
        dst[idx + 2] = corr[2];
        dst[idx + 3] = corr[3];
    }

    // Step 4: Donor-cell min/max limiter clamp to prevent Gibbs overshoot
    for (int y = 0; y < NY; y++)
    {
        for (int x = 0; x < NX; x++)
        {
            int idx = y * NX + x;
            float px = (float)x - dt * u[idx];
            float py = (float)y - dt * v[idx];
            float mn, mx;
            sample_bilinear(src, px, py, &mn, &mx);
            float val = dst[idx];
            if (val < mn || val > mx)
            {
                dst[idx] = fwd[idx];
            }
        }
    }
}

fn void add_vorticity_and_buoyancy(FluidGrid* g, float dt)
{
    for (int y = 1; y < NY - 1; y++)
    {
        for (int x = 1; x < NX - 1; x++)
        {
            int idx = y * NX + x;
            float dvdx = 0.5f * (g.v[idx + 1] - g.v[idx - 1]);
            float dudy = 0.5f * (g.u[idx + NX] - g.u[idx - NX]);
            g.curl[idx] = dvdx - dudy;
        }
    }

    for (int y = 2; y < NY - 2; y++)
    {
        for (int x = 2; x < NX - 2; x++)
        {
            int idx = y * NX + x;
            float gx = 0.5f * (fabsf_c3(g.curl[idx + 1]) - fabsf_c3(g.curl[idx - 1]));
            float gy = 0.5f * (fabsf_c3(g.curl[idx + NX]) - fabsf_c3(g.curl[idx - NX]));
            float len = gx * gx + gy * gy;
            if (len > 1e-8f)
            {
                // Fast inverse sqrt approximation refined by 1 Newton step
                float inv = 1.0f / (len + 0.05f);
                float nx = gx * inv;
                float ny = gy * inv;
                float c = g.curl[idx];
                g.u[idx] += dt * 0.12f * (ny * c);
                g.v[idx] += dt * 0.12f * (-nx * c);
            }
            // Mild thermal buoyancy from scalar smoke concentration
            g.v[idx] += dt * 0.06f * g.phi[idx];
        }
    }
}

fn void project(FluidGrid* g)
{
    for (int y = 1; y < NY - 1; y++)
    {
        for (int x = 1; x < NX - 1; x++)
        {
            int idx = y * NX + x;
            g.div[idx] = -0.5f * (g.u[idx + 1] - g.u[idx - 1] + g.v[idx + NX] - g.v[idx - NX]);
            g.press[idx] = 0.0f;
        }
    }

    float[<4>] q25 = { 0.25f, 0.25f, 0.25f, 0.25f };
    for (int iter = 0; iter < 14; iter++)
    {
        for (int y = 1; y < NY - 1; y++)
        {
            for (int x = 4; x < NX - 4; x += 4)
            {
                int idx = y * NX + x;
                float[<4>] d = { g.div[idx], g.div[idx + 1], g.div[idx + 2], g.div[idx + 3] };
                float[<4>] pl = { g.press[idx - 1], g.press[idx], g.press[idx + 1], g.press[idx + 2] };
                float[<4>] pr = { g.press[idx + 1], g.press[idx + 2], g.press[idx + 3], g.press[idx + 4] };
                float[<4>] pb = { g.press[idx - NX], g.press[idx - NX + 1], g.press[idx - NX + 2], g.press[idx - NX + 3] };
                float[<4>] pt = { g.press[idx + NX], g.press[idx + NX + 1], g.press[idx + NX + 2], g.press[idx + NX + 3] };
                float[<4>] np = (d + pl + pr + pb + pt) * q25;
                g.press[idx]     = np[0];
                g.press[idx + 1] = np[1];
                g.press[idx + 2] = np[2];
                g.press[idx + 3] = np[3];
            }
            for (int x = 1; x < 4; x++)
            {
                int idx = y * NX + x;
                g.press[idx] = 0.25f * (g.div[idx] + g.press[idx - 1] + g.press[idx + 1] + g.press[idx - NX] + g.press[idx + NX]);
            }
            for (int x = NX - 4; x < NX - 1; x++)
            {
                int idx = y * NX + x;
                g.press[idx] = 0.25f * (g.div[idx] + g.press[idx - 1] + g.press[idx + 1] + g.press[idx - NX] + g.press[idx + NX]);
            }
        }
    }

    for (int y = 1; y < NY - 1; y++)
    {
        for (int x = 1; x < NX - 1; x++)
        {
            int idx = y * NX + x;
            g.u[idx] -= 0.5f * (g.press[idx + 1] - g.press[idx - 1]);
            g.v[idx] -= 0.5f * (g.press[idx + NX] - g.press[idx - NX]);
        }
    }
    // No-slip box walls
    for (int x = 0; x < NX; x++)
    {
        g.u[x] = 0.0f; g.v[x] = 0.0f;
        g.u[(NY - 1) * NX + x] = 0.0f; g.v[(NY - 1) * NX + x] = 0.0f;
    }
    for (int y = 0; y < NY; y++)
    {
        g.u[y * NX] = 0.0f; g.v[y * NX] = 0.0f;
        g.u[y * NX + (NX - 1)] = 0.0f; g.v[y * NX + (NX - 1)] = 0.0f;
    }
}

fn void init_grid(FluidGrid* g)
{
    for (int i = 0; i < NCELLS; i++)
    {
        g.u[i] = 0.0f;
        g.v[i] = 0.0f;
        g.u_tmp[i] = 0.0f;
        g.v_tmp[i] = 0.0f;
        g.phi[i] = 0.0f;
        g.phi_fwd[i] = 0.0f;
        g.phi_bwd[i] = 0.0f;
        g.div[i] = 0.0f;
        g.press[i] = 0.0f;
        g.curl[i] = 0.0f;
    }

    // Initialize Zalesak slotted disk + swirling Taylor-Green vortex pair
    for (int y = 0; y < NY; y++)
    {
        float ny = ((float)y - 31.5f) / 32.0f;
        for (int x = 0; x < NX; x++)
        {
            float nx = ((float)x - 31.5f) / 32.0f;
            int idx = y * NX + x;

            // Divergence-free swirling double-gyre velocity
            g.u[idx] = -ny * 1.4f * (1.0f - nx * nx);
            g.v[idx] =  nx * 1.4f * (1.0f - ny * ny);

            // Slotted disk centered at (32, 44) with radius 11, plus secondary plume at (32, 16)
            int dx = x - 32;
            int dy = y - 44;
            bool in_disk = (dx * dx + dy * dy <= 121);
            bool in_slot = (dx >= -2 && dx <= 2 && dy <= 4);
            if (in_disk && !in_slot)
            {
                g.phi[idx] = 1.0f;
            }
            int px = x - 32;
            int py = y - 16;
            if (px * px + py * py <= 49)
            {
                g.phi[idx] = 0.85f;
            }
        }
    }
    project(g);
}

fn void step_grid(FluidGrid* g, int steps, float dt)
{
    for (int s = 0; s < steps; s++)
    {
        add_vorticity_and_buoyancy(g, dt);
        project(g);

        // Advect u and v with MacCormack
        maccormack_advect(&g.u[0], &g.phi_fwd[0], &g.phi_bwd[0], &g.u[0], &g.v[0], &g.u_tmp[0], dt);
        maccormack_advect(&g.v[0], &g.phi_fwd[0], &g.phi_bwd[0], &g.u[0], &g.v[0], &g.v_tmp[0], dt);
        for (int i = 0; i < NCELLS; i++)
        {
            g.u[i] = g.u_tmp[i];
            g.v[i] = g.v_tmp[i];
        }
        project(g);

        // Advect scalar dye phi with MacCormack
        maccormack_advect(&g.phi[0], &g.phi_fwd[0], &g.phi_bwd[0], &g.u[0], &g.v[0], &g.u_tmp[0], dt);
        for (int i = 0; i < NCELLS; i++)
        {
            g.phi[i] = g.u_tmp[i];
        }
    }
}
