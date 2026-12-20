module influence;
import types;

struct InfluenceMap
{
    float[types::MAP_CELLS] power0;        // Faction 0 presence
    float[types::MAP_CELLS] power1;        // Faction 1 presence
    float[types::MAP_CELLS] tmp;           // Diffusion scratch buffer
    float[types::MAP_CELLS] tension;       // Frontline contention min(p0, p1)
    float[types::MAP_CELLS] control;       // Net control p0 - p1
    float[types::MAP_CELLS] vulnerability; // Faction 0 vulnerability (p1 - 0.65 * p0)
}

fn void clear_layer(float* arr)
{
    float[<4>] vzero = { 0.0f, 0.0f, 0.0f, 0.0f };
    for (int i = 0; i < types::MAP_CELLS; i += 4)
    {
        *((float[<4>]*)&arr[i]) = vzero;
    }
}

// 4-wide SIMD128 separable diffusion blur (horizontal + vertical passes) with wall attenuation
fn void diffuse_layer_simd(float* src, float* tmp, types::Battlefield* bf)
{
    const float[<4>] W_CENTER = { 0.50f, 0.50f, 0.50f, 0.50f };
    const float[<4>] W_SIDE   = { 0.25f, 0.25f, 0.25f, 0.25f };
    const float[<4>] DECAY    = { 0.94f, 0.94f, 0.94f, 0.94f };

    // Horizontal pass
    for (int y = 0; y < types::MAP_H; y++)
    {
        int row = y * types::MAP_W;
        tmp[row] = src[row] * 0.5f;
        tmp[row + types::MAP_W - 1] = src[row + types::MAP_W - 1] * 0.5f;
        for (int x = 1; x < types::MAP_W - 4; x += 4)
        {
            float[<4>] vl = { src[row + x - 1], src[row + x],     src[row + x + 1], src[row + x + 2] };
            float[<4>] vc = { src[row + x],     src[row + x + 1], src[row + x + 2], src[row + x + 3] };
            float[<4>] vr = { src[row + x + 1], src[row + x + 2], src[row + x + 3], src[row + x + 4] };
            float[<4>] res = (vc * W_CENTER + (vl + vr) * W_SIDE) * DECAY;
            tmp[row + x]     = res[0];
            tmp[row + x + 1] = res[1];
            tmp[row + x + 2] = res[2];
            tmp[row + x + 3] = res[3];
        }
        for (int x = types::MAP_W - 4; x < types::MAP_W - 1; x++)
        {
            tmp[row + x] = (src[row + x] * 0.5f + (src[row + x - 1] + src[row + x + 1]) * 0.25f) * 0.94f;
        }
    }

    // Vertical pass with SIMD128 4-column vector loads/stores
    for (int y = 1; y < types::MAP_H - 1; y++)
    {
        int r_up = (y - 1) * types::MAP_W;
        int r_c  = y * types::MAP_W;
        int r_dn = (y + 1) * types::MAP_W;
        for (int x = 0; x < types::MAP_W; x += 4)
        {
            float[<4>] vu = *((float[<4>]*)&tmp[r_up + x]);
            float[<4>] vc = *((float[<4>]*)&tmp[r_c  + x]);
            float[<4>] vd = *((float[<4>]*)&tmp[r_dn + x]);
            float[<4>] res = vc * W_CENTER + (vu + vd) * W_SIDE;
            // Dampen influence across impassable walls
            for (int k = 0; k < 4; k++)
            {
                if (bf.terrain[r_c + x + k] == types::TERRAIN_WALL) res[k] *= 0.15f;
            }
            *((float[<4>]*)&src[r_c + x]) = res;
        }
    }
}

