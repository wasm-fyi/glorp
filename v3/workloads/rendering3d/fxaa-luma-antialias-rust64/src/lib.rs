#![no_std]

mod fxaa;
mod scene;

use core::cell::UnsafeCell;
use core::panic::PanicInfo;
use fxaa::apply_fxaa_311;
use scene::{render_aliased_scene, HEIGHT, NUM_PIX, WIDTH};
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

struct FxaaWorkspace {
    src: [u32; NUM_PIX],
    dst: [u32; NUM_PIX],
    luma: [f32; NUM_PIX],
}

static WORKSPACE: WorkspaceCell<FxaaWorkspace> = WorkspaceCell(UnsafeCell::new(FxaaWorkspace {
    src: [0; NUM_PIX],
    dst: [0; NUM_PIX],
    luma: [0.0; NUM_PIX],
}));

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let ws = unsafe { &mut *WORKSPACE.0.get() };

    let mut hasher = Xxh64::new(0x4658_4141_3331_3130);
    let mut total_blended = 0u32;
    let mut total_edges = 0u32;

    let mut variant = 0usize;
    while variant < 2 {
        render_aliased_scene(&mut ws.src, variant);
        let stats = apply_fxaa_311(&ws.src, &mut ws.luma, &mut ws.dst);

        // Verify flat sky interior region (x in 4..20, y in 4..12) is completely untouched
        let mut y = 4usize;
        while y < 12 {
            let mut x = 4usize;
            while x < 20 {
                let idx = y * WIDTH + x;
                if ws.dst[idx] != ws.src[idx] {
                    return 0xDEAD_0001_0000_0000 | (idx as u64);
                }
                x += 1;
            }
            y += 1;
        }

        // Verify both horizontal and vertical edges were detected and smoothed
        if stats.edges_detected < 1500
            || stats.pixels_blended < 1200
            || stats.horiz_edges == 0
            || stats.vert_edges == 0
        {
            return 0xDEAD_0002_0000_0000 | (variant as u64);
        }

        total_blended += stats.pixels_blended;
        total_edges += stats.edges_detected;

        let mut pix_bytes = [0u8; 4];
        let mut i = 0usize;
        while i < NUM_PIX {
            let c = ws.dst[i];
            pix_bytes[0] = (c & 0xFF) as u8;
            pix_bytes[1] = ((c >> 8) & 0xFF) as u8;
            pix_bytes[2] = ((c >> 16) & 0xFF) as u8;
            pix_bytes[3] = ((c >> 24) & 0xFF) as u8;
            hasher.update(&pix_bytes);
            i += 1;
        }
        hasher.update(&stats.edges_detected.to_le_bytes());
        hasher.update(&stats.pixels_blended.to_le_bytes());
        hasher.update(&stats.span_steps_total.to_le_bytes());

        variant += 1;
    }

    if total_blended < 2400 || total_edges < 3000 || WIDTH * HEIGHT != NUM_PIX {
        return 0xDEAD_0003;
    }

    hasher.digest()
}
