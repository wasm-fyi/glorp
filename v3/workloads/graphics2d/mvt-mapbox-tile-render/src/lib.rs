mod geom_decode;
mod label_place;
mod mvt_proto;
mod rasterizer;

use geom_decode::{decode_mvt_geometry, decode_mvt_zlib_tile, signed_ring_area};
use label_place::place_labels;
use mvt_proto::{build_synthetic_mvt_zlib, encode_polygon_rings, zigzag_decode, zigzag_encode, GeomType};
use rasterizer::{render_tile, TILE_PX};
use xxhash_rust::xxh64::xxh64;

fn verify_kat() -> bool {
    // 1. ZigZag roundtrip
    for v in [-4096, -127, -1, 0, 1, 127, 4096] {
        if zigzag_decode(zigzag_encode(v)) != v {
            return false;
        }
    }
    // 2. MVT polygon encode/decode roundtrip (100x100 square in 4096 extent -> 512px)
    let square = [(0, 0), (4096, 0), (4096, 4096), (0, 4096)];
    let enc = encode_polygon_rings(&[&square]);
    let (rings, _) = decode_mvt_geometry(&enc, GeomType::Polygon, 4096.0, 512.0);
    if rings.len() != 1 || rings[0].len() != 4 {
        return false;
    }
    let area = signed_ring_area(&rings[0]);
    (area - 512.0 * 512.0).abs() < 1e-2
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    if !verify_kat() {
        return 0;
    }

    let mut hash = 0x4D56545F54494C45u64;
    let seeds = [0x517cc1b727220a95u64, 0x9e3779b97f4a7c15u64];

    for (tile_idx, &seed) in seeds.iter().enumerate() {
        let compressed = build_synthetic_mvt_zlib(seed);
        let scene = match decode_mvt_zlib_tile(&compressed, TILE_PX as f32) {
            Ok(s) => s,
            Err(_) => return 0,
        };
        let (labels, rejected) = place_labels(&scene.roads, &scene.pois, TILE_PX as f32);
        let fb = render_tile(&scene, &labels);

        hash = xxh64(&compressed, hash ^ (tile_idx as u64));
        hash = xxh64(&fb, hash);
        for p in &scene.polygons {
            hash = hash.rotate_left(7) ^ p.id;
        }
        for r in &scene.roads {
            hash = hash.rotate_left(11) ^ r.id;
        }
        for l in &labels {
            hash = hash.rotate_left(5) ^ (l.glyph_count as u64) ^ ((l.priority as u64) << 12) ^ (l.angle.to_bits() as u64);
        }
        hash ^= (scene.polygons.len() as u64).wrapping_mul(0x9e3779b97f4a7c15);
        hash ^= (scene.roads.len() as u64) << 16;
        hash ^= (labels.len() as u64) << 32;
        hash ^= (rejected as u64) << 48;
        hash ^= scene.total_commands as u64;
        hash ^= (scene.total_vertices as u64) << 8;
    }

    hash
}
