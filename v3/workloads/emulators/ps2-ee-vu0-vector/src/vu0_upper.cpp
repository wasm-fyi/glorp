#include "vu0.hpp"

static inline v128_t vu0_mask_bits(uint8_t dest) {
    int32_t mx = (dest & DEST_X) ? -1 : 0;
    int32_t my = (dest & DEST_Y) ? -1 : 0;
    int32_t mz = (dest & DEST_Z) ? -1 : 0;
    int32_t mw = (dest & DEST_W) ? -1 : 0;
    return wasm_i32x4_make(mx, my, mz, mw);
}

static inline v128_t vu0_broadcast_lane(v128_t v, uint8_t bc) {
    /* Lane index in 0..3 -> byte offsets [4*bc + 0..3] strictly in [0..15] */
    v128_t perm;
    switch (bc & 3) {
        case 0:
            perm = wasm_i8x16_const(0, 1, 2, 3, 0, 1, 2, 3, 0, 1, 2, 3, 0, 1, 2, 3);
            break;
        case 1:
            perm = wasm_i8x16_const(4, 5, 6, 7, 4, 5, 6, 7, 4, 5, 6, 7, 4, 5, 6, 7);
            break;
        case 2:
            perm = wasm_i8x16_const(8, 9, 10, 11, 8, 9, 10, 11, 8, 9, 10, 11, 8, 9, 10, 11);
            break;
        default:
            perm = wasm_i8x16_const(12, 13, 14, 15, 12, 13, 14, 15, 12, 13, 14, 15, 12, 13, 14, 15);
            break;
    }
    return wasm_i8x16_relaxed_swizzle(v, perm);
}

static inline void vu0_update_mac(VU0State *vu, v128_t res, uint8_t dest) {
    float x = wasm_f32x4_extract_lane(res, 0);
    float y = wasm_f32x4_extract_lane(res, 1);
    float z = wasm_f32x4_extract_lane(res, 2);
    float w = wasm_f32x4_extract_lane(res, 3);
    float vals[4] = {x, y, z, w};
    uint32_t mac = 0;
    for (int c = 0; c < 4; c++) {
        uint8_t bit = (uint8_t)(8 >> c);
        if (dest & bit) {
            float v = vals[c];
            if (v == 0.0f) mac |= (1u << (3 - c));       /* Z flag */
            if (v < 0.0f)  mac |= (1u << (7 - c));       /* S flag */
        }
    }
    vu->mac_flags = mac;
    if (mac & 0x0Fu) vu->status_flags |= 1u;
    if (mac & 0xF0u) vu->status_flags |= 2u;
}

static inline void vu0_write_vf(VU0State *vu, uint8_t fd, v128_t res, uint8_t dest) {
    if (fd == 0) return; /* VF00 is hardwired (0, 0, 0, 1) */
    v128_t mask = vu0_mask_bits(dest);
    vu->vf[fd] = wasm_i32x4_relaxed_laneselect(res, vu->vf[fd], mask);
}

static inline void vu0_write_acc(VU0State *vu, v128_t res, uint8_t dest) {
    v128_t mask = vu0_mask_bits(dest);
    vu->acc = wasm_i32x4_relaxed_laneselect(res, vu->acc, mask);
}

