module orca;
import types;

const int GRID_DIM = 16; // 16x16 spatial cells of 4x4 tiles each
const int GRID_CELLS = GRID_DIM * GRID_DIM;
const int MAX_ORCA_LINES = 24;
const float ORCA_EPS = 1e-5f;
const float TIME_HORIZON = 2.0f;
const float NEIGHBOR_DIST = 4.2f;

struct OrcaLine
{
    types::Vec2 point;
    types::Vec2 direction;
}

struct OrcaSolver
{
    // Linked-list spatial hash grid over all 192 units
    short[GRID_CELLS] cell_head;
    short[types::NUM_UNITS] unit_next;
    OrcaLine[MAX_ORCA_LINES] lines;
    OrcaLine[MAX_ORCA_LINES] proj_lines;
    types::Vec2[types::NUM_UNITS] new_vel;
    uint lp1_calls;
    uint lp3_fallbacks;
    uint constraints_built;
}

fn void rebuild_spatial_grid(OrcaSolver* os, types::Battlefield* bf)
{
    for (int i = 0; i < GRID_CELLS; i++) os.cell_head[i] = -1;
    for (int u = 0; u < types::NUM_UNITS; u++)
    {
        if (bf.units[u].alive == 0)
        {
            os.unit_next[u] = -1;
            continue;
        }
        int gx = (int)(bf.units[u].pos.x * 0.25f);
        int gy = (int)(bf.units[u].pos.y * 0.25f);
        if (gx < 0) gx = 0;
        if (gx >= GRID_DIM) gx = GRID_DIM - 1;
        if (gy < 0) gy = 0;
        if (gy >= GRID_DIM) gy = GRID_DIM - 1;
        int c = gy * GRID_DIM + gx;
        os.unit_next[u] = os.cell_head[c];
        os.cell_head[c] = (short)u;
    }
}

fn bool linear_program_1(OrcaLine* lines, int line_no, float radius, types::Vec2 opt_vel, bool dir_opt, types::Vec2* result)
{
    float dot_prod = types::vec2_dot(lines[line_no].point, lines[line_no].direction);
    float disc = dot_prod * dot_prod + radius * radius - types::vec2_len_sq(lines[line_no].point);
    if (disc < 0.0f) return false;

    float sqrt_disc = types::sqrt_f32(disc);
    float t_left = -dot_prod - sqrt_disc;
    float t_right = -dot_prod + sqrt_disc;

    for (int i = 0; i < line_no; i++)
    {
        float denom = types::vec2_det(lines[line_no].direction, lines[i].direction);
        float numer = types::vec2_det(lines[i].direction, types::vec2_sub(lines[line_no].point, lines[i].point));

        if (types::fabs_f32(denom) <= ORCA_EPS)
        {
            if (numer < 0.0f) return false;
            continue;
        }

        float t = numer / denom;
        if (denom >= 0.0f)
        {
            if (t < t_right) t_right = t;
        }
        else
        {
            if (t > t_left) t_left = t;
        }
        if (t_left > t_right) return false;
    }

    if (dir_opt)
    {
        if (types::vec2_dot(opt_vel, lines[line_no].direction) > 0.0f)
        {
            *result = types::vec2_add(lines[line_no].point, types::vec2_scale(lines[line_no].direction, t_right));
        }
        else
        {
            *result = types::vec2_add(lines[line_no].point, types::vec2_scale(lines[line_no].direction, t_left));
        }
    }
    else
    {
        float t = types::vec2_dot(lines[line_no].direction, types::vec2_sub(opt_vel, lines[line_no].point));
        if (t < t_left)
        {
            t = t_left;
        }
        else if (t > t_right)
        {
            t = t_right;
        }
        *result = types::vec2_add(lines[line_no].point, types::vec2_scale(lines[line_no].direction, t));
    }
    return true;
}

