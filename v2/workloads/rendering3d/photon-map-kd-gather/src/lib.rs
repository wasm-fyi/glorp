#![no_std]
extern crate alloc;

mod arena;
mod kdtree;
mod photon;
mod render;
mod rng;
mod scene;

use core::panic::PanicInfo;
use glam::Vec3;
use kdtree::{DirLut, KnnQuery};
use photon::{build_photon_maps, PhotonMaps};
use render::render_frame;
use scene::Scene;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

#[inline]
fn fnv1a64_u64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211u64)
}

#[inline]
fn fnv1a64_bytes(mut h: u64, bytes: &[u8]) -> u64 {
    for &b in bytes {
        h = (h ^ (b as u64)).wrapping_mul(1099511628211u64);
    }
    h
}

/// Indirect verification probes (exercises Wasm 2.0 reference-types + multi-value returns).
fn probe_caustic_floor(maps: &PhotonMaps, lut: &DirLut) -> (bool, u64) {
    let mut knn = KnnQuery::new(32);
    // Probe floor directly beneath the crown-glass caustic sphere
    let probes = [
        Vec3::new(0.58, 0.0, -0.25),
        Vec3::new(0.45, 0.0, -0.15),
        Vec3::new(-0.82, 0.90, 0.35),
        Vec3::new(0.0, 0.0, 0.0),
    ];
    let mut h = 14695981039346656037u64;
    let mut total_caustic = 0.0f32;
    for &p in &probes {
        knn.reset(32, 0.65);
        knn.locate(&maps.caustic, p);
        let irrad = knn.cone_filtered_irradiance(&maps.caustic, lut, Vec3::Y, 1.15);
        total_caustic += irrad.x + irrad.y + irrad.z;
        h = fnv1a64_u64(h, (irrad.x * 1000.0) as i32 as u64);
        h = fnv1a64_u64(h, (irrad.y * 1000.0) as i32 as u64);
        h = fnv1a64_u64(h, (irrad.z * 1000.0) as i32 as u64);
        h = fnv1a64_u64(h, knn.found as u64);
    }
    (total_caustic > 0.01 && maps.caustic.count > 500, h)
}

fn probe_global_walls(maps: &PhotonMaps, lut: &DirLut) -> (bool, u64) {
    let mut knn = KnnQuery::new(32);
    let probes = [
        (Vec3::new(-1.99, 1.6, 0.0), Vec3::X),
        (Vec3::new(1.99, 1.6, 0.0), -Vec3::X),
        (Vec3::new(0.0, 1.8, -1.99), Vec3::Z),
        (Vec3::new(0.0, 0.01, 0.6), Vec3::Y),
    ];
    let mut h = 0xCBF29CE484222325u64;
    let mut total_global = 0.0f32;
    for &(p, n) in &probes {
        knn.reset(32, 0.95);
        knn.locate(&maps.global, p);
        let irrad = knn.cone_filtered_irradiance(&maps.global, lut, n, 1.25);
        total_global += irrad.x + irrad.y + irrad.z;
        h = fnv1a64_u64(h, (irrad.x * 1000.0) as i32 as u64);
        h = fnv1a64_u64(h, (irrad.y * 1000.0) as i32 as u64);
        h = fnv1a64_u64(h, (irrad.z * 1000.0) as i32 as u64);
    }
    (total_global > 0.1 && maps.global.count > 2000, h)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    arena::reset_arena();

    let scene = Scene::cornell_caustic_scene();
    let lut = DirLut::new();

    // Pass 1: Trace global & caustic photons and build balanced 3D KD-Trees
    let maps = build_photon_maps(&scene);

    // Indirect funcref dispatch probes (Wasm 2.0 reference-types + multi-value)
    let probes: [fn(&PhotonMaps, &DirLut) -> (bool, u64); 2] =
        [probe_caustic_floor, probe_global_walls];

    let mut acc = 14695981039346656037u64;
    acc = fnv1a64_u64(acc, maps.global.count as u64);
    acc = fnv1a64_u64(acc, maps.caustic.count as u64);
    acc = fnv1a64_u64(acc, maps.global_emitted as u64);
    acc = fnv1a64_u64(acc, maps.caustic_emitted as u64);

    for f in probes {
        let (ok, digest) = f(&maps, &lut);
        if !ok {
            return 0xDEAD_0001u64;
        }
        acc = fnv1a64_u64(acc, digest);
    }

    // Pass 2: Render 64x64 camera framebuffer with direct + caustic kNN + final gather
    let out = render_frame(&scene, &maps, &lut);
    if out.caustic_sum <= 1.0 || out.direct_sum <= 10.0 || out.indirect_sum <= 1.0 {
        return 0xDEAD_0002u64;
    }

    acc = fnv1a64_bytes(acc, &out.rgb8);
    acc = fnv1a64_u64(acc, out.primary_hits as u64);
    acc = fnv1a64_u64(acc, (out.caustic_sum * 100.0) as i64 as u64);
    acc = fnv1a64_u64(acc, (out.indirect_sum * 100.0) as i64 as u64);
    acc = fnv1a64_u64(acc, (out.direct_sum * 100.0) as i64 as u64);
    acc
}
