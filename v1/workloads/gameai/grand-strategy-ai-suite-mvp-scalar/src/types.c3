module types;

const int MAP_W = 64;
const int MAP_H = 64;
const int MAP_CELLS = MAP_W * MAP_H;

const int CLUSTER_SIZE = 8;
const int CLUSTERS_X = MAP_W / CLUSTER_SIZE; // 8
const int CLUSTERS_Y = MAP_H / CLUSTER_SIZE; // 8
const int NUM_CLUSTERS = CLUSTERS_X * CLUSTERS_Y; // 64

const int NUM_SQUADS = 16; // 8 per faction
const int UNITS_PER_SQUAD = 12;
const int NUM_UNITS = NUM_SQUADS * UNITS_PER_SQUAD; // 192 units

const char TERRAIN_PLAINS   = 0;
const char TERRAIN_FOREST   = 1;
const char TERRAIN_HILL     = 2;
const char TERRAIN_RIVER    = 3;
const char TERRAIN_BRIDGE   = 4;
const char TERRAIN_FORTRESS = 5;
const char TERRAIN_WALL     = 6;

const char ROLE_INFANTRY = 0;
const char ROLE_ARCHER   = 1;
const char ROLE_CAVALRY  = 2;
const char ROLE_SIEGE    = 3;
const char ROLE_ENGINEER = 4;

struct Vec2
{
    float x;
    float y;
}

struct Unit
{
    Vec2 pos;
    Vec2 vel;
    Vec2 pref_vel;
    float radius;
    float max_speed;
    float hp;
    float max_hp;
    float attack_dmg;
    float attack_range;
    int cooldown;
    char faction; // 0 or 1
    char role;
    char squad_id;
    char alive;
}

struct Squad
{
    Vec2 goal;
    Vec2 waypoint;
    Vec2 centroid;
    float morale;
    float supply;
    float avg_hp_ratio;
    uint world_state;
    uint goal_state;
    int[16] hpa_path_x;
    int[16] hpa_path_y;
    int hpa_path_len;
    int hpa_path_idx;
    int[8] goap_plan;
    int goap_plan_len;
    int goap_plan_idx;
    int bt_cooldown;
    int bt_action_count;
    char faction;
    char role;
    char fortified;
    char stance; // 0=advance, 1=flank, 2=hold, 3=retreat
}

struct Battlefield
{
    char[MAP_CELLS] terrain;
    float[MAP_CELLS] move_cost;
    Unit[NUM_UNITS] units;
    Squad[NUM_SQUADS] squads;
    Vec2[5] objectives;
    int[5] objective_owner; // -1=neutral, 0=fac0, 1=fac1
    ulong rng_state;
    int tick;
    uint total_attacks;
    uint total_kills;
}

