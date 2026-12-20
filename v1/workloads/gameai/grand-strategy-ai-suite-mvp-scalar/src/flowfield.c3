module flowfield;
import types;
import influence;

const int FF_HEAP_CAP = types::MAP_CELLS * 4;

struct FlowField
{
    float[types::MAP_CELLS] integration;
    float[types::MAP_CELLS] dir_x;
    float[types::MAP_CELLS] dir_y;
    float[types::MAP_CELLS] tmp_x;
    float[types::MAP_CELLS] tmp_y;
    short[FF_HEAP_CAP] heap_cell;
    float[FF_HEAP_CAP] heap_cost;
    uint builds;
}

fn void ff_push(FlowField* ff, int* hsz, short cell, float cost)
{
    int i = *hsz;
    if (i >= FF_HEAP_CAP) return;
    *hsz = i + 1;
    ff.heap_cell[i] = cell;
    ff.heap_cost[i] = cost;
    while (i > 0)
    {
        int p = (i - 1) >> 1;
        if (ff.heap_cost[p] <= ff.heap_cost[i]) break;
        short tc = ff.heap_cell[p]; ff.heap_cell[p] = ff.heap_cell[i]; ff.heap_cell[i] = tc;
        float tf = ff.heap_cost[p]; ff.heap_cost[p] = ff.heap_cost[i]; ff.heap_cost[i] = tf;
        i = p;
    }
}

fn short ff_pop(FlowField* ff, int* hsz, float* out_cost)
{
    short top = ff.heap_cell[0];
    *out_cost = ff.heap_cost[0];
    int n = *hsz - 1;
    *hsz = n;
    if (n > 0)
    {
        ff.heap_cell[0] = ff.heap_cell[n];
        ff.heap_cost[0] = ff.heap_cost[n];
        int i = 0;
        while (true)
        {
            int l = (i << 1) + 1;
            int r = l + 1;
            int sm = i;
            if (l < n && ff.heap_cost[l] < ff.heap_cost[sm]) sm = l;
            if (r < n && ff.heap_cost[r] < ff.heap_cost[sm]) sm = r;
            if (sm == i) break;
            short tc = ff.heap_cell[i]; ff.heap_cell[i] = ff.heap_cell[sm]; ff.heap_cell[sm] = tc;
            float tf = ff.heap_cost[i]; ff.heap_cost[i] = ff.heap_cost[sm]; ff.heap_cost[sm] = tf;
            i = sm;
        }
    }
    return top;
}

