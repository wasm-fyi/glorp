#![no_std]

mod hash_grid;
mod pcisph;

use core::panic::PanicInfo;
use core::ptr::addr_of_mut;
use pcisph::{PcisphSim, NUM_PARTICLES};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

static mut G_SIM: PcisphSim = PcisphSim::new();

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe {
        let sim = &mut *addr_of_mut!(G_SIM);
        sim.init();

        for _ in 0..24 {
            sim.step();
        }

        // Verify dam collapse progressed (particles spread in +x and settled in y)
        let mut mean_x = 0.0f32;
        let mut mean_y = 0.0f32;
        for i in 0..NUM_PARTICLES {
            mean_x += sim.px[i];
            mean_y += sim.py[i];
        }
        mean_x /= NUM_PARTICLES as f32;
        mean_y /= NUM_PARTICLES as f32;

        if mean_x <= 0.21 || mean_y >= 0.25 || sim.total_pcisph_iters < 48 {
            return 0xDEAD0001;
        }

        sim.checksum()
    }
}
