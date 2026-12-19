//! Sub-centimeter Isosurface Mesh Extraction (Marching Tetrahedra) over Memory64 8x8x8 TSDF Chunks.

use glam::Vec3;
use libm::floorf;
use xxhash_rust::xxh64::xxh64;

use crate::mem64_ffi;
use crate::tsdf_fusion::{sample_voxel_raw, CHUNK_DIM, VOXEL_SIZE};

/// Canonical 6-tetrahedra Kuhn triangulation of the unit cube (watertight & ambiguity-free).
const CUBE_TETS: [[usize; 4]; 6] = [
    [0, 5, 1, 6],
    [0, 1, 2, 6],
    [0, 2, 3, 6],
    [0, 3, 7, 6],
    [0, 7, 4, 6],
    [0, 4, 5, 6],
];

const CORNER_OFFS: [[i32; 3]; 8] = [
    [0, 0, 0],
    [1, 0, 0],
    [1, 1, 0],
    [0, 1, 0],
    [0, 0, 1],
    [1, 0, 1],
    [1, 1, 1],
    [0, 1, 1],
];

pub struct MeshSummary {
    pub num_triangles: u64,
    pub surface_area: f64,
    pub centroid: [f64; 3],
    pub vertex_digest: u64,
}

#[inline]
fn interp_edge(p0: Vec3, p1: Vec3, v0: f32, v1: f32) -> Vec3 {
    let denom = v0 - v1;
    let t = if denom.abs() < 1e-6 {
        0.5
    } else {
        (v0 / denom).clamp(0.0, 1.0)
    };
    p0 + (p1 - p0) * t
}

#[inline]
fn quant_i32(v: f32) -> i32 {
    floorf(v * 2000.0 + 0.5) as i32
}

#[inline]
fn record_tri(
    a: Vec3,
    b: Vec3,
    c: Vec3,
    tris: &mut u64,
    area_acc: &mut f64,
    cent_acc: &mut [f64; 3],
    hash_acc: &mut u64,
) {
    let e1 = b - a;
    let e2 = c - a;
    let area = 0.5 * e1.cross(e2).length() as f64;
    if area < 1e-9 {
        return;
    }
    *tris += 1;
    *area_acc += area;
    let mid = (a + b + c) * (1.0 / 3.0);
    cent_acc[0] += mid.x as f64 * area;
    cent_acc[1] += mid.y as f64 * area;
    cent_acc[2] += mid.z as f64 * area;

    let q: [i32; 9] = [
        quant_i32(a.x),
        quant_i32(a.y),
        quant_i32(a.z),
        quant_i32(b.x),
        quant_i32(b.y),
        quant_i32(b.z),
        quant_i32(c.x),
        quant_i32(c.y),
        quant_i32(c.z),
    ];
    let bytes: &[u8] = bytemuck::cast_slice(&q);
    *hash_acc = xxh64(bytes, *hash_acc);
}

