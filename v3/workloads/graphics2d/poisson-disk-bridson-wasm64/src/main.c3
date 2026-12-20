module main;
import bridson;

SamplerState g_state;

fn ulong fnv1a_u64(ulong h, ulong v) @inline
{
    h ^= v;
    return h * 1099511628211;
}

fn bool verify_poisson_invariant(SamplerState* s)
{
    float min_r2 = s.radius_sq * 0.9999f;
    for (int i = 0; i < s.point_count; i++)
    {
        float xi = s.px[i];
        float yi = s.py[i];
        int gx = (int)(xi * s.inv_cell);
        int gy = (int)(yi * s.inv_cell);
        int x0 = gx - 2; if (x0 < 0) x0 = 0;
        int y0 = gy - 2; if (y0 < 0) y0 = 0;
        int x1 = gx + 2; if (x1 >= s.gw) x1 = s.gw - 1;
        int y1 = gy + 2; if (y1 >= s.gh) y1 = s.gh - 1;

        for (int yy = y0; yy <= y1; yy++)
        {
            int row = yy * s.gw;
            for (int xx = x0; xx <= x1; xx++)
            {
                int j = s.grid[row + xx];
                if (j > i)
                {
                    float dx = s.px[j] - xi;
                    float dy = s.py[j] - yi;
                    if (dx * dx + dy * dy < min_r2) return false;
                }
            }
        }
    }
    return true;
}

fn ulong benchmark() @export("benchmark")
{
    ulong h = 14695981039346656037;

    // Pass 1: 512x512 domain, radius = 12.0, k = 30
    bridson::sampler_init(&g_state, 512.0f, 512.0f, 12.0f, 0x243F6A8885A308D3);
    int n1 = bridson::run_bridson(&g_state, 30);
    if (n1 < 500 || !verify_poisson_invariant(&g_state)) return 0xDEAD0001;
    h = fnv1a_u64(h, (ulong)n1);
    for (int i = 0; i < n1; i++)
    {
        h = fnv1a_u64(h, (ulong)(long)(g_state.px[i] * 1000.0f));
        h = fnv1a_u64(h, (ulong)(long)(g_state.py[i] * 1000.0f));
    }

    // Pass 2: 640x480 domain, radius = 10.5, k = 24
    bridson::sampler_init(&g_state, 640.0f, 480.0f, 10.5f, 0x13198A2E03707344);
    int n2 = bridson::run_bridson(&g_state, 24);
    if (n2 < 800 || !verify_poisson_invariant(&g_state)) return 0xDEAD0002;
    h = fnv1a_u64(h, (ulong)n2);
    for (int i = 0; i < n2; i++)
    {
        h = fnv1a_u64(h, (ulong)(long)(g_state.px[i] * 1000.0f));
        h = fnv1a_u64(h, (ulong)(long)(g_state.py[i] * 1000.0f));
    }

    return h;
}