fn ulong splitmix64(ulong* state) @inline
{
    *state += 0x9e3779b97f4a7c15;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn float rand_f32(ulong* state) @inline
{
    ulong r = splitmix64(state) >> 40;
    return (float)r * (1.0f / 16777216.0f);
}

fn float fabs_f32(float x) @inline
{
    return x < 0.0f ? -x : x;
}

fn float min_f32(float a, float b) @inline
{
    return a < b ? a : b;
}

fn float max_f32(float a, float b) @inline
{
    return a > b ? a : b;
}

fn float clamp_f32(float v, float lo, float hi) @inline
{
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

union FloatBits
{
    float f;
    uint u;
}

// Pure deterministic IEEE-754 float sqrt (zero warnings, zero host imports)
fn float sqrt_f32(float x) @inline
{
    if (x <= 0.0f) return 0.0f;
    FloatBits fb;
    fb.f = x;
    fb.u = (fb.u >> 1) + 0x1fc00000;
    float g = fb.f;
    g = 0.5f * (g + x / g);
    g = 0.5f * (g + x / g);
    g = 0.5f * (g + x / g);
    g = 0.5f * (g + x / g);
    return g;
}

fn Vec2 vec2_add(Vec2 a, Vec2 b) @inline { return { a.x + b.x, a.y + b.y }; }
fn Vec2 vec2_sub(Vec2 a, Vec2 b) @inline { return { a.x - b.x, a.y - b.y }; }
fn Vec2 vec2_scale(Vec2 a, float s) @inline { return { a.x * s, a.y * s }; }
fn float vec2_dot(Vec2 a, Vec2 b) @inline { return a.x * b.x + a.y * b.y; }
fn float vec2_det(Vec2 a, Vec2 b) @inline { return a.x * b.y - a.y * b.x; }
fn float vec2_len_sq(Vec2 a) @inline { return a.x * a.x + a.y * a.y; }
fn float vec2_len(Vec2 a) @inline { return sqrt_f32(a.x * a.x + a.y * a.y); }

fn Vec2 vec2_norm(Vec2 a) @inline
{
    float l = vec2_len(a);
    if (l < 1e-6f) return { 0.0f, 0.0f };
    float inv = 1.0f / l;
    return { a.x * inv, a.y * inv };
}

fn ulong fnv1a_u64(ulong h, ulong v) @inline
{
    h ^= v;
    h *= 1099511628211;
    return h;
}

fn bool is_walkable(Battlefield* bf, int x, int y) @inline
{
    if (x < 0 || x >= MAP_W || y < 0 || y >= MAP_H) return false;
    char t = bf.terrain[y * MAP_W + x];
    return t != TERRAIN_RIVER && t != TERRAIN_WALL;
}

fn float terrain_base_cost(char t) @inline
{
    switch (t)
    {
        case TERRAIN_PLAINS:   return 1.0f;
        case TERRAIN_FOREST:   return 1.75f;
        case TERRAIN_HILL:     return 2.10f;
        case TERRAIN_BRIDGE:   return 1.15f;
        case TERRAIN_FORTRESS: return 1.25f;
        default:               return 9999.0f;
    }
}

fn void init_battlefield(Battlefield* bf)
{
    bf.rng_state = 0x5354524154454759; // "STRATEGY"
    bf.tick = 0;
    bf.total_attacks = 0;
    bf.total_kills = 0;

    // 1. Procedurally synthesize a rich tactical 64x64 river-and-fortresses map
    for (int y = 0; y < MAP_H; y++)
    {
        for (int x = 0; x < MAP_W; x++)
        {
            char t = TERRAIN_PLAINS;
            // Outer border walls
            if (x == 0 || x == MAP_W - 1 || y == 0 || y == MAP_H - 1)
            {
                t = TERRAIN_WALL;
            }
            else
            {
                // Winding central river around x ≈ 31..33
                int river_cx = 31 + ((y / 8) % 3) - 1;
                if (x >= river_cx && x <= river_cx + 1)
                {
                    t = TERRAIN_RIVER;
                }
                // Three strategic stone bridges spanning the river
                if ((y >= 11 && y <= 14) || (y >= 30 && y <= 33) || (y >= 49 && y <= 52))
                {
                    if (x >= river_cx - 1 && x <= river_cx + 2) t = TERRAIN_BRIDGE;
                }
                // Flanking forests and tactical high-ground hills
                if (t == TERRAIN_PLAINS)
                {
                    if (((x >= 14 && x <= 21) || (x >= 42 && x <= 49)) && ((y >= 6 && y <= 18) || (y >= 45 && y <= 57)))
                    {
                        t = TERRAIN_FOREST;
                    }
                    else if (((x >= 22 && x <= 26) || (x >= 37 && x <= 41)) && (y >= 22 && y <= 41))
                    {
                        t = TERRAIN_HILL;
                    }
                    // Rock outcrops creating corridor choke points
                    if ((x == 18 || x == 45) && ((y >= 24 && y <= 28) || (y >= 35 && y <= 39)))
                    {
                        t = TERRAIN_WALL;
                    }
                }
                // West and East citadels
                if ((x >= 5 && x <= 9 && y >= 28 && y <= 35) || (x >= 54 && x <= 58 && y >= 28 && y <= 35))
                {
                    t = TERRAIN_FORTRESS;
                }
            }
            int idx = y * MAP_W + x;
            bf.terrain[idx] = t;
            bf.move_cost[idx] = terrain_base_cost(t);
        }
    }

    // 2. Strategic objectives (3 bridges + 2 flanking hills)
    bf.objectives[0] = { 31.5f, 12.5f };
    bf.objectives[1] = { 31.5f, 31.5f };
    bf.objectives[2] = { 31.5f, 50.5f };
    bf.objectives[3] = { 24.0f, 31.5f };
    bf.objectives[4] = { 39.0f, 31.5f };
    for (int i = 0; i < 5; i++) bf.objective_owner[i] = -1;

    // 3. Initialize 16 squads (8 per faction) and 192 units with distinct combat roles
    char[8] role_layout = {
        ROLE_INFANTRY, ROLE_INFANTRY, ROLE_ARCHER, ROLE_CAVALRY,
        ROLE_INFANTRY, ROLE_ARCHER, ROLE_SIEGE, ROLE_ENGINEER
    };

    for (int s = 0; s < NUM_SQUADS; s++)
    {
        char fac = (char)(s / 8);
        int local_s = s % 8;
        char role = role_layout[local_s];
        Squad* sq = &bf.squads[s];
        sq.faction = fac;
        sq.role = role;
        sq.morale = 0.92f;
        sq.supply = 1.0f;
        sq.avg_hp_ratio = 1.0f;
        sq.world_state = 0;
        sq.goal_state = 0;
        sq.hpa_path_len = 0;
        sq.hpa_path_idx = 0;
        sq.goap_plan_len = 0;
        sq.goap_plan_idx = 0;
        sq.bt_cooldown = 0;
        sq.bt_action_count = 0;
        sq.fortified = 0;
        sq.stance = 0;

        float base_x = fac == 0 ? (9.0f + (float)(local_s % 2) * 5.0f) : (54.0f - (float)(local_s % 2) * 5.0f);
        float base_y = 9.0f + (float)local_s * 6.5f;
        sq.centroid = { base_x, base_y };
        int obj_i = local_s % 3;
        sq.goal = bf.objectives[obj_i];
        sq.waypoint = sq.goal;

        float hp = 100.0f;
        float spd = 1.35f;
        float dmg = 11.0f;
        float rng = 2.0f;
        float rad = 0.42f;
        switch (role)
        {
            case ROLE_INFANTRY: hp = 125.0f; spd = 1.30f; dmg = 12.0f; rng = 1.8f; rad = 0.42f;
            case ROLE_ARCHER:   hp = 80.0f;  spd = 1.40f; dmg = 10.0f; rng = 6.5f; rad = 0.38f;
            case ROLE_CAVALRY:  hp = 115.0f; spd = 2.05f; dmg = 15.0f; rng = 2.1f; rad = 0.50f;
            case ROLE_SIEGE:    hp = 150.0f; spd = 0.95f; dmg = 22.0f; rng = 8.5f; rad = 0.55f;
            case ROLE_ENGINEER: hp = 95.0f;  spd = 1.35f; dmg = 8.0f;  rng = 2.5f; rad = 0.40f;
        }

        for (int u = 0; u < UNITS_PER_SQUAD; u++)
        {
            int uid = s * UNITS_PER_SQUAD + u;
            Unit* un = &bf.units[uid];
            float ox = (float)(u % 4) * 0.95f - 1.4f + (rand_f32(&bf.rng_state) - 0.5f) * 0.2f;
            float oy = (float)(u / 4) * 0.95f - 0.9f + (rand_f32(&bf.rng_state) - 0.5f) * 0.2f;
            un.pos = { clamp_f32(base_x + ox, 2.0f, 61.0f), clamp_f32(base_y + oy, 2.0f, 61.0f) };
            un.vel = { 0.0f, 0.0f };
            un.pref_vel = { 0.0f, 0.0f };
            un.radius = rad;
            un.max_speed = spd;
            un.hp = hp;
            un.max_hp = hp;
            un.attack_dmg = dmg;
            un.attack_range = rng;
            un.cooldown = u % 3;
            un.faction = fac;
            un.role = role;
            un.squad_id = (char)s;
            un.alive = 1;
        }
    }
}