/// Extract zero-level isosurface triangles across all active 8x8x8 chunks in Memory64.
pub fn extract_isosurface_mesh() -> MeshSummary {
    let n_chunks = mem64_ffi::chunk_count();
    let mut num_triangles = 0u64;
    let mut surface_area = 0.0f64;
    let mut cent_acc = [0.0f64; 3];
    let mut hash_acc = 0x545344464D455348u64;

    for cid in 0..n_chunks {
        let (cx, cy, cz) = mem64_ffi::chunk_coord(cid);
        let vx0 = cx * CHUNK_DIM;
        let vy0 = cy * CHUNK_DIM;
        let vz0 = cz * CHUNK_DIM;

        // Preload interior 8x8x8 chunk values into fast stack buffer
        let mut local_tsdf = [1.0f32; 512];
        let mut local_w = [0u16; 512];
        let mut has_neg = false;
        let mut has_pos = false;
        for idx in 0..512usize {
            let w = mem64_ffi::read_weight(cid, idx as i32);
            local_w[idx] = w;
            if w > 0 {
                let d = mem64_ffi::read_tsdf(cid, idx as i32);
                local_tsdf[idx] = d;
                if d <= 0.0 {
                    has_neg = true;
                } else {
                    has_pos = true;
                }
            }
        }
        // Skip empty / single-sign chunks quickly
        if !has_neg && !has_pos {
            continue;
        }

        for lz in 0..8i32 {
            for ly in 0..8i32 {
                for lx in 0..8i32 {
                    let mut c_val = [0.0f32; 8];
                    let mut c_pos = [Vec3::ZERO; 8];
                    let mut all_obs = true;
                    let mut mask = 0u8;

                    for k in 0..8usize {
                        let tx = lx + CORNER_OFFS[k][0];
                        let ty = ly + CORNER_OFFS[k][1];
                        let tz = lz + CORNER_OFFS[k][2];

                        let (val, w) = if tx < 8 && ty < 8 && tz < 8 {
                            let li = ((tz << 6) | (ty << 3) | tx) as usize;
                            (local_tsdf[li], local_w[li])
                        } else {
                            sample_voxel_raw(vx0 + tx, vy0 + ty, vz0 + tz)
                        };

                        if w < 2 {
                            all_obs = false;
                            break;
                        }
                        c_val[k] = val;
                        if val < 0.0 {
                            mask |= 1u8 << k;
                        }
                        c_pos[k] = Vec3::new(
                            ((vx0 + tx) as f32 + 0.5) * VOXEL_SIZE,
                            ((vy0 + ty) as f32 + 0.5) * VOXEL_SIZE,
                            ((vz0 + tz) as f32 + 0.5) * VOXEL_SIZE,
                        );
                    }

                    if !all_obs || mask == 0 || mask == 0xFF {
                        continue;
                    }

                    // Decompose active cell into 6 tetrahedra and extract zero-isosurface triangles
                    for tet in &CUBE_TETS {
                        let mut neg_idx = [0usize; 4];
                        let mut pos_idx = [0usize; 4];
                        let mut n_neg = 0usize;
                        let mut n_pos = 0usize;
                        for &ci in tet {
                            if c_val[ci] < 0.0 {
                                neg_idx[n_neg] = ci;
                                n_neg += 1;
                            } else {
                                pos_idx[n_pos] = ci;
                                n_pos += 1;
                            }
                        }

                        if n_neg == 1 && n_pos == 3 {
                            let i0 = neg_idx[0];
                            let p0 = interp_edge(c_pos[i0], c_pos[pos_idx[0]], c_val[i0], c_val[pos_idx[0]]);
                            let p1 = interp_edge(c_pos[i0], c_pos[pos_idx[1]], c_val[i0], c_val[pos_idx[1]]);
                            let p2 = interp_edge(c_pos[i0], c_pos[pos_idx[2]], c_val[i0], c_val[pos_idx[2]]);
                            record_tri(p0, p1, p2, &mut num_triangles, &mut surface_area, &mut cent_acc, &mut hash_acc);
                        } else if n_neg == 3 && n_pos == 1 {
                            let i0 = pos_idx[0];
                            let p0 = interp_edge(c_pos[i0], c_pos[neg_idx[0]], c_val[i0], c_val[neg_idx[0]]);
                            let p1 = interp_edge(c_pos[i0], c_pos[neg_idx[1]], c_val[i0], c_val[neg_idx[1]]);
                            let p2 = interp_edge(c_pos[i0], c_pos[neg_idx[2]], c_val[i0], c_val[neg_idx[2]]);
                            record_tri(p0, p2, p1, &mut num_triangles, &mut surface_area, &mut cent_acc, &mut hash_acc);
                        } else if n_neg == 2 && n_pos == 2 {
                            let a0 = neg_idx[0];
                            let a1 = neg_idx[1];
                            let b0 = pos_idx[0];
                            let b1 = pos_idx[1];
                            let p00 = interp_edge(c_pos[a0], c_pos[b0], c_val[a0], c_val[b0]);
                            let p01 = interp_edge(c_pos[a0], c_pos[b1], c_val[a0], c_val[b1]);
                            let p10 = interp_edge(c_pos[a1], c_pos[b0], c_val[a1], c_val[b0]);
                            let p11 = interp_edge(c_pos[a1], c_pos[b1], c_val[a1], c_val[b1]);
                            record_tri(p00, p01, p11, &mut num_triangles, &mut surface_area, &mut cent_acc, &mut hash_acc);
                            record_tri(p00, p11, p10, &mut num_triangles, &mut surface_area, &mut cent_acc, &mut hash_acc);
                        }
                    }
                }
            }
        }
    }

    let inv_area = if surface_area > 1e-9 {
        1.0 / surface_area
    } else {
        0.0
    };
    MeshSummary {
        num_triangles,
        surface_area,
        centroid: [
            cent_acc[0] * inv_area,
            cent_acc[1] * inv_area,
            cent_acc[2] * inv_area,
        ],
        vertex_digest: hash_acc,
    }
}
