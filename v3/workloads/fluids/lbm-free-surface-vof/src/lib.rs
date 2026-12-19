mod d3q19;
mod state_transition;
mod vof_surface;

use d3q19::CELLS;
use state_transition::update_vof_states;
use vof_surface::{vof_mm_reset, vof_mm_tally, VofLbmDomain, FLAG_FLUID, FLAG_IFACE};
use xxhash_rust::xxh64::xxh64;

#[inline]
fn quant(v: f32, scale: f32) -> u32 {
    let s = (v * scale).clamp(-1.0e9, 1.0e9);
    (s as i32) as u32
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe { vof_mm_reset() };
    let mut dom = VofLbmDomain::new();

    for _step in 0..14 {
        dom.compute_surface_normals_and_curvature();
        dom.collide_and_stream_vof();
        update_vof_states(&mut dom);
    }

    let mm_tally = unsafe { vof_mm_tally(CELLS as i32) };

    let mut fluid_cnt = 0u32;
    let mut iface_cnt = 0u32;
    let mut total_ke = 0.0f32;
    for i in 0..CELLS {
        if dom.flags[i] == FLAG_FLUID {
            fluid_cnt += 1;
        } else if dom.flags[i] == FLAG_IFACE {
            iface_cnt += 1;
        }
        if dom.flags[i] == FLAG_FLUID || dom.flags[i] == FLAG_IFACE {
            total_ke += 0.5
                * dom.mass[i]
                * (dom.ux[i] * dom.ux[i] + dom.uy[i] * dom.uy[i] + dom.uz[i] * dom.uz[i]);
        }
    }

    let mut words: Vec<u32> = Vec::with_capacity(CELLS + 16);
    words.push(fluid_cnt);
    words.push(iface_cnt);
    words.push(quant(total_ke, 100000.0));
    words.push(quant(mm_tally as f32, 100.0));

    let mut i = 0;
    while i < CELLS {
        words.push(dom.flags[i] as u32);
        words.push(quant(dom.eps[i], 10000.0));
        words.push(quant(dom.ux[i], 10000.0));
        words.push(quant(dom.uy[i], 10000.0));
        i += 5;
    }

    let bytes = unsafe {
        core::slice::from_raw_parts(words.as_ptr() as *const u8, words.len() * 4)
    };
    xxh64(bytes, 0x9e37_79b9_7f4a_7c15)
}
