extern crate alloc;

use alloc::vec;
use alloc::vec::Vec;
use crate::rng::Xorshift64;

pub const WIDTH: usize = 160;
pub const HEIGHT: usize = 120;
pub const PIXELS: usize = WIDTH * HEIGHT;

pub struct FrameRgb {
    pub r: Vec<u8>,
    pub g: Vec<u8>,
    pub b: Vec<u8>,
}

impl FrameRgb {
    pub fn new() -> Self {
        Self {
            r: vec![0u8; PIXELS],
            g: vec![0u8; PIXELS],
            b: vec![0u8; PIXELS],
        }
    }
}

#[inline(always)]
fn clamp_u8(v: i32) -> u8 {
    v.clamp(0, 255) as u8
}

/// Synthesize a realistic 24-frame surveillance-style video sequence:
/// - Static textured background (brick/pavement gradient, horizon, periodic posts)
/// - Subtle dynamic foliage jitter & sensor noise
/// - Moving pedestrian silhouette (head + torso + swinging stride)
/// - Moving vehicle box with wheels
/// - Bouncing circular drone target
/// - Frame 0..2 static "ghost" object that departs at frame 3 to exercise ViBe absorption
pub fn generate_frame(frame_idx: usize, rng: &mut Xorshift64, out: &mut FrameRgb) {
    let t = frame_idx as i32;

    // 1. Textured static background + subtle sensor noise
    for y in 0..HEIGHT {
        let row = y * WIDTH;
        let is_sky = y < 44;
        for x in 0..WIDTH {
            let idx = row + x;
            let noise = ((rng.next_u32() & 7) as i32) - 3;

            let (mut br, mut bg, mut bb) = if is_sky {
                (
                    110 + (y as i32) / 2,
                    155 + (y as i32) / 3,
                    215 - (y as i32) / 4,
                )
            } else {
                let tile = (((x / 16) + (y / 12)) & 1) as i32;
                let base = 78 + tile * 14 + ((y as i32 - 44) / 3);
                (base + 4, base + 2, base - 4)
            };

            // Vertical lamppost / fence pillars
            if (x >= 26 && x <= 30 && y >= 22 && y <= 98)
                || (x >= 128 && x <= 132 && y >= 26 && y <= 96)
            {
                br = 58;
                bg = 62;
                bb = 70;
            }

            // Swaying tree canopy on left-top corner (dynamic background jitter)
            let dx_tree = (x as i32) - (22 + ((t & 3) - 1));
            let dy_tree = (y as i32) - 28;
            if dx_tree * dx_tree + dy_tree * dy_tree < 14 * 14 {
                br = 46 + ((x as i32 * 5 + y as i32 * 3) & 15);
                bg = 112 + ((x as i32 * 3 + t * 7) & 15);
                bb = 48;
            }

            out.r[idx] = clamp_u8(br + noise);
            out.g[idx] = clamp_u8(bg + noise);
            out.b[idx] = clamp_u8(bb + noise);
        }
    }

    // 2. Temporary foreground object present only in frames 0..3 ("ghost" test)
    if frame_idx < 3 {
        for y in 68..86 {
            for x in 108..124 {
                let idx = y * WIDTH + x;
                out.r[idx] = 205;
                out.g[idx] = 75;
                out.b[idx] = 60;
            }
        }
    }

    // 3. Moving vehicle silhouette (left -> right)
    let car_x0 = 8 + t * 5;
    let car_y0 = 62;
    let car_w = 34;
    let car_h = 16;
    for y in car_y0..(car_y0 + car_h) {
        if y >= HEIGHT {
            continue;
        }
        for x in car_x0..(car_x0 + car_w) {
            if x < 0 || x >= WIDTH as i32 {
                continue;
            }
            let idx = y * WIDTH + (x as usize);
            let cabin = y < car_y0 + 7 && x >= car_x0 + 6 && x < car_x0 + 25;
            if cabin {
                out.r[idx] = 48;
                out.g[idx] = 86;
                out.b[idx] = 148;
            } else {
                out.r[idx] = 212;
                out.g[idx] = 52;
                out.b[idx] = 44;
            }
        }
    }
    // Wheels
    for wx in [car_x0 + 7, car_x0 + 26] {
        for dy in -3..=3 {
            for dx in -3..=3 {
                if dx * dx + dy * dy <= 10 {
                    let px = wx + dx;
                    let py = (car_y0 as i32) + (car_h as i32) + dy;
                    if px >= 0 && px < WIDTH as i32 && py >= 0 && py < HEIGHT as i32 {
                        let idx = (py as usize) * WIDTH + (px as usize);
                        out.r[idx] = 22;
                        out.g[idx] = 22;
                        out.b[idx] = 26;
                    }
                }
            }
        }
    }

    // 4. Walking pedestrian silhouette (right -> left)
    let ped_cx = (WIDTH as i32) - 18 - t * 4;
    let ped_head_y = 54i32;
    // Head
    for dy in -4..=4 {
        for dx in -4..=4 {
            if dx * dx + dy * dy <= 16 {
                let px = ped_cx + dx;
                let py = ped_head_y + dy;
                if px >= 0 && px < WIDTH as i32 && py >= 0 && py < HEIGHT as i32 {
                    let idx = (py as usize) * WIDTH + (px as usize);
                    out.r[idx] = 232;
                    out.g[idx] = 192;
                    out.b[idx] = 158;
                }
            }
        }
    }
    // Torso
    for py in (ped_head_y + 4)..(ped_head_y + 20) {
        for px in (ped_cx - 5)..=(ped_cx + 5) {
            if px >= 0 && px < WIDTH as i32 && py >= 0 && py < HEIGHT as i32 {
                let idx = (py as usize) * WIDTH + (px as usize);
                out.r[idx] = 36;
                out.g[idx] = 165;
                out.b[idx] = 198;
            }
        }
    }
    // Striding legs
    let stride = ((t % 6) - 3).abs();
    for step in 0..12 {
        let py = ped_head_y + 20 + step;
        let lx = ped_cx - 2 - (step * stride) / 8;
        let rx = ped_cx + 2 + (step * stride) / 8;
        for px in [lx, lx + 1, rx - 1, rx] {
            if px >= 0 && px < WIDTH as i32 && py >= 0 && py < HEIGHT as i32 {
                let idx = (py as usize) * WIDTH + (px as usize);
                out.r[idx] = 38;
                out.g[idx] = 44;
                out.b[idx] = 88;
            }
        }
    }

    // 5. Bouncing circular drone target
    let drone_cx = 40 + ((t * 7) % 90);
    let drone_cy = 34 + (((t * 5) % 24) - 12).abs();
    for dy in -5..=5 {
        for dx in -5..=5 {
            if dx * dx + dy * dy <= 25 {
                let px = drone_cx + dx;
                let py = drone_cy + dy;
                if px >= 0 && px < WIDTH as i32 && py >= 0 && py < HEIGHT as i32 {
                    let idx = (py as usize) * WIDTH + (px as usize);
                    out.r[idx] = 248;
                    out.g[idx] = 224;
                    out.b[idx] = 42;
                }
            }
        }
    }
}
