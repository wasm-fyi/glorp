use alloc::vec::Vec;
use adler2::Adler32;
use crate::dex_format::{
    write_sleb128, write_uleb128, DEX_MAGIC, ENDIAN_CONSTANT, NO_INDEX,
};

#[derive(Clone)]
pub struct TrySpec {
    pub start_addr: u32,
    pub insn_count: u16,
    pub catches: Vec<(u32, u32)>, // (type_idx, handler_addr)
    pub catch_all: Option<u32>,
}

#[derive(Clone)]
pub struct MethodCodeSpec {
    pub method_idx: u32,
    pub access_flags: u32,
    pub registers_size: u16,
    pub ins_size: u16,
    pub outs_size: u16,
    pub insns: Vec<u16>,
    pub tries: Vec<TrySpec>,
}

#[derive(Clone)]
pub struct ClassSpec {
    pub class_idx: u32,
    pub superclass_idx: u32,
    pub num_instance_fields: u16,
    pub num_static_fields: u16,
    pub direct_methods: Vec<MethodCodeSpec>,
    pub virtual_methods: Vec<MethodCodeSpec>,
}

pub struct DexAssembler {
    strings: Vec<Vec<u8>>,
    type_ids: Vec<u32>,
    field_ids: Vec<(u16, u16, u32)>,
    method_ids: Vec<(u16, u16, u32)>,
    classes: Vec<ClassSpec>,
}

impl DexAssembler {
    pub fn new() -> Self {
        Self {
            strings: Vec::new(),
            type_ids: Vec::new(),
            field_ids: Vec::new(),
            method_ids: Vec::new(),
            classes: Vec::new(),
        }
    }

    pub fn add_string(&mut self, s: &[u8]) -> u32 {
        for (i, existing) in self.strings.iter().enumerate() {
            if existing.as_slice() == s {
                return i as u32;
            }
        }
        let id = self.strings.len() as u32;
        self.strings.push(s.to_vec());
        id
    }

    pub fn add_type(&mut self, desc: &[u8]) -> u32 {
        let str_id = self.add_string(desc);
        for (i, &t) in self.type_ids.iter().enumerate() {
            if t == str_id {
                return i as u32;
            }
        }
        let id = self.type_ids.len() as u32;
        self.type_ids.push(str_id);
        id
    }

    pub fn add_field(&mut self, class_idx: u16, type_idx: u16, name: &[u8]) -> u32 {
        let name_idx = self.add_string(name);
        let id = self.field_ids.len() as u32;
        self.field_ids.push((class_idx, type_idx, name_idx));
        id
    }

    pub fn add_method(&mut self, class_idx: u16, name: &[u8]) -> u32 {
        let name_idx = self.add_string(name);
        let id = self.method_ids.len() as u32;
        self.method_ids.push((class_idx, 0, name_idx));
        id
    }

    pub fn add_class(&mut self, spec: ClassSpec) {
        self.classes.push(spec);
    }