void vu0_exec_upper(
    VU0State *vu,
    uint32_t inst,
    const v128_t *vf_snap,
    v128_t acc_snap,
    float q_snap,
    float i_snap
) {
    uint8_t op = (uint8_t)((inst >> 26) & 63u);
    if (op == UP_NOP) return;

    vu->upper_ops++;
    uint8_t dest = (uint8_t)((inst >> 22) & 15u);
    uint8_t bc = (uint8_t)((inst >> 20) & 3u);
    uint8_t fd = (uint8_t)((inst >> 15) & 31u);
    uint8_t fs = (uint8_t)((inst >> 10) & 31u);
    uint8_t ft = (uint8_t)((inst >> 5) & 31u);

    v128_t s = vf_snap[fs];
    v128_t t = vf_snap[ft];
    v128_t res = s;

    switch (op) {
        case UP_ADD:
            res = wasm_f32x4_add(s, t);
            vu0_write_vf(vu, fd, res, dest);
            vu0_update_mac(vu, res, dest);
            vu->fmac_ops++;
            break;
        case UP_ADDbc:
            res = wasm_f32x4_add(s, vu0_broadcast_lane(t, bc));
            vu0_write_vf(vu, fd, res, dest);
            vu0_update_mac(vu, res, dest);
            vu->fmac_ops++;
            break;
        case UP_ADDi:
            res = wasm_f32x4_add(s, wasm_f32x4_splat(i_snap));
            vu0_write_vf(vu, fd, res, dest);
            vu0_update_mac(vu, res, dest);
            vu->fmac_ops++;
            break;
        case UP_ADDq:
            res = wasm_f32x4_add(s, wasm_f32x4_splat(q_snap));
            vu0_write_vf(vu, fd, res, dest);
            vu0_update_mac(vu, res, dest);
            vu->fmac_ops++;
            break;
        case UP_SUB:
            res = wasm_f32x4_sub(s, t);
            vu0_write_vf(vu, fd, res, dest);
            vu0_update_mac(vu, res, dest);
            vu->fmac_ops++;
            break;
        case UP_SUBbc:
            res = wasm_f32x4_sub(s, vu0_broadcast_lane(t, bc));
            vu0_write_vf(vu, fd, res, dest);
            vu0_update_mac(vu, res, dest);
            vu->fmac_ops++;
            break;
        case UP_MUL:
            res = wasm_f32x4_mul(s, t);
            vu0_write_vf(vu, fd, res, dest);
            vu0_update_mac(vu, res, dest);
            vu->fmac_ops++;
            break;
        case UP_MULbc:
            res = wasm_f32x4_mul(s, vu0_broadcast_lane(t, bc));
            vu0_write_vf(vu, fd, res, dest);
            vu0_update_mac(vu, res, dest);
            vu->fmac_ops++;
            break;
        case UP_MULi:
            res = wasm_f32x4_mul(s, wasm_f32x4_splat(i_snap));
            vu0_write_vf(vu, fd, res, dest);
            vu0_update_mac(vu, res, dest);
            vu->fmac_ops++;
            break;
        case UP_MULq:
            res = wasm_f32x4_mul(s, wasm_f32x4_splat(q_snap));
            vu0_write_vf(vu, fd, res, dest);
            vu0_update_mac(vu, res, dest);
            vu->fmac_ops++;
            break;
        case UP_MADD:
            res = wasm_f32x4_relaxed_madd(s, t, acc_snap);
            vu0_write_vf(vu, fd, res, dest);
            vu0_update_mac(vu, res, dest);
            vu->fmac_ops++;
            break;
        case UP_MADDbc:
            res = wasm_f32x4_relaxed_madd(s, vu0_broadcast_lane(t, bc), acc_snap);
            vu0_write_vf(vu, fd, res, dest);
            vu0_update_mac(vu, res, dest);
            vu->fmac_ops++;
            break;
        case UP_MSUB:
            res = wasm_f32x4_relaxed_nmadd(s, t, acc_snap);
            vu0_write_vf(vu, fd, res, dest);
            vu0_update_mac(vu, res, dest);
            vu->fmac_ops++;
            break;
        case UP_MSUBbc:
            res = wasm_f32x4_relaxed_nmadd(s, vu0_broadcast_lane(t, bc), acc_snap);
            vu0_write_vf(vu, fd, res, dest);
            vu0_update_mac(vu, res, dest);
            vu->fmac_ops++;
            break;
        case UP_ADDA:
            res = wasm_f32x4_add(s, t);
            vu0_write_acc(vu, res, dest);
            vu0_update_mac(vu, res, dest);
            vu->fmac_ops++;
            break;
        case UP_ADDAbc:
            res = wasm_f32x4_add(s, vu0_broadcast_lane(t, bc));
            vu0_write_acc(vu, res, dest);
            vu0_update_mac(vu, res, dest);
            vu->fmac_ops++;
            break;
        case UP_MULA:
            res = wasm_f32x4_mul(s, t);
            vu0_write_acc(vu, res, dest);
            vu0_update_mac(vu, res, dest);
            vu->fmac_ops++;
            break;
        case UP_MULAbc:
            res = wasm_f32x4_mul(s, vu0_broadcast_lane(t, bc));
            vu0_write_acc(vu, res, dest);
            vu0_update_mac(vu, res, dest);
            vu->fmac_ops++;
            break;
        case UP_MADDA:
            res = wasm_f32x4_relaxed_madd(s, t, acc_snap);
            vu0_write_acc(vu, res, dest);
            vu0_update_mac(vu, res, dest);
            vu->fmac_ops++;
            break;
        case UP_MADDAbc:
            res = wasm_f32x4_relaxed_madd(s, vu0_broadcast_lane(t, bc), acc_snap);
            vu0_write_acc(vu, res, dest);
            vu0_update_mac(vu, res, dest);
            vu->fmac_ops++;
            break;
        case UP_MSUBAbc:
            res = wasm_f32x4_relaxed_nmadd(s, vu0_broadcast_lane(t, bc), acc_snap);
            vu0_write_acc(vu, res, dest);
            vu0_update_mac(vu, res, dest);
            vu->fmac_ops++;
            break;
        case UP_MAX:
            res = wasm_f32x4_pmax(s, t);
            vu0_write_vf(vu, fd, res, dest);
            break;
        case UP_MINI:
            res = wasm_f32x4_pmin(s, t);
            vu0_write_vf(vu, fd, res, dest);
            break;
        case UP_OPMULA: {
            /* ACC.xyz = fs.yzx * ft.zxy */
            v128_t s_yzx = wasm_i8x16_relaxed_swizzle(
                s, wasm_i8x16_const(4, 5, 6, 7, 8, 9, 10, 11, 0, 1, 2, 3, 12, 13, 14, 15));
            v128_t t_zxy = wasm_i8x16_relaxed_swizzle(
                t, wasm_i8x16_const(8, 9, 10, 11, 0, 1, 2, 3, 4, 5, 6, 7, 12, 13, 14, 15));
            res = wasm_f32x4_mul(s_yzx, t_zxy);
            vu0_write_acc(vu, res, DEST_XYZ);
            vu0_update_mac(vu, res, DEST_XYZ);
            vu->fmac_ops++;
            break;
        }
        case UP_OPMSUB: {
            /* fd.xyz = ACC.xyz - fs.yzx * ft.zxy */
            v128_t s_yzx = wasm_i8x16_relaxed_swizzle(
                s, wasm_i8x16_const(4, 5, 6, 7, 8, 9, 10, 11, 0, 1, 2, 3, 12, 13, 14, 15));
            v128_t t_zxy = wasm_i8x16_relaxed_swizzle(
                t, wasm_i8x16_const(8, 9, 10, 11, 0, 1, 2, 3, 4, 5, 6, 7, 12, 13, 14, 15));
            res = wasm_f32x4_relaxed_nmadd(s_yzx, t_zxy, acc_snap);
            vu0_write_vf(vu, fd, res, DEST_XYZ);
            vu0_update_mac(vu, res, DEST_XYZ);
            vu->fmac_ops++;
            break;
        }
        case UP_FTOI0:
            res = wasm_i32x4_trunc_sat_f32x4(s);
            vu0_write_vf(vu, ft, res, dest);
            break;
        case UP_FTOI4:
            res = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(s, wasm_f32x4_splat(16.0f)));
            vu0_write_vf(vu, ft, res, dest);
            break;
        case UP_ITOF0:
            res = wasm_f32x4_convert_i32x4(s);
            vu0_write_vf(vu, ft, res, dest);
            break;
        case UP_ITOF4:
            res = wasm_f32x4_mul(wasm_f32x4_convert_i32x4(s), wasm_f32x4_splat(0.0625f));
            vu0_write_vf(vu, ft, res, dest);
            break;
        case UP_CLIP: {
            float x = wasm_f32x4_extract_lane(s, 0);
            float y = wasm_f32x4_extract_lane(s, 1);
            float z = wasm_f32x4_extract_lane(s, 2);
            float w = wasm_f32x4_extract_lane(t, 3);
            if (w < 0.0f) w = -w;
            uint32_t bits = 0;
            if (x >  w) bits |= 0x01u;
            if (x < -w) bits |= 0x02u;
            if (y >  w) bits |= 0x04u;
            if (y < -w) bits |= 0x08u;
            if (z >  w) bits |= 0x10u;
            if (z < -w) bits |= 0x20u;
            vu->clip_flags = ((vu->clip_flags << 6) | bits) & 0x00FFFFFFu;
            vu->clip_ops++;
            break;
        }
        default:
            break;
    }
}
