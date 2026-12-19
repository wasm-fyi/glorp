//! Full Wasm 3.0 binary module & section decoder.
//!
//! Decodes all core + Wasm 3.0 sections including:
//!   - `rec` groups (`0x4E`), `sub`/`sub final` (`0x50`/`0x4F`), `struct`/`array`/`func`
//!   - Typed function & GC references (`0x63`/`0x64` + full abstract heap-type lattice)
//!   - `tag` section (`id=13`), `datacount` section (`id=12`)
//!   - `memory64` (`0x04`/`0x05`) and `multi-memory` indices
//!   - Table initializer expressions (`0x40 0x00`) and extended constant expressions

use crate::types::*;
use std::collections::BTreeSet;

pub struct ByteReader<'a> {
    data: &'a [u8],
    pos: usize,
}

impl<'a> ByteReader<'a> {
    pub fn new(data: &'a [u8]) -> Self {
        Self { data, pos: 0 }
    }

    pub fn pos(&self) -> usize {
        self.pos
    }

    pub fn is_eof(&self) -> bool {
        self.pos >= self.data.len()
    }

    pub fn peek_u8(&self) -> Result<u8, ValidationError> {
        self.data
            .get(self.pos)
            .copied()
            .ok_or(ValidationError::UnexpectedEof)
    }

    pub fn read_u8(&mut self) -> Result<u8, ValidationError> {
        let b = self.peek_u8()?;
        self.pos += 1;
        Ok(b)
    }