    /// Serializes a genuine Android DEX binary image with Adler-32 checksum.
    pub fn build_binary(&self) -> Vec<u8> {
        let mut out: Vec<u8> = alloc::vec![0u8; 0x70];

        // 1. string_ids table
        let string_ids_off = out.len() as u32;
        out.resize(out.len() + self.strings.len() * 4, 0);

        // 2. type_ids table
        let type_ids_off = out.len() as u32;
        for &sid in &self.type_ids {
            out.extend_from_slice(&sid.to_le_bytes());
        }

        // 3. field_ids table
        let field_ids_off = out.len() as u32;
        for &(ci, ti, ni) in &self.field_ids {
            out.extend_from_slice(&ci.to_le_bytes());
            out.extend_from_slice(&ti.to_le_bytes());
            out.extend_from_slice(&ni.to_le_bytes());
        }

        // 4. method_ids table
        let method_ids_off = out.len() as u32;
        for &(ci, pi, ni) in &self.method_ids {
            out.extend_from_slice(&ci.to_le_bytes());
            out.extend_from_slice(&pi.to_le_bytes());
            out.extend_from_slice(&ni.to_le_bytes());
        }

        // 5. class_defs table
        let class_defs_off = out.len() as u32;
        out.resize(out.len() + self.classes.len() * 32, 0);

        // 6. string_data items
        for (i, s) in self.strings.iter().enumerate() {
            let off = out.len() as u32;
            let p = string_ids_off as usize + i * 4;
            out[p..p + 4].copy_from_slice(&off.to_le_bytes());
            write_uleb128(&mut out, s.len() as u32);
            out.extend_from_slice(s);
            out.push(0);
        }

        // 7. code_items + class_data_items
        for (c_i, cls) in self.classes.iter().enumerate() {
            let mut dm_offs = Vec::with_capacity(cls.direct_methods.len());
            for m in &cls.direct_methods {
                dm_offs.push(emit_code_item(&mut out, m));
            }
            let mut vm_offs = Vec::with_capacity(cls.virtual_methods.len());
            for m in &cls.virtual_methods {
                vm_offs.push(emit_code_item(&mut out, m));
            }

            let class_data_off = out.len() as u32;
            write_uleb128(&mut out, cls.num_static_fields as u32);
            write_uleb128(&mut out, cls.num_instance_fields as u32);
            write_uleb128(&mut out, cls.direct_methods.len() as u32);
            write_uleb128(&mut out, cls.virtual_methods.len() as u32);

            for _ in 0..cls.num_static_fields {
                write_uleb128(&mut out, 1);
                write_uleb128(&mut out, 0);
            }
            for _ in 0..cls.num_instance_fields {
                write_uleb128(&mut out, 1);
                write_uleb128(&mut out, 0);
            }

            // Encode method indices (note: in standard DEX they are delta-encoded sorted;
            // we encode delta directly assuming caller added methods in ascending order,
            // OR sort copies by method_idx!)
            let mut dms: Vec<(u32, u32, u32)> = cls
                .direct_methods
                .iter()
                .zip(dm_offs.iter())
                .map(|(m, &off)| (m.method_idx, m.access_flags, off))
                .collect();
            dms.sort_by_key(|x| x.0);
            let mut prev = 0u32;
            for (mid, af, off) in dms {
                write_uleb128(&mut out, mid - prev);
                write_uleb128(&mut out, af);
                write_uleb128(&mut out, off);
                prev = mid;
            }

            let mut vms: Vec<(u32, u32, u32)> = cls
                .virtual_methods
                .iter()
                .zip(vm_offs.iter())
                .map(|(m, &off)| (m.method_idx, m.access_flags, off))
                .collect();
            vms.sort_by_key(|x| x.0);
            prev = 0;
            for (mid, af, off) in vms {
                write_uleb128(&mut out, mid - prev);
                write_uleb128(&mut out, af);
                write_uleb128(&mut out, off);
                prev = mid;
            }

            let cp = class_defs_off as usize + c_i * 32;
            out[cp..cp + 4].copy_from_slice(&cls.class_idx.to_le_bytes());
            out[cp + 4..cp + 8].copy_from_slice(&1u32.to_le_bytes());
            out[cp + 8..cp + 12].copy_from_slice(&cls.superclass_idx.to_le_bytes());
            out[cp + 12..cp + 16].copy_from_slice(&0u32.to_le_bytes());
            out[cp + 16..cp + 20].copy_from_slice(&NO_INDEX.to_le_bytes());
            out[cp + 20..cp + 24].copy_from_slice(&0u32.to_le_bytes());
            out[cp + 24..cp + 28].copy_from_slice(&class_data_off.to_le_bytes());
            out[cp + 28..cp + 32].copy_from_slice(&0u32.to_le_bytes());
        }

        // Write DEX header
        let file_size = out.len() as u32;
        out[0..8].copy_from_slice(&DEX_MAGIC);
        out[32..36].copy_from_slice(&file_size.to_le_bytes());
        out[36..40].copy_from_slice(&0x70u32.to_le_bytes());
        out[40..44].copy_from_slice(&ENDIAN_CONSTANT.to_le_bytes());
        out[56..60].copy_from_slice(&(self.strings.len() as u32).to_le_bytes());
        out[60..64].copy_from_slice(&string_ids_off.to_le_bytes());
        out[64..68].copy_from_slice(&(self.type_ids.len() as u32).to_le_bytes());
        out[68..72].copy_from_slice(&type_ids_off.to_le_bytes());
        out[80..84].copy_from_slice(&(self.field_ids.len() as u32).to_le_bytes());
        out[84..88].copy_from_slice(&field_ids_off.to_le_bytes());
        out[88..92].copy_from_slice(&(self.method_ids.len() as u32).to_le_bytes());
        out[92..96].copy_from_slice(&method_ids_off.to_le_bytes());
        out[96..100].copy_from_slice(&(self.classes.len() as u32).to_le_bytes());
        out[100..104].copy_from_slice(&class_defs_off.to_le_bytes());

        // Compute Adler-32 checksum over bytes[12..]
        let mut adler = Adler32::new();
        adler.write_slice(&out[12..]);
        let csum = adler.checksum();
        out[8..12].copy_from_slice(&csum.to_le_bytes());
        out
    }
}

