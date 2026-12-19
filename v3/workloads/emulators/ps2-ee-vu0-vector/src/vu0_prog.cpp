#include "vu0.hpp"
#include "glorp_shim.h"

struct VuAsm {
    VU0State *vu;
    uint16_t len;

    void emit(uint32_t up, uint32_t lo, float loi = 0.0f) {
        vu->upper_prog[len] = up;
        vu->lower_prog[len] = lo;
        vu->loi_imm[len] = loi;
        len++;
    }
};

static inline void store_qword_f32(VU0State *vu, uint32_t qidx, float x, float y, float z, float w) {
    v128_t v = wasm_f32x4_make(x, y, z, w);
    wasm_v128_store(vu->vu_mem + ((qidx & 1023u) << 4), v);
}

void vu0_load_vertex_program(VU0State *vu) {
    vu0_reset(vu);

    /*
     * Memory layout (quadwords):
     *   q[0..3]: 4x4 integer-mantissa MVP matrix
     *   q[4..387]: 128 triangles x 3 vertices (384 input vertices)
     *   q[512..895]: 384 transformed FTOI4 output vertices + clip status
     */
    store_qword_f32(vu, 0,  2.0f,  0.0f,  0.0f, 0.0f);
    store_qword_f32(vu, 1,  0.0f,  2.0f,  0.0f, 0.0f);
    store_qword_f32(vu, 2,  0.0f,  0.0f,  1.0f, 1.0f);
    store_qword_f32(vu, 3,  4.0f, -2.0f, 16.0f, 16.0f);

    uint64_t rng = 0x5053325F56553055ULL;
    for (uint32_t i = 0; i < 384; i++) {
        /* Exact integer coordinates in [-12, 12] so FMA vs mul+add is 100% bit-exact */
        int32_t ix = (int32_t)(glorp_splitmix64(&rng) % 25u) - 12;
        int32_t iy = (int32_t)(glorp_splitmix64(&rng) % 25u) - 12;
        int32_t iz = (int32_t)(glorp_splitmix64(&rng) % 17u) - 8;
        store_qword_f32(vu, 4u + i, (float)ix, (float)iy, (float)iz, 1.0f);
    }

    VuAsm a{vu, 0};

    /* Load MVP matrix columns into VF1..VF4 */
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_IADDI, 0, 0, 2, 4));     /* VI2 = 4 (src ptr) */
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_LQ, 0, 0, 1, 0));        /* VF1 = M[0] */
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_LQ, 0, 0, 2, 1));        /* VF2 = M[1] */
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_LQ, 0, 0, 3, 2));        /* VF3 = M[2] */
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_LQ, 0, 0, 4, 3));        /* VF4 = M[3] */
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_IADDI, 0, 0, 3, 512));   /* VI3 = 512 (dst ptr) */
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_IADDI, 0, 0, 4, 128));   /* VI4 = 128 triangles */
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_IADDI, 0, 0, 5, 0));     /* VI5 = clipped counter */

    /* Triangle loop (pc = 8) */
    uint16_t loop_pc = a.len;
    /* Load 3 vertices of triangle into VF10, VF11, VF12 while computing MVP for v0 */
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_LQI, 0, 2, 10, 0));      /* VF10 = v0, VI2++ */
    a.emit(enc_upper(UP_MULAbc, DEST_XYZW, BC_X, 0, 1, 10), enc_lower(LO_LQI, 0, 2, 11, 0)); /* ACC = VF1 * v0.x; VF11 = v1 */
    a.emit(enc_upper(UP_MADDAbc, DEST_XYZW, BC_Y, 0, 2, 10), enc_lower(LO_LQI, 0, 2, 12, 0)); /* ACC += VF2 * v0.y; VF12 = v2 */
    a.emit(enc_upper(UP_MADDAbc, DEST_XYZW, BC_Z, 0, 3, 10), enc_lower(LO_NOP, 0, 0, 0, 0));
    a.emit(enc_upper(UP_MADDbc, DEST_XYZW, BC_W, 13, 4, 10), enc_lower(LO_NOP, 0, 0, 0, 0)); /* VF13 = MVP * v0 */

    /* Clip VF13 in parallel with VF14 transform */
    a.emit(enc_upper(UP_CLIP, 0, 0, 0, 13, 13), enc_lower(LO_NOP, 0, 0, 0, 0));
    a.emit(enc_upper(UP_MULAbc, DEST_XYZW, BC_X, 0, 1, 11), enc_lower(LO_NOP, 0, 0, 0, 0));
    a.emit(enc_upper(UP_MADDAbc, DEST_XYZW, BC_Y, 0, 2, 11), enc_lower(LO_NOP, 0, 0, 0, 0));
    a.emit(enc_upper(UP_MADDAbc, DEST_XYZW, BC_Z, 0, 3, 11), enc_lower(LO_NOP, 0, 0, 0, 0));
    a.emit(enc_upper(UP_MADDbc, DEST_XYZW, BC_W, 14, 4, 11), enc_lower(LO_NOP, 0, 0, 0, 0)); /* VF14 = MVP * v1 */
    a.emit(enc_upper(UP_CLIP, 0, 0, 0, 14, 14), enc_lower(LO_NOP, 0, 0, 0, 0));

    /* Transform v2 -> VF15 + compute edge cross product (v1-v0) x (v2-v0) */
    a.emit(enc_upper(UP_MULAbc, DEST_XYZW, BC_X, 0, 1, 12), enc_lower(LO_NOP, 0, 0, 0, 0));
    a.emit(enc_upper(UP_MADDAbc, DEST_XYZW, BC_Y, 0, 2, 12), enc_lower(LO_NOP, 0, 0, 0, 0));
    a.emit(enc_upper(UP_MADDAbc, DEST_XYZW, BC_Z, 0, 3, 12), enc_lower(LO_NOP, 0, 0, 0, 0));
    a.emit(enc_upper(UP_MADDbc, DEST_XYZW, BC_W, 15, 4, 12), enc_lower(LO_NOP, 0, 0, 0, 0)); /* VF15 = MVP * v2 */
    a.emit(enc_upper(UP_CLIP, 0, 0, 0, 15, 15), enc_lower(LO_FCAND, 0x03, 0, 0, 0xFFFF));     /* VI1 = (clip_flags & 0x3FFFF) != 0 */

    /* Edge cross product in local coords */
    a.emit(enc_upper(UP_SUB, DEST_XYZ, 0, 16, 11, 10), enc_lower(LO_IADD, 5, 5, 1, 0)); /* VF16 = v1 - v0; VI5 += VI1 */
    a.emit(enc_upper(UP_SUB, DEST_XYZ, 0, 17, 12, 10), enc_lower(LO_NOP, 0, 0, 0, 0)); /* VF17 = v2 - v0 */
    a.emit(enc_upper(UP_OPMULA, DEST_XYZ, 0, 0, 16, 17), enc_lower(LO_NOP, 0, 0, 0, 0));
    a.emit(enc_upper(UP_OPMSUB, DEST_XYZ, 0, 18, 17, 16), enc_lower(LO_NOP, 0, 0, 0, 0)); /* VF18 = cross(e1, e2) */

    /* Convert transformed vertices to FTOI4 and store with SQI */
    a.emit(enc_upper(UP_FTOI4, DEST_XYZW, 0, 0, 13, 13), enc_lower(LO_NOP, 0, 0, 0, 0));
    a.emit(enc_upper(UP_FTOI4, DEST_XYZW, 0, 0, 14, 14), enc_lower(LO_SQI, 0, 13, 3, 0));
    a.emit(enc_upper(UP_FTOI4, DEST_XYZW, 0, 0, 15, 15), enc_lower(LO_SQI, 0, 14, 3, 0));
    a.emit(enc_upper(UP_FTOI0, DEST_XYZ,  0, 0, 18, 18), enc_lower(LO_SQI, 0, 15, 3, 0));
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0),             enc_lower(LO_SQI, 0, 18, 3, 0));

    /* Decrement VI4 and branch back (with 1-cycle branch delay slot NOP) */
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_IADDI, 0, 4, 4, -1));
    int16_t rel = (int16_t)((int32_t)loop_pc - ((int32_t)a.len + 1));
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_IBNE, 0, 4, 0, rel));
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_NOP, 0, 0, 0, 0)); /* delay slot */
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_HALT, 0, 0, 0, 0));
}

