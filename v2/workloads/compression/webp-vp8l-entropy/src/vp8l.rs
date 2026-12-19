use alloc::vec;
use alloc::vec::Vec;
use crate::bitstream::{
    build_code_lengths, read_huffman_tree, write_huffman_tree, BitReader, BitWriter, HuffmanTree,
};
use crate::transforms::{
    add_green_simd, apply_cross_color_forward, apply_cross_color_inverse, apply_palette_inverse,
    apply_predictor_forward, apply_predictor_inverse, subtract_green_simd, try_build_palette,
};

const VP8L_MAGIC: u32 = 0x2F;
const NUM_LENGTH_CODES: usize = 24;
const NUM_DISTANCE_CODES: usize = 40;
const COLOR_CACHE_HASH_MUL: u32 = 0x1E35_A7BD;

/// VP8L 2D distance map table (120 entries: `(dx, dy)` mapped to codes 1..120).
const DISTANCE_MAP_LUT: [(i32, i32); 120] = [
    (0, 1), (1, 0), (1, 1), (-1, 1), (0, 2), (2, 0), (1, 2), (-1, 2),
    (2, 1), (-2, 1), (2, 2), (-2, 2), (0, 3), (3, 0), (1, 3), (-1, 3),
    (3, 1), (-3, 1), (2, 3), (-2, 3), (3, 2), (-3, 2), (0, 4), (4, 0),
    (1, 4), (-1, 4), (4, 1), (-4, 1), (3, 3), (-3, 3), (2, 4), (-2, 4),
    (4, 2), (-4, 2), (0, 5), (3, 4), (-3, 4), (4, 3), (-4, 3), (5, 0),
    (1, 5), (-1, 5), (5, 1), (-5, 1), (2, 5), (-2, 5), (5, 2), (-5, 2),
    (4, 4), (-4, 4), (3, 5), (-3, 5), (5, 3), (-5, 3), (0, 6), (6, 0),
    (1, 6), (-1, 6), (6, 1), (-6, 1), (2, 6), (-2, 6), (6, 2), (-6, 2),
    (4, 5), (-4, 5), (5, 4), (-5, 4), (3, 6), (-3, 6), (6, 3), (-6, 3),
    (0, 7), (7, 0), (1, 7), (-1, 7), (5, 5), (-5, 5), (7, 1), (-7, 1),
    (4, 6), (-4, 6), (6, 4), (-6, 4), (2, 7), (-2, 7), (7, 2), (-7, 2),
    (3, 7), (-3, 7), (7, 3), (-7, 3), (5, 6), (-5, 6), (6, 5), (-6, 5),
    (8, 0), (4, 7), (-4, 7), (7, 4), (-7, 4), (8, 1), (8, 2), (6, 6),
    (-6, 6), (8, 3), (5, 7), (-5, 7), (7, 5), (-7, 5), (8, 4), (6, 7),
    (-6, 7), (7, 6), (-7, 6), (8, 5), (7, 7), (-7, 7), (8, 6), (8, 7),
];

#[inline]
fn color_cache_hash(argb: u32, cache_bits: u32) -> usize {
    (COLOR_CACHE_HASH_MUL.wrapping_mul(argb) >> (32 - cache_bits)) as usize
}

#[inline]
fn prefix_encode(val_minus_1: u32) -> (usize, u32, u32) {
    if val_minus_1 < 4 {
        return (val_minus_1 as usize, 0, 0);
    }
    let highest_bit = 31 - val_minus_1.leading_zeros();
    let extra_bits = highest_bit - 1;
    let second_bit = (val_minus_1 >> extra_bits) & 1;
    let code = (2 * extra_bits + second_bit + 2) as usize;
    let extra_mask = (1u32 << extra_bits) - 1;
    (code, extra_bits, val_minus_1 & extra_mask)
}

#[inline]
fn prefix_decode(code: u32, br: &mut BitReader<'_>) -> Option<usize> {
    if code < 4 {
        return Some((code + 1) as usize);
    }
    let extra_bits = (code - 2) >> 1;
    let offset = (2 + (code & 1)) << extra_bits;
    let extra = br.read_bits(extra_bits)?;
    Some((offset + extra + 1) as usize)
}

#[inline]
fn plane_code_to_distance(w: usize, plane_code: usize) -> usize {
    if plane_code > 120 {
        plane_code - 120
    } else {
        let (dx, dy) = DISTANCE_MAP_LUT[plane_code - 1];
        let dist = dy * (w as i32) + dx;
        if dist < 1 { 1 } else { dist as usize }
    }
}

