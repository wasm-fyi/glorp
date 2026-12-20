module goap;
import types;
import influence;

// World-state bit flags for Goal-Oriented Action Planning
const uint WS_HAS_SUPPLY       = 1 << 0;
const uint WS_MORALE_OK        = 1 << 1;
const uint WS_FORMATION_READY  = 1 << 2;
const uint WS_SCOUTED          = 1 << 3;
const uint WS_HIGH_GROUND      = 1 << 4;
const uint WS_BRIDGE_REACHED   = 1 << 5;
const uint WS_FLANK_SECURED    = 1 << 6;
const uint WS_ENEMY_SUPPRESSED = 1 << 7;
const uint WS_SIEGE_DEPLOYED   = 1 << 8;
const uint WS_FORTIFIED        = 1 << 9;
const uint WS_OBJ_CAPTURED     = 1 << 10;
const uint WS_SAFE_RALLY       = 1 << 11;

const int NUM_ACTIONS = 12;
const int MAX_GOAP_NODES = 128;

const int ACT_RESUPPLY       = 0;
const int ACT_RALLY_MORALE   = 1;
const int ACT_FORM_RANKS     = 2;
const int ACT_RECON_FLANK    = 3;
const int ACT_SEIZE_HILL     = 4;
const int ACT_MARCH_BRIDGE   = 5;
const int ACT_FLANK_MANEUVER = 6;
const int ACT_SUPPRESS_VOLLEY = 7;
const int ACT_DEPLOY_SIEGE   = 8;
const int ACT_DIG_FORTIFY    = 9;
const int ACT_ASSAULT_OBJ    = 10;
const int ACT_WITHDRAW_SAFE  = 11;

struct GoapAction
{
    uint pre_mask;
    uint pre_val;
    uint eff_set;
    uint eff_clr;
    float base_cost;
}

struct GoapNode
{
    uint state;
    float g;
    float f;
    short parent;
    short action_id;
    char closed;
}

struct GoapPlanner
{
    GoapAction[NUM_ACTIONS] actions;
    GoapNode[MAX_GOAP_NODES] nodes;
    uint plans_solved;
    uint states_expanded;
}

fn void init_planner(GoapPlanner* gp)
{
    gp.plans_solved = 0;
    gp.states_expanded = 0;

    // 0: Resupply ammo/logistics
    gp.actions[ACT_RESUPPLY]       = { 0, 0, WS_HAS_SUPPLY, 0, 2.2f };
    // 1: Rally morale
    gp.actions[ACT_RALLY_MORALE]   = { WS_HAS_SUPPLY, WS_HAS_SUPPLY, WS_MORALE_OK, 0, 2.5f };
    // 2: Form battle ranks
    gp.actions[ACT_FORM_RANKS]     = { WS_MORALE_OK, WS_MORALE_OK, WS_FORMATION_READY, 0, 1.4f };
    // 3: Recon flank approaches
    gp.actions[ACT_RECON_FLANK]    = { WS_FORMATION_READY, WS_FORMATION_READY, WS_SCOUTED, 0, 1.8f };
    // 4: Seize high ground ridge
    gp.actions[ACT_SEIZE_HILL]     = { WS_FORMATION_READY | WS_SCOUTED, WS_FORMATION_READY | WS_SCOUTED, WS_HIGH_GROUND, 0, 2.6f };
    // 5: March to bridge crossing
    gp.actions[ACT_MARCH_BRIDGE]   = { WS_FORMATION_READY, WS_FORMATION_READY, WS_BRIDGE_REACHED, 0, 2.8f };
    // 6: Execute flanking maneuver
    gp.actions[ACT_FLANK_MANEUVER] = { WS_SCOUTED | WS_HIGH_GROUND, WS_SCOUTED | WS_HIGH_GROUND, WS_FLANK_SECURED, 0, 2.4f };
    // 7: Suppressive fire volley
    gp.actions[ACT_SUPPRESS_VOLLEY] = { WS_HAS_SUPPLY | WS_BRIDGE_REACHED, WS_HAS_SUPPLY | WS_BRIDGE_REACHED, WS_ENEMY_SUPPRESSED, 0, 2.1f };
    // 8: Deploy siege battery
    gp.actions[ACT_DEPLOY_SIEGE]   = { WS_HAS_SUPPLY | WS_HIGH_GROUND, WS_HAS_SUPPLY | WS_HIGH_GROUND, WS_SIEGE_DEPLOYED | WS_ENEMY_SUPPRESSED, 0, 3.0f };
    // 9: Dig field fortifications
    gp.actions[ACT_DIG_FORTIFY]    = { WS_BRIDGE_REACHED | WS_MORALE_OK, WS_BRIDGE_REACHED | WS_MORALE_OK, WS_FORTIFIED, 0, 2.0f };
    // 10: Decisive assault to capture objective (either via flank or suppression)
    gp.actions[ACT_ASSAULT_OBJ]    = { WS_MORALE_OK | WS_ENEMY_SUPPRESSED, WS_MORALE_OK | WS_ENEMY_SUPPRESSED, WS_OBJ_CAPTURED, 0, 2.2f };
    // 11: Fighting withdrawal to safe rally point
    gp.actions[ACT_WITHDRAW_SAFE]  = { 0, 0, WS_SAFE_RALLY | WS_MORALE_OK, WS_FORTIFIED, 1.6f };
}

