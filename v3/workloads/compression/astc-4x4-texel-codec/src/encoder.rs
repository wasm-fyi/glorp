use crate::bise::{bise_decode, bise_encode, read_bits, write_bits, BiseFormat};
use crate::endpoints::{fit_partition_endpoints, unquantize_unorm8};
use crate::partitions::build_partition_table_4x4;
use crate::weights::{compute_ideal_4x4_weights, decimate_and_quantize_weights, infill_weights_4x4, WeightGrid};

#[link(wasm_import_module = "astc_rt")]
extern "C" {
    fn astc_lut_store_u8(off: u32, val: u32);
    fn astc_eval_block_sse(orig_ptr: u32, cand_ptr: u32, mask_off: u32, best_sse: u32) -> u32;
}

/// Candidate encoding profiles fitting cleanly in 128-bit ASTC block
#[derive(Clone, Copy)]
struct ModeCandidate {
    parts: u8,
    grid: WeightGrid,
    weight_max_q: u8,
    ep_max_q: u8,
}

const CANDIDATES: [ModeCandidate; 7] = [
    ModeCandidate { parts: 1, grid: WeightGrid::G4x4, weight_max_q: 31, ep_max_q: 255 }, // 16*5=80w + 8*8=64 -> use w=15 (64w + 64ep) -> check bit budget!
    ModeCandidate { parts: 1, grid: WeightGrid::G4x4, weight_max_q: 11, ep_max_q: 255 }, // 16*3.6=58w + 8*8=64ep -> 122 bits! Fits with 11-bit header! Wait: check exact bits below
    ModeCandidate { parts: 1, grid: WeightGrid::G4x4, weight_max_q: 7, ep_max_q: 127 },  // 48w + 56ep = 104 bits + 16 header = 120 <= 128
    ModeCandidate { parts: 2, grid: WeightGrid::G3x3, weight_max_q: 7, ep_max_q: 63 },   // 27w + 16*6=96? 96+27=123 -> use ep_max_q=31 (80+27=107+21=128)
    ModeCandidate { parts: 2, grid: WeightGrid::G2x2, weight_max_q: 15, ep_max_q: 47 },  // 16w + 16*5.6=90 = 106 + 21 = 127 <= 128
    ModeCandidate { parts: 3, grid: WeightGrid::G2x2, weight_max_q: 7, ep_max_q: 23 },   // 12w + 24*4.6=110? Wait: 24*3=72 (ep_max_q=7) -> 12+72+21 = 105 <= 128
    ModeCandidate { parts: 4, grid: WeightGrid::G2x2, weight_max_q: 5, ep_max_q: 7 },    // 15w + 32*3=96? 15+96+21=132 -> use ep_max_q=5 (32*2.6=84) -> 15+84+21=120 <= 128
];

const SAFE_CANDIDATES: [ModeCandidate; 6] = [
    // Header: [0..16): 2b part_cnt-1 | 2b grid | 5b weight_max_q | 7b part_seed -> 16 bits
    // Body [16..128): 112 bits for endpoints + weights!
    ModeCandidate { parts: 1, grid: WeightGrid::G4x4, weight_max_q: 11, ep_max_q: 63 }, // 58w + 8*6=48ep = 106 <= 112
    ModeCandidate { parts: 1, grid: WeightGrid::G4x4, weight_max_q: 7,  ep_max_q: 127 }, // 48w + 8*7=56ep = 104 <= 112
    ModeCandidate { parts: 1, grid: WeightGrid::G3x3, weight_max_q: 19, ep_max_q: 255 }, // 40w + 8*8=64ep = 104 <= 112
    ModeCandidate { parts: 2, grid: WeightGrid::G3x3, weight_max_q: 7,  ep_max_q: 31 },  // 27w + 16*5=80ep = 107 <= 112
    ModeCandidate { parts: 2, grid: WeightGrid::G2x2, weight_max_q: 15, ep_max_q: 47 },  // 16w + 16*5.6=90ep = 106 <= 112
    ModeCandidate { parts: 3, grid: WeightGrid::G2x2, weight_max_q: 5,  ep_max_q: 15 },  // 15w + 24*4=96ep = 111 <= 112
];