#[inline]
fn distance_to_plane_code(w: usize, dist: usize) -> usize {
    let dy = ((dist + 8) / w) as i32;
    let dx = (dist as i32) - dy * (w as i32);
    if dy <= 8 && dx.abs() <= 8 {
        for (idx, &(lx, ly)) in DISTANCE_MAP_LUT.iter().enumerate() {
            if lx == dx && ly == dy {
                return idx + 1;
            }
        }
    }
    dist + 120
}

#[derive(Clone, Copy)]
enum Token {
    Literal(u32),
    ColorCache(usize),
    Copy { len: usize, dist: usize },
}

struct HTreeGroup {
    green_len_cache: HuffmanTree,
    red: HuffmanTree,
    blue: HuffmanTree,
    alpha: HuffmanTree,
    dist: HuffmanTree,
}

impl HTreeGroup {
    fn write(&self, bw: &mut BitWriter) {
        write_huffman_tree(bw, &self.green_len_cache);
        write_huffman_tree(bw, &self.red);
        write_huffman_tree(bw, &self.blue);
        write_huffman_tree(bw, &self.alpha);
        write_huffman_tree(bw, &self.dist);
    }

    fn read(br: &mut BitReader<'_>, cache_size: usize) -> Option<Self> {
        let green_len_cache = read_huffman_tree(br, 256 + NUM_LENGTH_CODES + cache_size)?;
        let red = read_huffman_tree(br, 256)?;
        let blue = read_huffman_tree(br, 256)?;
        let alpha = read_huffman_tree(br, 256)?;
        let dist = read_huffman_tree(br, NUM_DISTANCE_CODES)?;
        Some(Self {
            green_len_cache,
            red,
            blue,
            alpha,
            dist,
        })
    }
}

