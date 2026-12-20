module scope;

const usz MAX_STACK_SCOPES = 1024;

enum SymbolId : uint {
    SYM_LOT,
    SYM_MASS_PODIUM,
    SYM_MASS_SHAFT,
    SYM_MASS_PENTHOUSE,
    SYM_MASS_WING,
    SYM_FACADE_GROUND,
    SYM_FACADE_UPPER,
    SYM_FACADE_CROWN,
    SYM_FACADE_BAY,
    SYM_GROUND_BAY,
    SYM_WINDOW_CELL,
    SYM_FLOOR_SLAB,
    SYM_ROOM_ZONE,
    SYM_ROOF_VOLUME,
    SYM_ROOF_FLAT,
    SYM_ROOF_GABLE,
    SYM_ROOF_HIP,
    SYM_ROOF_MANSARD,
}

enum ArchStyle : uint {
    STYLE_STEPPED_TOWER,
    STYLE_COURTYARD_BLOCK,
    STYLE_GABLE_TOWNHOUSE,
    STYLE_L_SHAPED_CIVIC,
}

enum Axis : uint {
    AXIS_X,
    AXIS_Y,
    AXIS_Z,
}

struct Vec3 {
    float x;
    float y;
    float z;
}

struct Scope {
    Vec3 pos;
    Vec3 ax;
    Vec3 ay;
    Vec3 az;
    Vec3 size;
    SymbolId symbol;
    ArchStyle style;
    uint floor_idx;
    uint depth;
    ulong seed;
    uint face_tag; // 0=front, 1=back, 2=left, 3=right, 4=top
}

struct ShapeStack {
    Scope[MAX_STACK_SCOPES] items;
    usz top;
}

struct BuildingStats {
    uint wall_quads;
    uint window_quads;
    uint door_quads;
    uint cornice_boxes;
    uint roof_panels;
    uint floor_rooms;
    uint stair_cores;
    uint elevator_cores;
    double total_floor_area;
    double total_facade_area;
    double total_glass_area;
    double total_roof_area;
    double bounding_volume;
    ulong geom_hash;
}

fn float f_abs(float x) @inline {
    return x < 0.0f ? -x : x;
}

fn float f_sqrt(float x) @inline {
    if (x <= 0.0f) return 0.0f;
    float g = x > 1.0f ? x * 0.5f : 1.0f;
    for (int i = 0; i < 10; i++) {
        g = 0.5f * (g + x / g);
    }
    return g;
}

fn int f_floor_i(float x) @inline {
    int i = (int)x;
    if ((float)i > x) i--;
    return i;
}

fn ulong splitmix64(ulong* state) @inline {
    ulong z = (*state += 0x9e3779b97f4a7c15);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn ulong fnv1a64_u64(ulong h, ulong v) @inline {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong quantize_f(float x, float scale) @inline {
    double v = (double)x * (double)scale;
    if (v > 1e14) v = 1e14;
    if (v < -1e14) v = -1e14;
    long r = v >= 0.0 ? (long)(v + 0.5) : (long)(v - 0.5);
    return (ulong)r;
}

fn Vec3 vec3_add_scaled(Vec3 p, Vec3 dir, float s) @inline {
    return (Vec3) { p.x + dir.x * s, p.y + dir.y * s, p.z + dir.z * s };
}

fn Vec3 vec3_neg(Vec3 v) @inline {
    return (Vec3) { -v.x, -v.y, -v.z };
}

fn Scope make_lot_scope(float w, float d, ArchStyle style, ulong seed) {
    Scope s;
    s.pos = { 0.0f, 0.0f, 0.0f };
    s.ax = { 1.0f, 0.0f, 0.0f };
    s.ay = { 0.0f, 1.0f, 0.0f };
    s.az = { 0.0f, 0.0f, 1.0f };
    s.size = { w, 0.0f, d };
    s.symbol = SymbolId.SYM_LOT;
    s.style = style;
    s.floor_idx = 0;
    s.depth = 0;
    s.seed = seed;
    s.face_tag = 0;
    return s;
}

fn void stack_init(ShapeStack* st) {
    st.top = 0;
}

fn bool stack_push(ShapeStack* st, Scope sc) {
    if (st.top >= MAX_STACK_SCOPES || sc.depth > 24) return false;
    st.items[st.top++] = sc;
    return true;
}

fn bool stack_pop(ShapeStack* st, Scope* out) {
    if (st.top == 0) return false;
    *out = st.items[--st.top];
    return true;
}

fn void hash_terminal(BuildingStats* stats, Scope* sc, uint kind_tag) {
    ulong h = stats.geom_hash;
    h = fnv1a64_u64(h, (ulong)kind_tag);
    h = fnv1a64_u64(h, quantize_f(sc.pos.x, 1000.0f));
    h = fnv1a64_u64(h, quantize_f(sc.pos.y, 1000.0f));
    h = fnv1a64_u64(h, quantize_f(sc.pos.z, 1000.0f));
    h = fnv1a64_u64(h, quantize_f(sc.size.x, 1000.0f));
    h = fnv1a64_u64(h, quantize_f(sc.size.y, 1000.0f));
    h = fnv1a64_u64(h, quantize_f(sc.size.z, 1000.0f));
    stats.geom_hash = h;
}
