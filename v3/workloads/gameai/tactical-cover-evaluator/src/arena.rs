use glam::Vec2;
use smallvec::SmallVec;

pub const GRID_W: usize = 48;
pub const GRID_H: usize = 48;

#[derive(Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum CellType {
    Open = 0,
    HalfCover = 1,
    FullCover = 2,
}

#[derive(Clone, Copy)]
pub struct Threat {
    pub pos: Vec2,
    pub facing: Vec2,
    pub opt_range: f32,
    pub lethality: f32,
}

#[derive(Clone, Copy)]
#[allow(dead_code)]
pub struct CandidatePoint {
    pub gx: u16,
    pub gy: u16,
    pub pos: Vec2,
    pub elevation: f32,
    pub cover_mask: u16,
    pub adjacent_cover_dirs: u8,
}

pub struct TacticalArena {
    pub cells: Vec<CellType>,
    pub threats: SmallVec<[Threat; 8]>,
    pub allies: SmallVec<[Vec2; 6]>,
    pub objective: Vec2,
    pub candidates: Vec<CandidatePoint>,
}

impl TacticalArena {
    #[inline]
    pub fn cell(&self, x: i32, y: i32) -> CellType {
        if x < 0 || y < 0 || x >= GRID_W as i32 || y >= GRID_H as i32 {
            return CellType::FullCover;
        }
        self.cells[y as usize * GRID_W + x as usize]
    }
}

struct SplitMix64(u64);

impl SplitMix64 {
    #[inline]
    fn next_u64(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        z ^ (z >> 31)
    }

    #[inline]
    fn next_f32(&mut self) -> f32 {
        ((self.next_u64() >> 40) as f32) * (1.0 / 16_777_216.0)
    }
}

fn stamp_rect(
    cells: &mut [CellType],
    x0: usize,
    y0: usize,
    w: usize,
    h: usize,
    kind: CellType,
) {
    let x1 = (x0 + w).min(GRID_W);
    let y1 = (y0 + h).min(GRID_H);
    for y in y0..y1 {
        for x in x0..x1 {
            cells[y * GRID_W + x] = kind;
        }
    }
}