fn encode_image_data(
    bw: &mut BitWriter,
    pixels: &[u32],
    w: usize,
    h: usize,
    cache_bits: u32,
    use_meta: bool,
) {
    let n = pixels.len();
    let cache_size = if cache_bits > 0 { 1usize << cache_bits } else { 0 };
    if cache_bits > 0 {
        bw.write_bits(1, 1);
        bw.write_bits(cache_bits, 4);
    } else {
        bw.write_bits(0, 1);
    }

    // Build LZ77 + ARGB color-cache token stream using a 3-pixel hash chain
    let mut color_cache = vec![0u32; cache_size];
    let mut head = vec![-1i32; 4096];
    let mut prev = vec![-1i32; n];
    for i in 0..n {
        let hash = ((pixels[i].wrapping_mul(0x9E37_79B1)) >> 20) as usize;
        prev[i] = head[hash];
        head[hash] = i as i32;
    }

    let mut tokens: Vec<Token> = Vec::with_capacity(n);
    let mut token_pos: Vec<usize> = Vec::with_capacity(n);
    let mut i = 0usize;
    while i < n {
        let mut best_len = 0usize;
        let mut best_dist = 0usize;
        let max_len = (n - i).min(256);
        if max_len >= 2 {
            let mut cur = prev[i];
            let mut steps = 0;
            while cur >= 0 && steps < 24 {
                let c = cur as usize;
                let dist = i - c;
                if dist <= 16384 && pixels[c] == pixels[i] {
                    let mut m = 1usize;
                    while m < max_len && pixels[c + m] == pixels[i + m] {
                        m += 1;
                    }
                    if m >= 2 && m > best_len {
                        best_len = m;
                        best_dist = dist;
                        if m == max_len {
                            break;
                        }
                    }
                }
                cur = prev[c];
                steps += 1;
            }
        }

        if best_len >= 2 {
            tokens.push(Token::Copy {
                len: best_len,
                dist: best_dist,
            });
            token_pos.push(i);
            if cache_bits > 0 {
                for k in 0..best_len {
                    let p = pixels[i + k];
                    color_cache[color_cache_hash(p, cache_bits)] = p;
                }
            }
            i += best_len;
        } else {
            let p = pixels[i];
            if cache_bits > 0 {
                let slot = color_cache_hash(p, cache_bits);
                if color_cache[slot] == p && i > 0 {
                    tokens.push(Token::ColorCache(slot));
                    token_pos.push(i);
                    i += 1;
                    continue;
                }
                color_cache[slot] = p;
            }
            tokens.push(Token::Literal(p));
            token_pos.push(i);
            i += 1;
        }
    }

    // Meta-Huffman grid (2 groups: top half vs bottom half, or 1 group for sub-images)
    let huff_bits = 5usize;
    let huff_w = (w + (1 << huff_bits) - 1) >> huff_bits;
    let huff_h = (h + (1 << huff_bits) - 1) >> huff_bits;
    let num_groups = if use_meta && huff_h >= 2 { 2usize } else { 1usize };

    if num_groups > 1 {
        bw.write_bits(1, 1); // meta-Huffman present
        bw.write_bits((huff_bits - 2) as u32, 3);
        let mut meta_pixels = Vec::with_capacity(huff_w * huff_h);
        for my in 0..huff_h {
            let gid = if my < huff_h / 2 { 0u32 } else { 1u32 };
            for _mx in 0..huff_w {
                meta_pixels.push(0xFF00_0000 | (gid << 8));
            }
        }
        encode_image_data(bw, &meta_pixels, huff_w, huff_h, 0, false);
    } else if use_meta {
        bw.write_bits(0, 1);
    }

    let mut groups_freqs = Vec::with_capacity(num_groups);
    for _ in 0..num_groups {
        groups_freqs.push((
            vec![0u32; 256 + NUM_LENGTH_CODES + cache_size],
            vec![0u32; 256],
            vec![0u32; 256],
            vec![0u32; 256],
            vec![0u32; NUM_DISTANCE_CODES],
        ));
    }

    let get_gid = |pix_idx: usize| -> usize {
        if num_groups == 1 {
            0
        } else {
            let y = pix_idx / w;
            let my = y >> huff_bits;
            if my < huff_h / 2 { 0 } else { 1 }
        }
    };

    for (t_idx, &tok) in tokens.iter().enumerate() {
        let gid = get_gid(token_pos[t_idx]);
        let gf = &mut groups_freqs[gid];
        match tok {
            Token::Literal(p) => {
                gf.0[((p >> 8) & 0xFF) as usize] += 1;
                gf.1[((p >> 16) & 0xFF) as usize] += 1;
                gf.2[(p & 0xFF) as usize] += 1;
                gf.3[((p >> 24) & 0xFF) as usize] += 1;
            }
            Token::ColorCache(slot) => {
                gf.0[256 + NUM_LENGTH_CODES + slot] += 1;
            }
            Token::Copy { len, dist } => {
                let (lcode, _, _) = prefix_encode((len - 1) as u32);
                gf.0[256 + lcode] += 1;
                let pcode = distance_to_plane_code(w, dist);
                let (dcode, _, _) = prefix_encode((pcode - 1) as u32);
                gf.4[dcode] += 1;
            }
        }
    }

    let mut groups = Vec::with_capacity(num_groups);
    for gf in groups_freqs {
        let t0 = HuffmanTree::from_code_lengths(build_code_lengths(&gf.0, 15));
        let t1 = HuffmanTree::from_code_lengths(build_code_lengths(&gf.1, 15));
        let t2 = HuffmanTree::from_code_lengths(build_code_lengths(&gf.2, 15));
        let t3 = HuffmanTree::from_code_lengths(build_code_lengths(&gf.3, 15));
        let t4 = HuffmanTree::from_code_lengths(build_code_lengths(&gf.4, 15));
        let grp = HTreeGroup {
            green_len_cache: t0,
            red: t1,
            blue: t2,
            alpha: t3,
            dist: t4,
        };
        grp.write(bw);
        groups.push(grp);
    }

    for (t_idx, &tok) in tokens.iter().enumerate() {
        let gid = get_gid(token_pos[t_idx]);
        let grp = &groups[gid];
        match tok {
            Token::Literal(p) => {
                grp.green_len_cache.write_symbol(bw, ((p >> 8) & 0xFF) as usize);
                grp.red.write_symbol(bw, ((p >> 16) & 0xFF) as usize);
                grp.blue.write_symbol(bw, (p & 0xFF) as usize);
                grp.alpha.write_symbol(bw, ((p >> 24) & 0xFF) as usize);
            }
            Token::ColorCache(slot) => {
                grp.green_len_cache.write_symbol(bw, 256 + NUM_LENGTH_CODES + slot);
            }
            Token::Copy { len, dist } => {
                let (lcode, lex, lex_val) = prefix_encode((len - 1) as u32);
                grp.green_len_cache.write_symbol(bw, 256 + lcode);
                bw.write_bits(lex_val, lex);
                let pcode = distance_to_plane_code(w, dist);
                let (dcode, dex, dex_val) = prefix_encode((pcode - 1) as u32);
                grp.dist.write_symbol(bw, dcode);
                bw.write_bits(dex_val, dex);
            }
        }
    }
}

