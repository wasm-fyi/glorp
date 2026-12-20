#![no_std]

mod mesh;
mod raster;

use core::cell::UnsafeCell;
use core::panic::PanicInfo;
use glam::{Mat4, Vec3};
use mesh::SceneMesh;
use raster::{render_scene, LightRig, RenderOutput, ShadeMode, NUM_PIX};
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

struct WorkspaceCell<T>(UnsafeCell<T>);
unsafe impl<T> Sync for WorkspaceCell<T> {}

struct ShadeWorkspace {
    mesh: SceneMesh,
    out_gouraud: RenderOutput,
    out_phong: RenderOutput,
}

static WORKSPACE: WorkspaceCell<ShadeWorkspace> = WorkspaceCell(UnsafeCell::new(ShadeWorkspace {
    mesh: SceneMesh::new(),
    out_gouraud: RenderOutput::new(),
    out_phong: RenderOutput::new(),
}));

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let ws = unsafe { &mut *WORKSPACE.0.get() };
    ws.mesh.build_comparison_scene();

    let aspect = (raster::WIDTH as f32) / (raster::HEIGHT as f32);
    let proj = Mat4::perspective_rh_gl(0.78, aspect, 0.35, 30.0);

    let mut hasher = Xxh64::new(0x4750_484F_4E47_3344);
    let mut total_diff_pixels = 0u32;
    let mut total_drawn = 0u32;

    let mut frame = 0usize;
    while frame < 2 {
        let angle = (frame as f32) * 0.85;
        let cam_pos = Vec3::new(3.9 * libm::cosf(angle), 1.45, 3.9 * libm::sinf(angle));
        let view = Mat4::look_at_rh(cam_pos, Vec3::new(0.0, -0.05, 0.0), Vec3::Y);

        let lights = LightRig {
            pos_a: Vec3::new(2.2 * libm::cosf(angle + 0.5), 2.4, 2.2 * libm::sinf(angle + 0.5)),
            col_a: Vec3::new(1.15, 1.05, 0.92),
            pos_b: Vec3::new(-2.8, 1.1, 2.4),
            col_b: Vec3::new(0.45, 0.62, 0.98),
            ambient: Vec3::new(0.14, 0.16, 0.20),
        };

        render_scene(
            &ws.mesh,
            view,
            proj,
            cam_pos,
            &lights,
            ShadeMode::Gouraud,
            &mut ws.out_gouraud,
        );
        render_scene(
            &ws.mesh,
            view,
            proj,
            cam_pos,
            &lights,
            ShadeMode::BlinnPhong,
            &mut ws.out_phong,
        );

        // Verify both passes rasterized identical triangle coverage & Blinn-Phong captured interior highlights
        if ws.out_gouraud.pixels_drawn < 3000
            || ws.out_gouraud.pixels_drawn != ws.out_phong.pixels_drawn
        {
            return 0xDEAD_0001_0000_0000 | (frame as u64);
        }

        let mut frame_diff_sq = 0u64;
        let mut frame_diff_px = 0u32;
        let mut i = 0usize;
        while i < NUM_PIX * 3 {
            let dg = ws.out_gouraud.rgb[i] as i32;
            let dp = ws.out_phong.rgb[i] as i32;
            let d = (dg - dp).abs();
            if d > 8 {
                frame_diff_px += 1;
            }
            frame_diff_sq += (d * d) as u64;
            i += 1;
        }

        // Per-pixel Blinn-Phong must diverge noticeably from vertex-interpolated Gouraud on coarse curved surfaces
        if frame_diff_px < 400 || ws.out_phong.peak_luminance <= 0.6 {
            return 0xDEAD_0002_0000_0000 | (frame as u64);
        }

        total_diff_pixels += frame_diff_px;
        total_drawn += ws.out_phong.pixels_drawn;

        hasher.update(&ws.out_gouraud.rgb);
        hasher.update(&ws.out_phong.rgb);
        hasher.update(&frame_diff_sq.to_le_bytes());

        frame += 1;
    }

    if total_diff_pixels < 800 || total_drawn < 6000 {
        return 0xDEAD_0003;
    }

    hasher.digest()
}