fn int popcount_u32(uint x) @inline
{
    int c = 0;
    while (x != 0)
    {
        x &= x - 1;
        c++;
    }
    return c;
}

fn float dynamic_action_cost(GoapAction* act, int aid, types::Squad* sq, float local_threat)
{
    float c = act.base_cost;
    if (aid == ACT_FLANK_MANEUVER && sq.role == types::ROLE_CAVALRY) c *= 0.60f;
    if (aid == ACT_SUPPRESS_VOLLEY && sq.role == types::ROLE_ARCHER) c *= 0.65f;
    if (aid == ACT_DEPLOY_SIEGE && sq.role == types::ROLE_SIEGE) c *= 0.55f;
    if (aid == ACT_DIG_FORTIFY && sq.role == types::ROLE_ENGINEER) c *= 0.50f;
    if (aid == ACT_MARCH_BRIDGE || aid == ACT_ASSAULT_OBJ) c += local_threat * 0.45f;
    if (aid == ACT_WITHDRAW_SAFE && sq.avg_hp_ratio < 0.45f) c *= 0.55f;
    return c;
}

// Forward A* GOAP planner searching world-state bitmask space to achieve goal_mask
fn int plan_squad_goap(GoapPlanner* gp, types::Squad* sq, influence::InfluenceMap* im)
{
    gp.plans_solved++;

    uint start = sq.world_state;
    uint goal  = sq.goal_state;

    if ((start & goal) == goal)
    {
        sq.goap_plan_len = 0;
        sq.goap_plan_idx = 0;
        return 0;
    }

    float local_threat = influence::sample_threat(im, sq.faction, (int)sq.centroid.x, (int)sq.centroid.y);

    int node_cnt = 1;
    gp.nodes[0].state = start;
    gp.nodes[0].g = 0.0f;
    gp.nodes[0].f = (float)popcount_u32(goal & ~start) * 1.5f;
    gp.nodes[0].parent = -1;
    gp.nodes[0].action_id = -1;
    gp.nodes[0].closed = 0;

    int goal_node = -1;

    while (true)
    {
        int best = -1;
        float best_f = 1e9f;
        for (int i = 0; i < node_cnt; i++)
        {
            if (gp.nodes[i].closed == 0 && gp.nodes[i].f < best_f)
            {
                best_f = gp.nodes[i].f;
                best = i;
            }
        }
        if (best < 0) break;

        gp.nodes[best].closed = 1;
        gp.states_expanded++;

        uint cur_state = gp.nodes[best].state;
        if ((cur_state & goal) == goal)
        {
            goal_node = best;
            break;
        }

        for (int a = 0; a < NUM_ACTIONS; a++)
        {
            GoapAction* act = &gp.actions[a];
            if ((cur_state & act.pre_mask) != act.pre_val) continue;
            uint nxt_state = (cur_state | act.eff_set) & ~act.eff_clr;
            if (nxt_state == cur_state) continue;

            float ng = gp.nodes[best].g + dynamic_action_cost(act, a, sq, local_threat);
            float h = (float)popcount_u32(goal & ~nxt_state) * 1.5f;

            // Check if nxt_state already exists in node table
            int existing = -1;
            for (int k = 0; k < node_cnt; k++)
            {
                if (gp.nodes[k].state == nxt_state)
                {
                    existing = k;
                    break;
                }
            }
            if (existing >= 0)
            {
                if (gp.nodes[existing].closed == 0 && ng < gp.nodes[existing].g)
                {
                    gp.nodes[existing].g = ng;
                    gp.nodes[existing].f = ng + h;
                    gp.nodes[existing].parent = (short)best;
                    gp.nodes[existing].action_id = (short)a;
                }
            }
            else if (node_cnt < MAX_GOAP_NODES)
            {
                gp.nodes[node_cnt].state = nxt_state;
                gp.nodes[node_cnt].g = ng;
                gp.nodes[node_cnt].f = ng + h;
                gp.nodes[node_cnt].parent = (short)best;
                gp.nodes[node_cnt].action_id = (short)a;
                gp.nodes[node_cnt].closed = 0;
                node_cnt++;
            }
        }
    }

    if (goal_node < 0)
    {
        sq.goap_plan_len = 0;
        sq.goap_plan_idx = 0;
        return 0;
    }

    // Reconstruct plan actions in forward execution order (max 8 steps)
    int[16] rev;
    int rlen = 0;
    int p = goal_node;
    while (p >= 0 && gp.nodes[p].action_id >= 0 && rlen < 16)
    {
        rev[rlen++] = (int)gp.nodes[p].action_id;
        p = (int)gp.nodes[p].parent;
    }
    int plen = rlen < 8 ? rlen : 8;
    for (int i = 0; i < plen; i++)
    {
        sq.goap_plan[i] = rev[rlen - 1 - i];
    }
    sq.goap_plan_len = plen;
    sq.goap_plan_idx = 0;
    return plen;
}
