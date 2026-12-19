use crate::ipc::{DmaChannel, DmaCnt, IpcBridge, IrqBits, IrqController, TimerChannel};
use crate::regs::CpuKind;

pub const ITCM_SIZE: usize = 32 * 1024;
pub const DTCM_SIZE: usize = 16 * 1024;
pub const MAIN_RAM_SIZE: usize = 256 * 1024;
pub const SHARED_WRAM_SIZE: usize = 32 * 1024;
pub const ARM7_WRAM_SIZE: usize = 64 * 1024;
pub const VRAM_SIZE: usize = 64 * 1024;
pub const PAL_RAM_SIZE: usize = 2 * 1024;
pub const OAM_SIZE: usize = 2 * 1024;

pub struct NdsBus {
    pub itcm: Vec<u8>,
    pub dtcm: Vec<u8>,
    pub main_ram: Vec<u8>,
    pub shared_wram: Vec<u8>,
    pub arm7_wram: Vec<u8>,
    pub vram: Vec<u8>,
    pub pal_ram: Vec<u8>,
    pub oam: Vec<u8>,

    pub wramcnt: u8,
    pub ipc: IpcBridge,
    pub irq9: IrqController,
    pub irq7: IrqController,
    pub dma9: [DmaChannel; 4],
    pub dma7: [DmaChannel; 4],
    pub timers9: [TimerChannel; 4],
    pub timers7: [TimerChannel; 4],

    // Hardware Divider (ARM9 0x0400_0280..0x0400_02AF)
    pub div_cnt: u16,
    pub div_numer: i64,
    pub div_denom: i64,
    pub div_result: i64,
    pub div_rem: i64,

    // Hardware Sqrt (ARM9 0x0400_02B0..0x0400_02BF)
    pub sqrt_cnt: u16,
    pub sqrt_param: u64,
    pub sqrt_result: u32,

    // PPU / Audio state registers
    pub vcount: u16,
    pub dispstat9: u16,
    pub dispstat7: u16,
    pub sound_regs: [u32; 16],
    pub dtcm_base: u32,
    pub dma_words_copied: u64,
}

impl NdsBus {
    pub fn new() -> Self {
        Self {
            itcm: vec![0; ITCM_SIZE],
            dtcm: vec![0; DTCM_SIZE],
            main_ram: vec![0; MAIN_RAM_SIZE],
            shared_wram: vec![0; SHARED_WRAM_SIZE],
            arm7_wram: vec![0; ARM7_WRAM_SIZE],
            vram: vec![0; VRAM_SIZE],
            pal_ram: vec![0; PAL_RAM_SIZE],
            oam: vec![0; OAM_SIZE],
            wramcnt: 0x01, // 16KB to ARM9, 16KB to ARM7 (split)
            ipc: IpcBridge::new(),
            irq9: IrqController::default(),
            irq7: IrqController::default(),
            dma9: Default::default(),
            dma7: Default::default(),
            timers9: Default::default(),
            timers7: Default::default(),
            div_cnt: 0,
            div_numer: 0,
            div_denom: 1,
            div_result: 0,
            div_rem: 0,
            sqrt_cnt: 0,
            sqrt_param: 0,
            sqrt_result: 0,
            vcount: 0,
            dispstat9: 0,
            dispstat7: 0,
            sound_regs: [0; 16],
            dtcm_base: 0x027C_0000,
            dma_words_copied: 0,
        }
    }