pub fn build_scenario(scenario_id: usize) -> TacticalArena {
    let mut rng = SplitMix64(0x7461_6374_6963_3031u64 ^ ((scenario_id as u64).wrapping_mul(0x517c_c1b7_2722_0a95)));
    let mut cells = vec![CellType::Open; GRID_W * GRID_H];
    let mut elevation = vec![0.0f32; GRID_W * GRID_H];

    // Perimeter walls
    stamp_rect(&mut cells, 0, 0, GRID_W, 1, CellType::FullCover);
    stamp_rect(&mut cells, 0, GRID_H - 1, GRID_W, 1, CellType::FullCover);
    stamp_rect(&mut cells, 0, 0, 1, GRID_H, CellType::FullCover);
    stamp_rect(&mut cells, GRID_W - 1, 0, 1, GRID_H, CellType::FullCover);

    // Elevation tiers (central high ground or flanking ridges)
    for y in 1..GRID_H - 1 {
        for x in 1..GRID_W - 1 {
            let fx = (x as f32) / (GRID_W as f32) - 0.5;
            let fy = (y as f32) / (GRID_H as f32) - 0.5;
            let ridge = match scenario_id & 3 {
                0 => (1.0 - (fx * fx + fy * fy) * 3.5).max(0.0) * 2.0,
                1 => ((fx * 3.2).sin() * (fy * 2.8).cos() + 0.5).max(0.0) * 1.6,
                2 => (fx.abs() * 2.4 - 0.3).clamp(0.0, 1.8),
                _ => ((fx + fy) * 1.8).abs().clamp(0.0, 2.0),
            };
            elevation[y * GRID_W + x] = ridge;
        }
    }

    // Place deterministic architectural cover structures (pillars, L-walls, barricades)
    match scenario_id & 3 {
        0 => {
            // Courtyard with central bunker and flanking waist-high barricades
            stamp_rect(&mut cells, 18, 18, 4, 2, CellType::FullCover);
            stamp_rect(&mut cells, 26, 28, 4, 2, CellType::FullCover);
            stamp_rect(&mut cells, 14, 26, 2, 5, CellType::FullCover);
            stamp_rect(&mut cells, 32, 16, 2, 5, CellType::FullCover);
            stamp_rect(&mut cells, 21, 13, 6, 1, CellType::HalfCover);
            stamp_rect(&mut cells, 21, 34, 6, 1, CellType::HalfCover);
            stamp_rect(&mut cells, 10, 18, 1, 8, CellType::HalfCover);
            stamp_rect(&mut cells, 37, 22, 1, 8, CellType::HalfCover);
        }
        1 => {
            // Urban street corridor with staggered sandbags and corner buildings
            stamp_rect(&mut cells, 8, 8, 8, 7, CellType::FullCover);
            stamp_rect(&mut cells, 31, 8, 9, 7, CellType::FullCover);
            stamp_rect(&mut cells, 8, 32, 9, 8, CellType::FullCover);
            stamp_rect(&mut cells, 32, 33, 8, 7, CellType::FullCover);
            for k in 0..5 {
                let cx = 14 + k * 5;
                let cy = if k % 2 == 0 { 20 } else { 26 };
                stamp_rect(&mut cells, cx, cy, 3, 1, CellType::HalfCover);
            }
        }
        2 => {
            // Warehouse pillared hall
            for gy in (10..40).step_by(8) {
                for gx in (10..40).step_by(8) {
                    stamp_rect(&mut cells, gx, gy, 2, 2, CellType::FullCover);
                    if (gx + gy) % 16 == 4 {
                        stamp_rect(&mut cells, gx + 2, gy, 3, 1, CellType::HalfCover);
                    }
                }
            }
        }
        _ => {
            // Asymmetric chokepoint & flank tunnels
            stamp_rect(&mut cells, 22, 6, 3, 14, CellType::FullCover);
            stamp_rect(&mut cells, 22, 28, 3, 14, CellType::FullCover);
            stamp_rect(&mut cells, 19, 22, 1, 4, CellType::HalfCover);
            stamp_rect(&mut cells, 27, 22, 1, 4, CellType::HalfCover);
            stamp_rect(&mut cells, 12, 12, 4, 3, CellType::HalfCover);
            stamp_rect(&mut cells, 32, 32, 4, 3, CellType::HalfCover);
        }
    }

    // Add deterministic scattered tactical crates/rocks
    for _ in 0..22 {
        let gx = 4 + (rng.next_u64() as usize % (GRID_W - 8));
        let gy = 4 + (rng.next_u64() as usize % (GRID_H - 8));
        let kind = if (rng.next_u64() & 3) == 0 {
            CellType::FullCover
        } else {
            CellType::HalfCover
        };
        if cells[gy * GRID_W + gx] == CellType::Open {
            cells[gy * GRID_W + gx] = kind;
        }
    }

    // Place threats on the far side of the arena
    let mut threats = SmallVec::new();
    let threat_count = 4 + (scenario_id % 3);
    for i in 0..threat_count {
        let mut tx = 26 + ((i * 5 + (rng.next_u64() as usize % 7)) % 17);
        let mut ty = 7 + ((i * 9 + (rng.next_u64() as usize % 9)) % 34);
        while cells[ty * GRID_W + tx] != CellType::Open {
            tx = if tx > 4 { tx - 1 } else { 40 };
            ty = if ty > 4 { ty - 1 } else { 40 };
        }
        let angle = std::f32::consts::PI + (rng.next_f32() - 0.5) * 1.1;
        threats.push(Threat {
            pos: Vec2::new(tx as f32 + 0.5, ty as f32 + 0.5),
            facing: Vec2::new(angle.cos(), angle.sin()).normalize(),
            opt_range: 11.0 + (i as f32) * 2.5,
            lethality: 0.8 + (i as f32) * 0.25,
        });
    }

    // Place squad allies on the near side
    let mut allies = SmallVec::new();
    for i in 0..3 {
        let ax = 6.5 + (i as f32) * 2.5;
        let ay = 14.0 + (i as f32) * 9.0;
        allies.push(Vec2::new(ax, ay));
    }

    let objective = Vec2::new(35.0, 24.0);

    // Collect tactical candidate points: any Open cell adjacent (4- or 8-connected) to cover,
    // plus every second open cell on elevated ground.
    let mut candidates = Vec::with_capacity(640);
    let dirs8: [(i32, i32); 8] = [
        (1, 0),
        (1, 1),
        (0, 1),
        (-1, 1),
        (-1, 0),
        (-1, -1),
        (0, -1),
        (1, -1),
    ];

    for gy in 2..GRID_H - 2 {
        for gx in 2..GRID_W - 2 {
            if cells[gy * GRID_W + gx] != CellType::Open {
                continue;
            }
            let mut adj_dirs = 0u8;
            for (d_idx, &(dx, dy)) in dirs8.iter().enumerate() {
                let nx = (gx as i32 + dx) as usize;
                let ny = (gy as i32 + dy) as usize;
                if cells[ny * GRID_W + nx] != CellType::Open {
                    adj_dirs |= 1u8 << d_idx;
                }
            }
            let high_ground = elevation[gy * GRID_W + gx] > 0.85;
            if adj_dirs != 0 || (high_ground && ((gx + gy) % 3 == 0)) {
                candidates.push(CandidatePoint {
                    gx: gx as u16,
                    gy: gy as u16,
                    pos: Vec2::new(gx as f32 + 0.5, gy as f32 + 0.5),
                    elevation: elevation[gy * GRID_W + gx],
                    cover_mask: 0,
                    adjacent_cover_dirs: adj_dirs,
                });
            }
        }
    }

    TacticalArena {
        cells,
        threats,
        allies,
        objective,
        candidates,
    }
}
