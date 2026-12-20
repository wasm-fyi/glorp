pub const WIDTH: usize = 256;
pub const HEIGHT: usize = 192;
pub const NUM_PIX: usize = WIDTH * HEIGHT;

#[inline(always)]
fn pack_rgba(r: u8, g: u8, b: u8) -> u32 {
    (r as u32) | ((g as u32) << 8) | ((b as u32) << 16) | 0xFF00_0000
}

#[inline(always)]
fn edge_fn(ax: f32, ay: f32, bx: f32, by: f32, px: f32, py: f32) -> f32 {
    (bx - ax) * (py - ay) - (by - ay) * (px - ax)
}

fn draw_tri_aliased(
    buf: &mut [u32; NUM_PIX],
    ax: f32, ay: f32,
    bx: f32, by: f32,
    cx: f32, cy: f32,
    color: u32,
) {
    let area = edge_fn(ax, ay, bx, by, cx, cy);
    if libm::fabsf(area) < 0.01 {
        return;
    }
    let sign = if area > 0.0 { 1.0 } else { -1.0 };

    let min_x = libm::floorf(ax.min(bx).min(cx)).max(0.0) as isize;
    let max_x = (libm::ceilf(ax.max(bx).max(cx)) as isize).min((WIDTH - 1) as isize);
    let min_y = libm::floorf(ay.min(by).min(cy)).max(0.0) as isize;
    let max_y = (libm::ceilf(ay.max(by).max(cy)) as isize).min((HEIGHT - 1) as isize);

    let mut y = min_y;
    while y <= max_y {
        let py = y as f32 + 0.5;
        let mut x = min_x;
        while x <= max_x {
            let px = x as f32 + 0.5;
            let w0 = edge_fn(bx, by, cx, cy, px, py) * sign;
            let w1 = edge_fn(cx, cy, ax, ay, px, py) * sign;
            let w2 = edge_fn(ax, ay, bx, by, px, py) * sign;
            if w0 >= 0.0 && w1 >= 0.0 && w2 >= 0.0 {
                buf[(y as usize) * WIDTH + (x as usize)] = color;
            }
            x += 1;
        }
        y += 1;
    }
}

fn draw_line_aliased(buf: &mut [u32; NUM_PIX], mut x0: i32, mut y0: i32, x1: i32, y1: i32, color: u32) {
    let dx = (x1 - x0).abs();
    let sx = if x0 < x1 { 1 } else { -1 };
    let dy = -(y1 - y0).abs();
    let sy = if y0 < y1 { 1 } else { -1 };
    let mut err = dx + dy;

    loop {
        if x0 >= 0 && x0 < WIDTH as i32 && y0 >= 0 && y0 < HEIGHT as i32 {
            buf[(y0 as usize) * WIDTH + (x0 as usize)] = color;
        }
        if x0 == x1 && y0 == y1 {
            break;
        }
        let e2 = 2 * err;
        if e2 >= dy {
            err += dy;
            x0 += sx;
        }
        if e2 <= dx {
            err += dx;
            y0 += sy;
        }
    }
}

pub fn render_aliased_scene(buf: &mut [u32; NUM_PIX], variant: usize) {
    let sky = pack_rgba(24, 34, 58);
    let mut i = 0;
    while i < NUM_PIX {
        buf[i] = sky;
        i += 1;
    }

    // 1. Perspective checkerboard floor (y >= 92) producing shallow-angle horizontal & diagonal edges
    let horizon = 90usize;
    let angle = if variant == 0 { 0.28f32 } else { -0.45f32 };
    let ca = libm::cosf(angle);
    let sa = libm::sinf(angle);

    let mut y = horizon;
    while y < HEIGHT {
        let dy = (y - horizon + 2) as f32;
        let z = 140.0f32 / dy;
        let mut x = 0;
        while x < WIDTH {
            let sx = (x as f32 - (WIDTH as f32 * 0.5)) * z * 0.012;
            let sz = z * 0.55;
            let u = sx * ca - sz * sa;
            let v = sx * sa + sz * ca;
            let cu = libm::floorf(u) as i32;
            let cv = libm::floorf(v) as i32;
            let col = if ((cu + cv) & 1) == 0 {
                pack_rgba(232, 224, 206)
            } else {
                pack_rgba(44, 56, 74)
            };
            buf[y * WIDTH + x] = col;
            x += 1;
        }
        y += 1;
    }

    // 2. High-contrast foreground geometric silhouettes (sharp triangles & star blades)
    let shift_x = if variant == 0 { 0.0f32 } else { 22.0f32 };
    draw_tri_aliased(buf, 28.0 + shift_x, 152.0, 96.0 + shift_x, 22.0, 128.0 + shift_x, 146.0, pack_rgba(242, 92, 64));
    draw_tri_aliased(buf, 114.0 - shift_x * 0.5, 160.0, 174.0, 18.0, 228.0, 134.0, pack_rgba(74, 204, 232));
    draw_tri_aliased(buf, 64.0, 74.0, 204.0, 48.0, 150.0, 118.0, pack_rgba(248, 214, 72));

    // 3. Hard-edged circular planet/disc in upper-left
    let cx = if variant == 0 { 52i32 } else { 202i32 };
    let cy = 44i32;
    let r2 = 22 * 22;
    let mut py = cy - 23;
    while py <= cy + 23 {
        let mut px = cx - 23;
        while px <= cx + 23 {
            let dx = px - cx;
            let dy = py - cy;
            if dx * dx + dy * dy <= r2 && px >= 0 && py >= 0 && (px as usize) < WIDTH && (py as usize) < HEIGHT {
                buf[(py as usize) * WIDTH + (px as usize)] = pack_rgba(246, 244, 236);
            }
            px += 1;
        }
        py += 1;
    }

    // 4. Thin 1-pixel diagonal CAD wireframe cross-lines
    draw_line_aliased(buf, 10, 16, 244, 176, pack_rgba(255, 255, 255));
    draw_line_aliased(buf, 244, 16, 10, 176, pack_rgba(128, 255, 176));
    draw_line_aliased(buf, 18, 96, 238, 122, pack_rgba(255, 140, 220));
}
