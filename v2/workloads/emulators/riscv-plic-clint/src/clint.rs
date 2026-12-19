pub const NUM_HARTS: usize = 2;

pub struct Clint {
    pub msip: [u32; NUM_HARTS],
    pub mtimecmp: [u64; NUM_HARTS],
    pub mtime: u64,
    pub timer_irqs_fired: u32,
    pub sw_irqs_fired: u32,
}

impl Clint {
    pub const fn new() -> Self {
        Self {
            msip: [0; NUM_HARTS],
            mtimecmp: [u64::MAX; NUM_HARTS],
            mtime: 0,
            timer_irqs_fired: 0,
            sw_irqs_fired: 0,
        }
    }

    pub fn reset(&mut self) {
        self.msip = [0; NUM_HARTS];
        self.mtimecmp = [u64::MAX; NUM_HARTS];
        self.mtime = 0;
        self.timer_irqs_fired = 0;
        self.sw_irqs_fired = 0;
    }

    #[inline]
    pub fn tick(&mut self, delta: u64) {
        self.mtime = self.mtime.wrapping_add(delta);
    }

    #[inline]
    pub fn mtip(&self, hart: usize) -> bool {
        hart < NUM_HARTS && self.mtime >= self.mtimecmp[hart]
    }

    #[inline]
    pub fn msip_active(&self, hart: usize) -> bool {
        hart < NUM_HARTS && (self.msip[hart] & 1) != 0
    }

    pub fn read32(&self, offset: u32) -> u32 {
        match offset {
            0x0000 => self.msip[0] & 1,
            0x0004 => self.msip[1] & 1,
            0x4000 => self.mtimecmp[0] as u32,
            0x4004 => (self.mtimecmp[0] >> 32) as u32,
            0x4008 => self.mtimecmp[1] as u32,
            0x400C => (self.mtimecmp[1] >> 32) as u32,
            0xBFF8 => self.mtime as u32,
            0xBFFC => (self.mtime >> 32) as u32,
            _ => 0,
        }
    }

    pub fn write32(&mut self, offset: u32, val: u32) {
        match offset {
            0x0000 => {
                self.msip[0] = val & 1;
                if (val & 1) != 0 {
                    self.sw_irqs_fired += 1;
                }
            }
            0x0004 => {
                self.msip[1] = val & 1;
                if (val & 1) != 0 {
                    self.sw_irqs_fired += 1;
                }
            }
            0x4000 => {
                self.mtimecmp[0] = (self.mtimecmp[0] & 0xFFFF_FFFF_0000_0000) | (val as u64);
            }
            0x4004 => {
                self.mtimecmp[0] = (self.mtimecmp[0] & 0x0000_0000_FFFF_FFFF) | ((val as u64) << 32);
            }
            0x4008 => {
                self.mtimecmp[1] = (self.mtimecmp[1] & 0xFFFF_FFFF_0000_0000) | (val as u64);
            }
            0x400C => {
                self.mtimecmp[1] = (self.mtimecmp[1] & 0x0000_0000_FFFF_FFFF) | ((val as u64) << 32);
            }
            0xBFF8 => {
                self.mtime = (self.mtime & 0xFFFF_FFFF_0000_0000) | (val as u64);
            }
            0xBFFC => {
                self.mtime = (self.mtime & 0x0000_0000_FFFF_FFFF) | ((val as u64) << 32);
            }
            _ => {}
        }
    }
}