fn int linear_program_2(OrcaLine* lines, int num_lines, float radius, types::Vec2 opt_vel, bool dir_opt, types::Vec2* result, uint* lp1_cnt)
{
    if (dir_opt)
    {
        *result = types::vec2_scale(opt_vel, radius);
    }
    else if (types::vec2_len_sq(opt_vel) > radius * radius)
    {
        *result = types::vec2_scale(types::vec2_norm(opt_vel), radius);
    }
    else
    {
        *result = opt_vel;
    }

    for (int i = 0; i < num_lines; i++)
    {
        if (types::vec2_det(lines[i].direction, types::vec2_sub(lines[i].point, *result)) > 0.0f)
        {
            types::Vec2 temp = *result;
            *lp1_cnt += 1;
            if (!linear_program_1(lines, i, radius, opt_vel, dir_opt, result))
            {
                *result = temp;
                return i;
            }
        }
    }
    return num_lines;
}

fn void linear_program_3(OrcaSolver* os, int num_lines, int begin_line, float radius, types::Vec2* result)
{
    os.lp3_fallbacks++;
    float distance = 0.0f;

    for (int i = begin_line; i < num_lines; i++)
    {
        if (types::vec2_det(os.lines[i].direction, types::vec2_sub(os.lines[i].point, *result)) > distance)
        {
            int proj_cnt = 0;
            for (int j = 0; j < i && proj_cnt < MAX_ORCA_LINES; j++)
            {
                OrcaLine line;
                float det = types::vec2_det(os.lines[i].direction, os.lines[j].direction);
                if (types::fabs_f32(det) <= ORCA_EPS)
                {
                    if (types::vec2_dot(os.lines[i].direction, os.lines[j].direction) > 0.0f) continue;
                    line.point = types::vec2_scale(types::vec2_add(os.lines[i].point, os.lines[j].point), 0.5f);
                }
                else
                {
                    float s = types::vec2_det(os.lines[j].direction, types::vec2_sub(os.lines[i].point, os.lines[j].point)) / det;
                    line.point = types::vec2_add(os.lines[i].point, types::vec2_scale(os.lines[i].direction, s));
                }
                line.direction = types::vec2_norm(types::vec2_sub(os.lines[j].direction, os.lines[i].direction));
                os.proj_lines[proj_cnt++] = line;
            }

            types::Vec2 temp = *result;
            types::Vec2 opt_dir = { -os.lines[i].direction.y, os.lines[i].direction.x };
            uint dummy = 0;
            if (linear_program_2(&os.proj_lines[0], proj_cnt, radius, opt_dir, true, result, &dummy) < proj_cnt)
            {
                *result = temp;
            }
            distance = types::vec2_det(os.lines[i].direction, types::vec2_sub(os.lines[i].point, *result));
        }
    }
}