    pub fn read_bytes(&mut self, n: usize) -> Result<&'a [u8], ValidationError> {
        let end = self
            .pos
            .checked_add(n)
            .ok_or(ValidationError::UnexpectedEof)?;
        if end > self.data.len() {
            return Err(ValidationError::UnexpectedEof);
        }
        let s = &self.data[self.pos..end];
        self.pos = end;
        Ok(s)
    }

    pub fn read_u32(&mut self) -> Result<u32, ValidationError> {
        let mut result: u32 = 0;
        let mut shift: u32 = 0;
        for _ in 0..5 {
            let b = self.read_u8()?;
            let low = (b & 0x7F) as u32;
            if shift == 28 && (b & 0xF0) != 0 {
                return Err(ValidationError::InvalidLeb128);
            }
            result |= low << shift;
            if (b & 0x80) == 0 {
                return Ok(result);
            }
            shift += 7;
        }
        Err(ValidationError::InvalidLeb128)
    }

    pub fn read_u64(&mut self) -> Result<u64, ValidationError> {
        let mut result: u64 = 0;
        let mut shift: u32 = 0;
        for _ in 0..10 {
            let b = self.read_u8()?;
            let low = (b & 0x7F) as u64;
            if shift == 63 && (b & 0xFE) != 0 {
                return Err(ValidationError::InvalidLeb128);
            }
            result |= low << shift;
            if (b & 0x80) == 0 {
                return Ok(result);
            }
            shift += 7;
        }
        Err(ValidationError::InvalidLeb128)
    }

    pub fn read_i32(&mut self) -> Result<i32, ValidationError> {
        let mut result: i32 = 0;
        let mut shift: u32 = 0;
        for _ in 0..5 {
            let b = self.read_u8()?;
            let low = (b & 0x7F) as i32;
            if shift == 28 {
                let sign_bit = (b & 0x08) != 0;
                let upper = b & 0xF0;
                if (!sign_bit && upper != 0) || (sign_bit && upper != 0x70) {
                    return Err(ValidationError::InvalidLeb128);
                }
            }
            result |= low << shift;
            shift += 7;
            if (b & 0x80) == 0 {
                if shift < 32 && (b & 0x40) != 0 {
                    result |= !0i32 << shift;
                }
                return Ok(result);
            }
        }
        Err(ValidationError::InvalidLeb128)
    }

    pub fn read_i64(&mut self) -> Result<i64, ValidationError> {
        let mut result: i64 = 0;
        let mut shift: u32 = 0;
        for _ in 0..10 {
            let b = self.read_u8()?;
            let low = (b & 0x7F) as i64;
            if shift == 63 {
                let sign_bit = (b & 0x01) != 0;
                let upper = b & 0xFE;
                if (!sign_bit && upper != 0) || (sign_bit && upper != 0x7E) {
                    return Err(ValidationError::InvalidLeb128);
                }
            }
            result |= low << shift;
            shift += 7;
            if (b & 0x80) == 0 {
                if shift < 64 && (b & 0x40) != 0 {
                    result |= !0i64 << shift;
                }
                return Ok(result);
            }
        }
        Err(ValidationError::InvalidLeb128)
    }

    pub fn read_s33(&mut self) -> Result<i64, ValidationError> {
        let mut result: i64 = 0;
        let mut shift: u32 = 0;
        for _ in 0..5 {
            let b = self.read_u8()?;
            let low = (b & 0x7F) as i64;
            if shift == 28 {
                let sign_bit = (b & 0x10) != 0;
                let upper = b & 0xE0;
                if (!sign_bit && upper != 0) || (sign_bit && upper != 0x60) {
                    return Err(ValidationError::InvalidLeb128);
                }
            }
            result |= low << shift;
            shift += 7;
            if (b & 0x80) == 0 {
                if shift < 64 && (b & 0x40) != 0 {
                    result |= !0i64 << shift;
                }
                return Ok(result);
            }
        }
        Err(ValidationError::InvalidLeb128)
    }

    pub fn read_name(&mut self) -> Result<&'a str, ValidationError> {
        let len = self.read_u32()? as usize;
        let bytes = self.read_bytes(len)?;
        core::str::from_utf8(bytes).map_err(|_| ValidationError::InvalidUtf8)
    }

    pub fn read_heap_type(&mut self) -> Result<HeapType, ValidationError> {
        let v = self.read_s33()?;
        if v >= 0 {
            if v > (u32::MAX as i64) {
                return Err(ValidationError::InvalidTypeEncoding);
            }
            return Ok(HeapType::Concrete(v as u32));
        }
        let byte = (v & 0x7F) as u8;
        match byte {
            0x70 => Ok(HeapType::Abstract(AbstractHeapType::Func)),
            0x6F => Ok(HeapType::Abstract(AbstractHeapType::Extern)),
            0x6E => Ok(HeapType::Abstract(AbstractHeapType::Any)),
            0x6D => Ok(HeapType::Abstract(AbstractHeapType::Eq)),
            0x6C => Ok(HeapType::Abstract(AbstractHeapType::I31)),
            0x6B => Ok(HeapType::Abstract(AbstractHeapType::Struct)),
            0x6A => Ok(HeapType::Abstract(AbstractHeapType::Array)),
            0x69 => Ok(HeapType::Abstract(AbstractHeapType::Exn)),
            0x71 => Ok(HeapType::Abstract(AbstractHeapType::None)),
            0x72 => Ok(HeapType::Abstract(AbstractHeapType::NoExtern)),
            0x73 => Ok(HeapType::Abstract(AbstractHeapType::NoFunc)),
            0x74 => Ok(HeapType::Abstract(AbstractHeapType::NoExn)),
            _ => Err(ValidationError::InvalidTypeEncoding),
        }
    }

    pub fn read_ref_type(&mut self) -> Result<RefType, ValidationError> {
        let b = self.read_u8()?;
        self.finish_ref_type(b)
    }

    fn finish_ref_type(&mut self, first: u8) -> Result<RefType, ValidationError> {
        match first {
            0x63 => Ok(RefType::nullable(self.read_heap_type()?)),
            0x64 => Ok(RefType::non_null(self.read_heap_type()?)),
            0x70 => Ok(RefType::FUNCREF),
            0x6F => Ok(RefType::EXTERNREF),
            0x6E => Ok(RefType::ANYREF),
            0x6D => Ok(RefType::EQREF),
            0x6C => Ok(RefType::I31REF),
            0x6B => Ok(RefType::STRUCTREF),
            0x6A => Ok(RefType::ARRAYREF),
            0x69 => Ok(RefType::EXNREF),
            0x71 => Ok(RefType::nullable(HeapType::Abstract(AbstractHeapType::None))),
            0x72 => Ok(RefType::nullable(HeapType::Abstract(
                AbstractHeapType::NoExtern,
            ))),
            0x73 => Ok(RefType::nullable(HeapType::Abstract(
                AbstractHeapType::NoFunc,
            ))),
            0x74 => Ok(RefType::nullable(HeapType::Abstract(
                AbstractHeapType::NoExn,
            ))),
            _ => Err(ValidationError::InvalidTypeEncoding),
        }
    }

    pub fn read_val_type(&mut self) -> Result<ValType, ValidationError> {
        let b = self.read_u8()?;
        match b {
            0x7F => Ok(ValType::I32),
            0x7E => Ok(ValType::I64),
            0x7D => Ok(ValType::F32),
            0x7C => Ok(ValType::F64),
            0x7B => Ok(ValType::V128),
            other => Ok(ValType::Ref(self.finish_ref_type(other)?)),
        }
    }

    pub fn read_storage_type(&mut self) -> Result<StorageType, ValidationError> {
        let b = self.peek_u8()?;
        match b {
            0x78 => {
                self.pos += 1;
                Ok(StorageType::I8)
            }
            0x77 => {
                self.pos += 1;
                Ok(StorageType::I16)
            }
            _ => Ok(StorageType::Val(self.read_val_type()?)),
        }
    }

    pub fn read_field_type(&mut self) -> Result<FieldType, ValidationError> {
        let storage = self.read_storage_type()?;
        let mut_b = self.read_u8()?;
        let mutable = match mut_b {
            0x00 => false,
            0x01 => true,
            _ => return Err(ValidationError::InvalidTypeEncoding),
        };
        Ok(FieldType { storage, mutable })
    }

    pub fn read_block_type(&mut self) -> Result<BlockType, ValidationError> {
        let b = self.peek_u8()?;
        match b {
            0x40 => {
                self.pos += 1;
                Ok(BlockType::Empty)
            }
            0x7F | 0x7E | 0x7D | 0x7C | 0x7B | 0x70 | 0x6F | 0x6E | 0x6D | 0x6C | 0x6B | 0x6A
            | 0x69 | 0x71 | 0x72 | 0x73 | 0x74 | 0x63 | 0x64 => {
                Ok(BlockType::Val(self.read_val_type()?))
            }
            _ => {
                let idx = self.read_s33()?;
                if idx < 0 || idx > (u32::MAX as i64) {
                    return Err(ValidationError::InvalidTypeEncoding);
                }
                Ok(BlockType::FuncType(idx as u32))
            }
        }
    }

    pub fn read_mem_arg(&mut self, memory_is_64: impl Fn(u32) -> Result<bool, ValidationError>) -> Result<MemArg, ValidationError> {
        let raw_align = self.read_u32()?;
        let (align, memory_idx) = if (raw_align & 0x40) != 0 {
            let align = raw_align & 0x3F;
            let mem = self.read_u32()?;
            (align, mem)
        } else {
            if raw_align >= 64 {
                return Err(ValidationError::InvalidAlignment);
            }
            (raw_align, 0)
        };
        let is64 = memory_is_64(memory_idx)?;
        let offset = if is64 {
            self.read_u64()?
        } else {
            self.read_u32()? as u64
        };
        Ok(MemArg {
            align,
            memory_idx,
            offset,
        })
    }

    pub fn read_memory_type(&mut self) -> Result<MemoryType, ValidationError> {
        let flags = self.read_u8()?;
        let (memory64, has_max) = match flags {
            0x00 => (false, false),
            0x01 => (false, true),
            0x04 => (true, false),
            0x05 => (true, true),
            _ => return Err(ValidationError::InvalidMemoryLimits),
        };
        let (min, max) = if memory64 {
            let min = self.read_u64()?;
            let max = if has_max { Some(self.read_u64()?) } else { None };
            (min, max)
        } else {
            let min = self.read_u32()? as u64;
            let max = if has_max {
                Some(self.read_u32()? as u64)
            } else {
                None
            };
            (min, max)
        };
        let limit_cap = if memory64 { 1u64 << 48 } else { 65536u64 };
        if min > limit_cap {
            return Err(ValidationError::InvalidMemoryLimits);
        }
        if let Some(mx) = max {
            if mx > limit_cap || min > mx {
                return Err(ValidationError::InvalidMemoryLimits);
            }
        }
        Ok(MemoryType { memory64, min, max })
    }

    pub fn read_table_type(&mut self) -> Result<TableType, ValidationError> {
        let elem_type = self.read_ref_type()?;
        let flags = self.read_u8()?;
        let (table64, has_max) = match flags {
            0x00 => (false, false),
            0x01 => (false, true),
            0x04 => (true, false),
            0x05 => (true, true),
            _ => return Err(ValidationError::InvalidMemoryLimits),
        };
        let (min, max) = if table64 {
            let min = self.read_u64()?;
            let max = if has_max { Some(self.read_u64()?) } else { None };
            (min, max)
        } else {
            let min = self.read_u32()? as u64;
            let max = if has_max {
                Some(self.read_u32()? as u64)
            } else {
                None
            };
            (min, max)
        };
        if let Some(mx) = max {
            if min > mx {
                return Err(ValidationError::InvalidMemoryLimits);
            }
        }
        Ok(TableType {
            elem_type,
            table64,
            min,
            max,
        })
    }

    pub fn read_global_type(&mut self) -> Result<GlobalType, ValidationError> {
        let val_type = self.read_val_type()?;
        let m = self.read_u8()?;
        let mutable = match m {
            0x00 => false,
            0x01 => true,
            _ => return Err(ValidationError::InvalidTypeEncoding),
        };
        Ok(GlobalType { val_type, mutable })
    }

    pub fn read_tag_type(&mut self) -> Result<TagType, ValidationError> {
        let attr = self.read_u8()?;
        if attr != 0x00 {
            return Err(ValidationError::InvalidTypeEncoding);
        }
        let func_type_idx = self.read_u32()?;
        Ok(TagType { func_type_idx })
    }

    /// Capture a constant expression slice up to and including its terminating `0x0B` (`end`).
    pub fn skip_const_expr(&mut self) -> Result<&'a [u8], ValidationError> {
        let start = self.pos;
        loop {
            let op = self.read_u8()?;
            match op {
                0x0B => return Ok(&self.data[start..self.pos]),
                0x23 => {
                    let _ = self.read_u32()?; // global.get
                }
                0x41 => {
                    let _ = self.read_i32()?; // i32.const
                }
                0x42 => {
                    let _ = self.read_i64()?; // i64.const
                }
                0x43 => {
                    let _ = self.read_bytes(4)?; // f32.const
                }
                0x44 => {
                    let _ = self.read_bytes(8)?; // f64.const
                }
                0x6A | 0x6B | 0x6C | 0x7C | 0x7D | 0x7E => {
                    // Extended const arithmetic: i32/i64 add/sub/mul
                }
                0xD0 => {
                    let _ = self.read_heap_type()?; // ref.null
                }
                0xD2 => {
                    let _ = self.read_u32()?; // ref.func
                }
                0xFB => {
                    let sub = self.read_u32()?;
                    match sub {
                        0 | 1 | 6 | 7 => {
                            let _ = self.read_u32()?; // struct.new[_default], array.new[_default]
                        }
                        8 => {
                            let _ = self.read_u32()?; // type idx
                            let _ = self.read_u32()?; // len (array.new_fixed)
                        }
                        26 | 27 | 28 => {
                            // any.convert_extern, extern.convert_any, ref.i31
                        }
                        _ => return Err(ValidationError::InvalidConstExpr),
                    }
                }
                0xFD => {
                    let sub = self.read_u32()?;
                    if sub == 12 {
                        let _ = self.read_bytes(16)?; // v128.const
                    } else {
                        return Err(ValidationError::InvalidConstExpr);
                    }
                }
                _ => return Err(ValidationError::InvalidConstExpr),
            }
        }
    }
}