    fn update_divider(&mut self) {
        let mode = self.div_cnt & 3;
        match mode {
            0 => {
                // 32 / 32
                let n = self.div_numer as i32;
                let d = self.div_denom as i32;
                if d == 0 {
                    self.div_cnt |= 1 << 14;
                    self.div_result = if n < 0 { 1 } else { -1 };
                    self.div_rem = n as i64;
                } else if n == i32::MIN && d == -1 {
                    self.div_cnt &= !(1 << 14);
                    self.div_result = (i32::MIN as u32) as i64;
                    self.div_rem = 0;
                } else {
                    self.div_cnt &= !(1 << 14);
                    self.div_result = (n / d) as i64;
                    self.div_rem = (n % d) as i64;
                }
            }
            1 => {
                // 64 / 32
                let n = self.div_numer;
                let d = (self.div_denom as i32) as i64;
                if d == 0 {
                    self.div_cnt |= 1 << 14;
                    self.div_result = if n < 0 { 1 } else { -1 };
                    self.div_rem = n;
                } else if n == i64::MIN && d == -1 {
                    self.div_cnt &= !(1 << 14);
                    self.div_result = i64::MIN;
                    self.div_rem = 0;
                } else {
                    self.div_cnt &= !(1 << 14);
                    self.div_result = n / d;
                    self.div_rem = n % d;
                }
            }
            _ => {
                // 64 / 64
                let n = self.div_numer;
                let d = self.div_denom;
                if d == 0 {
                    self.div_cnt |= 1 << 14;
                    self.div_result = if n < 0 { 1 } else { -1 };
                    self.div_rem = n;
                } else if n == i64::MIN && d == -1 {
                    self.div_cnt &= !(1 << 14);
                    self.div_result = i64::MIN;
                    self.div_rem = 0;
                } else {
                    self.div_cnt &= !(1 << 14);
                    self.div_result = n / d;
                    self.div_rem = n % d;
                }
            }
        }
    }

    fn update_sqrt(&mut self) {
        let v = if (self.sqrt_cnt & 1) != 0 {
            self.sqrt_param
        } else {
            self.sqrt_param & 0xFFFF_FFFF
        };
        // Exact integer square root
        let mut x = v;
        let mut res = 0u64;
        let mut bit = 1u64 << 62;
        while bit > x {
            bit >>= 2;
        }
        while bit != 0 {
            if x >= res + bit {
                x -= res + bit;
                res = (res >> 1) + bit;
            } else {
                res >>= 1;
            }
            bit >>= 2;
        }
        self.sqrt_result = res as u32;
    }

    pub fn read8(&mut self, cpu: CpuKind, addr: u32) -> u8 {
        if cpu == CpuKind::Arm9 {
            if addr < ITCM_SIZE as u32 {
                return self.itcm[addr as usize];
            }
            if addr >= self.dtcm_base && addr < self.dtcm_base + DTCM_SIZE as u32 {
                return self.dtcm[(addr - self.dtcm_base) as usize];
            }
        }
        match addr >> 24 {
            0x02 => self.main_ram[(addr as usize) & (MAIN_RAM_SIZE - 1)],
            0x03 => {
                if cpu == CpuKind::Arm7 && addr >= 0x0380_0000 {
                    self.arm7_wram[(addr as usize) & (ARM7_WRAM_SIZE - 1)]
                } else {
                    let off = self.map_shared_wram(cpu, addr);
                    self.shared_wram[off]
                }
            }
            0x04 => {
                let w = self.read32_io(cpu, addr & !3);
                ((w >> ((addr & 3) * 8)) & 0xFF) as u8
            }
            0x05 => self.pal_ram[(addr as usize) & (PAL_RAM_SIZE - 1)],
            0x06 => self.vram[(addr as usize) & (VRAM_SIZE - 1)],
            0x07 => self.oam[(addr as usize) & (OAM_SIZE - 1)],
            _ => 0,
        }
    }

    pub fn write8(&mut self, cpu: CpuKind, addr: u32, val: u8) {
        if cpu == CpuKind::Arm9 {
            if addr < ITCM_SIZE as u32 {
                self.itcm[addr as usize] = val;
                return;
            }
            if addr >= self.dtcm_base && addr < self.dtcm_base + DTCM_SIZE as u32 {
                self.dtcm[(addr - self.dtcm_base) as usize] = val;
                return;
            }
        }
        match addr >> 24 {
            0x02 => self.main_ram[(addr as usize) & (MAIN_RAM_SIZE - 1)] = val,
            0x03 => {
                if cpu == CpuKind::Arm7 && addr >= 0x0380_0000 {
                    self.arm7_wram[(addr as usize) & (ARM7_WRAM_SIZE - 1)] = val;
                } else {
                    let off = self.map_shared_wram(cpu, addr);
                    self.shared_wram[off] = val;
                }
            }
            0x04 => {
                if addr == 0x0400_0247 && cpu == CpuKind::Arm9 {
                    self.wramcnt = val & 3;
                } else {
                    let shift = (addr & 3) * 8;
                    let cur = self.read32_io(cpu, addr & !3);
                    let next = (cur & !(0xFF << shift)) | ((val as u32) << shift);
                    self.write32_io(cpu, addr & !3, next);
                }
            }
            0x05 => self.pal_ram[(addr as usize) & (PAL_RAM_SIZE - 1)] = val,
            0x06 => self.vram[(addr as usize) & (VRAM_SIZE - 1)] = val,
            0x07 => self.oam[(addr as usize) & (OAM_SIZE - 1)] = val,
            _ => {}
        }
    }

