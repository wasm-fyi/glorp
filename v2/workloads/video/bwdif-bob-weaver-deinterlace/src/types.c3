module types;

alias Int4 = int[<4>];
alias Short8 = short[<8>];

const int FRAME_W = 160;
const int FRAME_H = 120;
const int LUMA_SIZE = FRAME_W * FRAME_H;

const int CHROMA_W = FRAME_W / 2;
const int CHROMA_H = FRAME_H / 2;
const int CHROMA_SIZE = CHROMA_W * CHROMA_H;

const int RING_SLOTS = 4;

// BWDIF fixed-point filter weights (from FFmpeg bwdif: coef_lf, coef_hf, coef_sp)
// Scaled by 1 << 12 (4096) for exact integer SIMD arithmetic
const int COEF_LF_0 = 4309;
const int COEF_LF_1 = 213;
const int COEF_HF_0 = 1018; // -2036/2
const int COEF_HF_1 = 7602; // 15204/2
const int COEF_HF_2 = 5572; // 11144/2
const int COEF_SP_0 = 5077;
const int COEF_SP_1 = 981;

struct YuvFrame {
    char[LUMA_SIZE] y;
    char[CHROMA_SIZE] cb;
    char[CHROMA_SIZE] cr;
}

struct FieldSlot {
    YuvFrame frame;
    int field_id;
    int parity; // 0 = top field, 1 = bottom field
}

struct FieldHistoryRing {
    FieldSlot[RING_SLOTS] slots;
    int head;
    int count;
}

struct DeinterlaceMetrics {
    ulong weave_count;
    ulong bob_count;
    ulong blend_count;
    ulong combing_before;
    ulong combing_after;
    ulong motion_energy;
}

struct BwdifWorkspace {
    FieldHistoryRing ring;
    YuvFrame next2_frame;
    YuvFrame prog_out;
    int[FRAME_W] spatial_line;
    int[FRAME_W] mask_line;
    DeinterlaceMetrics metrics;
}

fn int clamp_u8(int v) @inline {
    if (v < 0) return 0;
    if (v > 255) return 255;
    return v;
}

fn int abs_i32(int v) @inline {
    return v < 0 ? -v : v;
}

fn int min_i32(int a, int b) @inline {
    return a < b ? a : b;
}

fn int max_i32(int a, int b) @inline {
    return a > b ? a : b;
}

fn void ring_reset(FieldHistoryRing* r) {
    r.head = 0;
    r.count = 0;
    for (int i = 0; i < RING_SLOTS; i++) {
        r.slots[i].field_id = -1;
        r.slots[i].parity = i & 1;
    }
}

fn FieldSlot* ring_push_slot(FieldHistoryRing* r, int field_id, int parity) {
    int idx = (r.head + r.count) & (RING_SLOTS - 1);
    if (r.count == RING_SLOTS) {
        idx = r.head;
        r.head = (r.head + 1) & (RING_SLOTS - 1);
    } else {
        r.count++;
    }
    r.slots[idx].field_id = field_id;
    r.slots[idx].parity = parity;
    return &r.slots[idx];
}

fn FieldSlot* ring_get(FieldHistoryRing* r, int age_from_oldest) {
    int idx = (r.head + age_from_oldest) & (RING_SLOTS - 1);
    return &r.slots[idx];
}