void vu0_load_particle_program(VU0State *vu) {
    vu0_reset(vu);

    /*
     * 64 particles (pos in q[0..63], vel in q[64..127]), dt=0.25 (exact dyadic),
     * bounds = [-32, 32]. Uses BAL/JR subroutine, LOI, DIV/MULq, MR32, MAX/MINI.
     */
    store_qword_f32(vu, 250, -32.0f, -32.0f, -32.0f, 0.0f);
    store_qword_f32(vu, 251,  32.0f,  32.0f,  32.0f, 4.0f);

    uint64_t rng = 0x5041525449434C45ULL;
    for (uint32_t i = 0; i < 64; i++) {
        int32_t px = (int32_t)(glorp_splitmix64(&rng) % 41u) - 20;
        int32_t py = (int32_t)(glorp_splitmix64(&rng) % 41u) - 20;
        int32_t pz = (int32_t)(glorp_splitmix64(&rng) % 41u) - 20;
        int32_t vx = (int32_t)(glorp_splitmix64(&rng) % 9u) - 4;
        int32_t vy = (int32_t)(glorp_splitmix64(&rng) % 9u) - 4;
        int32_t vz = (int32_t)(glorp_splitmix64(&rng) % 9u) - 4;
        store_qword_f32(vu, i,       (float)px, (float)py, (float)pz, 1.0f);
        store_qword_f32(vu, 64u + i, (float)vx, (float)vy, (float)vz, 0.0f);
    }

    VuAsm a{vu, 0};

    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_IADDI, 0, 0, 8, 250));
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_LQ, 0, 8, 28, 0));       /* VF28 = min bound */
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_LQ, 0, 8, 29, 1));       /* VF29 = max bound + 4.0 in w */
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_LOI, 0, 0, 0, 0), 0.25f); /* I = 0.25 */
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_IADDI, 0, 0, 10, 12));   /* VI10 = 12 timesteps */

    uint16_t outer_pc = a.len;
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_IADDI, 0, 0, 2, 0));     /* VI2 = pos ptr 0 */
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_IADDI, 0, 0, 3, 64));    /* VI3 = vel ptr 64 */
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_IADDI, 0, 0, 4, 64));    /* VI4 = 64 particles */

    uint16_t inner_pc = a.len;
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_LQ, 0, 2, 5, 0));        /* VF5 = pos */
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_LQI, 0, 3, 6, 0));       /* VF6 = vel, VI3++ */
    /* Call integrator subroutine at sub_pc (patched below) */
    uint16_t call_pc = a.len;
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_BAL, 0, 0, 15, 0));      /* VI15 = link (call_pc+1) */
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_NOP, 0, 0, 0, 0));       /* delay slot */
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_SQI, 0, 5, 2, 0));       /* store updated pos, VI2++ */
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_IADDI, 0, 4, 4, -1));
    int16_t rel_in = (int16_t)((int32_t)inner_pc - ((int32_t)a.len + 1));
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_IBNE, 0, 4, 0, rel_in));
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_NOP, 0, 0, 0, 0));       /* delay slot */

    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_IADDI, 0, 10, 10, -1));
    int16_t rel_out = (int16_t)((int32_t)outer_pc - ((int32_t)a.len + 1));
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_IBNE, 0, 10, 0, rel_out));
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_NOP, 0, 0, 0, 0));       /* delay slot */
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0), enc_lower(LO_HALT, 0, 0, 0, 0));

    /* Subroutine: pos = clamp(pos + vel * 0.25, VF28, VF29), plus MR32 swizzle energy term */
    uint16_t sub_pc = a.len;
    int16_t bal_off = (int16_t)((int32_t)sub_pc - ((int32_t)call_pc + 1));
    vu->lower_prog[call_pc] = enc_lower(LO_BAL, 0, 0, 15, bal_off);
    /* Return address skips call delay slot: VI15 = call_pc + 2 -> adjust or use LO_BAL link+1? */
    /* Wait: LO_BAL writes call_pc + 1 to VI15, which is the NOP delay slot (safe to re-execute on return!). */

    a.emit(enc_upper(UP_ADDA, DEST_XYZ, 0, 0, 5, 0), enc_lower(LO_DIV, (0u << 2) | 3u, 6, 29, 0)); /* ACC = pos; Q = vel.w / 4 */
    a.emit(enc_upper(UP_MULi, DEST_XYZ, 0, 7, 6, 0), enc_lower(LO_MR32, 0, 6, 8, 0));              /* VF7 = vel * 0.25; VF8 = mr32(vel) */
    a.emit(enc_upper(UP_ADD, DEST_XYZ, 0, 5, 5, 7),  enc_lower(LO_NOP, 0, 0, 0, 0));
    a.emit(enc_upper(UP_MAX, DEST_XYZ, 0, 5, 5, 28), enc_lower(LO_NOP, 0, 0, 0, 0));
    a.emit(enc_upper(UP_MINI, DEST_XYZ, 0, 5, 5, 29), enc_lower(LO_JR, 0, 15, 0, 0));
    a.emit(enc_upper(UP_NOP, 0, 0, 0, 0, 0),         enc_lower(LO_NOP, 0, 0, 0, 0)); /* JR delay slot */
}