// Multi-goal Dijkstra integration field + gradient steering vector field + SIMD128 smoothing
fn void build_flow_field(FlowField* ff, types::Battlefield* bf, influence::InfluenceMap* im, char faction)
{
    ff.builds++;
    const float[<4>] INF4 = { 1e9f, 1e9f, 1e9f, 1e9f };
    for (int i = 0; i < types::MAP_CELLS; i += 4)
    {
        *((float[<4>]*)&ff.integration[i]) = INF4;
    }

    int hsz = 0;
    // Seed all non-owned strategic objectives as multi-goal sinks
    int seeded = 0;
    for (int o = 0; o < 5; o++)
    {
        if (bf.objective_owner[o] == (int)faction && o < 3) continue;
        int ox = (int)bf.objectives[o].x;
        int oy = (int)bf.objectives[o].y;
        if (!types::is_walkable(bf, ox, oy)) continue;
        int idx = oy * types::MAP_W + ox;
        ff.integration[idx] = 0.0f;
        ff_push(ff, &hsz, (short)idx, 0.0f);
        seeded++;
    }
    if (seeded == 0)
    {
        int ox = (int)bf.objectives[1].x;
        int oy = (int)bf.objectives[1].y;
        int idx = oy * types::MAP_W + ox;
        ff.integration[idx] = 0.0f;
        ff_push(ff, &hsz, (short)idx, 0.0f);
    }

    int[4] dxs = { 1, -1, 0, 0 };
    int[4] dys = { 0, 0, 1, -1 };

    while (hsz > 0)
    {
        float popped_cost = 0.0f;
        int cur = (int)ff_pop(ff, &hsz, &popped_cost);
        float c_cost = ff.integration[cur];
        if (popped_cost > c_cost + 1e-5f) continue;
        int cx = cur % types::MAP_W;
        int cy = cur / types::MAP_W;

        for (int d = 0; d < 4; d++)
        {
            int nx = cx + dxs[d];
            int ny = cy + dys[d];
            if (!types::is_walkable(bf, nx, ny)) continue;
            int nidx = ny * types::MAP_W + nx;
            float threat = influence::sample_threat(im, faction, nx, ny);
            float step = bf.move_cost[nidx] + threat * 0.35f;
            float nc = c_cost + step;
            if (nc < ff.integration[nidx])
            {
                ff.integration[nidx] = nc;
                ff_push(ff, &hsz, (short)nidx, nc);
            }
        }
    }

    // Derive continuous 2D steering vector field via finite-difference descent on integration field
    for (int y = 0; y < types::MAP_H; y++)
    {
        for (int x = 0; x < types::MAP_W; x++)
        {
            int idx = y * types::MAP_W + x;
            if (!types::is_walkable(bf, x, y))
            {
                ff.dir_x[idx] = 0.0f;
                ff.dir_y[idx] = 0.0f;
                continue;
            }
            float cc = ff.integration[idx];
            float cl = (x > 0 && types::is_walkable(bf, x - 1, y)) ? ff.integration[idx - 1] : cc + 4.0f;
            float cr = (x < types::MAP_W - 1 && types::is_walkable(bf, x + 1, y)) ? ff.integration[idx + 1] : cc + 4.0f;
            float cu = (y > 0 && types::is_walkable(bf, x, y - 1)) ? ff.integration[idx - types::MAP_W] : cc + 4.0f;
            float cd = (y < types::MAP_H - 1 && types::is_walkable(bf, x, y + 1)) ? ff.integration[idx + types::MAP_W] : cc + 4.0f;

            types::Vec2 g = types::vec2_norm({ cl - cr, cu - cd });
            ff.dir_x[idx] = g.x;
            ff.dir_y[idx] = g.y;
        }
    }

    // SIMD128 4-wide vector field smoothing pass to reduce grid-axis snapping
    const float[<4>] W_C = { 0.60f, 0.60f, 0.60f, 0.60f };
    const float[<4>] W_N = { 0.20f, 0.20f, 0.20f, 0.20f };
    for (int y = 1; y < types::MAP_H - 1; y++)
    {
        int r_u = (y - 1) * types::MAP_W;
        int r_c = y * types::MAP_W;
        int r_d = (y + 1) * types::MAP_W;
        for (int x = 0; x < types::MAP_W; x += 4)
        {
            float[<4>] vx = *((float[<4>]*)&ff.dir_x[r_c + x]) * W_C
                          + (*((float[<4>]*)&ff.dir_x[r_u + x]) + *((float[<4>]*)&ff.dir_x[r_d + x])) * W_N;
            float[<4>] vy = *((float[<4>]*)&ff.dir_y[r_c + x]) * W_C
                          + (*((float[<4>]*)&ff.dir_y[r_u + x]) + *((float[<4>]*)&ff.dir_y[r_d + x])) * W_N;
            *((float[<4>]*)&ff.tmp_x[r_c + x]) = vx;
            *((float[<4>]*)&ff.tmp_y[r_c + x]) = vy;
        }
    }
    for (int i = types::MAP_W; i < types::MAP_CELLS - types::MAP_W; i++)
    {
        if (bf.move_cost[i] < 100.0f)
        {
            types::Vec2 n = types::vec2_norm({ ff.tmp_x[i], ff.tmp_y[i] });
            ff.dir_x[i] = n.x;
            ff.dir_y[i] = n.y;
        }
    }
}

fn types::Vec2 sample_flow(FlowField* ff, types::Vec2 pos) @inline
{
    int x = (int)types::clamp_f32(pos.x, 1.0f, (float)(types::MAP_W - 2));
    int y = (int)types::clamp_f32(pos.y, 1.0f, (float)(types::MAP_H - 2));
    int idx = y * types::MAP_W + x;
    return { ff.dir_x[idx], ff.dir_y[idx] };
}