fn read_composite_type(r: &mut ByteReader<'_>, tag: u8) -> Result<CompositeType, ValidationError> {
    match tag {
        0x60 => {
            let p_cnt = r.read_u32()? as usize;
            let mut params = Vec::with_capacity(p_cnt.min(64));
            for _ in 0..p_cnt {
                params.push(r.read_val_type()?);
            }
            let r_cnt = r.read_u32()? as usize;
            let mut results = Vec::with_capacity(r_cnt.min(64));
            for _ in 0..r_cnt {
                results.push(r.read_val_type()?);
            }
            Ok(CompositeType::Func(FuncType { params, results }))
        }
        0x5F => {
            let f_cnt = r.read_u32()? as usize;
            let mut fields = Vec::with_capacity(f_cnt.min(64));
            for _ in 0..f_cnt {
                fields.push(r.read_field_type()?);
            }
            Ok(CompositeType::Struct(fields))
        }
        0x5E => {
            let field = r.read_field_type()?;
            Ok(CompositeType::Array(field))
        }
        _ => Err(ValidationError::InvalidTypeEncoding),
    }
}

fn read_sub_type(r: &mut ByteReader<'_>) -> Result<SubType, ValidationError> {
    let b = r.read_u8()?;
    match b {
        0x50 | 0x4F => {
            let is_final = b == 0x4F;
            let sup_cnt = r.read_u32()?;
            if sup_cnt > 1 {
                return Err(ValidationError::InvalidSupertype);
            }
            let supertype = if sup_cnt == 1 {
                Some(r.read_u32()?)
            } else {
                None
            };
            let comp_tag = r.read_u8()?;
            let composite = read_composite_type(r, comp_tag)?;
            Ok(SubType {
                is_final,
                supertype,
                composite,
            })
        }
        0x60 | 0x5F | 0x5E => {
            let composite = read_composite_type(r, b)?;
            Ok(SubType {
                is_final: true,
                supertype: None,
                composite,
            })
        }
        _ => Err(ValidationError::InvalidTypeEncoding),
    }
}

