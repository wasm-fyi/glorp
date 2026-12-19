use glam::{IVec3, Vec3};

pub const NX: usize = 28;
pub const NY: usize = 22;
pub const NZ: usize = 18;
/// Padded X stride (multiple of 4 for 128-bit f32x4 SIMD alignment)
pub const SX: usize = 32;
pub const GRID_LEN: usize = SX * NY * NZ;

/// Acoustic surface material tags (signed i8 to exercise sign-extension ops)
pub const MAT_AIR: i8 = -1;
pub const MAT_CONCRETE_FLOOR: i8 = 0;
pub const MAT_ACOUSTIC_CEILING: i8 = 1;
pub const MAT_VELVET_CURTAIN: i8 = 2;
pub const MAT_WOOD_PANEL: i8 = 3;
pub const MAT_GLASS_WINDOW: i8 = 4;
pub const MAT_BAFFLE_EDGE: i8 = 5;

/// Cell classification inside the 3D FDTD voxel volume
#[derive(Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum CellKind {
    Solid = 0,
    InteriorAir = 1,
    BoundaryAir = 2,
}

#[derive(Clone, Copy)]
pub struct BoundaryCell {
    pub idx: usize,
    pub mat_id: i8,
    pub solid_count: u8,
    /// Bitmask of air axial neighbors: bit0=+x, bit1=-x, bit2=+y, bit3=-y, bit4=+z, bit5=-z
    pub air_mask: u8,
    /// Digital Impedance Filter states (Direct Form II Transposed)
    pub s1: f32,
    pub s2: f32,
}

pub struct RoomGeometry {
    pub cell_kind: Vec<u8>,
    pub boundary_cells: Vec<BoundaryCell>,
    pub source_pos: IVec3,
    pub mic_positions: [IVec3; 4],
    pub mic_distances: [f32; 4],
}

#[inline(always)]
pub const fn grid_idx(x: usize, y: usize, z: usize) -> usize {
    (z * NY + y) * SX + x
}