    #[inline]
    fn map_shared_wram(&self, cpu: CpuKind, addr: u32) -> usize {
        match (cpu, self.wramcnt & 3) {
            (CpuKind::Arm9, 0) => (addr as usize) & (SHARED_WRAM_SIZE - 1),
            (CpuKind::Arm9, 1) => 0x4000 | ((addr as usize) & 0x3FFF),
            (CpuKind::Arm9, 2) => (addr as usize) & 0x3FFF,
            (CpuKind::Arm9, 3) => (addr as usize) & (SHARED_WRAM_SIZE - 1),
            (CpuKind::Arm7, 0) => (addr as usize) & (SHARED_WRAM_SIZE - 1),
            (CpuKind::Arm7, 1) => (addr as usize) & 0x3FFF,
            (CpuKind::Arm7, 2) => 0x4000 | ((addr as usize) & 0x3FFF),
            _ => (addr as usize) & (SHARED_WRAM_SIZE - 1),
        }
    }

    pub fn read16(&mut self, cpu: CpuKind, addr: u32) -> u16 {
        let a = addr & !1;
        if (a >> 24) == 0x04 {
            let w = self.read32_io(cpu, a & !3);
            return ((w >> ((a & 2) * 8)) & 0xFFFF) as u16;
        }
        let lo = self.read8(cpu, a) as u16;
        let hi = self.read8(cpu, a + 1) as u16;
        lo | (hi << 8)
    }

    pub fn write16(&mut self, cpu: CpuKind, addr: u32, val: u16) {
        let a = addr & !1;
        if (a >> 24) == 0x04 {
            self.write16_io(cpu, a, val);
            return;
        }
        self.write8(cpu, a, val as u8);
        self.write8(cpu, a + 1, (val >> 8) as u8);
    }

    pub fn read32(&mut self, cpu: CpuKind, addr: u32) -> u32 {
        let a = addr & !3;
        if cpu == CpuKind::Arm9 {
            if a < ITCM_SIZE as u32 {
                let i = a as usize;
                return u32::from_le_bytes([
                    self.itcm[i],
                    self.itcm[i + 1],
                    self.itcm[i + 2],
                    self.itcm[i + 3],
                ]);
            }
            if a >= self.dtcm_base && a < self.dtcm_base + DTCM_SIZE as u32 {
                let i = (a - self.dtcm_base) as usize;
                return u32::from_le_bytes([
                    self.dtcm[i],
                    self.dtcm[i + 1],
                    self.dtcm[i + 2],
                    self.dtcm[i + 3],
                ]);
            }
        }
        match a >> 24 {
            0x02 => {
                let i = (a as usize) & (MAIN_RAM_SIZE - 4);
                u32::from_le_bytes([
                    self.main_ram[i],
                    self.main_ram[i + 1],
                    self.main_ram[i + 2],
                    self.main_ram[i + 3],
                ])
            }
            0x03 => {
                if cpu == CpuKind::Arm7 && a >= 0x0380_0000 {
                    let i = (a as usize) & (ARM7_WRAM_SIZE - 4);
                    u32::from_le_bytes([
                        self.arm7_wram[i],
                        self.arm7_wram[i + 1],
                        self.arm7_wram[i + 2],
                        self.arm7_wram[i + 3],
                    ])
                } else {
                    let i = self.map_shared_wram(cpu, a) & !3;
                    u32::from_le_bytes([
                        self.shared_wram[i],
                        self.shared_wram[i + 1],
                        self.shared_wram[i + 2],
                        self.shared_wram[i + 3],
                    ])
                }
            }
            0x04 => self.read32_io(cpu, a),
            0x06 => {
                let i = (a as usize) & (VRAM_SIZE - 4);
                u32::from_le_bytes([
                    self.vram[i],
                    self.vram[i + 1],
                    self.vram[i + 2],
                    self.vram[i + 3],
                ])
            }
            _ => {
                let b0 = self.read8(cpu, a) as u32;
                let b1 = self.read8(cpu, a + 1) as u32;
                let b2 = self.read8(cpu, a + 2) as u32;
                let b3 = self.read8(cpu, a + 3) as u32;
                b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
            }
        }
    }

