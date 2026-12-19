mod fbm;
mod perlin;

use fbm::{cave_density_4x, fbm_2d_slice4, ridged_2d_slice4, terrain_classify_biome, FbmParams};
use glam::Vec3;
use perlin::Perlin3D;
use xxhash_rust::xxh64::xxh64;

const MAP_W: usize = 128;
const MAP_H: usize = 128;
const CAVE_W: usize = 32;
const CAVE_H: usize = 32;
const CAVE_D: usize = 24;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let elev_noise = Perlin3D::new(0x5445_5252_4149_4E31);
    let ridge_noise = Perlin3D::new(0x5249_4447_4553_3032);
    let moist_noise = Perlin3D::new(0x4D4F_4953_5455_5245);
    let warp_noise = Perlin3D::new(0x5741_5250_4649_454C);

    let elev_params = FbmParams {
        octaves: 5,
        base_freq: 0.022,
        lacunarity: 2.05,
        gain: 0.5,
    };
    let ridge_params = FbmParams {
        octaves: 4,
        base_freq: 0.031,
        lacunarity: 2.12,
        gain: 0.52,
    };
    let moist_params = FbmParams {
        octaves: 4,
        base_freq: 0.018,
        lacunarity: 2.0,
        gain: 0.48,
    };

    let n_cells = MAP_W * MAP_H;
    let mut heightmap = vec![0.0f32; n_cells];
    let mut moisture = vec![0.0f32; n_cells];

    // Pass 1: Domain-warped multi-octave elevation + river valley carving + moisture
    for y in 0..MAP_H {
        let fy = y as f32;
        for x in (0..MAP_W).step_by(4) {
            let fx = x as f32;
            let warp_x = warp_noise.noise3_4x(fx * 0.015, 0.015, fy * 0.015, 1.25);
            let warp_y = warp_noise.noise3_4x(fx * 0.015 + 31.7, 0.015, fy * 0.015 - 19.3, 4.75);

            let e4 = fbm_2d_slice4(
                &elev_noise,
                fx + warp_x[0] * 6.0,
                1.0,
                fy + warp_y[0] * 6.0,
                2.5,
                &elev_params,
            );
            let r4 = ridged_2d_slice4(
                &ridge_noise,
                fx + warp_x[1] * 4.0,
                1.0,
                fy + warp_y[1] * 4.0,
                7.25,
                &ridge_params,
            );
            let m4 = fbm_2d_slice4(&moist_noise, fx, 1.0, fy, 11.5, &moist_params);

            for lane in 0..4 {
                let idx = y * MAP_W + x + lane;
                // Carve river channels where ridged valleys intersect humid lowlands
                let river_valley = (1.0 - r4[lane]).max(0.0);
                let h = e4[lane] * 0.72 + (r4[lane] - 0.5) * 0.55 - river_valley * 0.12;
                heightmap[idx] = h;
                moisture[idx] = (m4[lane] * 0.5 + 0.5 + river_valley * 0.28).clamp(0.0, 1.0);
            }
        }
    }

    // Pass 2: Compute terrain surface normals via glam::Vec3 and classify biomes
    let mut biome_counts = [0u32; 7];
    let mut digest_bytes = Vec::with_capacity(n_cells * 2 + 256);
    let mut normal_accum = Vec3::ZERO;

    for y in 0..MAP_H {
        let ym = if y > 0 { y - 1 } else { 0 };
        let yp = if y + 1 < MAP_H { y + 1 } else { MAP_H - 1 };
        for x in 0..MAP_W {
            let xm = if x > 0 { x - 1 } else { 0 };
            let xp = if x + 1 < MAP_W { x + 1 } else { MAP_W - 1 };
            let idx = y * MAP_W + x;

            let hx = (heightmap[y * MAP_W + xp] - heightmap[y * MAP_W + xm]) * 18.0;
            let hy = (heightmap[yp * MAP_W + x] - heightmap[ym * MAP_W + x]) * 18.0;
            let n = Vec3::new(-hx, 2.0, -hy).normalize();
            normal_accum += n;
            let slope = 1.0 - n.y;

            let b = unsafe { terrain_classify_biome(heightmap[idx], moisture[idx], slope) };
            let bu = (b as usize).min(6);
            biome_counts[bu] += 1;

            let qh = (heightmap[idx] * 4096.0).round() as i16;
            digest_bytes.extend_from_slice(&qh.to_le_bytes());
        }
    }

    // Pass 3: 3D Volumetric Cave Chunk (32 x 32 x 24)
    let mut air_voxels = 0u32;
    let mut cave_hash_words = Vec::with_capacity(CAVE_W * CAVE_H * CAVE_D / 32 + 16);
    for z in 0..CAVE_D {
        let fz = z as f32;
        for y in 0..CAVE_H {
            let fy = y as f32;
            let mut row_mask = 0u32;
            for x in (0..CAVE_W).step_by(4) {
                let d4 = cave_density_4x(&elev_noise, &ridge_noise, x as f32, 1.0, fy, fz);
                for lane in 0..4 {
                    // Surface height modulation + tunnel threshold
                    let surf_h = heightmap[(y * 4) * MAP_W + (x + lane) * 4];
                    let depth = (CAVE_D as f32 - fz) * 0.04;
                    let threshold = 0.095 + (surf_h.max(0.0) * 0.03) - depth * 0.08;
                    if d4[lane] < threshold {
                        air_voxels += 1;
                        row_mask |= 1u32 << (x + lane);
                    }
                }
            }
            cave_hash_words.extend_from_slice(&row_mask.to_le_bytes());
        }
    }

    for &c in &biome_counts {
        digest_bytes.extend_from_slice(&c.to_le_bytes());
    }
    digest_bytes.extend_from_slice(&air_voxels.to_le_bytes());
    digest_bytes.extend_from_slice(&((normal_accum.x * 100.0) as i64).to_le_bytes());
    digest_bytes.extend_from_slice(&((normal_accum.y * 100.0) as i64).to_le_bytes());
    digest_bytes.extend_from_slice(&((normal_accum.z * 100.0) as i64).to_le_bytes());
    digest_bytes.extend_from_slice(&cave_hash_words);

    xxh64(&digest_bytes, 0x5045_524C_494E_5633)
}
