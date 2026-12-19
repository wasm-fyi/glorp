use core::arch::wasm32::*;
use crate::csr::CsrBank;
use crate::mmu::{AccessKind, Mmu, RAM_SIZE};

pub struct LoongCpu {
    pub gpr: [u64; 32],
    pub vr: [v128; 32],
    pub pc: u64,
    pub csr: CsrBank,
    pub mmu: Mmu,
    pub ram: Vec<u8>,
    pub ll_bit: bool,
    pub ll_pa: u64,
    pub halted: bool,

    // Telemetry counters
    pub insn_count: u64,
    pub bitfield_ops: u64,
    pub atomic_ops: u64,
    pub csr_ops: u64,
    pub priv_transitions: u64,
    pub lsx_relaxed_ops: u64,
}

impl LoongCpu {
    pub fn new(entry: u64) -> Self {
        Self {
            gpr: [0; 32],
            vr: [i32x4_splat(0); 32],
            pc: entry,
            csr: CsrBank::new(),
            mmu: Mmu::new(),
            ram: vec![0u8; RAM_SIZE],
            ll_bit: false,
            ll_pa: 0,
            halted: false,
            insn_count: 0,
            bitfield_ops: 0,
            atomic_ops: 0,
            csr_ops: 0,
            priv_transitions: 0,
            lsx_relaxed_ops: 0,
        }
    }

    #[inline]
    pub fn set_reg(&mut self, rd: usize, val: u64) {
        if rd != 0 {
            self.gpr[rd & 31] = val;
        }
    }

    #[inline]
    pub fn read_pa_u32(&self, pa: u64) -> u32 {
        let a = (pa as usize) & (RAM_SIZE - 4);
        u32::from_le_bytes(self.ram[a..a + 4].try_into().unwrap())
    }

    #[inline]
    pub fn write_pa_u32(&mut self, pa: u64, v: u32) {
        let a = (pa as usize) & (RAM_SIZE - 4);
        self.ram[a..a + 4].copy_from_slice(&v.to_le_bytes());
    }

    #[inline]
    pub fn read_pa_u64(&self, pa: u64) -> u64 {
        let a = (pa as usize) & (RAM_SIZE - 8);
        u64::from_le_bytes(self.ram[a..a + 8].try_into().unwrap())
    }

    #[inline]
    pub fn write_pa_u64(&mut self, pa: u64, v: u64) {
        let a = (pa as usize) & (RAM_SIZE - 8);
        self.ram[a..a + 8].copy_from_slice(&v.to_le_bytes());
    }

    #[inline]
    pub fn load_u8(&mut self, va: u64) -> Result<u8, ()> {
        let pa = self.mmu.translate(va, AccessKind::Read, &self.csr, &self.ram)?;
        Ok(self.ram[(pa as usize) & (RAM_SIZE - 1)])
    }

    #[inline]
    pub fn load_u32(&mut self, va: u64) -> Result<u32, ()> {
        let pa = self.mmu.translate(va, AccessKind::Read, &self.csr, &self.ram)?;
        Ok(self.read_pa_u32(pa))
    }

    #[inline]
    pub fn load_u64(&mut self, va: u64) -> Result<u64, ()> {
        let pa = self.mmu.translate(va, AccessKind::Read, &self.csr, &self.ram)?;
        Ok(self.read_pa_u64(pa))
    }

    #[inline]
    pub fn store_u8(&mut self, va: u64, v: u8) -> Result<(), ()> {
        let pa = self.mmu.translate(va, AccessKind::Write, &self.csr, &self.ram)?;
        self.ram[(pa as usize) & (RAM_SIZE - 1)] = v;
        Ok(())
    }

    #[inline]
    pub fn store_u32(&mut self, va: u64, v: u32) -> Result<(), ()> {
        let pa = self.mmu.translate(va, AccessKind::Write, &self.csr, &self.ram)?;
        self.write_pa_u32(pa, v);
        Ok(())
    }

    #[inline]
    pub fn store_u64(&mut self, va: u64, v: u64) -> Result<(), ()> {
        let pa = self.mmu.translate(va, AccessKind::Write, &self.csr, &self.ram)?;
        self.write_pa_u64(pa, v);
        Ok(())
    }

    pub fn raise_exception(&mut self, ecode: u64, badv: u64) {
        // Save PLV/IE in PRMD, drop to PLV=0, IE=0, save ERA = pc
        self.csr.prmd = self.csr.crmd & 0x7;
        self.csr.crmd &= !0x7;
        self.csr.era = self.pc;
        self.csr.badv = badv;
        self.csr.estat = (self.csr.estat & !(0x3F << 16)) | ((ecode & 0x3F) << 16);
        self.pc = self.csr.eentry;
        self.priv_transitions += 1;
    }

    pub fn exec_ertn(&mut self) {
        self.csr.crmd = (self.csr.crmd & !0x7) | (self.csr.prmd & 0x7);
        self.pc = self.csr.era;
        self.ll_bit = false;
        self.priv_transitions += 1;
    }
}
