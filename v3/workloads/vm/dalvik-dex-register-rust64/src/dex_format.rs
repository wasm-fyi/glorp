use alloc::vec::Vec;
use adler2::Adler32;

pub const DEX_MAGIC: [u8; 8] = *b"dex\n035\0";
pub const ENDIAN_CONSTANT: u32 = 0x1234_5678;
pub const NO_INDEX: u32 = 0xFFFF_FFFF;

#[derive(Clone, Copy)]
pub struct TryItem {
    pub start_addr: u32,
    pub insn_count: u16,
    pub handler_idx: usize,
}

#[derive(Clone, Copy)]
pub struct CatchTypeAddr {
    pub type_idx: u32,
    pub addr: u32,
}

#[derive(Clone)]
pub struct CatchHandler {
    pub handlers: Vec<CatchTypeAddr>,
    pub catch_all_addr: Option<u32>,
}

#[derive(Clone)]
pub struct CodeItem {
    pub registers_size: u16,
    pub ins_size: u16,
    pub outs_size: u16,
    pub insns: Vec<u16>,
    pub tries: Vec<TryItem>,
    pub handlers: Vec<CatchHandler>,
}

#[derive(Clone, Copy)]
pub struct MethodId {
    pub class_idx: u16,
    pub proto_idx: u16,
    pub name_idx: u32,
}

#[derive(Clone, Copy)]
pub struct FieldId {
    pub class_idx: u16,
    pub type_idx: u16,
    pub name_idx: u32,
}

#[derive(Clone)]
pub struct EncodedMethod {
    pub method_idx: u32,
    pub access_flags: u32,
    pub code: Option<CodeItem>,
}

#[derive(Clone)]
pub struct ClassDef {
    pub class_idx: u32,
    pub superclass_idx: u32,
    pub num_instance_fields: u16,
    pub num_static_fields: u16,
    pub direct_methods: Vec<EncodedMethod>,
    pub virtual_methods: Vec<EncodedMethod>,
    pub vtable: Vec<u32>, // resolved method_idx list for virtual dispatch
}

pub struct DexFile {
    pub checksum: u32,
    pub strings: Vec<Vec<u8>>,
    pub type_ids: Vec<u32>, // index into strings
    pub field_ids: Vec<FieldId>,
    pub method_ids: Vec<MethodId>,
    pub class_defs: Vec<ClassDef>,
    // Fast lookup: method_idx -> (class_def_idx, is_virtual, encoded_method_idx)
    pub method_map: Vec<Option<(usize, bool, usize)>>,
    // Fast lookup: type_idx -> class_def_idx
    pub type_to_class: Vec<Option<usize>>,
}

#[inline]
fn read_u16(b: &[u8], off: usize) -> Result<u16, ()> {
    if off + 2 > b.len() {
        return Err(());
    }
    Ok(u16::from_le_bytes([b[off], b[off + 1]]))
}

#[inline]
fn read_u32(b: &[u8], off: usize) -> Result<u32, ()> {
    if off + 4 > b.len() {
        return Err(());
    }
    Ok(u32::from_le_bytes([b[off], b[off + 1], b[off + 2], b[off + 3]]))
}

pub fn read_uleb128(b: &[u8], pos: &mut usize) -> Result<u32, ()> {
    let mut res = 0u32;
    let mut shift = 0u32;
    for _ in 0..5 {
        if *pos >= b.len() {
            return Err(());
        }
        let byte = b[*pos];
        *pos += 1;
        res |= ((byte & 0x7F) as u32) << shift;
        if (byte & 0x80) == 0 {
            return Ok(res);
        }
        shift += 7;
    }
    Err(())
}

pub fn read_sleb128(b: &[u8], pos: &mut usize) -> Result<i32, ()> {
    let mut res = 0i32;
    let mut shift = 0u32;
    let mut byte = 0u8;
    for _ in 0..5 {
        if *pos >= b.len() {
            return Err(());
        }
        byte = b[*pos];
        *pos += 1;
        res |= ((byte & 0x7F) as i32) << shift;
        shift += 7;
        if (byte & 0x80) == 0 {
            break;
        }
    }
    if (shift < 32) && ((byte & 0x40) != 0) {
        res |= !0i32 << shift;
    }
    Ok(res)
}

pub fn write_uleb128(out: &mut Vec<u8>, mut val: u32) {
    loop {
        let mut byte = (val & 0x7F) as u8;
        val >>= 7;
        if val != 0 {
            byte |= 0x80;
        }
        out.push(byte);
        if val == 0 {
            break;
        }
    }
}

pub fn write_sleb128(out: &mut Vec<u8>, mut val: i32) {
    loop {
        let byte = (val & 0x7F) as u8;
        val >>= 7;
        let done = (val == 0 && (byte & 0x40) == 0) || (val == -1 && (byte & 0x40) != 0);
        if done {
            out.push(byte);
            break;
        } else {
            out.push(byte | 0x80);
        }
    }
}

