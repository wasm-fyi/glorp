use alloc::vec;
use alloc::vec::Vec;

pub const WIDTH: usize = 320;
pub const HEIGHT: usize = 192;
pub const MB_SIZE: usize = 16;
pub const MB_W: usize = WIDTH / MB_SIZE;
pub const MB_H: usize = HEIGHT / MB_SIZE;

#[inline]
fn val_noise(ix: i32, iy: i32) -> i32 {
    let h = (ix.wrapping_mul(374761393) ^ iy.wrapping_mul(668265263)).wrapping_mul(1274126177);
    ((h >> 24) & 0xFF) as i32
}

#[inline]
fn smooth_noise(x: i32, y: i32, shift: i32) -> i32 {
    let mask = (1 << shift) - 1;
    let gx = x >> shift;
    let gy = y >> shift;
    let fx = x & mask;
    let fy = y & mask;
    let v00 = val_noise(gx, gy);
    let v10 = val_noise(gx + 1, gy);
    let v01 = val_noise(gx, gy + 1);
    let v11 = val_noise(gx + 1, gy + 1);
    let top = v00 * (mask + 1 - fx) + v10 * fx;
    let bot = v01 * (mask + 1 - fx) + v11 * fx;
    (top * (mask + 1 - fy) + bot * fy) >> (shift * 2)
}

#[inline]
fn bg_texture(x: i32, y: i32) -> i32 {
    // Multi-octave smooth spatial value noise (wide autocorrelation basin for LDSP)
    let oct1 = smooth_noise(x, y, 5); // 32px broad hills
    let oct2 = smooth_noise(x, y, 4); // 16px medium features
    let oct3 = smooth_noise(x, y, 3); // 8px fine texture
    (oct1 * 5 + oct2 * 3 + oct3 * 2) / 10
}

#[inline]
fn fg_texture(lx: i32, ly: i32) -> i32 {
    let ring = ((lx - 32) * (lx - 32) + (ly - 24) * (ly - 24)) & 63;
    let stripes = if ((lx + ly * 2) & 7) < 4 { 42 } else { -36 };
    128 + stripes + (ring >> 1)
}

pub struct FramePair {
    pub ref_luma: Vec<u8>,
    pub cur_luma: Vec<u8>,
}

pub fn synthesize_frame_pair(
    pan_x: i32,
    pan_y: i32,
    obj_vx: i32,
    obj_vy: i32,
    noise_seed: u32,
) -> FramePair {
    let n = WIDTH * HEIGHT;
    let mut ref_luma = vec![0u8; n];
    let mut cur_luma = vec![0u8; n];

    // Moving foreground object box in reference frame
    let ref_obj_x0 = 96;
    let ref_obj_y0 = 48;
    let obj_w = 64;
    let obj_h = 48;

    // In current frame, camera panned by (pan_x, pan_y), so world coords shift by (pan_x, pan_y)
    // meaning matching block in ref is at (x + pan_x, y + pan_y)
    // and object moved on screen such that ref_pos = cur_pos + (obj_vx, obj_vy)
    let cur_obj_x0 = ref_obj_x0 - obj_vx;
    let cur_obj_y0 = ref_obj_y0 - obj_vy;

    for y in 0..HEIGHT as i32 {
        for x in 0..WIDTH as i32 {
            // Reference frame
            let mut rval = bg_texture(x, y);
            if x >= ref_obj_x0 && x < ref_obj_x0 + obj_w && y >= ref_obj_y0 && y < ref_obj_y0 + obj_h {
                rval = fg_texture(x - ref_obj_x0, y - ref_obj_y0);
            }
            ref_luma[y as usize * WIDTH + x as usize] = rval.clamp(0, 255) as u8;

            // Current frame
            let mut cval = bg_texture(x + pan_x, y + pan_y);
            if x >= cur_obj_x0 && x < cur_obj_x0 + obj_w && y >= cur_obj_y0 && y < cur_obj_y0 + obj_h {
                cval = fg_texture(x - cur_obj_x0, y - cur_obj_y0);
            }
            // Small deterministic sensor noise (+/- 1..2 luma levels)
            let h = ((x as u32).wrapping_mul(374761393)
                ^ (y as u32).wrapping_mul(668265263)
                ^ noise_seed)
                .wrapping_mul(1274126177);
            let n_off = ((h >> 29) as i32) - 3;
            cur_luma[y as usize * WIDTH + x as usize] = (cval + n_off).clamp(0, 255) as u8;
        }
    }

    FramePair { ref_luma, cur_luma }
}