    pub fn write32(&mut self, cpu: CpuKind, addr: u32, val: u32) {
        let a = addr & !3;
        let bytes = val.to_le_bytes();
        if cpu == CpuKind::Arm9 {
            if a < ITCM_SIZE as u32 {
                let i = a as usize;
                self.itcm[i..i + 4].copy_from_slice(&bytes);
                return;
            }
            if a >= self.dtcm_base && a < self.dtcm_base + DTCM_SIZE as u32 {
                let i = (a - self.dtcm_base) as usize;
                self.dtcm[i..i + 4].copy_from_slice(&bytes);
                return;
            }
        }
        match a >> 24 {
            0x02 => {
                let i = (a as usize) & (MAIN_RAM_SIZE - 4);
                self.main_ram[i..i + 4].copy_from_slice(&bytes);
            }
            0x03 => {
                if cpu == CpuKind::Arm7 && a >= 0x0380_0000 {
                    let i = (a as usize) & (ARM7_WRAM_SIZE - 4);
                    self.arm7_wram[i..i + 4].copy_from_slice(&bytes);
                } else {
                    let i = self.map_shared_wram(cpu, a) & !3;
                    self.shared_wram[i..i + 4].copy_from_slice(&bytes);
                }
            }
            0x04 => self.write32_io(cpu, a, val),
            0x06 => {
                let i = (a as usize) & (VRAM_SIZE - 4);
                self.vram[i..i + 4].copy_from_slice(&bytes);
            }
            _ => {
                for k in 0..4 {
                    self.write8(cpu, a + k as u32, bytes[k]);
                }
            }
        }
    }

    fn read32_io(&mut self, cpu: CpuKind, addr: u32) -> u32 {
        let is9 = cpu == CpuKind::Arm9;
        match addr {
            0x0400_0004 => {
                let disp = if is9 { self.dispstat9 } else { self.dispstat7 };
                (disp as u32) | ((self.vcount as u32) << 16)
            }
            0x0400_0100..=0x0400_010F => {
                let ch = ((addr - 0x0400_0100) >> 2) as usize;
                let t = if is9 {
                    &self.timers9[ch]
                } else {
                    &self.timers7[ch]
                };
                (t.counter as u32) | ((t.cnt as u32) << 16)
            }
            0x0400_0180 => self.ipc.read_sync(is9) as u32,
            0x0400_0184 => self.ipc.read_fifo_cnt(is9) as u32,
            0x0400_0208 => if is9 { self.irq9.ime } else { self.irq7.ime },
            0x0400_0210 => {
                if is9 {
                    self.irq9.ie.bits()
                } else {
                    self.irq7.ie.bits()
                }
            }
            0x0400_0214 => {
                if is9 {
                    self.irq9.if_flags.bits()
                } else {
                    self.irq7.if_flags.bits()
                }
            }
            0x0400_0244 => (self.wramcnt as u32) << 24,
            0x0400_0280 => self.div_cnt as u32,
            0x0400_0290 => self.div_numer as u32,
            0x0400_0294 => (self.div_numer >> 32) as u32,
            0x0400_0298 => self.div_denom as u32,
            0x0400_029C => (self.div_denom >> 32) as u32,
            0x0400_02A0 => self.div_result as u32,
            0x0400_02A4 => (self.div_result >> 32) as u32,
            0x0400_02A8 => self.div_rem as u32,
            0x0400_02AC => (self.div_rem >> 32) as u32,
            0x0400_02B0 => self.sqrt_cnt as u32,
            0x0400_02B4 => self.sqrt_result,
            0x0400_02B8 => self.sqrt_param as u32,
            0x0400_02BC => (self.sqrt_param >> 32) as u32,
            0x0400_0400..=0x0400_043F => {
                let idx = ((addr - 0x0400_0400) >> 2) as usize;
                self.sound_regs[idx]
            }
            0x0410_0000 => {
                let (word, peer_irq) = self.ipc.recv_word(is9);
                if !peer_irq.is_empty() {
                    if is9 {
                        self.irq7.raise(peer_irq);
                    } else {
                        self.irq9.raise(peer_irq);
                    }
                }
                word
            }
            _ => 0,
        }
    }