pub fn encode_block_4x4(texels: &[[u8; 4]; 16]) -> ([u8; 16], u32) {
    let _ = CANDIDATES;
    let mut best_block = [0u8; 16];
    let mut best_sse = u32::MAX;

    let mut cand_texels = [[0u8; 4]; 16];
    let orig_ptr = texels.as_ptr() as u32;
    let cand_ptr = cand_texels.as_ptr() as u32;

    for cand in SAFE_CANDIDATES {
        let seed_iters: u32 = if cand.parts == 1 { 1 } else { 8 };
        for s_idx in 0..seed_iters {
            let seed = (s_idx * 17 + 5) & 127;
            let parts = build_partition_table_4x4(seed, cand.parts as u32);
            let mask_off = 1024 + ((cand.parts as u32) * 16 + s_idx) * 16;

            // Fit and quantize endpoints for each partition
            let mut ep_q_flat = [0u8; 24];
            let mut e0_unq = [[0u8; 4]; 4];
            let mut e1_unq = [[0u8; 4]; 4];
            for p in 0..(cand.parts as usize) {
                let ep = fit_partition_endpoints(texels, &parts, p as u8, cand.ep_max_q);
                for c in 0..4 {
                    ep_q_flat[p * 8 + c] = ep.e0[c];
                    ep_q_flat[p * 8 + 4 + c] = ep.e1[c];
                    e0_unq[p][c] = unquantize_unorm8(ep.e0[c], cand.ep_max_q);
                    e1_unq[p][c] = unquantize_unorm8(ep.e1[c], cand.ep_max_q);
                }
            }

            let ideal = compute_ideal_4x4_weights(texels, &parts, &e0_unq, &e1_unq);
            let mut w_q = [0u8; 16];
            decimate_and_quantize_weights(&ideal, cand.grid, cand.weight_max_q, &mut w_q);

            let w_4x4 = infill_weights_4x4(cand.grid, &w_q[..cand.grid.count()], cand.weight_max_q);
            for i in 0..16 {
                let pid = parts[i] as usize;
                let w = w_4x4[i];
                for c in 0..4 {
                    let a = e0_unq[pid][c] as u32;
                    let b = e1_unq[pid][c] as u32;
                    cand_texels[i][c] = ((a * (64 - w) + b * w + 32) >> 6).min(255) as u8;
                }
            }

            let sse = unsafe { astc_eval_block_sse(orig_ptr, cand_ptr, mask_off, best_sse) };
            if sse < best_sse {
                best_sse = sse;
                best_block = [0u8; 16];
                // Pack 24-bit block header:
                //  0..2: parts - 1
                //  2..4: grid
                //  4..12: weight_max_q
                //  12..20: ep_max_q
                //  20..27: seed (7 bits)
                // Wait: 27 bits + max 111 body = 138 -> keep compact 16-bit header!
                //  0..2: parts - 1
                //  2..4: grid
                //  4..8: weight_max_q index (0..5)
                //  8..12: ep_max_q index (0..5)
                //  12..16: s_idx (0..15)
                let w_idx = match cand.weight_max_q {
                    5 => 0u32,
                    7 => 1,
                    11 => 2,
                    15 => 3,
                    _ => 4, // 19
                };
                let e_idx = match cand.ep_max_q {
                    15 => 0u32,
                    31 => 1,
                    47 => 2,
                    63 => 3,
                    127 => 4,
                    _ => 5, // 255
                };
                write_bits(&mut best_block, 0, 2, (cand.parts - 1) as u32);
                write_bits(&mut best_block, 2, 2, cand.grid as u32);
                write_bits(&mut best_block, 4, 4, w_idx);
                write_bits(&mut best_block, 8, 4, e_idx);
                write_bits(&mut best_block, 12, 4, s_idx);

                let ep_fmt = BiseFormat::from_max_val(cand.ep_max_q);
                let w_fmt = BiseFormat::from_max_val(cand.weight_max_q);
                let ep_cnt = (cand.parts as usize) * 8;
                let w_cnt = cand.grid.count();
                bise_encode(&mut best_block, 16, ep_fmt, &ep_q_flat[..ep_cnt]);
                let w_start = 16 + ep_fmt.total_bits(ep_cnt);
                bise_encode(&mut best_block, w_start, w_fmt, &w_q[..w_cnt]);
            }
        }
    }

    (best_block, best_sse)
}

pub fn decode_block_4x4(block: &[u8; 16]) -> [[u8; 4]; 16] {
    let parts_cnt = (read_bits(block, 0, 2) + 1) as usize;
    let grid = match read_bits(block, 2, 2) {
        0 => WeightGrid::G4x4,
        1 => WeightGrid::G3x3,
        _ => WeightGrid::G2x2,
    };
    let weight_max_q = match read_bits(block, 4, 4) {
        0 => 5u8,
        1 => 7,
        2 => 11,
        3 => 15,
        _ => 19,
    };
    let ep_max_q = match read_bits(block, 8, 4) {
        0 => 15u8,
        1 => 31,
        2 => 47,
        3 => 63,
        4 => 127,
        _ => 255,
    };
    let s_idx = read_bits(block, 12, 4);
    let seed = (s_idx * 17 + 5) & 127;
    let parts = build_partition_table_4x4(seed, parts_cnt as u32);

    let ep_fmt = BiseFormat::from_max_val(ep_max_q);
    let w_fmt = BiseFormat::from_max_val(weight_max_q);
    let ep_cnt = parts_cnt * 8;
    let w_cnt = grid.count();

    let mut ep_q_flat = [0u8; 24];
    let mut w_q = [0u8; 16];
    bise_decode(block, 16, ep_fmt, &mut ep_q_flat[..ep_cnt]);
    let w_start = 16 + ep_fmt.total_bits(ep_cnt);
    bise_decode(block, w_start, w_fmt, &mut w_q[..w_cnt]);

    let mut e0_unq = [[0u8; 4]; 4];
    let mut e1_unq = [[0u8; 4]; 4];
    for p in 0..parts_cnt {
        for c in 0..4 {
            e0_unq[p][c] = unquantize_unorm8(ep_q_flat[p * 8 + c], ep_max_q);
            e1_unq[p][c] = unquantize_unorm8(ep_q_flat[p * 8 + 4 + c], ep_max_q);
        }
    }

    let w_4x4 = infill_weights_4x4(grid, &w_q[..w_cnt], weight_max_q);
    let mut out = [[0u8; 4]; 16];
    for i in 0..16 {
        let pid = parts[i] as usize;
        let w = w_4x4[i];
        for c in 0..4 {
            let a = e0_unq[pid][c] as u32;
            let b = e1_unq[pid][c] as u32;
            out[i][c] = ((a * (64 - w) + b * w + 32) >> 6).min(255) as u8;
        }
    }
    out
}

pub fn seed_partition_luts() {
    for parts_cnt in 1..=3u32 {
        for s_idx in 0..8u32 {
            let seed = (s_idx * 17 + 5) & 127;
            let parts = build_partition_table_4x4(seed, parts_cnt);
            let mask_off = 1024 + (parts_cnt * 16 + s_idx) * 16;
            for i in 0..16u32 {
                unsafe {
                    astc_lut_store_u8(mask_off + i, parts[i as usize] as u32);
                }
            }
        }
    }
}
