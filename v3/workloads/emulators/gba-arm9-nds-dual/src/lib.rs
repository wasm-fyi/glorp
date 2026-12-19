#![allow(dead_code)]

mod arm;
mod assembler;
mod ipc;
mod memory;
mod ppu_dsp;
mod regs;
mod scheduler;
mod thumb;

use assembler::NUM_IPC_BATCHES;
use scheduler::NdsSystem;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut sys = NdsSystem::new();
    sys.run_until_complete(200_000);
    if !sys.arm9.done
        || !sys.arm7.done
        || sys.bus.ipc.arm9_to_7.total_pushed != (NUM_IPC_BATCHES as u64) * 4 + 4
        || sys.bus.ipc.arm7_to_9.total_pushed != (NUM_IPC_BATCHES as u64) * 4 + 1
        || sys.arm9.irq_count == 0
        || sys.arm7.irq_count == 0
    {
        core::arch::wasm32::unreachable();
    }
    sys.finalize_checksum()
}
