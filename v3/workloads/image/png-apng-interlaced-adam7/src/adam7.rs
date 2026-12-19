pub const PASS_X_START: [usize; 7] = [0, 4, 0, 2, 0, 1, 0];
pub const PASS_Y_START: [usize; 7] = [0, 0, 4, 0, 2, 0, 1];
pub const PASS_X_STEP: [usize; 7] = [8, 8, 4, 4, 2, 2, 1];
pub const PASS_Y_STEP: [usize; 7] = [8, 8, 8, 4, 4, 2, 2];

#[inline]
pub fn pass_dims(width: usize, height: usize, pass: usize) -> (usize, usize) {
    let xs = PASS_X_START[pass];
    let ys = PASS_Y_START[pass];
    let x_step = PASS_X_STEP[pass];
    let y_step = PASS_Y_STEP[pass];
    let pw = if width > xs {
        (width - xs + x_step - 1) / x_step
    } else {
        0
    };
    let ph = if height > ys {
        (height - ys + y_step - 1) / y_step
    } else {
        0
    };
    (pw, ph)
}

#[inline]
fn paeth_predictor(a: u8, b: u8, c: u8) -> u8 {
    let a = a as i32;
    let b = b as i32;
    let c = c as i32;
    let p = a + b - c;
    let pa = (p - a).abs();
    let pb = (p - b).abs();
    let pc = (p - c).abs();
    if pa <= pb && pa <= pc {
        a as u8
    } else if pb <= pc {
        b as u8
    } else {
        c as u8
    }
}

/// Encodes an RGBA8 image into 7 Adam7 interlaced passes with adaptive per-row PNG filters.
pub fn encode_adam7_filtered(rgba: &[u8], width: usize, height: usize) -> Vec<u8> {
    let mut out = Vec::with_capacity(width * height * 4 + height * 2);
    let bpp = 4usize;

    for pass in 0..7 {
        let (pw, ph) = pass_dims(width, height, pass);
        if pw == 0 || ph == 0 {
            continue;
        }
        let stride = pw * bpp;
        let mut prev_row = vec![0u8; stride];
        let mut cur_row = vec![0u8; stride];

        for py in 0..ph {
            let sy = PASS_Y_START[pass] + py * PASS_Y_STEP[pass];
            for px in 0..pw {
                let sx = PASS_X_START[pass] + px * PASS_X_STEP[pass];
                let sidx = (sy * width + sx) * 4;
                let didx = px * 4;
                cur_row[didx..didx + 4].copy_from_slice(&rgba[sidx..sidx + 4]);
            }

            // Cycle through PNG filter types (None, Sub, Up, Average, Paeth) deterministically
            let ftype = ((py + pass) % 5) as u8;
            out.push(ftype);

            for i in 0..stride {
                let x = cur_row[i];
                let a = if i >= bpp { cur_row[i - bpp] } else { 0 };
                let b = prev_row[i];
                let c = if i >= bpp { prev_row[i - bpp] } else { 0 };
                let enc = match ftype {
                    0 => x,
                    1 => x.wrapping_sub(a),
                    2 => x.wrapping_sub(b),
                    3 => x.wrapping_sub((((a as u16) + (b as u16)) >> 1) as u8),
                    _ => x.wrapping_sub(paeth_predictor(a, b, c)),
                };
                out.push(enc);
            }
            prev_row.copy_from_slice(&cur_row);
        }
    }

    out
}

/// Decodes an Adam7-interlaced filtered byte stream into a full RGBA8 image.
pub fn decode_adam7_filtered(
    stream: &[u8],
    width: usize,
    height: usize,
    out_rgba: &mut [u8],
) -> Result<usize, &'static str> {
    let bpp = 4usize;
    let mut pos = 0usize;
    let mut passes_decoded = 0usize;

    for pass in 0..7 {
        let (pw, ph) = pass_dims(width, height, pass);
        if pw == 0 || ph == 0 {
            continue;
        }
        passes_decoded += 1;
        let stride = pw * bpp;
        let mut prev_row = vec![0u8; stride];
        let mut cur_row = vec![0u8; stride];

        for py in 0..ph {
            if pos + 1 + stride > stream.len() {
                return Err("truncated scanline");
            }
            let ftype = stream[pos];
            pos += 1;
            let raw = &stream[pos..pos + stride];
            pos += stride;

            crate::unfilter::unfilter_scanline(ftype, raw, &prev_row, &mut cur_row, bpp)?;

            let dy = PASS_Y_START[pass] + py * PASS_Y_STEP[pass];
            for px in 0..pw {
                let dx = PASS_X_START[pass] + px * PASS_X_STEP[pass];
                let didx = (dy * width + dx) * 4;
                let sidx = px * 4;
                out_rgba[didx..didx + 4].copy_from_slice(&cur_row[sidx..sidx + 4]);
            }
            prev_row.copy_from_slice(&cur_row);
        }
    }

    Ok(passes_decoded)
}
