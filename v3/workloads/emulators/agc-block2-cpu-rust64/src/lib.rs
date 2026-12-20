#![no_std]

mod cpu;
mod interpretive;
mod rom_mission;

use core::panic::PanicInfo;
use core::ptr::{addr_of, addr_of_mut};
use cpu::{AgcCpu, ERASABLE_WORDS};
use rom_mission::install_mission_rom;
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

static mut CPU: AgcCpu = AgcCpu::new();
static mut ROM_READY: bool = false;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe {
        let cpu = &mut *addr_of_mut!(CPU);
        if !*addr_of!(ROM_READY) {
            install_mission_rom(cpu);
            *addr_of_mut!(ROM_READY) = true;
        }
        cpu.reset_execution();

        let mut max_steps = 4096u32;
        while !cpu.halted && max_steps > 0 {
            cpu.step();
            max_steps -= 1;
        }

        // Verify mission self-test flag (erasable[0o120] == 1), switched EB=3 write (erasable[3*256 + 5] == 1), and 16 interpretive calls
        if !cpu.halted || cpu.erasable[0o120] != 1 || cpu.erasable[3 * 256 + 5] != 1 || cpu.interpretive_calls != 16 {
            return 0;
        }

        let mut hasher = Xxh64::new(0x1969_0720_2017_0000);
        let mut i = 0usize;
        while i < ERASABLE_WORDS {
            let bytes = cpu.erasable[i].to_le_bytes();
            hasher.update(&bytes);
            i += 1;
        }
        hasher.update(&cpu.a.to_le_bytes());
        hasher.update(&cpu.l.to_le_bytes());
        hasher.update(&cpu.q.to_le_bytes());
        hasher.update(&cpu.eb.to_le_bytes());
        hasher.update(&cpu.fb.to_le_bytes());
        hasher.update(&cpu.io[0o10].to_le_bytes());
        hasher.update(&cpu.cycles.to_le_bytes());
        hasher.digest()
    }
}
