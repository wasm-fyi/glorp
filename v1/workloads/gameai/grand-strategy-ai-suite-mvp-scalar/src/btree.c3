module btree;
import types;
import influence;
import hpastar;
import flowfield;
import goap;

const char BT_FAILURE = 0;
const char BT_SUCCESS = 1;
const char BT_RUNNING = 2;

const char NODE_SELECTOR = 0;
const char NODE_SEQUENCE = 1;
const char NODE_INVERTER = 2;
const char NODE_LEAF     = 3;

struct BtContext
{
    types::Battlefield* bf;
    influence::InfluenceMap* im;
    hpastar::HpaGraph* hpa;
    flowfield::FlowField* ff;
    goap::GoapPlanner* planner;
    int squad_id;
    uint leaf_evals;
}

alias BtLeafFn = fn char(BtContext* ctx);

struct BtNode
{
    char kind;
    char child_count;
    short[4] children;
    BtLeafFn leaf_fn;
}

struct BtEngine
{
    BtNode[20] nodes;
    int root;
    uint ticks_executed;
}

// ---- Leaf Conditions ----

fn char cond_needs_retreat(BtContext* ctx)
{
    types::Squad* sq = &ctx.bf.squads[ctx.squad_id];
    if (sq.avg_hp_ratio < 0.38f || sq.morale < 0.35f) return BT_SUCCESS;
    return BT_FAILURE;
}

fn char cond_enemy_in_engagement(BtContext* ctx)
{
    types::Squad* sq = &ctx.bf.squads[ctx.squad_id];
    float threat = influence::sample_threat(ctx.im, sq.faction, (int)sq.centroid.x, (int)sq.centroid.y);
    return threat > 0.30f ? BT_SUCCESS : BT_FAILURE;
}

fn char cond_is_ranged_or_siege(BtContext* ctx)
{
    types::Squad* sq = &ctx.bf.squads[ctx.squad_id];
    return (sq.role == types::ROLE_ARCHER || sq.role == types::ROLE_SIEGE) ? BT_SUCCESS : BT_FAILURE;
}

fn char cond_has_goap_plan(BtContext* ctx)
{
    types::Squad* sq = &ctx.bf.squads[ctx.squad_id];
    return (sq.goap_plan_idx < sq.goap_plan_len) ? BT_SUCCESS : BT_FAILURE;
}

// ---- Leaf Actions ----

fn char act_tactical_retreat(BtContext* ctx)
{
    types::Squad* sq = &ctx.bf.squads[ctx.squad_id];
    sq.stance = 3;
    sq.fortified = 0;
    types::Vec2 rally = influence::find_safest_rally(ctx.im, ctx.bf, sq.faction);
    sq.goal = rally;
    sq.waypoint = rally;
    sq.morale = types::min_f32(1.0f, sq.morale + 0.04f);
    sq.bt_action_count++;
    return BT_RUNNING;
}

fn char act_ranged_skirmish(BtContext* ctx)
{
    types::Squad* sq = &ctx.bf.squads[ctx.squad_id];
    sq.stance = 2; // Hold & kite slightly back from high vulnerability
    int cx = (int)sq.centroid.x;
    int cy = (int)sq.centroid.y;
    float threat = influence::sample_threat(ctx.im, sq.faction, cx, cy);
    if (threat > 1.2f)
    {
        float retreat_x = sq.faction == 0 ? -3.0f : 3.0f;
        sq.waypoint = { types::clamp_f32(sq.centroid.x + retreat_x, 3.0f, 60.0f), sq.centroid.y };
    }
    else
    {
        sq.waypoint = sq.centroid;
    }
    sq.supply = types::max_f32(0.1f, sq.supply - 0.015f);
    sq.bt_action_count++;
    return BT_SUCCESS;
}

fn char act_melee_engage(BtContext* ctx)
{
    types::Squad* sq = &ctx.bf.squads[ctx.squad_id];
    sq.stance = 0;
    sq.fortified = 0;
    // Steer directly using flow-field toward enemy/objective
    types::Vec2 flow = flowfield::sample_flow(ctx.ff, sq.centroid);
    sq.waypoint = types::vec2_add(sq.centroid, types::vec2_scale(flow, 4.0f));
    sq.bt_action_count++;
    return BT_SUCCESS;
}

