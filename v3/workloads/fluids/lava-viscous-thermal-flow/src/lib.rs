mod rheology;
mod thermal_advect;
mod topo;

use thermal_advect::step_lava_flow;
use topo::{idx, lava_mm_reset, lava_mm_thermal_digest, VolcanicDomain, CELLS, NX, NY};
use xxhash_rust::xxh64::xxh64;

#[inline]
fn quant(v: f32, scale: f32) -> u32 {
    let s = (v * scale).clamp(-1.0e9, 1.0e9);
    (s as i32) as u32
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe { lava_mm_reset() };
    let mut dom = VolcanicDomain::new();
    let dt = 0.45f32;

    for step in 0..36 {
        step_lava_flow(&mut dom, dt, step);
    }

    let mm_digest = unsafe { lava_mm_thermal_digest(CELLS as i64) };

    let mut max_reach_x = 0usize;
    let mut total_vol = 0.0f32;
    let mut total_crust = 0.0f32;
    for y in 0..NY {
        for x in 0..NX {
            let id = idx(x, y);
            if dom.h[id] > 0.05 && x > max_reach_x {
                max_reach_x = x;
            }
            total_vol += dom.h[id];
            total_crust += dom.crust[id];
        }
    }

    let mut words: Vec<u32> = Vec::with_capacity(CELLS + 16);
    words.push(max_reach_x as u32);
    words.push(quant(total_vol, 1000.0));
    words.push(quant(total_crust, 10000.0));
    words.push(quant(mm_digest as f32, 100.0));

    let mut i = 0;
    while i < CELLS {
        words.push(quant(dom.h[i], 10000.0));
        words.push(quant(dom.temp[i], 100.0));
        words.push(quant(dom.crust[i], 10000.0));
        i += 3;
    }

    let bytes = unsafe {
        core::slice::from_raw_parts(words.as_ptr() as *const u8, words.len() * 4)
    };
    xxh64(bytes, 0x9e37_79b9_7f4a_7c15)
}
