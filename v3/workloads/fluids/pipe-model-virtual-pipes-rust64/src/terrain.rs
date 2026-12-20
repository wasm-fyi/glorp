use libm::{cos, exp, sin};

pub const GRID_W: usize = 96;
pub const GRID_H: usize = 96;
pub const CELLS: usize = GRID_W * GRID_H;

/// Generates a complex procedural watershed heightfield with headwater ridges,
/// meandering canyon channels, and a lower retention basin.
pub fn build_terrain(terrain: &mut [f64; CELLS]) {
    for y in 0..GRID_H {
        let ny = (y as f64) / ((GRID_H - 1) as f64);
        for x in 0..GRID_W {
            let nx = (x as f64) / ((GRID_W - 1) as f64);

            // Sloped highland-to-basin elevation
            let slope = 4.2 * (1.0 - ny) * (1.0 - 0.35 * nx);
            let ridge = 0.85 * sin(nx * 9.424778) * cos(ny * 6.283185);
            let sub_ridge = 0.35 * sin(nx * 18.849556 + ny * 12.56637);

            // Carved meandering river canyon down the watershed
            let channel_center = 0.5 + 0.18 * sin(ny * 7.5);
            let dc = nx - channel_center;
            let canyon = -1.65 * exp(-(dc * dc) / 0.012);

            // Retention bowl near lower basin
            let dx_bowl = nx - 0.62;
            let dy_bowl = ny - 0.78;
            let bowl = -1.1 * exp(-(dx_bowl * dx_bowl + dy_bowl * dy_bowl) / 0.025);

            // Raised outer rim keeps watershed closed for exact volume verification
            let rim_x = if x == 0 || x == GRID_W - 1 { 4.0 } else { 0.0 };
            let rim_y = if y == 0 || y == GRID_H - 1 { 4.0 } else { 0.0 };

            terrain[y * GRID_W + x] = 2.5 + slope + ridge + sub_ridge + canyon + bowl + rim_x + rim_y;
        }
    }
}