    fn write16_io(&mut self, cpu: CpuKind, addr: u32, val: u16) {
        let is9 = cpu == CpuKind::Arm9;
        match addr {
            0x0400_0004 => {
                if is9 {
                    self.dispstat9 = val;
                } else {
                    self.dispstat7 = val;
                }
            }
            0x0400_0100..=0x0400_010F => {
                let ch = ((addr - 0x0400_0100) >> 2) as usize;
                let t = if is9 {
                    &mut self.timers9[ch]
                } else {
                    &mut self.timers7[ch]
                };
                if (addr & 2) == 0 {
                    t.reload = val;
                } else {
                    let was_en = (t.cnt & (1 << 7)) != 0;
                    t.cnt = val;
                    if !was_en && (val & (1 << 7)) != 0 {
                        t.counter = t.reload;
                    }
                }
            }
            0x0400_0180 => {
                if self.ipc.write_sync(is9, val) {
                    if is9 {
                        self.irq7.raise(IrqBits::IPC_SYNC);
                    } else {
                        self.irq9.raise(IrqBits::IPC_SYNC);
                    }
                }
            }
            0x0400_0184 => {
                let (self_irq, peer_irq) = self.ipc.write_fifo_cnt(is9, val);
                if is9 {
                    self.irq9.raise(self_irq);
                    self.irq7.raise(peer_irq);
                } else {
                    self.irq7.raise(self_irq);
                    self.irq9.raise(peer_irq);
                }
            }
            0x0400_0280 => {
                self.div_cnt = val & 3;
                self.update_divider();
            }
            0x0400_02B0 => {
                self.sqrt_cnt = val & 1;
                self.update_sqrt();
            }
            _ => {
                let cur = self.read32_io(cpu, addr & !3);
                let next = if (addr & 2) == 0 {
                    (cur & 0xFFFF_0000) | (val as u32)
                } else {
                    (cur & 0x0000_FFFF) | ((val as u32) << 16)
                };
                self.write32_io(cpu, addr & !3, next);
            }
        }
    }

