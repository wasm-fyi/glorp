use crate::bus::Bus;

pub struct Asm<'a> {
    bus: &'a mut Bus,
    pub pc: u16,
    labels: [u16; 32],
    fixups: [(u16, u8, bool); 64], // (instr_operand_addr, label_idx, is_abs16)
    fixup_len: usize,
}

impl<'a> Asm<'a> {
    pub fn new(bus: &'a mut Bus, origin: u16) -> Self {
        Self {
            bus,
            pc: origin,
            labels: [0u16; 32],
            fixups: [(0, 0, false); 64],
            fixup_len: 0,
        }
    }

    #[inline]
    pub fn label(&mut self, id: usize) {
        self.labels[id] = self.pc;
    }

    #[inline]
    pub fn b(&mut self, v: u8) {
        self.bus.poke(self.pc, v);
        self.pc = self.pc.wrapping_add(1);
    }

    #[inline]
    pub fn w(&mut self, v: u16) {
        self.b((v & 0xFF) as u8);
        self.b((v >> 8) as u8);
    }

    #[inline] pub fn op1(&mut self, op: u8) { self.b(op); }
    #[inline] pub fn op2(&mut self, op: u8, arg: u8) { self.b(op); self.b(arg); }
    #[inline] pub fn op3(&mut self, op: u8, arg: u16) { self.b(op); self.w(arg); }

    pub fn br_to(&mut self, op: u8, label_id: usize) {
        self.b(op);
        self.fixups[self.fixup_len] = (self.pc, label_id as u8, false);
        self.fixup_len += 1;
        self.b(0);
    }

    pub fn abs_to(&mut self, op: u8, label_id: usize) {
        self.b(op);
        self.fixups[self.fixup_len] = (self.pc, label_id as u8, true);
        self.fixup_len += 1;
        self.w(0);
    }

    pub fn resolve(&mut self) {
        let mut i = 0usize;
        while i < self.fixup_len {
            let (addr, lid, is_abs) = self.fixups[i];
            let target = self.labels[lid as usize];
            if is_abs {
                self.bus.poke(addr, (target & 0xFF) as u8);
                self.bus.poke(addr.wrapping_add(1), (target >> 8) as u8);
            } else {
                let rel = (target as i32) - ((addr as i32) + 1);
                self.bus.poke(addr, (rel as i8) as u8);
            }
            i += 1;
        }
    }
}