fn char act_execute_goap_step(BtContext* ctx)
{
    types::Squad* sq = &ctx.bf.squads[ctx.squad_id];
    if (sq.goap_plan_idx >= sq.goap_plan_len) return BT_FAILURE;

    int aid = sq.goap_plan[sq.goap_plan_idx];
    switch (aid)
    {
        case goap::ACT_RESUPPLY:
            sq.supply = types::min_f32(1.0f, sq.supply + 0.35f);
            sq.world_state |= goap::WS_HAS_SUPPLY;
            sq.goap_plan_idx++;
        case goap::ACT_RALLY_MORALE:
            sq.morale = types::min_f32(1.0f, sq.morale + 0.18f);
            sq.world_state |= goap::WS_MORALE_OK;
            sq.goap_plan_idx++;
        case goap::ACT_FORM_RANKS:
            sq.world_state |= goap::WS_FORMATION_READY;
            sq.goap_plan_idx++;
        case goap::ACT_RECON_FLANK:
            sq.goal = influence::find_best_flank_target(ctx.im, ctx.bf, sq.faction, sq.centroid);
            sq.world_state |= goap::WS_SCOUTED;
            sq.goap_plan_idx++;
        case goap::ACT_SEIZE_HILL:
            sq.goal = sq.faction == 0 ? ctx.bf.objectives[3] : ctx.bf.objectives[4];
            if (types::vec2_len(types::vec2_sub(sq.centroid, sq.goal)) < 5.5f)
            {
                sq.world_state |= goap::WS_HIGH_GROUND;
                sq.goap_plan_idx++;
            }
        case goap::ACT_MARCH_BRIDGE:
            sq.goal = influence::find_best_flank_target(ctx.im, ctx.bf, sq.faction, sq.centroid);
            if (types::vec2_len(types::vec2_sub(sq.centroid, sq.goal)) < 6.0f)
            {
                sq.world_state |= goap::WS_BRIDGE_REACHED;
                sq.goap_plan_idx++;
            }
        case goap::ACT_FLANK_MANEUVER:
            sq.stance = 1;
            sq.goal = ctx.bf.objectives[(ctx.squad_id % 2 == 0) ? 0 : 2];
            if (types::vec2_len(types::vec2_sub(sq.centroid, sq.goal)) < 6.0f)
            {
                sq.world_state |= goap::WS_FLANK_SECURED;
                sq.goap_plan_idx++;
            }
        case goap::ACT_SUPPRESS_VOLLEY:
            sq.world_state |= goap::WS_ENEMY_SUPPRESSED;
            sq.goap_plan_idx++;
        case goap::ACT_DEPLOY_SIEGE:
            sq.fortified = 1;
            sq.world_state |= goap::WS_SIEGE_DEPLOYED | goap::WS_ENEMY_SUPPRESSED;
            sq.goap_plan_idx++;
        case goap::ACT_DIG_FORTIFY:
            sq.fortified = 1;
            sq.world_state |= goap::WS_FORTIFIED;
            sq.goap_plan_idx++;
        case goap::ACT_ASSAULT_OBJ:
            sq.fortified = 0;
            sq.stance = 0;
            if (types::vec2_len(types::vec2_sub(sq.centroid, sq.goal)) < 4.5f)
            {
                sq.world_state |= goap::WS_OBJ_CAPTURED;
                sq.goap_plan_idx++;
            }
        default:
            sq.goap_plan_idx++;
    }

    // Advance along HPA* waypoint chain toward current GOAP goal
    if (sq.hpa_path_len > 0 && sq.hpa_path_idx < sq.hpa_path_len)
    {
        types::Vec2 wp = { (float)sq.hpa_path_x[sq.hpa_path_idx] + 0.5f, (float)sq.hpa_path_y[sq.hpa_path_idx] + 0.5f };
        if (types::vec2_len(types::vec2_sub(sq.centroid, wp)) < 3.2f && sq.hpa_path_idx + 1 < sq.hpa_path_len)
        {
            sq.hpa_path_idx++;
            wp = { (float)sq.hpa_path_x[sq.hpa_path_idx] + 0.5f, (float)sq.hpa_path_y[sq.hpa_path_idx] + 0.5f };
        }
        sq.waypoint = wp;
    }
    else
    {
        sq.waypoint = sq.goal;
    }
    sq.bt_action_count++;
    return BT_RUNNING;
}