impl RoomGeometry {
    pub fn build() -> Self {
        let voxel_size_m: f32 = 0.20; // 20 cm voxel -> 5.2m x 4.0m x 3.2m architectural listening room
        let mut solid_mat = vec![MAT_AIR; GRID_LEN];

        // 1. Mark exterior shell as solid with zone-specific acoustic materials
        for z in 0..NZ {
            for y in 0..NY {
                for x in 0..NX {
                    let idx = grid_idx(x, y, z);
                    if z == 0 {
                        solid_mat[idx] = MAT_CONCRETE_FLOOR;
                    } else if z == NZ - 1 {
                        solid_mat[idx] = MAT_ACOUSTIC_CEILING;
                    } else if x == NX - 1 {
                        solid_mat[idx] = MAT_VELVET_CURTAIN;
                    } else if x == 0 {
                        // Glass window inset in center of front wall, wood panel elsewhere
                        if y >= 6 && y <= 15 && z >= 5 && z <= 13 {
                            solid_mat[idx] = MAT_GLASS_WINDOW;
                        } else {
                            solid_mat[idx] = MAT_WOOD_PANEL;
                        }
                    } else if y == 0 || y == NY - 1 {
                        solid_mat[idx] = MAT_WOOD_PANEL;
                    }
                }
            }
        }

        // 2. Interior acoustic diffraction baffle wall at x = 13..14 with doorway aperture (y = 14..19, z = 1..12)
        //    Creates a genuine shadow zone behind the baffle where acoustic waves arrive purely by diffraction!
        for z in 1..(NZ - 1) {
            for y in 1..(NY - 1) {
                for x in 13..=14 {
                    let in_doorway = y >= 14 && y <= 19 && z <= 12;
                    let in_transom_slot = y >= 4 && y <= 8 && z >= 13 && z <= 15;
                    if !in_doorway && !in_transom_slot {
                        solid_mat[grid_idx(x, y, z)] = MAT_BAFFLE_EDGE;
                    }
                }
            }
        }

        // 3. Acoustic diffuser pillar in rear room quadrant (x = 20..22, y = 12..14, z = 1..14)
        for z in 1..15 {
            for y in 12..=14 {
                for x in 20..=22 {
                    solid_mat[grid_idx(x, y, z)] = MAT_WOOD_PANEL;
                }
            }
        }

        // Mark padded X columns [NX..SX) as solid sentinel
        for z in 0..NZ {
            for y in 0..NY {
                for x in NX..SX {
                    solid_mat[grid_idx(x, y, z)] = MAT_CONCRETE_FLOOR;
                }
            }
        }

        // Classify every voxel into Solid / InteriorAir (all 26 neighbors air!) / BoundaryAir
        let mut cell_kind = vec![CellKind::Solid as u8; GRID_LEN];
        let mut boundary_cells = Vec::with_capacity(4096);

        for z in 1..(NZ - 1) {
            for y in 1..(NY - 1) {
                for x in 1..(NX - 1) {
                    let idx = grid_idx(x, y, z);
                    if solid_mat[idx] != MAT_AIR {
                        cell_kind[idx] = CellKind::Solid as u8;
                        continue;
                    }

                    // Check 6 axial neighbors for locally-reacting boundary impedance
                    let nbrs = [
                        (grid_idx(x + 1, y, z), 0u8),
                        (grid_idx(x - 1, y, z), 1u8),
                        (grid_idx(x, y + 1, z), 2u8),
                        (grid_idx(x, y - 1, z), 3u8),
                        (grid_idx(x, y, z + 1), 4u8),
                        (grid_idx(x, y, z - 1), 5u8),
                    ];
                    let mut air_mask: u8 = 0;
                    let mut solid_count: u8 = 0;
                    let mut dominant_mat: i8 = MAT_CONCRETE_FLOOR;
                    let mut mat_priority: i32 = -1;

                    for &(nidx, bit) in &nbrs {
                        let m = solid_mat[nidx];
                        if m == MAT_AIR {
                            air_mask |= 1u8 << bit;
                        } else {
                            solid_count += 1;
                            // Sign-extended material priority so absorptive materials govern edges
                            let prio = (m as i32) * 3 + 1;
                            if prio > mat_priority {
                                mat_priority = prio;
                                dominant_mat = m;
                            }
                        }
                    }

                    if solid_count > 0 {
                        cell_kind[idx] = CellKind::BoundaryAir as u8;
                        boundary_cells.push(BoundaryCell {
                            idx,
                            mat_id: dominant_mat,
                            solid_count,
                            air_mask,
                            s1: 0.0,
                            s2: 0.0,
                        });
                    } else {
                        // Also check if any of the 20 diagonal neighbors is solid (diffraction corner/edge):
                        // If a diagonal neighbor is solid, treat as boundary-adjacent with K=0 (7-pt air update)
                        // so the 27-point interior SIMD kernel never reads into solid obstacles!
                        let mut diag_solid = false;
                        'diag: for dz in -1isize..=1 {
                            for dy in -1isize..=1 {
                                for dx in -1isize..=1 {
                                    if dx == 0 && dy == 0 && dz == 0 {
                                        continue;
                                    }
                                    let nx = (x as isize + dx) as usize;
                                    let ny = (y as isize + dy) as usize;
                                    let nz = (z as isize + dz) as usize;
                                    if solid_mat[grid_idx(nx, ny, nz)] != MAT_AIR {
                                        diag_solid = true;
                                        break 'diag;
                                    }
                                }
                            }
                        }
                        if diag_solid {
                            cell_kind[idx] = CellKind::BoundaryAir as u8;
                            boundary_cells.push(BoundaryCell {
                                idx,
                                mat_id: MAT_BAFFLE_EDGE,
                                solid_count: 0,
                                air_mask: 0x3F,
                                s1: 0.0,
                                s2: 0.0,
                            });
                        } else {
                            cell_kind[idx] = CellKind::InteriorAir as u8;
                        }
                    }
                }
            }
        }

        // Source in front half of room; 4 microphones probing direct, diffraction shadow, curtain, and corner
        let source_pos = IVec3::new(6, 7, 7);
        let mic_positions = [
            IVec3::new(10, 10, 8),  // Mic 0: direct field
            IVec3::new(18, 6, 7),   // Mic 1: deep acoustic shadow behind diffraction baffle
            IVec3::new(24, 15, 9),  // Mic 2: near velvet curtain & diffuser pillar
            IVec3::new(22, 18, 14), // Mic 3: upper rear corner modal probe
        ];

        let src_m = Vec3::new(
            source_pos.x as f32,
            source_pos.y as f32,
            source_pos.z as f32,
        ) * voxel_size_m;
        let mut mic_distances = [0.0f32; 4];
        for i in 0..4 {
            let mp = mic_positions[i];
            let mic_m = Vec3::new(mp.x as f32, mp.y as f32, mp.z as f32) * voxel_size_m;
            mic_distances[i] = src_m.distance(mic_m);
        }

        RoomGeometry {
            cell_kind,
            boundary_cells,
            source_pos,
            mic_positions,
            mic_distances,
        }
    }
}
