pub const OUT_CAP: usize = 256;

pub struct Bus {
    pub ram: [u8; 65536],
    pub cycles: u64,
    pub irq_reload: u8,
    pub irq_counter: u8,
    pub irq_enabled: bool,
    pub irq_line: bool,
    pub nmi_countdown: u16,
    pub nmi_armed: bool,
    pub nmi_line: bool,
    pub out_buf: [u8; OUT_CAP],
    pub out_len: usize,
    pub halt_requested: bool,
}

impl Bus {
    pub const fn new() -> Self {
        Self {
            ram: [0u8; 65536],
            cycles: 0,
            irq_reload: 0,
            irq_counter: 0,
            irq_enabled: false,
            irq_line: false,
            nmi_countdown: 0,
            nmi_armed: false,
            nmi_line: false,
            out_buf: [0u8; OUT_CAP],
            out_len: 0,
            halt_requested: false,
        }
    }

    pub fn reset(&mut self) {
        let mut i = 0usize;
        while i < 65536 {
            self.ram[i] = 0;
            i += 1;
        }
        self.cycles = 0;
        self.irq_reload = 0;
        self.irq_counter = 0;
        self.irq_enabled = false;
        self.irq_line = false;
        self.nmi_countdown = 0;
        self.nmi_armed = false;
        self.nmi_line = false;
        self.out_len = 0;
        self.halt_requested = false;
    }

    #[inline]
    pub fn tick_cycle(&mut self) {
        self.cycles += 1;
        if self.irq_enabled {
            if self.irq_counter == 0 {
                self.irq_line = true;
                self.irq_counter = self.irq_reload;
            } else {
                self.irq_counter -= 1;
            }
        }
        if self.nmi_armed {
            if self.nmi_countdown == 0 {
                self.nmi_line = true;
                self.nmi_armed = false;
            } else {
                self.nmi_countdown -= 1;
            }
        }
    }

    pub fn read(&mut self, addr: u16) -> u8 {
        self.tick_cycle();
        match addr {
            0xD000 => (self.cycles & 0xFF) as u8,
            0xD001 => ((self.cycles >> 8) & 0xFF) as u8,
            0xD002 => self.irq_counter,
            0xD003 => {
                let v = if self.irq_line { 1 } else { 0 };
                self.irq_line = false;
                v
            }
            0xD004 => {
                let v = if self.nmi_line { 1 } else { 0 };
                self.nmi_line = false;
                v
            }
            _ => self.ram[addr as usize],
        }
    }

    pub fn write(&mut self, addr: u16, val: u8) {
        self.tick_cycle();
        match addr {
            0xD002 => {
                self.irq_reload = val;
                self.irq_counter = val;
                self.irq_enabled = val != 0;
                if val == 0 {
                    self.irq_line = false;
                }
            }
            0xD003 => {
                self.irq_line = false;
            }
            0xD004 => {
                if val != 0 {
                    self.nmi_countdown = val as u16;
                    self.nmi_armed = true;
                    self.nmi_line = false;
                } else {
                    self.nmi_armed = false;
                    self.nmi_line = false;
                }
            }
            0xD005 => {
                if self.out_len < OUT_CAP {
                    self.out_buf[self.out_len] = val;
                    self.out_len += 1;
                }
            }
            0xD006 => {
                self.halt_requested = true;
            }
            _ => {
                self.ram[addr as usize] = val;
            }
        }
    }

    #[inline]
    pub fn poke(&mut self, addr: u16, val: u8) {
        self.ram[addr as usize] = val;
    }

    pub fn set_vectors(&mut self, nmi: u16, reset: u16, irq: u16) {
        self.ram[0xFFFA] = (nmi & 0xFF) as u8;
        self.ram[0xFFFB] = (nmi >> 8) as u8;
        self.ram[0xFFFC] = (reset & 0xFF) as u8;
        self.ram[0xFFFD] = (reset >> 8) as u8;
        self.ram[0xFFFE] = (irq & 0xFF) as u8;
        self.ram[0xFFFF] = (irq >> 8) as u8;
    }
}