fn emit_code_item(out: &mut Vec<u8>, m: &MethodCodeSpec) -> u32 {
    while (out.len() & 3) != 0 {
        out.push(0);
    }
    let off = out.len() as u32;
    out.extend_from_slice(&m.registers_size.to_le_bytes());
    out.extend_from_slice(&m.ins_size.to_le_bytes());
    out.extend_from_slice(&m.outs_size.to_le_bytes());
    out.extend_from_slice(&(m.tries.len() as u16).to_le_bytes());
    out.extend_from_slice(&0u32.to_le_bytes()); // debug_info_off
    out.extend_from_slice(&(m.insns.len() as u32).to_le_bytes());
    for &u in &m.insns {
        out.extend_from_slice(&u.to_le_bytes());
    }
    if !m.tries.is_empty() {
        if (m.insns.len() & 1) != 0 {
            out.extend_from_slice(&0u16.to_le_bytes());
        }
        let mut handler_bytes = Vec::new();
        write_uleb128(&mut handler_bytes, m.tries.len() as u32);
        let mut rel_offs = Vec::with_capacity(m.tries.len());
        for t in &m.tries {
            rel_offs.push(handler_bytes.len() as u16);
            let cnt = t.catches.len() as i32;
            let signed_cnt = if t.catch_all.is_some() { -cnt } else { cnt };
            write_sleb128(&mut handler_bytes, signed_cnt);
            for &(type_idx, addr) in &t.catches {
                write_uleb128(&mut handler_bytes, type_idx);
                write_uleb128(&mut handler_bytes, addr);
            }
            if let Some(ca) = t.catch_all {
                write_uleb128(&mut handler_bytes, ca);
            }
        }
        for (i, t) in m.tries.iter().enumerate() {
            out.extend_from_slice(&t.start_addr.to_le_bytes());
            out.extend_from_slice(&t.insn_count.to_le_bytes());
            out.extend_from_slice(&rel_offs[i].to_le_bytes());
        }
        out.extend_from_slice(&handler_bytes);
    }
    off
}

