mod clint;
mod plic;

use clint::Clint;
use plic::{IrqFlags, Plic};
use xxhash_rust::xxh3::xxh3_64;

static mut PLIC: Plic = Plic::new();
static mut CLINT: Clint = Clint::new();

fn run_kats(plic: &mut Plic, clint: &mut Clint) -> Result<(), u64> {
    plic.reset();
    clint.reset();

    // KAT 1: Threshold gating + tie-breaking (lowest IRQ ID wins when priorities match)
    plic.write_mmio(0x000000 + 4 * 5, 3); // IRQ 5 prio 3
    plic.write_mmio(0x000000 + 4 * 3, 3); // IRQ 3 prio 3
    plic.write_mmio(0x000000 + 4 * 7, 2); // IRQ 7 prio 2
    plic.write_mmio(0x002000, 0xFFFF_FFFE); // Context 0 enable all
    plic.write_mmio(0x200000, 2); // Threshold 2 -> IRQ 7 gated out!
    plic.raise_irq(7);
    plic.raise_irq(5);
    plic.raise_irq(3);

    // First claim must pick IRQ 3 (lowest ID with prio 3 > thresh 2)
    let c1 = plic.read_mmio(0x200004);
    if c1 != 3 {
        return Err(0xDEAD_0001);
    }
    // Gateway prevents re-raising IRQ 3 while still in service
    plic.raise_irq(3);
    if (plic.pending & (1 << 3)) != 0 {
        return Err(0xDEAD_0002);
    }
    // Context 1 cannot claim IRQ 3 (already claimed), claims IRQ 5 instead
    plic.write_mmio(0x002080, 0xFFFF_FFFE);
    plic.write_mmio(0x201000, 1);
    let c2 = plic.read_mmio(0x201004);
    if c2 != 5 {
        return Err(0xDEAD_0003);
    }
    // Complete both; IRQ 7 still pending because threshold 2 > prio 2 on ctx 0, but ctx 1 (thresh 1) claims it
    plic.write_mmio(0x200004, 3);
    plic.write_mmio(0x201004, 5);
    if plic.read_mmio(0x200004) != 0 {
        return Err(0xDEAD_0004);
    }
    if plic.read_mmio(0x201004) != 7 {
        return Err(0xDEAD_0005);
    }
    plic.write_mmio(0x201004, 7);

    // KAT 2: CLINT 64-bit mtime / mtimecmp across 32-bit boundary
    clint.write32(0xBFF8, 0xFFFF_FFF0);
    clint.write32(0xBFFC, 0x0000_0001);
    clint.write32(0x4000, 0x0000_0010);
    clint.write32(0x4004, 0x0000_0002);
    if clint.mtip(0) {
        return Err(0xDEAD_0006);
    }
    clint.tick(32); // crosses 0x0000_0001_FFFF_FFF0 -> 0x0000_0002_0000_0010
    if !clint.mtip(0) || clint.read32(0xBFF8) != 0x0000_0010 || clint.read32(0xBFFC) != 0x0000_0002 {
        return Err(0xDEAD_0007);
    }

    Ok(())
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let plic = unsafe { &mut *(&raw mut PLIC) };
    let clint = unsafe { &mut *(&raw mut CLINT) };

    if let Err(code) = run_kats(plic, clint) {
        return code;
    }

    plic.reset();
    clint.reset();

    // Configure 31 IRQ sources with staggered priorities 1..7
    for id in 1..32u32 {
        let prio = ((id * 5 + 3) % 7) + 1;
        plic.write_mmio(id * 4, prio);
    }
    // Enable subsets per context (Hart 0 M/S, Hart 1 M/S)
    plic.write_mmio(0x002000 + 0 * 0x80, 0x00FF_FFFE);
    plic.write_mmio(0x002000 + 1 * 0x80, 0xFF00_FFFF);
    plic.write_mmio(0x002000 + 2 * 0x80, 0xAAAA_AAAE);
    plic.write_mmio(0x002000 + 3 * 0x80, 0x5555_5554);

    plic.write_mmio(0x200000, 1);
    plic.write_mmio(0x201000, 2);
    plic.write_mmio(0x202000, 1);
    plic.write_mmio(0x203000, 3);

    clint.mtimecmp[0] = 50;
    clint.mtimecmp[1] = 75;

    let mut trace_buf = [0u8; 256];
    let mut trace_pos = 0usize;
    let mut in_flight: [(u32, u32); 4] = [(0, 0); 4]; // (irq_id, remaining_cycles)
    let mut rng: u32 = 0xCAFE_BABE;
    let mut digest_acc: u64 = 0xCBF2_9CE4_8422_2325;

    for tick in 0..2400u32 {
        clint.tick(5);

        // Inject bursts of external interrupts
        rng = rng.wrapping_mul(1664525).wrapping_add(1013904223);
        if (tick & 3) == 0 {
            let src1 = ((rng >> 16) % 31) + 1;
            let src2 = ((rng >> 8) % 31) + 1;
            plic.raise_irq(src1);
            plic.raise_irq(src2);
        }

        // Occasionally mutate threshold & priorities dynamically
        if (tick & 0x3F) == 0x20 {
            let ctx = ((tick >> 6) & 3) as u32;
            let new_t = (rng >> 24) & 3;
            plic.write_mmio(0x200000 + ctx * 0x1000, new_t);
        }

        // Trigger software interrupts via CLINT MSIP
        if (tick % 97) == 0 {
            clint.write32(((tick / 97) & 1) * 4, 1);
        }

        // Service hart timers + software interrupts + PLIC contexts
        for hart in 0..2usize {
            let mut mip = IrqFlags::empty();
            if clint.mtip(hart) {
                mip |= IrqFlags::MTIP;
                clint.timer_irqs_fired += 1;
                // Schedule next mtimecmp
                let next_cmp = clint.mtime.wrapping_add(50 + ((rng as u64) & 31));
                let base = 0x4000 + (hart as u32) * 8;
                clint.write32(base, next_cmp as u32);
                clint.write32(base + 4, (next_cmp >> 32) as u32);
            }
            if clint.msip_active(hart) {
                mip |= IrqFlags::MSIP;
                clint.write32((hart as u32) * 4, 0);
            }
            if plic.is_eip_asserted(hart * 2) {
                mip |= IrqFlags::MEIP;
            }
            if plic.is_eip_asserted(hart * 2 + 1) {
                mip |= IrqFlags::SEIP;
            }
            trace_buf[trace_pos & 255] = (mip.bits() as u8) ^ (tick as u8);
            trace_pos += 1;
        }

        // Context claim & complete progression
        for ctx in 0..4usize {
            if in_flight[ctx].0 != 0 {
                in_flight[ctx].1 -= 1;
                if in_flight[ctx].1 == 0 {
                    let done_id = in_flight[ctx].0;
                    plic.write_mmio(0x200004 + (ctx as u32) * 0x1000, done_id);
                    in_flight[ctx].0 = 0;
                }
            } else if plic.is_eip_asserted(ctx) {
                let claimed_id = plic.read_mmio(0x200004 + (ctx as u32) * 0x1000);
                if claimed_id != 0 {
                    let svc_len = (plic.priority[claimed_id as usize] & 3) + 1;
                    in_flight[ctx] = (claimed_id, svc_len);
                    trace_buf[trace_pos & 255] = (claimed_id as u8) ^ ((ctx as u8) << 5);
                    trace_pos += 1;
                }
            }
        }

        if (trace_pos & 127) == 0 {
            digest_acc ^= xxh3_64(&trace_buf);
            digest_acc = digest_acc.rotate_left(7).wrapping_mul(0x9E37_79B9_7F4A_7C15);
        }
    }

    // Drain any remaining in-flight claims
    for ctx in 0..4usize {
        if in_flight[ctx].0 != 0 {
            plic.complete(ctx, in_flight[ctx].0);
        }
    }

    // Final digest across trace buffer and controller registers
    let mut state_bytes = [0u8; 64];
    state_bytes[0..4].copy_from_slice(&plic.pending.to_le_bytes());
    state_bytes[4..8].copy_from_slice(&plic.in_service.to_le_bytes());
    state_bytes[8..12].copy_from_slice(&plic.total_claims.to_le_bytes());
    state_bytes[12..16].copy_from_slice(&plic.total_completes.to_le_bytes());
    state_bytes[16..24].copy_from_slice(&clint.mtime.to_le_bytes());
    state_bytes[24..32].copy_from_slice(&clint.mtimecmp[0].to_le_bytes());
    state_bytes[32..40].copy_from_slice(&clint.mtimecmp[1].to_le_bytes());
    state_bytes[40..44].copy_from_slice(&clint.timer_irqs_fired.to_le_bytes());
    state_bytes[44..48].copy_from_slice(&clint.sw_irqs_fired.to_le_bytes());
    for i in 0..4 {
        state_bytes[48 + i * 4..52 + i * 4].copy_from_slice(&plic.threshold[i].to_le_bytes());
    }

    digest_acc ^ xxh3_64(&trace_buf) ^ xxh3_64(&state_bytes)
}
