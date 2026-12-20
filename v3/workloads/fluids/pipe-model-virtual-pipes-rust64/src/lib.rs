#![no_std]

mod pipes;
mod terrain;

use core::cell::UnsafeCell;
use core::panic::PanicInfo;
use pipes::PipeGrid;
use terrain::CELLS;
use xxhash_rust::xxh3::Xxh3;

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

static GRID: StateCell<PipeGrid> = StateCell(UnsafeCell::new(PipeGrid::new()));

const NUM_STEPS: usize = 160;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let g = unsafe { &mut *GRID.0.get() };
    g.reset();

    let mut total_injected = 0.0;
    for s in 0..NUM_STEPS {
        total_injected += g.apply_inflow(s);
        g.step();
    }

    // Verify exact fluid volume conservation across virtual pipe fluxes
    let final_vol = g.total_volume();
    let vol_err = libm::fabs(final_vol - total_injected);
    if total_injected <= 10.0 || vol_err > 1.0e-6 {
        return 0;
    }

    let mut hasher = Xxh3::new();
    for i in 0..CELLS {
        hasher.update(&g.depth[i].to_le_bytes());
        hasher.update(&g.u[i].to_le_bytes());
        hasher.update(&g.v[i].to_le_bytes());
    }
    hasher.digest()
}