    fn write32_io(&mut self, cpu: CpuKind, addr: u32, val: u32) {
        let is9 = cpu == CpuKind::Arm9;
        match addr {
            0x0400_00B0..=0x0400_00DF => {
                let off = addr - 0x0400_00B0;
                let ch = (off / 12) as usize;
                let reg = off % 12;
                let dma = if is9 {
                    &mut self.dma9[ch]
                } else {
                    &mut self.dma7[ch]
                };
                match reg {
                    0 => dma.sad = val,
                    4 => dma.dad = val,
                    8 => {
                        dma.cnt = val;
                        let flags = DmaCnt::from_bits_retain(val);
                        if flags.contains(DmaCnt::ENABLE) {
                            let sad = dma.sad;
                            let dad = dma.dad;
                            let count = (val & 0x1F_FFFF) as usize;
                            let count = if count == 0 { 0x1000 } else { count };
                            let word32 = flags.contains(DmaCnt::WORD_32);
                            let irq_en = flags.contains(DmaCnt::IRQ_ENABLE);
                            dma.transfers += 1;
                            dma.cnt &= !DmaCnt::ENABLE.bits();
                            self.execute_dma(cpu, ch, sad, dad, count, word32, irq_en);
                        }
                    }
                    _ => {}
                }
            }
            0x0400_0100..=0x0400_010F => {
                self.write16_io(cpu, addr, val as u16);
                self.write16_io(cpu, addr + 2, (val >> 16) as u16);
            }
            0x0400_0180 => self.write16_io(cpu, addr, val as u16),
            0x0400_0184 => self.write16_io(cpu, addr, val as u16),
            0x0400_0188 => {
                let peer_irq = self.ipc.send_word(is9, val);
                if !peer_irq.is_empty() {
                    if is9 {
                        self.irq7.raise(peer_irq);
                    } else {
                        self.irq9.raise(peer_irq);
                    }
                }
            }
            0x0400_0208 => {
                if is9 {
                    self.irq9.ime = val & 1;
                } else {
                    self.irq7.ime = val & 1;
                }
            }
            0x0400_0210 => {
                let bits = IrqBits::from_bits_retain(val);
                if is9 {
                    self.irq9.ie = bits;
                } else {
                    self.irq7.ie = bits;
                }
            }
            0x0400_0214 => {
                // Acknowledge bits (write 1 to clear)
                let clear = IrqBits::from_bits_retain(val);
                if is9 {
                    self.irq9.if_flags.remove(clear);
                } else {
                    self.irq7.if_flags.remove(clear);
                }
            }
            0x0400_0280 => {
                self.div_cnt = (val as u16) & 3;
                self.update_divider();
            }
            0x0400_0290 => {
                self.div_numer = (self.div_numer & !0xFFFF_FFFF) | (val as u64 as i64);
                self.update_divider();
            }
            0x0400_0294 => {
                self.div_numer =
                    (self.div_numer & 0xFFFF_FFFF) | (((val as u64) << 32) as i64);
                self.update_divider();
            }
            0x0400_0298 => {
                self.div_denom = (self.div_denom & !0xFFFF_FFFF) | (val as u64 as i64);
                self.update_divider();
            }
            0x0400_029C => {
                self.div_denom =
                    (self.div_denom & 0xFFFF_FFFF) | (((val as u64) << 32) as i64);
                self.update_divider();
            }
            0x0400_02B0 => {
                self.sqrt_cnt = (val as u16) & 1;
                self.update_sqrt();
            }
            0x0400_02B8 => {
                self.sqrt_param = (self.sqrt_param & !0xFFFF_FFFF) | (val as u64);
                self.update_sqrt();
            }
            0x0400_02BC => {
                self.sqrt_param = (self.sqrt_param & 0xFFFF_FFFF) | ((val as u64) << 32);
                self.update_sqrt();
            }
            0x0400_0400..=0x0400_043F => {
                let idx = ((addr - 0x0400_0400) >> 2) as usize;
                self.sound_regs[idx] = val;
            }
            _ => {}
        }
    }

    fn execute_dma(
        &mut self,
        cpu: CpuKind,
        ch: usize,
        mut sad: u32,
        mut dad: u32,
        count: usize,
        word32: bool,
        irq_en: bool,
    ) {
        let clamped = count.min(4096);
        if word32 {
            for _ in 0..clamped {
                let v = self.read32(cpu, sad);
                self.write32(cpu, dad, v);
                sad = sad.wrapping_add(4);
                dad = dad.wrapping_add(4);
            }
            self.dma_words_copied += clamped as u64;
        } else {
            for _ in 0..clamped {
                let v = self.read16(cpu, sad);
                self.write16(cpu, dad, v);
                sad = sad.wrapping_add(2);
                dad = dad.wrapping_add(2);
            }
            self.dma_words_copied += (clamped as u64 + 1) / 2;
        }
        if irq_en {
            let bit = IrqBits::from_bits_retain(1 << (8 + ch));
            if cpu == CpuKind::Arm9 {
                self.irq9.raise(bit);
            } else {
                self.irq7.raise(bit);
            }
        }
    }

    pub fn step_timers(&mut self, cpu: CpuKind, cycles: u32) {
        let is9 = cpu == CpuKind::Arm9;
        let mut prev_ovf = false;
        let mut irq = IrqBits::empty();
        let timers = if is9 {
            &mut self.timers9
        } else {
            &mut self.timers7
        };
        for i in 0..4 {
            let ovf = timers[i].step(cycles, prev_ovf);
            if ovf && (timers[i].cnt & (1 << 6)) != 0 {
                irq |= IrqBits::from_bits_retain(1 << (3 + i));
            }
            prev_ovf = ovf;
        }
        if !irq.is_empty() {
            if is9 {
                self.irq9.raise(irq);
            } else {
                self.irq7.raise(irq);
            }
        }
    }
}