fn section_order_rank(id: u8) -> Option<u8> {
    match id {
        1 => Some(1),   // Type
        2 => Some(2),   // Import
        3 => Some(3),   // Function
        4 => Some(4),   // Table
        5 => Some(5),   // Memory
        13 => Some(6),  // Tag (between Memory and Global)
        6 => Some(7),   // Global
        7 => Some(8),   // Export
        8 => Some(9),   // Start
        9 => Some(10),  // Element
        12 => Some(11), // DataCount (between Element and Code)
        10 => Some(12), // Code
        11 => Some(13), // Data
        _ => None,
    }
}

/// Decode a complete Wasm 3.0 binary module into structured sections.
pub fn decode_module<'a>(bytes: &'a [u8]) -> Result<DecodedModule<'a>, ValidationError> {
    let mut r = ByteReader::new(bytes);
    let header = r.read_bytes(8)?;
    if header != [0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00] {
        return Err(ValidationError::BadMagicOrVersion);
    }

    let mut module = DecodedModule {
        rec_groups: Vec::new(),
        types: Vec::new(),
        func_type_indices: Vec::new(),
        imported_funcs: 0,
        imported_tables: 0,
        imported_memories: 0,
        imported_globals: 0,
        imported_tags: 0,
        tables: Vec::new(),
        memories: Vec::new(),
        tags: Vec::new(),
        globals: Vec::new(),
        exports: Vec::new(),
        start_func: None,
        elements: Vec::new(),
        data_count: None,
        bodies: Vec::new(),
        datas: Vec::new(),
        section_count: 0,
    };

    let mut last_rank: u8 = 0;

    while !r.is_eof() {
        let sec_id = r.read_u8()?;
        let sec_len = r.read_u32()? as usize;
        let payload = r.read_bytes(sec_len)?;
        module.section_count += 1;

        if sec_id == 0 {
            // Custom section: validate name is valid UTF-8
            let mut cr = ByteReader::new(payload);
            let _ = cr.read_name()?;
            continue;
        }

        let rank = section_order_rank(sec_id).ok_or(ValidationError::SectionOutOfOrder)?;
        if rank <= last_rank {
            return Err(ValidationError::SectionOutOfOrder);
        }
        last_rank = rank;

        let mut sr = ByteReader::new(payload);
        match sec_id {
            1 => {
                // Type section (with Wasm 3.0 `0x4E` rec groups)
                let cnt = sr.read_u32()? as usize;
                for _ in 0..cnt {
                    let start_idx = module.types.len() as u32;
                    let b = sr.peek_u8()?;
                    if b == 0x4E {
                        sr.pos += 1;
                        let rec_cnt = sr.read_u32()? as usize;
                        let mut group_types = Vec::with_capacity(rec_cnt.min(64));
                        for _ in 0..rec_cnt {
                            let st = read_sub_type(&mut sr)?;
                            module.types.push(st.clone());
                            group_types.push(st);
                        }
                        module.rec_groups.push(RecGroup {
                            start_idx,
                            types: group_types,
                        });
                    } else {
                        let st = read_sub_type(&mut sr)?;
                        module.types.push(st.clone());
                        module.rec_groups.push(RecGroup {
                            start_idx,
                            types: vec![st],
                        });
                    }
                }
            }
            2 => {
                // Import section
                let cnt = sr.read_u32()? as usize;
                for _ in 0..cnt {
                    let _mod_name = sr.read_name()?;
                    let _field_name = sr.read_name()?;
                    let kind = sr.read_u8()?;
                    match kind {
                        0x00 => {
                            let tidx = sr.read_u32()?;
                            module.func_type_indices.push(tidx);
                            module.imported_funcs += 1;
                        }
                        0x01 => {
                            let ty = sr.read_table_type()?;
                            module.tables.push(TableDef {
                                ty,
                                init_bytes: None,
                            });
                            module.imported_tables += 1;
                        }
                        0x02 => {
                            let ty = sr.read_memory_type()?;
                            module.memories.push(ty);
                            module.imported_memories += 1;
                        }
                        0x03 => {
                            let ty = sr.read_global_type()?;
                            module.globals.push(GlobalDef {
                                ty,
                                init_bytes: &[],
                            });
                            module.imported_globals += 1;
                        }
                        0x04 => {
                            let ty = sr.read_tag_type()?;
                            module.tags.push(ty);
                            module.imported_tags += 1;
                        }
                        _ => return Err(ValidationError::InvalidTypeEncoding),
                    }
                }
            }
            3 => {
                // Function section
                let cnt = sr.read_u32()? as usize;
                for _ in 0..cnt {
                    module.func_type_indices.push(sr.read_u32()?);
                }
            }
            4 => {
                // Table section (supports 0x40 0x00 initializer expressions!)
                let cnt = sr.read_u32()? as usize;
                for _ in 0..cnt {
                    let b = sr.peek_u8()?;
                    if b == 0x40 {
                        sr.pos += 1;
                        let z = sr.read_u8()?;
                        if z != 0x00 {
                            return Err(ValidationError::InvalidTypeEncoding);
                        }
                        let ty = sr.read_table_type()?;
                        let init = sr.skip_const_expr()?;
                        module.tables.push(TableDef {
                            ty,
                            init_bytes: Some(init),
                        });
                    } else {
                        let ty = sr.read_table_type()?;
                        if !ty.elem_type.nullable {
                            return Err(ValidationError::TypeMismatch);
                        }
                        module.tables.push(TableDef {
                            ty,
                            init_bytes: None,
                        });
                    }
                }
            }
            5 => {
                // Memory section (multi-memory + memory64)
                let cnt = sr.read_u32()? as usize;
                for _ in 0..cnt {
                    module.memories.push(sr.read_memory_type()?);
                }
            }
            13 => {
                // Tag section (Wasm 3.0 exceptions)
                let cnt = sr.read_u32()? as usize;
                for _ in 0..cnt {
                    module.tags.push(sr.read_tag_type()?);
                }
            }
            6 => {
                // Global section
                let cnt = sr.read_u32()? as usize;
                for _ in 0..cnt {
                    let ty = sr.read_global_type()?;
                    let init_bytes = sr.skip_const_expr()?;
                    module.globals.push(GlobalDef { ty, init_bytes });
                }
            }
            7 => {
                // Export section (check duplicate names)
                let cnt = sr.read_u32()? as usize;
                let mut seen = BTreeSet::new();
                for _ in 0..cnt {
                    let name = sr.read_name()?;
                    if !seen.insert(name) {
                        return Err(ValidationError::DuplicateExport);
                    }
                    let kind = sr.read_u8()?;
                    let index = sr.read_u32()?;
                    module.exports.push(ExportDef { _name: name, kind, index });
                }
            }
            8 => {
                // Start section
                module.start_func = Some(sr.read_u32()?);
            }
            9 => {
                // Element section
                let cnt = sr.read_u32()? as usize;
                for _ in 0..cnt {
                    let flags = sr.read_u32()?;
                    if flags > 7 {
                        return Err(ValidationError::InvalidTypeEncoding);
                    }
                    let is_passive_or_decl = (flags & 1) != 0;
                    let has_explicit_table = (flags & 2) != 0 && !is_passive_or_decl;
                    let uses_exprs = (flags & 4) != 0;

                    let table_idx = if has_explicit_table {
                        sr.read_u32()?
                    } else {
                        0
                    };
                    let offset_bytes = if !is_passive_or_decl {
                        Some(sr.skip_const_expr()?)
                    } else {
                        None
                    };
                    let elem_type = if (flags & 3) == 0 {
                        RefType::FUNCREF
                    } else if uses_exprs {
                        sr.read_ref_type()?
                    } else {
                        let elemkind = sr.read_u8()?;
                        if elemkind != 0x00 {
                            return Err(ValidationError::InvalidTypeEncoding);
                        }
                        RefType::FUNCREF
                    };

                    let item_cnt = sr.read_u32()? as usize;
                    let mut func_indices = Vec::new();
                    let mut init_exprs = Vec::new();
                    if uses_exprs {
                        for _ in 0..item_cnt {
                            init_exprs.push(sr.skip_const_expr()?);
                        }
                    } else {
                        for _ in 0..item_cnt {
                            func_indices.push(sr.read_u32()?);
                        }
                    }
                    module.elements.push(ElementDef {
                        _flags: flags,
                        table_idx,
                        offset_bytes,
                        elem_type,
                        func_indices,
                        init_exprs,
                    });
                }
            }
            12 => {
                // DataCount section
                module.data_count = Some(sr.read_u32()?);
            }
            10 => {
                // Code section
                let cnt = sr.read_u32()? as usize;
                for _ in 0..cnt {
                    let body_len = sr.read_u32()? as usize;
                    let body_slice = sr.read_bytes(body_len)?;
                    let mut br = ByteReader::new(body_slice);
                    let decl_cnt = br.read_u32()? as usize;
                    let mut locals = Vec::with_capacity(decl_cnt.min(32));
                    let mut total_locals: u64 = 0;
                    for _ in 0..decl_cnt {
                        let n = br.read_u32()?;
                        total_locals += n as u64;
                        if total_locals > 50_000 {
                            return Err(ValidationError::CountMismatch);
                        }
                        let ty = br.read_val_type()?;
                        locals.push((n, ty));
                    }
                    let expr_bytes = &body_slice[br.pos()..];
                    module.bodies.push(FuncBodyDef { locals, expr_bytes });
                }
            }
            11 => {
                // Data section (multi-memory active segments + passive segments)
                let cnt = sr.read_u32()? as usize;
                for _ in 0..cnt {
                    let flags = sr.read_u32()?;
                    let (passive, memory_idx, offset_bytes) = match flags {
                        0 => (false, 0, Some(sr.skip_const_expr()?)),
                        1 => (true, 0, None),
                        2 => {
                            let mem = sr.read_u32()?;
                            let off = sr.skip_const_expr()?;
                            (false, mem, Some(off))
                        }
                        _ => return Err(ValidationError::InvalidTypeEncoding),
                    };
                    let dlen = sr.read_u32()? as usize;
                    let data = sr.read_bytes(dlen)?;
                    module.datas.push(DataDef {
                        passive,
                        memory_idx,
                        offset_bytes,
                        _data: data,
                    });
                }
            }
            _ => return Err(ValidationError::SectionOutOfOrder),
        }

        if !sr.is_eof() {
            return Err(ValidationError::TrailingBytes);
        }
    }

    // Check function count matches code body count
    let defined_funcs = module.func_type_indices.len() - (module.imported_funcs as usize);
    if defined_funcs != module.bodies.len() {
        return Err(ValidationError::CountMismatch);
    }
    if let Some(dc) = module.data_count {
        if dc as usize != module.datas.len() {
            return Err(ValidationError::CountMismatch);
        }
    }

    Ok(module)
}