fn parse_code_item(b: &[u8], off: usize) -> Result<CodeItem, ()> {
    let registers_size = read_u16(b, off)?;
    let ins_size = read_u16(b, off + 2)?;
    let outs_size = read_u16(b, off + 4)?;
    let tries_size = read_u16(b, off + 6)?;
    let _debug_off = read_u32(b, off + 8)?;
    let insns_size = read_u32(b, off + 12)? as usize;

    let mut pos = off + 16;
    let mut insns = Vec::with_capacity(insns_size);
    for _ in 0..insns_size {
        insns.push(read_u16(b, pos)?);
        pos += 2;
    }
    if tries_size > 0 && (insns_size & 1) != 0 {
        pos += 2; // 4-byte alignment padding before try_items
    }

    // Raw tries store byte offset into encoded_catch_handler_list
    let mut raw_tries: Vec<(u32, u16, u16)> = Vec::with_capacity(tries_size as usize);
    for _ in 0..tries_size {
        let start_addr = read_u32(b, pos)?;
        let insn_count = read_u16(b, pos + 4)?;
        let handler_off = read_u16(b, pos + 6)?;
        pos += 8;
        raw_tries.push((start_addr, insn_count, handler_off));
    }

    let mut handlers: Vec<CatchHandler> = Vec::new();
    let mut tries: Vec<TryItem> = Vec::with_capacity(raw_tries.len());

    if tries_size > 0 {
        let list_base = pos;
        let handler_list_size = read_uleb128(b, &mut pos)? as usize;
        let mut off_to_idx: Vec<(u16, usize)> = Vec::with_capacity(handler_list_size);
        for idx in 0..handler_list_size {
            let rel_off = (pos - list_base) as u16;
            off_to_idx.push((rel_off, idx));
            let size = read_sleb128(b, &mut pos)?;
            let count = if size < 0 { (-size) as usize } else { size as usize };
            let mut pairs = Vec::with_capacity(count);
            for _ in 0..count {
                let type_idx = read_uleb128(b, &mut pos)?;
                let addr = read_uleb128(b, &mut pos)?;
                pairs.push(CatchTypeAddr { type_idx, addr });
            }
            let catch_all_addr = if size <= 0 {
                Some(read_uleb128(b, &mut pos)?)
            } else {
                None
            };
            handlers.push(CatchHandler {
                handlers: pairs,
                catch_all_addr,
            });
        }

        for (start_addr, insn_count, h_off) in raw_tries {
            let mut found = None;
            for &(ro, idx) in &off_to_idx {
                if ro == h_off {
                    found = Some(idx);
                    break;
                }
            }
            let handler_idx = found.ok_or(())?;
            tries.push(TryItem {
                start_addr,
                insn_count,
                handler_idx,
            });
        }
    }

    Ok(CodeItem {
        registers_size,
        ins_size,
        outs_size,
        insns,
        tries,
        handlers,
    })
}

