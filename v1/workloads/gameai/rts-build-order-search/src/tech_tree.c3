module tech_tree;

const int NUM_ENTITIES = 12;
const int ENT_NONE = -1;

const int ENT_CC           = 0;
const int ENT_SCV          = 1;
const ENT_SUPPLY_DEPOT = 2;
const int ENT_REFINERY     = 3;
const int ENT_BARRACKS     = 4;
const int ENT_ACADEMY      = 5;
const int ENT_FACTORY      = 6;
const int ENT_STARPORT     = 7;
const int ENT_ARMORY       = 8;
const int ENT_MARINE       = 9;
const int ENT_MEDIC        = 10;
const int ENT_TANK         = 11;

const int ACT_MOVE_TO_GAS  = 12;
const int NUM_ACTIONS      = 13;

const uint MINERAL_RATE_C = 85;  // 0.85 minerals/sec/worker in centi-minerals
const uint GAS_RATE_C     = 110; // 1.10 gas/sec/worker in centi-gas
const uint INF_TIME       = 0x3FFFFFFF;

struct EntitySpec {
    uint mineral_c;
    uint gas_c;
    uint build_time;
    int supply_cost;
    int supply_add;
    int producer;   // ENT_NONE if built directly by an idle worker (assumed available)
    int prereq1;    // ENT_NONE if none
    int prereq2;    // ENT_NONE if none
    bool is_building;
}

const EntitySpec[NUM_ENTITIES] SPECS = {
    // ENT_CC
    { 40000, 0, 75, 0, 10, ENT_NONE, ENT_NONE, ENT_NONE, true },
    // ENT_SCV
    { 5000, 0, 12, 1, 0, ENT_CC, ENT_NONE, ENT_NONE, false },
    // ENT_SUPPLY_DEPOT
    { 10000, 0, 18, 0, 8, ENT_NONE, ENT_NONE, ENT_NONE, true },
    // ENT_REFINERY
    { 7500, 0, 20, 0, 0, ENT_NONE, ENT_NONE, ENT_NONE, true },
    // ENT_BARRACKS
    { 15000, 0, 28, 0, 0, ENT_NONE, ENT_CC, ENT_NONE, true },
    // ENT_ACADEMY
    { 15000, 0, 24, 0, 0, ENT_NONE, ENT_BARRACKS, ENT_NONE, true },
    // ENT_FACTORY
    { 20000, 10000, 36, 0, 0, ENT_NONE, ENT_BARRACKS, ENT_NONE, true },
    // ENT_STARPORT
    { 15000, 10000, 32, 0, 0, ENT_NONE, ENT_FACTORY, ENT_NONE, true },
    // ENT_ARMORY
    { 10000, 5000, 26, 0, 0, ENT_NONE, ENT_FACTORY, ENT_NONE, true },
    // ENT_MARINE
    { 5000, 0, 14, 1, 0, ENT_BARRACKS, ENT_NONE, ENT_NONE, false },
    // ENT_MEDIC
    { 5000, 2500, 17, 1, 0, ENT_BARRACKS, ENT_ACADEMY, ENT_NONE, false },
    // ENT_TANK
    { 15000, 10000, 28, 2, 0, ENT_FACTORY, ENT_NONE, ENT_NONE, false },
};

const ulong FNV_OFFSET = 14695981039346656037UL;
const ulong FNV_PRIME  = 1099511628211UL;

fn ulong fnv1a_u64(ulong h, ulong v) {
    for (int s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= FNV_PRIME;
    }
    return h;
}
