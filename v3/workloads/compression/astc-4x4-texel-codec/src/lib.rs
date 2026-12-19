mod bise;
mod encoder;
mod endpoints;
mod partitions;
mod weights;

use bytemuck::cast_slice;
use encoder::{decode_block_4x4, encode_block_4x4, seed_partition_luts};
use xxhash_rust::xxh64::xxh64;

#[link(wasm_import_module = "astc_rt")]
extern "C" {
    fn astc_lut_init();
}

fn generate_rgba_64x64() -> Vec<[u8; 4]> {
    let mut img = Vec::with_capacity(64 * 64);
    for y in 0..64u32 {
        for x in 0..64u32 {
            let r = if (x ^ y) & 8 != 0 {
                ((x * 4) & 255) as u8
            } else {
                (255 - (y * 3)) as u8
            };
            let g = (((x * 3 + y * 5) ^ ((x * y) >> 2)) & 255) as u8;
            let b = (((y * 7) + ((x & 15) * 13)) & 255) as u8;
            let a = if ((x + y) % 19) < 3 { 96 } else { 255 };
            img.push([r, g, b, a]);
        }
    }
    img
}

#[no_mangle]
pub extern "C" fn benchmark() -> u32 {
    unsafe { astc_lut_init() };
    seed_partition_luts();

    let img = generate_rgba_64x64();
    let mut encoded_blocks: Vec<[u8; 16]> = Vec::with_capacity(256);
    let mut decoded_img: Vec<[u8; 4]> = Vec::with_capacity(64 * 64);

    let mut total_enc_sse: u64 = 0;
    let mut total_dec_sse: u64 = 0;

    for by in 0..16usize {
        for bx in 0..16usize {
            let mut block_texels = [[0u8; 4]; 16];
            for ty in 0..4usize {
                for tx in 0..4usize {
                    let px = bx * 4 + tx;
                    let py = by * 4 + ty;
                    block_texels[ty * 4 + tx] = img[py * 64 + px];
                }
            }
            let (blk, sse) = encode_block_4x4(&block_texels);
            total_enc_sse += sse as u64;
            encoded_blocks.push(blk);

            let dec = decode_block_4x4(&blk);
            for i in 0..16 {
                for c in 0..4 {
                    let d = (block_texels[i][c] as i32) - (dec[i][c] as i32);
                    total_dec_sse += (d * d) as u64;
                }
                decoded_img.push(dec[i]);
            }
        }
    }

    let h_enc = xxh64(cast_slice(&encoded_blocks), total_enc_sse);
    let h_dec = xxh64(cast_slice(&decoded_img), total_dec_sse ^ h_enc);
    (h_dec ^ (h_dec >> 32)) as u32
}
