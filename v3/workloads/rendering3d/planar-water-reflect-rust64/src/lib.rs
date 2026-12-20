#![no_std]

mod gerstner;
mod render;

use core::cell::UnsafeCell;
use core::panic::PanicInfo;
use gerstner::{eval_gerstner_ocean, WaterVertex, WATER_VERTS};
use nalgebra::{Vector3, Vector4};
use render::{
    build_island_mesh, build_look_at, build_perspective, clear_sky,
    modify_projection_oblique_near_plane, render_gerstner_water, render_island, TerrainVert,
    FB_PIXELS, ISLAND_VERTS,
};
use xxhash_rust::xxh64::Xxh64;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

struct StateCell<T>(UnsafeCell<T>);
unsafe impl<T> Sync for StateCell<T> {}

struct OceanWorkspace {
    island: [TerrainVert; ISLAND_VERTS],
    water: [WaterVertex; WATER_VERTS],
    refl_rgba: [u32; FB_PIXELS],
    refl_zbuf: [f32; FB_PIXELS],
    main_rgba: [u32; FB_PIXELS],
    main_zbuf: [f32; FB_PIXELS],
}

static WORKSPACE: StateCell<OceanWorkspace> = StateCell(UnsafeCell::new(OceanWorkspace {
    island: [TerrainVert::zero(); ISLAND_VERTS],
    water: [WaterVertex::zero(); WATER_VERTS],
    refl_rgba: [0; FB_PIXELS],
    refl_zbuf: [0.0; FB_PIXELS],
    main_rgba: [0; FB_PIXELS],
    main_zbuf: [0.0; FB_PIXELS],
}));

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let ws = unsafe { &mut *WORKSPACE.0.get() };
    build_island_mesh(&mut ws.island);

    let proj = build_perspective(50.0f32.to_radians(), 1.0, 0.3, 60.0);
    let sun_dir = Vector3::new(0.65, 0.52, -0.55);

    let cameras = [
        (Vector3::new(0.0, 3.8, 9.8), Vector3::new(0.0, 0.4, -1.0), 0.45f32),
        (Vector3::new(-6.4, 2.9, 7.6), Vector3::new(0.4, 0.3, -0.8), 1.75f32),
    ];

    let mut hasher = Xxh64::new(0x57415445_52334431);

    for &(eye, target, t) in cameras.iter() {
        eval_gerstner_ocean(&mut ws.water, t);

        // Pass 1: Planar Reflection across water plane y = 0 with oblique near-plane clipping
        let eye_refl = Vector3::new(eye.x, -eye.y, eye.z);
        let tgt_refl = Vector3::new(target.x, -target.y, target.z);
        let view_refl = build_look_at(eye_refl, tgt_refl, Vector3::new(0.0, 1.0, 0.0));

        // Transform world water plane (0, 1, 0, 0) into reflected camera space: (V^-1)^T * plane
        let view_inv_t = view_refl.try_inverse().unwrap_or(view_refl).transpose();
        let clip_plane_cam = view_inv_t * Vector4::new(0.0, 1.0, 0.0, 0.0);
        let oblique_proj = modify_projection_oblique_near_plane(&proj, clip_plane_cam);
        let vp_refl = oblique_proj * view_refl;

        clear_sky(&mut ws.refl_rgba, &mut ws.refl_zbuf, true);
        render_island(&ws.island, &vp_refl, sun_dir, false, &mut ws.refl_rgba, &mut ws.refl_zbuf);

        // Pass 2: Main camera refraction + Gerstner water surface
        let view_main = build_look_at(eye, target, Vector3::new(0.0, 1.0, 0.0));
        let vp_main = proj * view_main;

        clear_sky(&mut ws.main_rgba, &mut ws.main_zbuf, false);
        render_island(&ws.island, &vp_main, sun_dir, true, &mut ws.main_rgba, &mut ws.main_zbuf);
        render_gerstner_water(
            &ws.water,
            &vp_main,
            eye,
            sun_dir,
            &ws.refl_rgba,
            &mut ws.main_rgba,
            &mut ws.main_zbuf,
        );

        for &px in ws.refl_rgba.iter() {
            hasher.update(&px.to_le_bytes());
        }
        for &px in ws.main_rgba.iter() {
            hasher.update(&px.to_le_bytes());
        }
    }

    hasher.digest()
}
