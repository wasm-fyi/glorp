module bridson;

const int MAX_POINTS = 4096;
const int MAX_GRID_DIM = 96;
const int MAX_GRID_CELLS = MAX_GRID_DIM * MAX_GRID_DIM;

struct SamplerState
{
    float width;
    float height;
    float radius;
    float radius_sq;
    float cell_size;
    float inv_cell;
    int gw;
    int gh;
    int point_count;
    int active_count;
    ulong rng;
    float[MAX_POINTS] px;
    float[MAX_POINTS] py;
    int[MAX_POINTS] active;
    int[MAX_GRID_CELLS] grid;
}

fn ulong next_u64(ulong* state) @inline
{
    ulong z = (*state += 0x9e3779b97f4a7c15);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn float next_f01(ulong* state) @inline
{
    ulong u = next_u64(state) >> 40;
    return (float)u * (1.0f / 16777216.0f);
}

fn double cos_pure(double x)
{
    const double PI = 3.14159265358979323846;
    const double TWO_PI = 6.28318530717958647692;
    const double INV_TWO_PI = 0.15915494309189533577;
    long turns = (long)(x * INV_TWO_PI);
    x -= (double)turns * TWO_PI;
    if (x > PI) x -= TWO_PI;
    if (x < -PI) x += TWO_PI;
    double sign = 1.0;
    if (x > PI * 0.5) { x = PI - x; sign = -1.0; }
    else if (x < -PI * 0.5) { x = -PI - x; sign = -1.0; }
    double x2 = x * x;
    return sign * (1.0 + x2 * (-0.5 + x2 * (0.041666667 + x2 * (-0.0013888889 + x2 * 0.000024801587))));
}

fn double sin_pure(double x) @inline
{
    return cos_pure(x - 1.5707963267948966);
}

fn float sqrt_pure(float v) @inline
{
    if (v <= 0.0f) return 0.0f;
    float x = v;
    for (int i = 0; i < 6; i++)
    {
        x = 0.5f * (x + v / x);
    }
    return x;
}

fn void sampler_init(SamplerState* s, float w, float h, float r, ulong seed)
{
    s.width = w;
    s.height = h;
    s.radius = r;
    s.radius_sq = r * r;
    s.cell_size = r * 0.7071067811865475f;
    s.inv_cell = 1.0f / s.cell_size;
    s.gw = (int)(w * s.inv_cell) + 1;
    s.gh = (int)(h * s.inv_cell) + 1;
    if (s.gw > MAX_GRID_DIM) s.gw = MAX_GRID_DIM;
    if (s.gh > MAX_GRID_DIM) s.gh = MAX_GRID_DIM;
    s.point_count = 0;
    s.active_count = 0;
    s.rng = seed;

    int total_cells = s.gw * s.gh;
    for (int i = 0; i < total_cells; i++)
    {
        s.grid[i] = -1;
    }
}

fn bool is_valid_candidate(SamplerState* s, float cx, float cy)
{
    if (cx < 0.0f || cx >= s.width || cy < 0.0f || cy >= s.height) return false;
    int gx = (int)(cx * s.inv_cell);
    int gy = (int)(cy * s.inv_cell);
    if (gx >= s.gw) gx = s.gw - 1;
    if (gy >= s.gh) gy = s.gh - 1;

    int x0 = gx - 2; if (x0 < 0) x0 = 0;
    int y0 = gy - 2; if (y0 < 0) y0 = 0;
    int x1 = gx + 2; if (x1 >= s.gw) x1 = s.gw - 1;
    int y1 = gy + 2; if (y1 >= s.gh) y1 = s.gh - 1;

    float r2 = s.radius_sq;
    for (int yy = y0; yy <= y1; yy++)
    {
        int row = yy * s.gw;
        for (int xx = x0; xx <= x1; xx++)
        {
            int idx = s.grid[row + xx];
            if (idx >= 0)
            {
                float dx = s.px[idx] - cx;
                float dy = s.py[idx] - cy;
                if (dx * dx + dy * dy < r2) return false;
            }
        }
    }
    return true;
}

fn void insert_point(SamplerState* s, float x, float y)
{
    if (s.point_count >= MAX_POINTS) return;
    int idx = s.point_count++;
    s.px[idx] = x;
    s.py[idx] = y;
    s.active[s.active_count++] = idx;

    int gx = (int)(x * s.inv_cell);
    int gy = (int)(y * s.inv_cell);
    if (gx >= s.gw) gx = s.gw - 1;
    if (gy >= s.gh) gy = s.gh - 1;
    s.grid[gy * s.gw + gx] = idx;
}

fn int run_bridson(SamplerState* s, int k_attempts)
{
    const double TWO_PI = 6.28318530717958647692;
    float x0 = (0.25f + 0.5f * next_f01(&s.rng)) * s.width;
    float y0 = (0.25f + 0.5f * next_f01(&s.rng)) * s.height;
    insert_point(s, x0, y0);

    while (s.active_count > 0 && s.point_count < MAX_POINTS)
    {
        int pick = (int)(next_u64(&s.rng) % (ulong)s.active_count);
        int pidx = s.active[pick];
        float bx = s.px[pidx];
        float by = s.py[pidx];

        bool found = false;
        for (int attempt = 0; attempt < k_attempts; attempt++)
        {
            double ang = (double)next_f01(&s.rng) * TWO_PI;
            // Uniform area sampling in annulus [r, 2r]
            float u = next_f01(&s.rng);
            float dist = s.radius * sqrt_pure(1.0f + 3.0f * u);
            float cx = bx + dist * (float)cos_pure(ang);
            float cy = by + dist * (float)sin_pure(ang);

            if (is_valid_candidate(s, cx, cy))
            {
                insert_point(s, cx, cy);
                found = true;
                break;
            }
        }

        if (!found)
        {
            s.active[pick] = s.active[--s.active_count];
        }
    }
    return s.point_count;
}
