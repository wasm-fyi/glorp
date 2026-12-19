use rand_chacha::ChaCha8Rng;
use rand_chacha::rand_core::{RngCore, SeedableRng};

pub const GRID_W: usize = 64;
pub const GRID_H: usize = 48;
pub const GRID_CELLS: usize = GRID_W * GRID_H;

pub struct DynamicScenario {
    pub static_map: Vec<u8>,
    pub true_map: Vec<u8>,
    pub dynamic_blocks: Vec<(usize, usize, usize, i32, i32)>, // (x, y, half_len, vx, vy)
    pub hidden_gates: Vec<(usize, usize, usize, usize)>,     // (x0, y0, x1, y1) unexpected obstacles
    pub start: usize,
    pub goal: usize,
}

fn fill_rect(grid: &mut [u8], x0: usize, y0: usize, x1: usize, y1: usize, val: u8) {
    for y in y0..=y1.min(GRID_H - 1) {
        for x in x0..=x1.min(GRID_W - 1) {
            grid[y * GRID_W + x] = val;
        }
    }
}

pub fn build_scenario(id: usize) -> DynamicScenario {
    let mut static_map = vec![0u8; GRID_CELLS];
    // Perimeter walls
    fill_rect(&mut static_map, 0, 0, GRID_W - 1, 0, 1);
    fill_rect(&mut static_map, 0, GRID_H - 1, GRID_W - 1, GRID_H - 1, 1);
    fill_rect(&mut static_map, 0, 0, 0, GRID_H - 1, 1);
    fill_rect(&mut static_map, GRID_W - 1, 0, GRID_W - 1, GRID_H - 1, 1);

    // Warehouse racks with multiple corridors
    for &rx in &[12, 24, 36, 48] {
        fill_rect(&mut static_map, rx, 4, rx + 2, 18, 1);
        fill_rect(&mut static_map, rx, 24, rx + 2, 42, 1);
    }

    let mut hidden_gates = Vec::new();
    let mut dynamic_blocks = Vec::new();
    let (start, goal);

    if id == 0 {
        // Primary central shortcut gets unexpectedly blocked in 3 spots
        hidden_gates.push((12, 19, 14, 23));
        hidden_gates.push((36, 19, 38, 23));
        hidden_gates.push((24, 1, 26, 3));
        dynamic_blocks.push((20, 12, 1, 0, 1));
        dynamic_blocks.push((32, 32, 1, 0, -1));
        dynamic_blocks.push((44, 16, 1, 0, 1));
        start = 21 * GRID_W + 4;
        goal = 21 * GRID_W + 58;
    } else if id == 1 {
        // Diagonal traversal with 5 moving obstacles and hidden doorway pallet
        hidden_gates.push((24, 19, 26, 23));
        hidden_gates.push((48, 19, 50, 23));
        hidden_gates.push((12, 43, 14, 46));
        dynamic_blocks.push((18, 20, 1, 0, 1));
        dynamic_blocks.push((30, 14, 1, 0, -1));
        dynamic_blocks.push((42, 28, 1, 0, 1));
        dynamic_blocks.push((54, 18, 1, 0, -1));
        start = 6 * GRID_W + 5;
        goal = 40 * GRID_W + 57;
    } else {
        // Cluttered random unexpected crates
        let mut rng = ChaCha8Rng::seed_from_u64(0xD57A_0003);
        for _ in 0..16 {
            let x = 6 + (rng.next_u32() as usize % (GRID_W - 14));
            let y = 3 + (rng.next_u32() as usize % (GRID_H - 8));
            hidden_gates.push((x, y, x + 2, y + 1));
        }
        dynamic_blocks.push((18, 22, 1, 0, 1));
        dynamic_blocks.push((30, 22, 1, 0, -1));
        dynamic_blocks.push((42, 22, 1, 0, 1));
        start = 40 * GRID_W + 4;
        goal = 8 * GRID_W + 58;
    }

    let mut true_map = static_map.clone();
    for &(x0, y0, x1, y1) in &hidden_gates {
        fill_rect(&mut true_map, x0, y0, x1, y1, 1);
    }
    true_map[start] = 0;
    true_map[goal] = 0;
    static_map[start] = 0;
    static_map[goal] = 0;

    DynamicScenario {
        static_map,
        true_map,
        dynamic_blocks,
        hidden_gates,
        start,
        goal,
    }
}

pub fn step_dynamic_obstacles(scen: &mut DynamicScenario, tick: usize) {
    // Rebuild true_map from static + hidden + current dynamic positions
    scen.true_map.copy_from_slice(&scen.static_map);
    for &(x0, y0, x1, y1) in &scen.hidden_gates {
        fill_rect(&mut scen.true_map, x0, y0, x1, y1, 1);
    }
    for &(bx, by, half, vx, vy) in &scen.dynamic_blocks {
        let phase = (tick % 16) as i32;
        let osc = if phase < 8 { phase - 4 } else { 12 - phase };
        let cx = (bx as i32 + vx * osc).clamp(2, (GRID_W - 3) as i32) as usize;
        let cy = (by as i32 + vy * osc).clamp(2, (GRID_H - 3) as i32) as usize;
        fill_rect(
            &mut scen.true_map,
            cx.saturating_sub(half),
            cy.saturating_sub(half),
            cx + half,
            cy + half,
            1,
        );
    }
    scen.true_map[scen.start] = 0;
    scen.true_map[scen.goal] = 0;
}
