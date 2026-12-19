use crate::arm::step_arm;
use crate::assembler::load_nds_firmware;
use crate::ipc::IrqBits;
use crate::memory::NdsBus;
use crate::ppu_dsp::PpuAudioEngine;
use crate::regs::{ArmCpu, CpuKind, CpuMode};
use crate::thumb::step_thumb;
use crc32fast::Hasher as Crc32;
use xxhash_rust::xxh3::xxh3_64;

pub struct NdsSystem {
    pub arm9: ArmCpu,
    pub arm7: ArmCpu,
    pub bus: NdsBus,
    pub ppu: PpuAudioEngine,
    pub scanline_cycles: u32,
    pub frames_rendered: u32,
}

impl NdsSystem {
    pub fn new() -> Self {
        let mut bus = NdsBus::new();
        load_nds_firmware(&mut bus);
        let arm9 = ArmCpu::new(CpuKind::Arm9, 0x0200_0000, 0x027C_3F00);
        let arm7 = ArmCpu::new(CpuKind::Arm7, 0x0380_0100, 0x0380_FF00);
        Self {
            arm9,
            arm7,
            bus,
            ppu: PpuAudioEngine::new(),
            scanline_cycles: 0,
            frames_rendered: 0,
        }
    }

    #[inline]
    fn check_and_deliver_irq(cpu: &mut ArmCpu, bus: &NdsBus) {
        let pending = match cpu.kind {
            CpuKind::Arm9 => bus.irq9.pending(),
            CpuKind::Arm7 => bus.irq7.pending(),
        };
        if pending {
            cpu.halted = false;
            if !cpu.cpsr.irq_disabled() {
                let vec = if cpu.kind == CpuKind::Arm9 {
                    0x0000_0018
                } else {
                    0x0380_0018
                };
                // ARM IRQ return address is next_pc + 4 so SUBS pc, lr, #4 returns cleanly
                let ret_addr = cpu.r[15].wrapping_add(4);
                cpu.enter_exception(CpuMode::Irq, vec, ret_addr);
                cpu.irq_count += 1;
            }
        }
    }

    #[inline]
    fn step_cpu(cpu: &mut ArmCpu, bus: &mut NdsBus) -> u32 {
        Self::check_and_deliver_irq(cpu, bus);
        if cpu.halted {
            cpu.cycles += 2;
            return 2;
        }
        let cyc = if cpu.cpsr.is_thumb() {
            step_thumb(cpu, bus)
        } else {
            step_arm(cpu, bus)
        };
        cpu.cycles += cyc as u64;
        cyc
    }

    /// Lockstep dual-CPU execution: ARM9 runs at 66MHz (2x) and ARM7 at 33MHz (1x),
    /// interleaved in tight 32-cycle hardware synchronization quanta.
    pub fn run_until_complete(&mut self, max_quanta: u32) {
        const QUANTUM_ARM7_CYCLES: u32 = 32;
        const CYCLES_PER_SCANLINE: u32 = 2130;

        for _ in 0..max_quanta {
            if self.arm9.done && self.arm7.done {
                break;
            }

            // ARM9 runs 2x clock (64 cycles per quantum)
            let mut c9 = 0u32;
            while c9 < QUANTUM_ARM7_CYCLES * 2 && !self.arm9.done {
                c9 += Self::step_cpu(&mut self.arm9, &mut self.bus);
            }
            self.bus.step_timers(CpuKind::Arm9, c9);

            // ARM7 runs 1x clock (32 cycles per quantum)
            let mut c7 = 0u32;
            while c7 < QUANTUM_ARM7_CYCLES && !self.arm7.done {
                c7 += Self::step_cpu(&mut self.arm7, &mut self.bus);
            }
            self.bus.step_timers(CpuKind::Arm7, c7);

            // Advance PPU scanline rasterizer + audio/geometry SIMD engine
            self.scanline_cycles += QUANTUM_ARM7_CYCLES;
            if self.scanline_cycles >= CYCLES_PER_SCANLINE {
                self.scanline_cycles -= CYCLES_PER_SCANLINE;
                let line = self.bus.vcount as usize;
                if line < 192 {
                    self.ppu
                        .render_scanline_simd(&self.bus.vram, &self.bus.pal_ram, line);
                } else if line == 192 {
                    self.frames_rendered += 1;
                    self.ppu.mix_audio_and_geom_simd(
                        &self.bus.shared_wram,
                        &self.bus.sound_regs,
                        self.frames_rendered as usize,
                    );
                    self.bus.irq9.raise(IrqBits::VBLANK);
                    self.bus.irq7.raise(IrqBits::VBLANK);
                }
                self.bus.vcount = (self.bus.vcount + 1) % 263;
            }
        }

        // Run final full-frame PPU + Audio SIMD pass over completed VRAM/Shared WRAM
        for line in 0..64 {
            self.ppu
                .render_scanline_simd(&self.bus.vram, &self.bus.pal_ram, line);
        }
        for f in 0..16 {
            self.ppu
                .mix_audio_and_geom_simd(&self.bus.shared_wram, &self.bus.sound_regs, f);
        }
    }

    pub fn finalize_checksum(&self) -> u64 {
        let mut crc = Crc32::new();
        crc.update(&self.bus.dtcm[0..512]);
        crc.update(&self.bus.vram[0..4096]);
        crc.update(&self.bus.shared_wram[0..4096]);
        crc.update(&self.bus.main_ram[0x20000..0x20100]);
        let crc_val = crc.finalize();

        let mut summary = Vec::with_capacity(256 * 4);
        let push_u32 = |buf: &mut Vec<u8>, v: u32| buf.extend_from_slice(&v.to_le_bytes());
        let push_u64 = |buf: &mut Vec<u8>, v: u64| buf.extend_from_slice(&v.to_le_bytes());

        push_u32(&mut summary, crc_val);
        push_u32(&mut summary, self.arm9.done as u32);
        push_u32(&mut summary, self.arm7.done as u32);
        push_u64(&mut summary, self.arm9.instr_count);
        push_u64(&mut summary, self.arm7.instr_count);
        push_u32(&mut summary, self.arm9.irq_count);
        push_u32(&mut summary, self.arm7.irq_count);
        push_u64(&mut summary, self.bus.ipc.arm9_to_7.total_pushed);
        push_u64(&mut summary, self.bus.ipc.arm7_to_9.total_pushed);
        push_u64(&mut summary, self.bus.dma_words_copied);
        for &r in &self.arm9.r {
            push_u32(&mut summary, r);
        }
        for &r in &self.arm7.r {
            push_u32(&mut summary, r);
        }
        for &v in &self.ppu.scanline_accum {
            push_u32(&mut summary, v as u32);
        }
        for &v in &self.ppu.audio_mix {
            push_u32(&mut summary, v as u32);
        }
        for &v in &self.ppu.geom_out {
            push_u32(&mut summary, v as u32);
        }
        xxh3_64(&summary)
    }
}