pub fn parse_dex(bytes: &[u8]) -> Result<DexFile, ()> {
    if bytes.len() < 0x70 {
        return Err(());
    }
    if bytes[0..8] != DEX_MAGIC {
        return Err(());
    }
    let checksum = read_u32(bytes, 8)?;
    let file_size = read_u32(bytes, 32)? as usize;
    let header_size = read_u32(bytes, 36)?;
    let endian_tag = read_u32(bytes, 40)?;
    if file_size != bytes.len() || header_size != 0x70 || endian_tag != ENDIAN_CONSTANT {
        return Err(());
    }

    // Verify genuine Adler-32 DEX checksum over bytes[12..]
    let mut adler = Adler32::new();
    adler.write_slice(&bytes[12..]);
    if adler.checksum() != checksum {
        return Err(());
    }

    let string_ids_size = read_u32(bytes, 56)? as usize;
    let string_ids_off = read_u32(bytes, 60)? as usize;
    let type_ids_size = read_u32(bytes, 64)? as usize;
    let type_ids_off = read_u32(bytes, 68)? as usize;
    let field_ids_size = read_u32(bytes, 80)? as usize;
    let field_ids_off = read_u32(bytes, 84)? as usize;
    let method_ids_size = read_u32(bytes, 88)? as usize;
    let method_ids_off = read_u32(bytes, 92)? as usize;
    let class_defs_size = read_u32(bytes, 96)? as usize;
    let class_defs_off = read_u32(bytes, 100)? as usize;

    let mut strings = Vec::with_capacity(string_ids_size);
    for i in 0..string_ids_size {
        let data_off = read_u32(bytes, string_ids_off + i * 4)? as usize;
        let mut pos = data_off;
        let utf16_len = read_uleb128(bytes, &mut pos)? as usize;
        let mut s = Vec::with_capacity(utf16_len);
        while pos < bytes.len() && bytes[pos] != 0 {
            s.push(bytes[pos]);
            pos += 1;
        }
        strings.push(s);
    }

    let mut type_ids = Vec::with_capacity(type_ids_size);
    for i in 0..type_ids_size {
        type_ids.push(read_u32(bytes, type_ids_off + i * 4)?);
    }

    let mut field_ids = Vec::with_capacity(field_ids_size);
    for i in 0..field_ids_size {
        let off = field_ids_off + i * 8;
        field_ids.push(FieldId {
            class_idx: read_u16(bytes, off)?,
            type_idx: read_u16(bytes, off + 2)?,
            name_idx: read_u32(bytes, off + 4)?,
        });
    }

    let mut method_ids = Vec::with_capacity(method_ids_size);
    for i in 0..method_ids_size {
        let off = method_ids_off + i * 8;
        method_ids.push(MethodId {
            class_idx: read_u16(bytes, off)?,
            proto_idx: read_u16(bytes, off + 2)?,
            name_idx: read_u32(bytes, off + 4)?,
        });
    }

    let mut class_defs = Vec::with_capacity(class_defs_size);
    let mut method_map = alloc::vec![None; method_ids_size];
    let mut type_to_class = alloc::vec![None; type_ids_size];

    for c_idx in 0..class_defs_size {
        let off = class_defs_off + c_idx * 32;
        let class_idx = read_u32(bytes, off)?;
        let _access_flags = read_u32(bytes, off + 4)?;
        let superclass_idx = read_u32(bytes, off + 8)?;
        let class_data_off = read_u32(bytes, off + 24)? as usize;

        if (class_idx as usize) < type_to_class.len() {
            type_to_class[class_idx as usize] = Some(c_idx);
        }

        let mut num_static_fields = 0u16;
        let mut num_instance_fields = 0u16;
        let mut direct_methods = Vec::new();
        let mut virtual_methods = Vec::new();

        if class_data_off != 0 {
            let mut pos = class_data_off;
            let sf_cnt = read_uleb128(bytes, &mut pos)? as usize;
            let if_cnt = read_uleb128(bytes, &mut pos)? as usize;
            let dm_cnt = read_uleb128(bytes, &mut pos)? as usize;
            let vm_cnt = read_uleb128(bytes, &mut pos)? as usize;
            num_static_fields = sf_cnt as u16;
            num_instance_fields = if_cnt as u16;

            let mut idx_acc = 0u32;
            for _ in 0..sf_cnt {
                idx_acc += read_uleb128(bytes, &mut pos)?;
                let _af = read_uleb128(bytes, &mut pos)?;
            }
            idx_acc = 0;
            for _ in 0..if_cnt {
                idx_acc += read_uleb128(bytes, &mut pos)?;
                let _af = read_uleb128(bytes, &mut pos)?;
            }
            idx_acc = 0;
            for dm_i in 0..dm_cnt {
                idx_acc += read_uleb128(bytes, &mut pos)?;
                let access_flags = read_uleb128(bytes, &mut pos)?;
                let code_off = read_uleb128(bytes, &mut pos)? as usize;
                let code = if code_off != 0 {
                    Some(parse_code_item(bytes, code_off)?)
                } else {
                    None
                };
                if (idx_acc as usize) < method_map.len() {
                    method_map[idx_acc as usize] = Some((c_idx, false, dm_i));
                }
                direct_methods.push(EncodedMethod {
                    method_idx: idx_acc,
                    access_flags,
                    code,
                });
            }
            idx_acc = 0;
            for vm_i in 0..vm_cnt {
                idx_acc += read_uleb128(bytes, &mut pos)?;
                let access_flags = read_uleb128(bytes, &mut pos)?;
                let code_off = read_uleb128(bytes, &mut pos)? as usize;
                let code = if code_off != 0 {
                    Some(parse_code_item(bytes, code_off)?)
                } else {
                    None
                };
                if (idx_acc as usize) < method_map.len() {
                    method_map[idx_acc as usize] = Some((c_idx, true, vm_i));
                }
                virtual_methods.push(EncodedMethod {
                    method_idx: idx_acc,
                    access_flags,
                    code,
                });
            }
        }

        class_defs.push(ClassDef {
            class_idx,
            superclass_idx,
            num_instance_fields,
            num_static_fields,
            direct_methods,
            virtual_methods,
            vtable: Vec::new(),
        });
    }

    // Build virtual dispatch vtables walking superclass chain
    for c_idx in 0..class_defs.len() {
        let mut chain = Vec::new();
        let mut cur_type = class_defs[c_idx].class_idx;
        for _ in 0..16 {
            if let Some(cd_idx) = type_to_class.get(cur_type as usize).and_then(|x| *x) {
                chain.push(cd_idx);
                let sup = class_defs[cd_idx].superclass_idx;
                if sup == NO_INDEX || sup == cur_type {
                    break;
                }
                cur_type = sup;
            } else {
                break;
            }
        }
        chain.reverse();
        let mut vtable: Vec<u32> = Vec::new();
        for cd_idx in chain {
            for em in &class_defs[cd_idx].virtual_methods {
                let name_idx = method_ids[em.method_idx as usize].name_idx;
                let mut replaced = false;
                for slot in &mut vtable {
                    if method_ids[*slot as usize].name_idx == name_idx {
                        *slot = em.method_idx;
                        replaced = true;
                        break;
                    }
                }
                if !replaced {
                    vtable.push(em.method_idx);
                }
            }
        }
        class_defs[c_idx].vtable = vtable;
    }

    Ok(DexFile {
        checksum,
        strings,
        type_ids,
        field_ids,
        method_ids,
        class_defs,
        method_map,
        type_to_class,
    })
}
