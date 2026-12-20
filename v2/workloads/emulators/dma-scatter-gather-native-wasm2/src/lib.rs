#![no_std]

mod arbiter;
mod descriptor;

use arbiter::DmaEngine;
use core::mem::MaybeUninit;
use core::panic::PanicInfo;
use crc32fast::Hasher;
use descriptor::{AddrStep, CtrlFlags, DmaDescriptor, DESC_STATUS_IDLE};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

static mut ENGINE_MEM: MaybeUninit<DmaEngine> = MaybeUninit::uninit();
static mut ENGINE_INIT: bool = false;

fn get_engine() -> &'static mut DmaEngine {
    unsafe {
        let ptr = core::ptr::addr_of_mut!(ENGINE_MEM);
        if !ENGINE_INIT {
            (*ptr).write(DmaEngine::new());
            ENGINE_INIT = true;
        }
        (*ptr).assume_init_mut()
    }
}

fn make_desc(
    src: u32,
    dst: u32,
    len: u32,
    burst: u16,
    src_step: AddrStep,
    dst_step: AddrStep,
    next_idx: u16,
    flags: CtrlFlags,
) -> DmaDescriptor {
    DmaDescriptor {
        src_addr: src,
        dst_addr: dst,
        length: len,
        burst_size: burst,
        src_step,
        dst_step,
        stride_row_bytes: 0,
        stride_jump: 0,
        next_idx,
        flags,
        status: DESC_STATUS_IDLE,
        crc_out: 0,
    }
}