// ---------- Dalvik Instruction Encoding Helpers ----------
#[inline] pub fn insn_10x(op: u8) -> u16 { op as u16 }
#[inline] pub fn insn_11n(op: u8, va: u8, b: i8) -> u16 {
    (op as u16) | (((va as u16) & 0xF) << 8) | (((b as u16) & 0xF) << 12)
}
#[inline] pub fn insn_11x(op: u8, vaa: u8) -> u16 {
    (op as u16) | ((vaa as u16) << 8)
}
#[inline] pub fn insn_10t(op: u8, aa: i8) -> u16 {
    (op as u16) | (((aa as u8) as u16) << 8)
}
#[inline] pub fn insn_12x(op: u8, va: u8, vb: u8) -> u16 {
    (op as u16) | (((va as u16) & 0xF) << 8) | (((vb as u16) & 0xF) << 12)
}
#[inline] pub fn emit_21s(code: &mut Vec<u16>, op: u8, vaa: u8, bbbb: i16) {
    code.push((op as u16) | ((vaa as u16) << 8));
    code.push(bbbb as u16);
}
#[inline] pub fn emit_21c(code: &mut Vec<u16>, op: u8, vaa: u8, idx: u16) {
    code.push((op as u16) | ((vaa as u16) << 8));
    code.push(idx);
}
#[inline] pub fn emit_21t(code: &mut Vec<u16>, op: u8, vaa: u8, off: i16) {
    code.push((op as u16) | ((vaa as u16) << 8));
    code.push(off as u16);
}
#[inline] pub fn emit_22t(code: &mut Vec<u16>, op: u8, va: u8, vb: u8, off: i16) {
    code.push(insn_12x(op, va, vb));
    code.push(off as u16);
}
#[inline] pub fn emit_22c(code: &mut Vec<u16>, op: u8, va: u8, vb: u8, idx: u16) {
    code.push(insn_12x(op, va, vb));
    code.push(idx);
}
#[inline] pub fn emit_22s(code: &mut Vec<u16>, op: u8, va: u8, vb: u8, lit: i16) {
    code.push(insn_12x(op, va, vb));
    code.push(lit as u16);
}
#[inline] pub fn emit_22b(code: &mut Vec<u16>, op: u8, vaa: u8, vbb: u8, lit: i8) {
    code.push((op as u16) | ((vaa as u16) << 8));
    code.push((vbb as u16) | (((lit as u8) as u16) << 8));
}
#[inline] pub fn emit_22x(code: &mut Vec<u16>, op: u8, vaa: u8, vbbbb: u16) {
    code.push((op as u16) | ((vaa as u16) << 8));
    code.push(vbbbb);
}
#[inline] pub fn emit_23x(code: &mut Vec<u16>, op: u8, vaa: u8, vbb: u8, vcc: u8) {
    code.push((op as u16) | ((vaa as u16) << 8));
    code.push((vbb as u16) | ((vcc as u16) << 8));
}
#[inline] pub fn emit_31i(code: &mut Vec<u16>, op: u8, vaa: u8, val: i32) {
    code.push((op as u16) | ((vaa as u16) << 8));
    let u = val as u32;
    code.push((u & 0xFFFF) as u16);
    code.push((u >> 16) as u16);
}
#[inline] pub fn emit_31t(code: &mut Vec<u16>, op: u8, vaa: u8, off: i32) {
    emit_31i(code, op, vaa, off);
}
#[inline] pub fn emit_51l(code: &mut Vec<u16>, op: u8, vaa: u8, val: i64) {
    code.push((op as u16) | ((vaa as u16) << 8));
    let u = val as u64;
    code.push((u & 0xFFFF) as u16);
    code.push(((u >> 16) & 0xFFFF) as u16);
    code.push(((u >> 32) & 0xFFFF) as u16);
    code.push(((u >> 48) & 0xFFFF) as u16);
}
#[inline] pub fn emit_35c(code: &mut Vec<u16>, op: u8, idx: u16, regs: &[u8]) {
    let a = regs.len() as u16;
    let g = if regs.len() > 4 { regs[4] as u16 } else { 0 };
    code.push((op as u16) | ((g & 0xF) << 8) | ((a & 0xF) << 12));
    code.push(idx);
    let c = if regs.len() > 0 { regs[0] as u16 } else { 0 };
    let d = if regs.len() > 1 { regs[1] as u16 } else { 0 };
    let e = if regs.len() > 2 { regs[2] as u16 } else { 0 };
    let f = if regs.len() > 3 { regs[3] as u16 } else { 0 };
    code.push((c & 0xF) | ((d & 0xF) << 4) | ((e & 0xF) << 8) | ((f & 0xF) << 12));
}
#[inline] pub fn emit_3rc(code: &mut Vec<u16>, op: u8, idx: u16, count: u8, first_reg: u16) {
    code.push((op as u16) | ((count as u16) << 8));
    code.push(idx);
    code.push(first_reg);
}