fn decode_image_data(
    br: &mut BitReader<'_>,
    w: usize,
    h: usize,
    is_top_level: bool,
) -> Option<Vec<u32>> {
    let n = w * h;
    let has_cache = br.read_bits(1)?;
    let cache_bits = if has_cache == 1 { br.read_bits(4)? } else { 0 };
    if cache_bits > 11 {
        return None;
    }
    let cache_size = if cache_bits > 0 { 1usize << cache_bits } else { 0 };
    let mut color_cache = vec![0u32; cache_size];

    let mut huff_bits = 0usize;
    let mut huff_w = 1usize;
    let mut meta_grid: Vec<u32> = Vec::new();
    let mut num_groups = 1usize;

    if is_top_level {
        let has_meta = br.read_bits(1)?;
        if has_meta == 1 {
            huff_bits = (br.read_bits(3)? + 2) as usize;
            huff_w = (w + (1 << huff_bits) - 1) >> huff_bits;
            let huff_h = (h + (1 << huff_bits) - 1) >> huff_bits;
            meta_grid = decode_image_data(br, huff_w, huff_h, false)?;
            let mut max_g = 0usize;
            for &px in &meta_grid {
                let g = ((px >> 8) & 0xFFFF) as usize;
                if g > max_g {
                    max_g = g;
                }
            }
            num_groups = max_g + 1;
        }
    }

    let mut groups = Vec::with_capacity(num_groups);
    for _ in 0..num_groups {
        groups.push(HTreeGroup::read(br, cache_size)?);
    }

    let mut out = Vec::with_capacity(n);
    while out.len() < n {
        let idx = out.len();
        let gid = if meta_grid.is_empty() {
            0
        } else {
            let x = idx % w;
            let y = idx / w;
            let mx = x >> huff_bits;
            let my = y >> huff_bits;
            ((meta_grid[my * huff_w + mx] >> 8) & 0xFFFF) as usize
        };
        let grp = groups.get(gid)?;
        let g_sym = grp.green_len_cache.read_symbol(br)? as usize;

        if g_sym < 256 {
            let r = grp.red.read_symbol(br)? as u32;
            let b = grp.blue.read_symbol(br)? as u32;
            let a = grp.alpha.read_symbol(br)? as u32;
            let argb = (a << 24) | (r << 16) | ((g_sym as u32) << 8) | b;
            out.push(argb);
            if cache_bits > 0 {
                color_cache[color_cache_hash(argb, cache_bits)] = argb;
            }
        } else if g_sym < 256 + NUM_LENGTH_CODES {
            let len = prefix_decode((g_sym - 256) as u32, br)?;
            let dcode = grp.dist.read_symbol(br)? as u32;
            let pcode = prefix_decode(dcode, br)?;
            let dist = plane_code_to_distance(w, pcode);
            if dist == 0 || dist > out.len() || out.len() + len > n {
                return None;
            }
            for _ in 0..len {
                let px = out[out.len() - dist];
                out.push(px);
                if cache_bits > 0 {
                    color_cache[color_cache_hash(px, cache_bits)] = px;
                }
            }
        } else {
            let slot = g_sym - 256 - NUM_LENGTH_CODES;
            if slot >= cache_size {
                return None;
            }
            let px = color_cache[slot];
            out.push(px);
        }
    }

    Some(out)
}