fn configure_workloads(eng: &mut DmaEngine) {
    // Channel 0: 6-node linked scatter-gather chain (desc 0..5), CRC checked, burst 16
    let ch0_flags = CtrlFlags::ENABLE | CtrlFlags::CHAIN | CtrlFlags::CRC_CHECK | CtrlFlags::IRQ_ON_DONE;
    for i in 0..6u16 {
        let is_last = i == 5;
        let flags = if is_last {
            CtrlFlags::ENABLE | CtrlFlags::CRC_CHECK | CtrlFlags::IRQ_ON_DONE
        } else {
            ch0_flags
        };
        eng.descs[i as usize] = make_desc(
            0x0100 + (i as u32) * 320,
            0x4000 + (i as u32) * 256,
            240 + (i as u32) * 17,
            16,
            AddrStep::Increment,
            AddrStep::Increment,
            i + 1,
            flags,
        );
    }

    // Channel 1: Peripheral RX FIFO gather (fixed peripheral -> incrementing SRAM), desc 8..10
    for i in 0..3u16 {
        let idx = 8 + i as usize;
        let flags = if i == 2 {
            CtrlFlags::ENABLE | CtrlFlags::SRC_PERIPH | CtrlFlags::CRC_CHECK | CtrlFlags::IRQ_ON_DONE
        } else {
            CtrlFlags::ENABLE
                | CtrlFlags::CHAIN
                | CtrlFlags::SRC_PERIPH
                | CtrlFlags::CRC_CHECK
                | CtrlFlags::IRQ_ON_DONE
        };
        eng.descs[idx] = make_desc(
            0x0000,
            0x5200 + (i as u32) * 192,
            180,
            4,
            AddrStep::Fixed,
            AddrStep::Increment,
            (idx + 1) as u16,
            flags,
        );
    }

    // Channel 2: 2D strided tile blit (desc 12), burst 8
    eng.descs[12] = DmaDescriptor {
        src_addr: 0x1000,
        dst_addr: 0x6000,
        length: 512,
        burst_size: 8,
        src_step: AddrStep::Stride,
        dst_step: AddrStep::Stride,
        stride_row_bytes: 32,
        stride_jump: 48,
        next_idx: 12,
        flags: CtrlFlags::ENABLE | CtrlFlags::CRC_CHECK | CtrlFlags::IRQ_ON_DONE,
        status: DESC_STATUS_IDLE,
        crc_out: 0,
    };

    // Channel 3: Reverse-copy decrementing source -> incrementing destination (desc 14..15)
    eng.descs[14] = make_desc(
        0x2200,
        0x7000,
        300,
        8,
        AddrStep::Decrement,
        AddrStep::Increment,
        15,
        CtrlFlags::ENABLE | CtrlFlags::CHAIN | CtrlFlags::CRC_CHECK,
    );
    eng.descs[15] = make_desc(
        0x2400,
        0x7200,
        220,
        8,
        AddrStep::Decrement,
        AddrStep::Increment,
        15,
        CtrlFlags::ENABLE | CtrlFlags::CRC_CHECK | CtrlFlags::IRQ_ON_DONE,
    );

    // Channel 4: Circular 4-descriptor ring buffer (desc 16..19), wraps around twice (max_descs=8)
    for i in 0..4u16 {
        let idx = 16 + i as usize;
        let next = 16 + ((i + 1) & 3);
        eng.descs[idx] = make_desc(
            0x2800 + (i as u32) * 128,
            0x8000 + (i as u32) * 128,
            128,
            32,
            AddrStep::Increment,
            AddrStep::Increment,
            next,
            CtrlFlags::ENABLE | CtrlFlags::CIRCULAR | CtrlFlags::CRC_CHECK | CtrlFlags::IRQ_ON_DONE,
        );
    }

    // Channel 5: Fine-grained 1-byte burst scatter chain (desc 24..27)
    for i in 0..4u16 {
        let idx = 24 + i as usize;
        let flags = if i == 3 {
            CtrlFlags::ENABLE | CtrlFlags::IRQ_ON_DONE
        } else {
            CtrlFlags::ENABLE | CtrlFlags::CHAIN
        };
        eng.descs[idx] = make_desc(
            0x3000 + (i as u32) * 97,
            0x9000 + (i as u32) * 113,
            73,
            1,
            AddrStep::Increment,
            AddrStep::Increment,
            (idx + 1) as u16,
            flags,
        );
    }

    // Channel 6: Large burst 64-byte firmware staging transfer (desc 32)
    eng.descs[32] = make_desc(
        0x3400,
        0xA000,
        1536,
        64,
        AddrStep::Increment,
        AddrStep::Increment,
        32,
        CtrlFlags::ENABLE | CtrlFlags::CRC_CHECK | CtrlFlags::IRQ_ON_DONE,
    );

    // Channel 7: Peripheral TX scatter drain (SRAM -> fixed peripheral FIFO, desc 40..41)
    eng.descs[40] = make_desc(
        0x4000,
        0x001F,
        256,
        4,
        AddrStep::Increment,
        AddrStep::Fixed,
        41,
        CtrlFlags::ENABLE | CtrlFlags::CHAIN | CtrlFlags::DST_PERIPH | CtrlFlags::CRC_CHECK,
    );
    eng.descs[41] = make_desc(
        0x4100,
        0x002F,
        256,
        4,
        AddrStep::Increment,
        AddrStep::Fixed,
        41,
        CtrlFlags::ENABLE | CtrlFlags::DST_PERIPH | CtrlFlags::CRC_CHECK | CtrlFlags::IRQ_ON_DONE,
    );

    eng.start_channel(0, 0, 16);
    eng.start_channel(1, 8, 16);
    eng.start_channel(2, 12, 16);
    eng.start_channel(3, 14, 16);
    eng.start_channel(4, 16, 8);
    eng.start_channel(5, 24, 16);
    eng.start_channel(6, 32, 16);
    eng.start_channel(7, 40, 16);
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let eng = get_engine();
    eng.reset();
    configure_workloads(eng);

    let mut steps = 0u32;
    while eng.any_active() && steps < 20000 {
        if !eng.step_arbiter() {
            break;
        }
        // Clear pending IRQs periodically as an ISR would
        if (steps & 7) == 0 {
            let mut c = 0;
            while c < 8 {
                eng.channels[c].irq_pending = false;
                c += 1;
            }
        }
        steps += 1;
    }

    let mut sram_crc = Hasher::new();
    sram_crc.update(&eng.sram[0x4000..0xB000]);
    let sram_digest = sram_crc.finalize();

    let mut fifo_crc = Hasher::new();
    fifo_crc.update(&eng.periph_tx_fifo);
    let fifo_digest = fifo_crc.finalize();

    let mut hash = eng.grant_trace_hash ^ eng.bus_cycles;
    hash = hash.wrapping_mul(1099511628211u64) ^ (sram_digest as u64);
    hash = hash.wrapping_mul(1099511628211u64) ^ (fifo_digest as u64);

    let mut c = 0;
    while c < 8 {
        let ch = &eng.channels[c];
        hash ^= ((ch.bytes_moved as u64) << 32) | (ch.last_crc as u64);
        hash = hash.wrapping_mul(1099511628211u64);
        hash ^= ((ch.burst_grants as u64) << 16) ^ (ch.irq_count as u64);
        hash = hash.wrapping_mul(1099511628211u64);
        c += 1;
    }

    hash
}
