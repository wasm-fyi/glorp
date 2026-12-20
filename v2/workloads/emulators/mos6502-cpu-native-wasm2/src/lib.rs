#![no_std]

mod asm;
mod bus;
mod cpu;
mod opcodes;
#[allow(dead_code)]
mod programs;

use core::panic::PanicInfo;
use bus::Bus;
use cpu::Cpu6502;
use programs::{load_arch_bcd_suite, load_irq_nmi_program, load_sort_crc_program};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

struct Workspace {
    bus: Bus,
    cpu: Cpu6502,
}

static mut WORKSPACE: Workspace = Workspace {
    bus: Bus::new(),
    cpu: Cpu6502::new(),
};

#[inline]
fn fnv1a_u64(mut h: u64, v: u64) -> u64 {
    h ^= v;
    h = h.wrapping_mul(1099511628211);
    h
}

fn hash_cpu_bus(mut h: u64, cpu: &Cpu6502, bus: &Bus) -> u64 {
    h = fnv1a_u64(h, cpu.a as u64);
    h = fnv1a_u64(h, cpu.x as u64);
    h = fnv1a_u64(h, cpu.y as u64);
    h = fnv1a_u64(h, cpu.sp as u64);
    h = fnv1a_u64(h, cpu.pc as u64);
    h = fnv1a_u64(h, cpu.p as u64);
    h = fnv1a_u64(h, bus.cycles);
    h = fnv1a_u64(h, cpu.instr_count as u64);
    h = fnv1a_u64(h, cpu.page_cross_count as u64);
    h = fnv1a_u64(h, cpu.irq_count as u64);
    h = fnv1a_u64(h, cpu.nmi_count as u64);
    h = fnv1a_u64(h, bus.out_len as u64);
    let mut i = 0usize;
    while i < bus.out_len {
        h = fnv1a_u64(h, bus.out_buf[i] as u64);
        i += 1;
    }
    h
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let ws = unsafe { &mut *core::ptr::addr_of_mut!(WORKSPACE) };
    let mut h: u64 = 14695981039346656037;

    // Trial 1: 13 addressing modes, BCD ADC/SBC, JMP ($xxFF) bug, BRK/RTI
    load_arch_bcd_suite(&mut ws.bus);
    ws.cpu.reset(&mut ws.bus);
    ws.cpu.run(&mut ws.bus, 10000);
    if !ws.bus.halt_requested || ws.bus.out_len != 12 {
        return 0xDEAD_0001;
    }
    // Check expected BCD & wraparound outputs: 99+01=00, 58+46+1=05, 00-01=99, 82-25-1=56
    if ws.bus.out_buf[0] != 0x00
        || ws.bus.out_buf[1] != 0x05
        || ws.bus.out_buf[2] != 0x99
        || ws.bus.out_buf[3] != 0x56
        || ws.bus.out_buf[4] != 0x7E
        || ws.bus.out_buf[5] != 0x5A
        || ws.bus.out_buf[10] != 0xAA
        || ws.bus.out_buf[11] != 0x55
    {
        return 0xDEAD_0002;
    }
    h = hash_cpu_bus(h, &ws.cpu, &ws.bus);

    // Trial 2: 64-byte Insertion Sort + CRC-16-CCITT
    load_sort_crc_program(&mut ws.bus);
    ws.cpu.reset(&mut ws.bus);
    ws.cpu.run(&mut ws.bus, 200000);
    if !ws.bus.halt_requested || ws.bus.out_len != 66 {
        return 0xDEAD_0003;
    }
    let mut k = 1usize;
    while k < 64 {
        if ws.bus.out_buf[k - 1] > ws.bus.out_buf[k] {
            return 0xDEAD_0004;
        }
        k += 1;
    }
    h = hash_cpu_bus(h, &ws.cpu, &ws.bus);

    // Trial 3: Periodic Timer IRQ + NMI Coroutine
    load_irq_nmi_program(&mut ws.bus);
    ws.cpu.reset(&mut ws.bus);
    ws.cpu.run(&mut ws.bus, 50000);
    if !ws.bus.halt_requested || ws.cpu.irq_count == 0 || ws.cpu.nmi_count != 1 {
        return 0xDEAD_0005;
    }
    h = hash_cpu_bus(h, &ws.cpu, &ws.bus);

    h
}