/// Encode ARGB pixels into a complete RIFF / WEBPVP8L container bitstream.
pub fn encode_vp8l(argb: &[u32], w: usize, h: usize, use_palette: bool) -> Vec<u8> {
    let mut bw = BitWriter::new();
    bw.write_bits(VP8L_MAGIC, 8);
    bw.write_bits((w - 1) as u32, 14);
    bw.write_bits((h - 1) as u32, 14);
    bw.write_bits(1, 1); // alpha_is_used
    bw.write_bits(0, 3); // version = 0

    let mut work = argb.to_vec();

    if use_palette {
        if let Some((delta_pal, indexed)) = try_build_palette(&work) {
            bw.write_bits(1, 1); // transform present
            bw.write_bits(3, 2); // COLOR_INDEXING_TRANSFORM = 3
            bw.write_bits((delta_pal.len() - 1) as u32, 8);
            encode_image_data(&mut bw, &delta_pal, delta_pal.len(), 1, 0, false);
            work = indexed;
        }
    }

    if !use_palette {
        // Predictor (0) + Cross-Color (1) + SIMD Subtract-Green (2)
        let pred_bits = 4usize;
        let (pw, ph, pred_modes) = apply_predictor_forward(&mut work, w, h, pred_bits);
        bw.write_bits(1, 1);
        bw.write_bits(0, 2); // PREDICTOR_TRANSFORM
        bw.write_bits((pred_bits - 2) as u32, 3);
        encode_image_data(&mut bw, &pred_modes, pw, ph, 0, false);

        let cc_bits = 4usize;
        let (cw, ch, cc_grid) = apply_cross_color_forward(&mut work, w, h, cc_bits);
        bw.write_bits(1, 1);
        bw.write_bits(1, 2); // CROSS_COLOR_TRANSFORM
        bw.write_bits((cc_bits - 2) as u32, 3);
        encode_image_data(&mut bw, &cc_grid, cw, ch, 0, false);
    }

    subtract_green_simd(&mut work);
    bw.write_bits(1, 1);
    bw.write_bits(2, 2); // SUBTRACT_GREEN_TRANSFORM

    bw.write_bits(0, 1); // no more transforms
    encode_image_data(&mut bw, &work, w, h, 6, true);

    let payload = bw.align_and_finish();
    let pad = payload.len() & 1;
    let riff_size = (4 + 8 + payload.len() + pad) as u32;
    let mut riff = Vec::with_capacity(8 + riff_size as usize);
    riff.extend_from_slice(b"RIFF");
    riff.extend_from_slice(&riff_size.to_le_bytes());
    riff.extend_from_slice(b"WEBP");
    riff.extend_from_slice(b"VP8L");
    riff.extend_from_slice(&(payload.len() as u32).to_le_bytes());
    riff.extend_from_slice(&payload);
    if pad == 1 {
        riff.push(0);
    }
    riff
}

enum Transform {
    Predictor { bits: usize, modes: Vec<u32> },
    CrossColor { bits: usize, grid: Vec<u32> },
    SubtractGreen,
    ColorIndexing { delta_pal: Vec<u32> },
}

/// Decode a RIFF / WEBPVP8L container bitstream back into ARGB pixels.
pub fn decode_vp8l(riff: &[u8]) -> Option<(usize, usize, Vec<u32>)> {
    if riff.len() < 21 || &riff[0..4] != b"RIFF" || &riff[8..16] != b"WEBPVP8L" {
        return None;
    }
    let chunk_len = u32::from_le_bytes([riff[16], riff[17], riff[18], riff[19]]) as usize;
    if 20 + chunk_len > riff.len() {
        return None;
    }
    let mut br = BitReader::new(&riff[20..20 + chunk_len]);
    if br.read_bits(8)? != VP8L_MAGIC {
        return None;
    }
    let w = br.read_bits(14)? as usize + 1;
    let h = br.read_bits(14)? as usize + 1;
    let _alpha = br.read_bits(1)?;
    let _ver = br.read_bits(3)?;

    let mut transforms: Vec<Transform> = Vec::new();
    while br.read_bits(1)? == 1 {
        let kind = br.read_bits(2)?;
        match kind {
            0 => {
                let bits = br.read_bits(3)? as usize + 2;
                let tw = (w + (1 << bits) - 1) >> bits;
                let th = (h + (1 << bits) - 1) >> bits;
                let modes = decode_image_data(&mut br, tw, th, false)?;
                transforms.push(Transform::Predictor { bits, modes });
            }
            1 => {
                let bits = br.read_bits(3)? as usize + 2;
                let tw = (w + (1 << bits) - 1) >> bits;
                let th = (h + (1 << bits) - 1) >> bits;
                let grid = decode_image_data(&mut br, tw, th, false)?;
                transforms.push(Transform::CrossColor { bits, grid });
            }
            2 => {
                transforms.push(Transform::SubtractGreen);
            }
            3 => {
                let pal_size = br.read_bits(8)? as usize + 1;
                let delta_pal = decode_image_data(&mut br, pal_size, 1, false)?;
                transforms.push(Transform::ColorIndexing { delta_pal });
            }
            _ => return None,
        }
    }

    let mut pixels = decode_image_data(&mut br, w, h, true)?;
    for tf in transforms.into_iter().rev() {
        match tf {
            Transform::SubtractGreen => add_green_simd(&mut pixels),
            Transform::CrossColor { bits, grid } => {
                apply_cross_color_inverse(&mut pixels, w, h, bits, &grid);
            }
            Transform::Predictor { bits, modes } => {
                apply_predictor_inverse(&mut pixels, w, h, bits, &modes);
            }
            Transform::ColorIndexing { delta_pal } => {
                pixels = apply_palette_inverse(&pixels, &delta_pal);
            }
        }
    }

    Some((w, h, pixels))
}
