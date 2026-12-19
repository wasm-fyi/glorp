#![no_std]

mod bipred;

use bipred::{
    bipred_blend_block_simd, implicit_bipred_weights, mc_block_i16, synthesize_reference_frames,
    BipredWeight, CHROMA_H, CHROMA_LEN, CHROMA_W, HEIGHT, LUMA_LEN, WIDTH,
};
use core::panic::PanicInfo;
use xxhash_rust::xxh3::xxh3_64;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

struct Workspace {
    l0_y: [u8; LUMA_LEN],
    l1_y: [u8; LUMA_LEN],
    out_y: [u8; LUMA_LEN],
    l0_cb: [u8; CHROMA_LEN],
    l1_cb: [u8; CHROMA_LEN],
    out_cb: [u8; CHROMA_LEN],
    l0_cr: [u8; CHROMA_LEN],
    l1_cr: [u8; CHROMA_LEN],
    out_cr: [u8; CHROMA_LEN],
    pred0: [i16; 16 * 16],
    pred1: [i16; 16 * 16],
}

static mut WS: Workspace = Workspace {
    l0_y: [0; LUMA_LEN],
    l1_y: [0; LUMA_LEN],
    out_y: [0; LUMA_LEN],
    l0_cb: [0; CHROMA_LEN],
    l1_cb: [0; CHROMA_LEN],
    out_cb: [0; CHROMA_LEN],
    l0_cr: [0; CHROMA_LEN],
    l1_cr: [0; CHROMA_LEN],
    out_cr: [0; CHROMA_LEN],
    pred0: [0; 256],
    pred1: [0; 256],
};

#[inline(always)]
fn fnv1a64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

fn verify_invariants(ws: &mut Workspace) -> bool {
    // 1. Identity weight invariance when L0 == L1
    for i in 0..256 {
        let px = ((i * 7 + 19) & 255) as i16;
        let encoded = (px << 6) - 8192;
        ws.pred0[i] = encoded;
        ws.pred1[i] = encoded;
    }
    let id_w = BipredWeight {
        w0: 32,
        w1: 32,
        o0: 0,
        o1: 0,
        log2_denom: 5,
    };
    bipred_blend_block_simd(&ws.pred0, &ws.pred1, &mut ws.out_y, WIDTH, 0, 0, 16, 16, id_w);
    for y in 0..16 {
        for x in 0..16 {
            let expected = (((y * 16 + x) * 7 + 19) & 255) as u8;
            if ws.out_y[y * WIDTH + x] != expected {
                return false;
            }
        }
    }

    // 2. Pure fade-to-black with zero weights and zero offset yields all zeros
    let black_w = BipredWeight {
        w0: 0,
        w1: 0,
        o0: 0,
        o1: 0,
        log2_denom: 5,
    };
    bipred_blend_block_simd(&ws.pred0, &ws.pred1, &mut ws.out_y, WIDTH, 0, 0, 16, 16, black_w);
    for y in 0..16 {
        for x in 0..16 {
            if ws.out_y[y * WIDTH + x] != 0 {
                return false;
            }
        }
    }
    true
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let ws = unsafe { &mut *core::ptr::addr_of_mut!(WS) };

    if !verify_invariants(ws) {
        return 0xDEAD_B19D;
    }

    let mut digest: u64 = 14695981039346656037;

    // Run 4 B-frame scenarios: implicit temporal weights + explicit cross-fade/fade-in/fade-out weights
    let explicit_luma: [BipredWeight; 4] = [
        implicit_bipred_weights(0, 1, 4), // asymmetric 75% L0 / 25% L1
        implicit_bipred_weights(0, 2, 4), // symmetric 50% / 50%
        BipredWeight { w0: 48, w1: 16, o0: 6, o1: -2, log2_denom: 5 },
        BipredWeight { w0: 18, w1: 42, o0: -8, o1: 14, log2_denom: 5 },
    ];
    let explicit_chroma: [BipredWeight; 4] = [
        implicit_bipred_weights(0, 1, 4),
        implicit_bipred_weights(0, 2, 4),
        BipredWeight { w0: 44, w1: 20, o0: 2, o1: -2, log2_denom: 5 },
        BipredWeight { w0: 20, w1: 44, o0: -4, o1: 4, log2_denom: 5 },
    ];

    for frame_idx in 0..4usize {
        synthesize_reference_frames(
            &mut ws.l0_y,
            &mut ws.l1_y,
            &mut ws.l0_cb,
            &mut ws.l1_cb,
            &mut ws.l0_cr,
            &mut ws.l1_cr,
            frame_idx as u32,
        );
        ws.out_y.fill(0);
        ws.out_cb.fill(0);
        ws.out_cr.fill(0);

        let w_y = explicit_luma[frame_idx];
        let w_c = explicit_chroma[frame_idx];

        // 16x16 luma macroblocks + 8x8 chroma blocks
        for by_mb in 0..(HEIGHT / 16) {
            for bx_mb in 0..(WIDTH / 16) {
                let bx = bx_mb * 16;
                let by = by_mb * 16;

                let mv0_x = ((bx_mb as i32 * 3 + frame_idx as i32 * 2) % 9) - 4;
                let mv0_y = ((by_mb as i32 * 5 + frame_idx as i32) % 7) - 3;
                let mv1_x = -mv0_x + 1;
                let mv1_y = -mv0_y;

                mc_block_i16(&ws.l0_y, WIDTH, WIDTH, HEIGHT, bx, by, 16, 16, mv0_x, mv0_y, &mut ws.pred0);
                mc_block_i16(&ws.l1_y, WIDTH, WIDTH, HEIGHT, bx, by, 16, 16, mv1_x, mv1_y, &mut ws.pred1);
                bipred_blend_block_simd(&ws.pred0, &ws.pred1, &mut ws.out_y, WIDTH, bx, by, 16, 16, w_y);

                let cbx = bx_mb * 8;
                let cby = by_mb * 8;
                mc_block_i16(
                    &ws.l0_cb, CHROMA_W, CHROMA_W, CHROMA_H, cbx, cby, 8, 8, mv0_x >> 1, mv0_y >> 1, &mut ws.pred0[..64],
                );
                mc_block_i16(
                    &ws.l1_cb, CHROMA_W, CHROMA_W, CHROMA_H, cbx, cby, 8, 8, mv1_x >> 1, mv1_y >> 1, &mut ws.pred1[..64],
                );
                bipred_blend_block_simd(
                    &ws.pred0[..64], &ws.pred1[..64], &mut ws.out_cb, CHROMA_W, cbx, cby, 8, 8, w_c,
                );

                mc_block_i16(
                    &ws.l0_cr, CHROMA_W, CHROMA_W, CHROMA_H, cbx, cby, 8, 8, mv0_x >> 1, mv0_y >> 1, &mut ws.pred0[..64],
                );
                mc_block_i16(
                    &ws.l1_cr, CHROMA_W, CHROMA_W, CHROMA_H, cbx, cby, 8, 8, mv1_x >> 1, mv1_y >> 1, &mut ws.pred1[..64],
                );
                bipred_blend_block_simd(
                    &ws.pred0[..64], &ws.pred1[..64], &mut ws.out_cr, CHROMA_W, cbx, cby, 8, 8, w_c,
                );
            }
        }

        digest = fnv1a64(digest, xxh3_64(&ws.out_y));
        digest = fnv1a64(digest, xxh3_64(&ws.out_cb));
        digest = fnv1a64(digest, xxh3_64(&ws.out_cr));
    }

    digest
}