fn void update_influence_map(InfluenceMap* im, types::Battlefield* bf)
{
    clear_layer(&im.power0[0]);
    clear_layer(&im.power1[0]);

    // 1. Stamp living unit combat power & range projection
    for (int i = 0; i < types::NUM_UNITS; i++)
    {
        types::Unit* u = &bf.units[i];
        if (u.alive == 0) continue;
        int cx = (int)u.pos.x;
        int cy = (int)u.pos.y;
        if (cx < 1 || cx >= types::MAP_W - 1 || cy < 1 || cy >= types::MAP_H - 1) continue;

        float strength = (u.hp / u.max_hp) * (0.6f + u.attack_dmg * 0.05f);
        if (bf.terrain[cy * types::MAP_W + cx] == types::TERRAIN_HILL) strength *= 1.25f;
        if (bf.terrain[cy * types::MAP_W + cx] == types::TERRAIN_FORTRESS) strength *= 1.35f;

        float* dst = u.faction == 0 ? &im.power0[0] : &im.power1[0];
        // Stamp 3x3 tactical footprint
        for (int dy = -1; dy <= 1; dy++)
        {
            for (int dx = -1; dx <= 1; dx++)
            {
                float w = (dx == 0 && dy == 0) ? 1.0f : ((dx == 0 || dy == 0) ? 0.55f : 0.30f);
                dst[(cy + dy) * types::MAP_W + (cx + dx)] += strength * w;
            }
        }
    }

    // 2. Two SIMD128 separable diffusion passes to radiate tactical threat zones
    diffuse_layer_simd(&im.power0[0], &im.tmp[0], bf);
    diffuse_layer_simd(&im.power0[0], &im.tmp[0], bf);
    diffuse_layer_simd(&im.power1[0], &im.tmp[0], bf);
    diffuse_layer_simd(&im.power1[0], &im.tmp[0], bf);

    // 3. Vectorized SIMD128 synthesis of Tension, Control, and Vulnerability layers
    const float[<4>] V_ALPHA = { 0.65f, 0.65f, 0.65f, 0.65f };
    for (int i = 0; i < types::MAP_CELLS; i += 4)
    {
        float[<4>] p0 = *((float[<4>]*)&im.power0[i]);
        float[<4>] p1 = *((float[<4>]*)&im.power1[i]);
        float[<4>] ctrl = p0 - p1;
        float[<4>] vuln = p1 - p0 * V_ALPHA;
        float[<4>] tens;
        for (int k = 0; k < 4; k++)
        {
            tens[k] = p0[k] < p1[k] ? p0[k] : p1[k];
        }
        *((float[<4>]*)&im.control[i])       = ctrl;
        *((float[<4>]*)&im.vulnerability[i]) = vuln;
        *((float[<4>]*)&im.tension[i])       = tens;
    }

    // 4. Update objective ownership from strategic control layer
    for (int o = 0; o < 5; o++)
    {
        int ox = (int)bf.objectives[o].x;
        int oy = (int)bf.objectives[o].y;
        float c = im.control[oy * types::MAP_W + ox];
        if (c > 0.35f)
        {
            bf.objective_owner[o] = 0;
        }
        else if (c < -0.35f)
        {
            bf.objective_owner[o] = 1;
        }
    }
}

fn float sample_threat(InfluenceMap* im, char faction, int x, int y) @inline
{
    if (x < 0 || x >= types::MAP_W || y < 0 || y >= types::MAP_H) return 0.0f;
    int idx = y * types::MAP_W + x;
    return faction == 0 ? im.power1[idx] : im.power0[idx];
}

fn float sample_friendly(InfluenceMap* im, char faction, int x, int y) @inline
{
    if (x < 0 || x >= types::MAP_W || y < 0 || y >= types::MAP_H) return 0.0f;
    int idx = y * types::MAP_W + x;
    return faction == 0 ? im.power0[idx] : im.power1[idx];
}

// Spatial tactical query: find lowest-threat flanking bridge/objective for a squad
fn types::Vec2 find_best_flank_target(InfluenceMap* im, types::Battlefield* bf, char faction, types::Vec2 from)
{
    float best_score = -1e9f;
    types::Vec2 best = bf.objectives[1];
    for (int o = 0; o < 5; o++)
    {
        types::Vec2 cand = bf.objectives[o];
        int ox = (int)cand.x;
        int oy = (int)cand.y;
        float enemy_t = sample_threat(im, faction, ox, oy);
        float friend_t = sample_friendly(im, faction, ox, oy);
        float dist = types::vec2_len(types::vec2_sub(cand, from));
        float owner_bonus = bf.objective_owner[o] == (int)faction ? -1.5f : 3.0f;
        float score = owner_bonus + friend_t * 0.6f - enemy_t * 1.15f - dist * 0.06f;
        if (score > best_score)
        {
            best_score = score;
            best = cand;
        }
    }
    return best;
}

// Spatial tactical query: find safest friendly rally point behind lines
fn types::Vec2 find_safest_rally(InfluenceMap* im, types::Battlefield* bf, char faction)
{
    int x_start = faction == 0 ? 4 : 46;
    int x_end   = faction == 0 ? 18 : 60;
    float best_score = -1e9f;
    types::Vec2 best = faction == 0 ? (types::Vec2){ 8.0f, 32.0f } : (types::Vec2){ 55.0f, 32.0f };
    for (int y = 8; y < types::MAP_H - 8; y += 4)
    {
        for (int x = x_start; x < x_end; x += 2)
        {
            if (!types::is_walkable(bf, x, y)) continue;
            float sc = sample_friendly(im, faction, x, y) * 1.2f - sample_threat(im, faction, x, y) * 3.0f;
            if (bf.terrain[y * types::MAP_W + x] == types::TERRAIN_FORTRESS) sc += 2.5f;
            if (sc > best_score)
            {
                best_score = sc;
                best = { (float)x + 0.5f, (float)y + 0.5f };
            }
        }
    }
    return best;
}
