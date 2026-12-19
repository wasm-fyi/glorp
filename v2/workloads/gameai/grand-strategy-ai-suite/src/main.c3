module main;
import types;
import influence;
import hpastar;
import flowfield;
import orca;
import goap;
import btree;

const int SIM_TICKS = 72;
const float SIM_DT = 0.35f;

// Static global simulation suite state (cleanly re-initialized on every benchmark() call)
types::Battlefield     g_bf;
influence::InfluenceMap g_inf;
hpastar::HpaGraph      g_hpa;
flowfield::FlowField   g_ff0;
flowfield::FlowField   g_ff1;
orca::OrcaSolver       g_orca;
goap::GoapPlanner      g_goap;
btree::BtEngine        g_bt;

fn void update_squad_telemetry()
{
    for (int s = 0; s < types::NUM_SQUADS; s++)
    {
        types::Squad* sq = &g_bf.squads[s];
        float sx = 0.0f;
        float sy = 0.0f;
        float hp_sum = 0.0f;
        float max_hp_sum = 0.0f;
        int alive = 0;

        int base = s * types::UNITS_PER_SQUAD;
        for (int u = 0; u < types::UNITS_PER_SQUAD; u++)
        {
            types::Unit* un = &g_bf.units[base + u];
            if (un.alive == 0) continue;
            sx += un.pos.x;
            sy += un.pos.y;
            hp_sum += un.hp;
            max_hp_sum += un.max_hp;
            alive++;
        }

        if (alive > 0)
        {
            float inv = 1.0f / (float)alive;
            sq.centroid = { sx * inv, sy * inv };
            sq.avg_hp_ratio = hp_sum / max_hp_sum;
        }
        else
        {
            sq.avg_hp_ratio = 0.0f;
        }

        // Refresh GOAP world-state bits from live battlefield telemetry
        uint ws = sq.world_state & (goap::WS_SCOUTED | goap::WS_FORMATION_READY | goap::WS_HIGH_GROUND | goap::WS_BRIDGE_REACHED | goap::WS_FLANK_SECURED | goap::WS_ENEMY_SUPPRESSED | goap::WS_SIEGE_DEPLOYED);
        if (sq.supply > 0.35f) ws |= goap::WS_HAS_SUPPLY;
        if (sq.morale > 0.50f) ws |= goap::WS_MORALE_OK;
        if (sq.fortified != 0) ws |= goap::WS_FORTIFIED;
        sq.world_state = ws;

        // Assign dynamic GOAP goal based on squad health & tactical role
        if (sq.avg_hp_ratio < 0.38f || sq.morale < 0.35f)
        {
            sq.goal_state = goap::WS_SAFE_RALLY | goap::WS_MORALE_OK;
        }
        else if (sq.role == types::ROLE_ENGINEER)
        {
            sq.goal_state = goap::WS_BRIDGE_REACHED | goap::WS_FORTIFIED;
        }
        else if (sq.role == types::ROLE_CAVALRY)
        {
            sq.goal_state = goap::WS_FLANK_SECURED | goap::WS_OBJ_CAPTURED;
        }
        else if (sq.role == types::ROLE_SIEGE)
        {
            sq.goal_state = goap::WS_SIEGE_DEPLOYED | goap::WS_ENEMY_SUPPRESSED;
        }
        else
        {
            sq.goal_state = goap::WS_OBJ_CAPTURED;
        }
    }
}

fn void assign_unit_preferred_velocities()
{
    for (int s = 0; s < types::NUM_SQUADS; s++)
    {
        types::Squad* sq = &g_bf.squads[s];
        flowfield::FlowField* ff = sq.faction == 0 ? &g_ff0 : &g_ff1;
        int base = s * types::UNITS_PER_SQUAD;

        for (int u = 0; u < types::UNITS_PER_SQUAD; u++)
        {
            types::Unit* un = &g_bf.units[base + u];
            if (un.alive == 0) continue;

            // Blend squad HPA* waypoint steering with formation slot offset + flow-field guidance
            float slot_x = (float)(u % 4) * 1.05f - 1.55f;
            float slot_y = (float)(u / 4) * 1.05f - 1.05f;
            types::Vec2 target = { sq.waypoint.x + slot_x, sq.waypoint.y + slot_y };
            types::Vec2 to_t = types::vec2_sub(target, un.pos);
            float dist = types::vec2_len(to_t);

            if (sq.fortified != 0 && dist < 2.0f)
            {
                un.pref_vel = { 0.0f, 0.0f };
                continue;
            }

            types::Vec2 dir_wp = dist > 0.25f ? types::vec2_scale(to_t, 1.0f / dist) : (types::Vec2){ 0.0f, 0.0f };
            types::Vec2 dir_ff = flowfield::sample_flow(ff, un.pos);
            types::Vec2 blended = sq.stance == 3
                ? dir_wp
                : types::vec2_norm(types::vec2_add(types::vec2_scale(dir_wp, 0.65f), types::vec2_scale(dir_ff, 0.35f)));

            float speed = un.max_speed;
            if (dist < 1.5f) speed *= (dist / 1.5f);
            // Apply terrain speed scaling
            float mc = g_bf.move_cost[(int)un.pos.y * types::MAP_W + (int)un.pos.x];
            if (mc > 1.2f && mc < 100.0f) speed /= (0.5f + 0.5f * mc);

            un.pref_vel = types::vec2_scale(blended, speed);
        }
    }
}

