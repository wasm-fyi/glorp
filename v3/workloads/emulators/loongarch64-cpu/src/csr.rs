use bitflags::bitflags;

// LoongArch64 CSR numbers
pub const CSR_CRMD: u16   = 0x000;
pub const CSR_PRMD: u16   = 0x001;
pub const CSR_EUEN: u16   = 0x002;
pub const CSR_ECFG: u16   = 0x004;
pub const CSR_ESTAT: u16  = 0x005;
pub const CSR_ERA: u16    = 0x006;
pub const CSR_BADV: u16   = 0x007;
pub const CSR_EENTRY: u16 = 0x00C;
pub const CSR_TLBIDX: u16 = 0x010;
pub const CSR_TLBEHI: u16 = 0x011;
pub const CSR_TLBELO0: u16 = 0x012;
pub const CSR_TLBELO1: u16 = 0x013;
pub const CSR_ASID: u16   = 0x018;
pub const CSR_PGDL: u16   = 0x019;
pub const CSR_PGDH: u16   = 0x01A;
pub const CSR_PGD: u16    = 0x01B;
pub const CSR_PWCL: u16   = 0x01C;
pub const CSR_PWCH: u16   = 0x01D;
pub const CSR_CPUID: u16  = 0x020;
pub const CSR_SAVE0: u16  = 0x030;
pub const CSR_SAVE1: u16  = 0x031;
pub const CSR_SAVE2: u16  = 0x032;
pub const CSR_SAVE3: u16  = 0x033;

bitflags! {
    #[derive(Clone, Copy, Debug, PartialEq, Eq)]
    pub struct CrmdFlags: u64 {
        const PLV_MASK = 0x03; // Bits [1:0] Privilege Level 0..3
        const IE       = 1 << 2; // Global interrupt enable
        const DA       = 1 << 3; // Direct address translation mode
        const PG       = 1 << 4; // Mapped (paged) address translation mode
    }
}

pub struct CsrBank {
    pub crmd: u64,
    pub prmd: u64,
    pub euen: u64,
    pub ecfg: u64,
    pub estat: u64,
    pub era: u64,
    pub badv: u64,
    pub eentry: u64,
    pub tlbidx: u64,
    pub tlbehi: u64,
    pub tlbelo0: u64,
    pub tlbelo1: u64,
    pub asid: u64,
    pub pgdl: u64,
    pub pgdh: u64,
    pub pwcl: u64,
    pub pwch: u64,
    pub cpuid: u64,
    pub save: [u64; 4],
}

impl CsrBank {
    pub fn new() -> Self {
        Self {
            // Start in PLV=0, DA=1 (direct address translation), PG=0
            crmd: CrmdFlags::DA.bits(),
            prmd: 0,
            euen: 3, // FP + LSX enabled
            ecfg: 0,
            estat: 0,
            era: 0,
            badv: 0,
            eentry: 0,
            tlbidx: 0,
            tlbehi: 0,
            tlbelo0: 0,
            tlbelo1: 0,
            asid: 1,
            pgdl: 0,
            pgdh: 0,
            // Default 4-level 4KiB walk config: 9 bits/level (L0..L3)
            pwcl: (12) | (9 << 5) | (21 << 10) | (9 << 15) | (30 << 20) | (9 << 25),
            pwch: (39) | (9 << 6),
            cpuid: 0x0014_C010,
            save: [0; 4],
        }
    }

    #[inline]
    pub fn plv(&self) -> u64 {
        self.crmd & 3
    }

    #[inline]
    pub fn paging_enabled(&self) -> bool {
        (self.crmd & CrmdFlags::PG.bits()) != 0
    }

    pub fn read(&self, id: u16) -> u64 {
        match id {
            CSR_CRMD => self.crmd,
            CSR_PRMD => self.prmd,
            CSR_EUEN => self.euen,
            CSR_ECFG => self.ecfg,
            CSR_ESTAT => self.estat,
            CSR_ERA => self.era,
            CSR_BADV => self.badv,
            CSR_EENTRY => self.eentry,
            CSR_TLBIDX => self.tlbidx,
            CSR_TLBEHI => self.tlbehi,
            CSR_TLBELO0 => self.tlbelo0,
            CSR_TLBELO1 => self.tlbelo1,
            CSR_ASID => self.asid,
            CSR_PGDL => self.pgdl,
            CSR_PGDH => self.pgdh,
            CSR_PGD => if (self.badv >> 63) != 0 { self.pgdh } else { self.pgdl },
            CSR_PWCL => self.pwcl,
            CSR_PWCH => self.pwch,
            CSR_CPUID => self.cpuid,
            CSR_SAVE0..=CSR_SAVE3 => self.save[(id - CSR_SAVE0) as usize],
            _ => 0,
        }
    }

    pub fn write(&mut self, id: u16, val: u64) {
        match id {
            CSR_CRMD => self.crmd = val & 0x1FF,
            CSR_PRMD => self.prmd = val & 0x07,
            CSR_EUEN => self.euen = val & 0x0F,
            CSR_ECFG => self.ecfg = val,
            CSR_ESTAT => self.estat = (self.estat & !0x3) | (val & 0x3),
            CSR_ERA => self.era = val,
            CSR_BADV => self.badv = val,
            CSR_EENTRY => self.eentry = val & !0xFFF,
            CSR_TLBIDX => self.tlbidx = val,
            CSR_TLBEHI => self.tlbehi = val,
            CSR_TLBELO0 => self.tlbelo0 = val,
            CSR_TLBELO1 => self.tlbelo1 = val,
            CSR_ASID => self.asid = val & 0x3FF,
            CSR_PGDL => self.pgdl = val & !0xFFF,
            CSR_PGDH => self.pgdh = val & !0xFFF,
            CSR_PWCL => self.pwcl = val,
            CSR_PWCH => self.pwch = val,
            CSR_SAVE0..=CSR_SAVE3 => self.save[(id - CSR_SAVE0) as usize] = val,
            _ => {}
        }
    }
}