// Compute ORCA collision-free velocities, integrate positions, enforce terrain walls, and resolve combat
fn void step_crowd_and_combat(OrcaSolver* os, types::Battlefield* bf, float dt)
{
    rebuild_spatial_grid(os, bf);
    float inv_tau = 1.0f / TIME_HORIZON;
    float inv_dt = 1.0f / dt;
    float ndist_sq = NEIGHBOR_DIST * NEIGHBOR_DIST;

    // 1. Solve ORCA 2D linear program for every living unit
    for (int i = 0; i < types::NUM_UNITS; i++)
    {
        types::Unit* ua = &bf.units[i];
        if (ua.alive == 0) continue;

        int line_cnt = 0;
        int gx0 = (int)(ua.pos.x * 0.25f);
        int gy0 = (int)(ua.pos.y * 0.25f);

        for (int dy = -1; dy <= 1 && line_cnt < MAX_ORCA_LINES; dy++)
        {
            int gy = gy0 + dy;
            if (gy < 0 || gy >= GRID_DIM) continue;
            for (int dx = -1; dx <= 1 && line_cnt < MAX_ORCA_LINES; dx++)
            {
                int gx = gx0 + dx;
                if (gx < 0 || gx >= GRID_DIM) continue;
                int j = (int)os.cell_head[gy * GRID_DIM + gx];
                while (j >= 0 && line_cnt < MAX_ORCA_LINES)
                {
                    if (j != i)
                    {
                        types::Unit* ub = &bf.units[j];
                        types::Vec2 rel_pos = types::vec2_sub(ub.pos, ua.pos);
                        float dist_sq = types::vec2_len_sq(rel_pos);
                        if (dist_sq < ndist_sq && dist_sq > 1e-8f)
                        {
                            types::Vec2 rel_vel = types::vec2_sub(ua.vel, ub.vel);
                            float comb_r = ua.radius + ub.radius;
                            float comb_r_sq = comb_r * comb_r;
                            OrcaLine line;
                            types::Vec2 u_vec;

                            if (dist_sq > comb_r_sq)
                            {
                                // Non-colliding: project onto cutoff circle or velocity obstacle legs
                                types::Vec2 w = types::vec2_sub(rel_vel, types::vec2_scale(rel_pos, inv_tau));
                                float w_len_sq = types::vec2_len_sq(w);
                                float dot_p = types::vec2_dot(w, rel_pos);

                                if (dot_p < 0.0f && dot_p * dot_p > comb_r_sq * w_len_sq)
                                {
                                    float w_len = types::sqrt_f32(w_len_sq);
                                    types::Vec2 unit_w = w_len > 1e-6f ? types::vec2_scale(w, 1.0f / w_len) : (types::Vec2){ 1.0f, 0.0f };
                                    line.direction = { unit_w.y, -unit_w.x };
                                    u_vec = types::vec2_scale(unit_w, comb_r * inv_tau - w_len);
                                }
                                else
                                {
                                    float leg = types::sqrt_f32(types::max_f32(0.0f, dist_sq - comb_r_sq));
                                    if (types::vec2_det(rel_pos, w) > 0.0f)
                                    {
                                        // Left leg
                                        line.direction = {
                                            (rel_pos.x * leg - rel_pos.y * comb_r) / dist_sq,
                                            (rel_pos.x * comb_r + rel_pos.y * leg) / dist_sq
                                        };
                                    }
                                    else
                                    {
                                        // Right leg
                                        line.direction = {
                                            -(rel_pos.x * leg + rel_pos.y * comb_r) / dist_sq,
                                            -(-rel_pos.x * comb_r + rel_pos.y * leg) / dist_sq
                                        };
                                    }
                                    float dot2 = types::vec2_dot(rel_vel, line.direction);
                                    u_vec = types::vec2_sub(types::vec2_scale(line.direction, dot2), rel_vel);
                                }
                            }
                            else
                            {
                                // Overlapping: immediate push-apart constraint
                                types::Vec2 w = types::vec2_sub(rel_vel, types::vec2_scale(rel_pos, inv_dt));
                                float w_len = types::vec2_len(w);
                                types::Vec2 unit_w = w_len > 1e-6f ? types::vec2_scale(w, 1.0f / w_len) : (types::Vec2){ 1.0f, 0.0f };
                                line.direction = { unit_w.y, -unit_w.x };
                                u_vec = types::vec2_scale(unit_w, comb_r * inv_dt - w_len);
                            }

                            line.point = types::vec2_add(ua.vel, types::vec2_scale(u_vec, 0.5f));
                            os.lines[line_cnt++] = line;
                            os.constraints_built++;
                        }
                    }
                    j = (int)os.unit_next[j];
                }
            }
        }

        types::Vec2 solved = ua.pref_vel;
        int fail_line = linear_program_2(&os.lines[0], line_cnt, ua.max_speed, ua.pref_vel, false, &solved, &os.lp1_calls);
        if (fail_line < line_cnt)
        {
            linear_program_3(os, line_cnt, fail_line, ua.max_speed, &solved);
        }
        os.new_vel[i] = solved;
    }

    // 2. Integrate positions with terrain walkability resolution
    for (int i = 0; i < types::NUM_UNITS; i++)
    {
        types::Unit* u = &bf.units[i];
        if (u.alive == 0) continue;
        u.vel = os.new_vel[i];
        float nx = types::clamp_f32(u.pos.x + u.vel.x * dt, 1.2f, (float)(types::MAP_W - 2) + 0.8f);
        float ny = types::clamp_f32(u.pos.y + u.vel.y * dt, 1.2f, (float)(types::MAP_H - 2) + 0.8f);
        if (types::is_walkable(bf, (int)nx, (int)ny))
        {
            u.pos.x = nx;
            u.pos.y = ny;
        }
        else if (types::is_walkable(bf, (int)nx, (int)u.pos.y))
        {
            u.pos.x = nx;
            u.vel.y = 0.0f;
        }
        else if (types::is_walkable(bf, (int)u.pos.x, (int)ny))
        {
            u.pos.y = ny;
            u.vel.x = 0.0f;
        }
        else
        {
            u.vel = { 0.0f, 0.0f };
        }
    }

    // 3. Tactical melee & ranged combat resolution using spatial grid neighborhood
    for (int i = 0; i < types::NUM_UNITS; i++)
    {
        types::Unit* ua = &bf.units[i];
        if (ua.alive == 0) continue;
        if (ua.cooldown > 0)
        {
            ua.cooldown--;
            continue;
        }

        int target = -1;
        float best_d2 = ua.attack_range * ua.attack_range;
        int cell_rad = ua.attack_range > 4.0f ? 2 : 1;
        int gx0 = (int)(ua.pos.x * 0.25f);
        int gy0 = (int)(ua.pos.y * 0.25f);

        for (int dy = -cell_rad; dy <= cell_rad; dy++)
        {
            int gy = gy0 + dy;
            if (gy < 0 || gy >= GRID_DIM) continue;
            for (int dx = -cell_rad; dx <= cell_rad; dx++)
            {
                int gx = gx0 + dx;
                if (gx < 0 || gx >= GRID_DIM) continue;
                int j = (int)os.cell_head[gy * GRID_DIM + gx];
                while (j >= 0)
                {
                    types::Unit* ub = &bf.units[j];
                    if (ub.alive != 0 && ub.faction != ua.faction)
                    {
                        float d2 = types::vec2_len_sq(types::vec2_sub(ub.pos, ua.pos));
                        if (d2 < best_d2)
                        {
                            best_d2 = d2;
                            target = j;
                        }
                    }
                    j = (int)os.unit_next[j];
                }
            }
        }

        if (target >= 0)
        {
            types::Unit* ut = &bf.units[target];
            float dmg = ua.attack_dmg;
            // Elevation & fortification combat modifiers
            char t_att = bf.terrain[(int)ua.pos.y * types::MAP_W + (int)ua.pos.x];
            char t_def = bf.terrain[(int)ut.pos.y * types::MAP_W + (int)ut.pos.x];
            if (t_att == types::TERRAIN_HILL) dmg *= 1.20f;
            if (t_def == types::TERRAIN_FOREST || t_def == types::TERRAIN_FORTRESS) dmg *= 0.80f;
            if (bf.squads[ut.squad_id].fortified != 0) dmg *= 0.72f;

            ut.hp -= dmg;
            ua.cooldown = ua.role == types::ROLE_SIEGE ? 5 : 3;
            bf.total_attacks++;
            if (ut.hp <= 0.0f)
            {
                ut.hp = 0.0f;
                ut.alive = 0;
                bf.total_kills++;
                bf.squads[ut.squad_id].morale = types::max_f32(0.15f, bf.squads[ut.squad_id].morale - 0.06f);
                bf.squads[ua.squad_id].morale = types::min_f32(1.0f, bf.squads[ua.squad_id].morale + 0.03f);
            }
        }
    }
}