fn ulong benchmark() @export("benchmark")
{
    types::init_battlefield(&g_bf);
    hpastar::build_abstract_graph(&g_hpa, &g_bf);
    goap::init_planner(&g_goap);
    btree::init_btree(&g_bt);

    g_orca.lp1_calls = 0;
    g_orca.lp3_fallbacks = 0;
    g_orca.constraints_built = 0;
    g_ff0.builds = 0;
    g_ff1.builds = 0;

    uint total_bt_leaves = 0;
    ulong h = 14695981039346656037;

    for (int tick = 0; tick < SIM_TICKS; tick++)
    {
        g_bf.tick = tick;

        // 1. Spatial Influence Map update (SIMD128 diffusion + multi-layer synthesis)
        influence::update_influence_map(&g_inf, &g_bf);

        // 2. Update squad centroids, health, morale, and GOAP world-state bitmasks
        update_squad_telemetry();

        // 3. Rebuild faction multi-goal Flow-Fields every 6 ticks
        if (tick % 6 == 0)
        {
            flowfield::build_flow_field(&g_ff0, &g_bf, &g_inf, 0);
            flowfield::build_flow_field(&g_ff1, &g_bf, &g_inf, 1);
        }

        // 4. Strategic GOAP replanning + Hierarchical HPA* routing every 8 ticks (or when plan exhausted)
        for (int s = 0; s < types::NUM_SQUADS; s++)
        {
            types::Squad* sq = &g_bf.squads[s];
            if (sq.avg_hp_ratio <= 0.0f) continue;

            if (tick % 8 == 0 || sq.goap_plan_idx >= sq.goap_plan_len)
            {
                goap::plan_squad_goap(&g_goap, sq, &g_inf);
            }

            if (tick % 8 == 0 || sq.hpa_path_len == 0)
            {
                sq.hpa_path_len = hpastar::find_hierarchical_path(
                    &g_hpa, &g_bf, &g_inf, sq.faction,
                    (int)sq.centroid.x, (int)sq.centroid.y,
                    (int)sq.goal.x, (int)sq.goal.y,
                    &sq.hpa_path_x[0], &sq.hpa_path_y[0]
                );
                sq.hpa_path_idx = 0;
            }

            // 5. Behavior Tree tactical decision execution for each squad
            btree::BtContext ctx = {
                &g_bf, &g_inf, &g_hpa,
                sq.faction == 0 ? &g_ff0 : &g_ff1,
                &g_goap, s, 0
            };
            char bt_res = btree::tick_squad_bt(&g_bt, &ctx);
            total_bt_leaves += ctx.leaf_evals;
            if (tick % 12 == 0)
            {
                h = types::fnv1a_u64(h, ((ulong)s << 16) | ((ulong)bt_res << 8) | (ulong)sq.stance);
            }
        }

        // 6. Compute per-unit preferred velocities & execute ORCA 2D-LP crowd collision avoidance + combat
        assign_unit_preferred_velocities();
        orca::step_crowd_and_combat(&g_orca, &g_bf, SIM_DT);
    }

    // Fold final simulation telemetry, unit states, influence map, and subsystem counters into FNV-1a checksum
    for (int i = 0; i < types::NUM_UNITS; i++)
    {
        types::Unit* u = &g_bf.units[i];
        long qx = (long)(u.pos.x * 100.0f);
        long qy = (long)(u.pos.y * 100.0f);
        long qh = (long)(u.hp * 10.0f);
        h = types::fnv1a_u64(h, (ulong)((qx & 0xFFFF) | ((qy & 0xFFFF) << 16) | ((qh & 0xFFFF) << 32) | ((long)u.alive << 48)));
    }
    for (int o = 0; o < 5; o++)
    {
        h = types::fnv1a_u64(h, (ulong)(g_bf.objective_owner[o] + 2));
    }
    // Sample influence map tension & control layers across strategic tiles
    for (int idx = 0; idx < types::MAP_CELLS; idx += 37)
    {
        long qc = (long)(g_inf.control[idx] * 1000.0f);
        long qt = (long)(g_inf.tension[idx] * 1000.0f);
        h = types::fnv1a_u64(h, (ulong)qc ^ ((ulong)qt << 24));
    }

    h = types::fnv1a_u64(h, (ulong)g_hpa.portal_count);
    h = types::fnv1a_u64(h, (ulong)g_hpa.routes_computed);
    h = types::fnv1a_u64(h, (ulong)g_hpa.abstract_expansions);
    h = types::fnv1a_u64(h, (ulong)(g_ff0.builds + g_ff1.builds));
    h = types::fnv1a_u64(h, (ulong)g_orca.constraints_built);
    h = types::fnv1a_u64(h, (ulong)g_orca.lp1_calls);
    h = types::fnv1a_u64(h, (ulong)g_goap.plans_solved);
    h = types::fnv1a_u64(h, (ulong)g_goap.states_expanded);
    h = types::fnv1a_u64(h, (ulong)g_bt.ticks_executed);
    h = types::fnv1a_u64(h, (ulong)total_bt_leaves);
    h = types::fnv1a_u64(h, ((ulong)g_bf.total_attacks << 32) | (ulong)g_bf.total_kills);

    return h;
}