fn char act_follow_flow_fallback(BtContext* ctx)
{
    types::Squad* sq = &ctx.bf.squads[ctx.squad_id];
    types::Vec2 fl = flowfield::sample_flow(ctx.ff, sq.centroid);
    sq.waypoint = types::vec2_add(sq.centroid, types::vec2_scale(fl, 5.0f));
    sq.bt_action_count++;
    return BT_SUCCESS;
}

// Build hierarchical tactical Behavior Tree:
//   Root Selector:
//     [0] Sequence(Retreat): cond_needs_retreat -> act_tactical_retreat
//     [1] Sequence(Combat):  cond_enemy_in_engagement -> Selector(Sequence(ranged -> skirmish), melee_engage)
//     [2] Sequence(GOAP):    cond_has_goap_plan -> act_execute_goap_step
//     [3] Leaf(Fallback):    act_follow_flow_fallback
fn void init_btree(BtEngine* bt)
{
    bt.ticks_executed = 0;

    // Leaves
    bt.nodes[1]  = { NODE_LEAF, 0, { 0, 0, 0, 0 }, &cond_needs_retreat };
    bt.nodes[2]  = { NODE_LEAF, 0, { 0, 0, 0, 0 }, &act_tactical_retreat };
    bt.nodes[3]  = { NODE_LEAF, 0, { 0, 0, 0, 0 }, &cond_enemy_in_engagement };
    bt.nodes[4]  = { NODE_LEAF, 0, { 0, 0, 0, 0 }, &cond_is_ranged_or_siege };
    bt.nodes[5]  = { NODE_LEAF, 0, { 0, 0, 0, 0 }, &act_ranged_skirmish };
    bt.nodes[6]  = { NODE_LEAF, 0, { 0, 0, 0, 0 }, &act_melee_engage };
    bt.nodes[7]  = { NODE_LEAF, 0, { 0, 0, 0, 0 }, &cond_has_goap_plan };
    bt.nodes[8]  = { NODE_LEAF, 0, { 0, 0, 0, 0 }, &act_execute_goap_step };
    bt.nodes[9]  = { NODE_LEAF, 0, { 0, 0, 0, 0 }, &act_follow_flow_fallback };

    // Composites
    bt.nodes[10] = { NODE_SEQUENCE, 2, { 1, 2, 0, 0 }, null };   // Retreat sequence
    bt.nodes[11] = { NODE_SEQUENCE, 2, { 4, 5, 0, 0 }, null };   // Ranged skirmish sequence
    bt.nodes[12] = { NODE_SELECTOR, 2, { 11, 6, 0, 0 }, null };  // Combat tactic selector
    bt.nodes[13] = { NODE_SEQUENCE, 2, { 3, 12, 0, 0 }, null };  // Engage enemy sequence
    bt.nodes[14] = { NODE_SEQUENCE, 2, { 7, 8, 0, 0 }, null };   // GOAP plan executor sequence

    // Root selector
    bt.nodes[0]  = { NODE_SELECTOR, 4, { 10, 13, 14, 9 }, null };
    bt.root = 0;
}

fn char eval_node(BtEngine* bt, int nid, BtContext* ctx)
{
    BtNode* n = &bt.nodes[nid];
    switch (n.kind)
    {
        case NODE_LEAF:
            ctx.leaf_evals++;
            return n.leaf_fn(ctx);
        case NODE_INVERTER:
            char r = eval_node(bt, (int)n.children[0], ctx);
            if (r == BT_SUCCESS) return BT_FAILURE;
            if (r == BT_FAILURE) return BT_SUCCESS;
            return BT_RUNNING;
        case NODE_SELECTOR:
            for (int i = 0; i < (int)n.child_count; i++)
            {
                char s = eval_node(bt, (int)n.children[i], ctx);
                if (s != BT_FAILURE) return s;
            }
            return BT_FAILURE;
        case NODE_SEQUENCE:
            for (int i = 0; i < (int)n.child_count; i++)
            {
                char s = eval_node(bt, (int)n.children[i], ctx);
                if (s != BT_SUCCESS) return s;
            }
            return BT_SUCCESS;
        default:
            return BT_FAILURE;
    }
}

fn char tick_squad_bt(BtEngine* bt, BtContext* ctx)
{
    bt.ticks_executed++;
    return eval_node(bt, bt.root, ctx);
}
