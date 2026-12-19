///|
/// WebAssembly 3.0 binary encoder/decoder with `name` and `metadata.code.branch_hint` custom sections.

extern "wasm" fn wasm_sec_guard_v3(
  magic : Int,
  ver : Int,
  sec_id : Int,
  sec_len : Int,
  rem : Int,
) -> Int = "wasm_io_v3" "wasm_sec_guard_v3"

fn write_valtype(buf : @buffer.Buffer, vt : ValType) -> Unit {
  match vt {
    I32 => buf.write_byte(b'\x7f')
    I64 => buf.write_byte(b'\x7e')
    F32 => buf.write_byte(b'\x7d')
    F64 => buf.write_byte(b'\x7c')
    FuncRef => buf.write_byte(b'\x70')
    ExternRef => buf.write_byte(b'\x6f')
    RefIdx(idx, nullable) => {
      buf.write_byte(if nullable { b'\x63' } else { b'\x64' })
      write_i32_leb(buf, idx)
    }
  }
}

fn read_valtype(r : WasmReader) -> ValType raise WasmDecodeError {
  let b = r.read_byte()
  if b == b'\x7f' {
    I32
  } else if b == b'\x7e' {
    I64
  } else if b == b'\x7d' {
    F32
  } else if b == b'\x7c' {
    F64
  } else if b == b'\x70' {
    FuncRef
  } else if b == b'\x6f' {
    ExternRef
  } else if b == b'\x63' || b == b'\x64' {
    let idx = r.read_i32_leb()
    RefIdx(idx, b == b'\x63')
  } else {
    raise InvalidEncoding(b.to_int())
  }
}

fn write_subtype(buf : @buffer.Buffer, st : SubType) -> Unit {
  if !st.is_final || st.supers.length() > 0 {
    buf.write_byte(if st.is_final { b'\x4f' } else { b'\x50' })
    write_u32_leb(buf, st.supers.length().reinterpret_as_uint())
    for s in st.supers {
      write_u32_leb(buf, s.reinterpret_as_uint())
    }
  }
  match st.comp {
    FuncType(params, results) => {
      buf.write_byte(b'\x60')
      write_u32_leb(buf, params.length().reinterpret_as_uint())
      for p in params {
        write_valtype(buf, p)
      }
      write_u32_leb(buf, results.length().reinterpret_as_uint())
      for res in results {
        write_valtype(buf, res)
      }
    }
    StructType(fields) => {
      buf.write_byte(b'\x5f')
      write_u32_leb(buf, fields.length().reinterpret_as_uint())
      for f in fields {
        let (vt, mut_) = f
        write_valtype(buf, vt)
        buf.write_byte(if mut_ { b'\x01' } else { b'\x00' })
      }
    }
    ArrayType(vt, mut_) => {
      buf.write_byte(b'\x5e')
      write_valtype(buf, vt)
      buf.write_byte(if mut_ { b'\x01' } else { b'\x00' })
    }
  }
}

fn read_subtype(r : WasmReader) -> SubType raise WasmDecodeError {
  let mut is_final = true
  let supers : Array[Int] = []
  let b0 = r.read_byte()
  let tag = if b0 == b'\x4f' || b0 == b'\x50' {
    is_final = b0 == b'\x4f'
    let scount = r.read_u32_leb().reinterpret_as_int()
    for _i = 0; _i < scount; _i = _i + 1 {
      supers.push(r.read_u32_leb().reinterpret_as_int())
    }
    r.read_byte()
  } else {
    b0
  }

  let comp = if tag == b'\x60' {
    let np = r.read_u32_leb().reinterpret_as_int()
    let params : Array[ValType] = []
    for _i = 0; _i < np; _i = _i + 1 {
      params.push(read_valtype(r))
    }
    let nr = r.read_u32_leb().reinterpret_as_int()
    let results : Array[ValType] = []
    for _i = 0; _i < nr; _i = _i + 1 {
      results.push(read_valtype(r))
    }
    FuncType(params, results)
  } else if tag == b'\x5f' {
    let nf = r.read_u32_leb().reinterpret_as_int()
    let fields : Array[(ValType, Bool)] = []
    for _i = 0; _i < nf; _i = _i + 1 {
      let vt = read_valtype(r)
      let m = r.read_byte() != b'\x00'
      fields.push((vt, m))
    }
    StructType(fields)
  } else if tag == b'\x5e' {
    let vt = read_valtype(r)
    let m = r.read_byte() != b'\x00'
    ArrayType(vt, m)
  } else {
    raise InvalidEncoding(tag.to_int())
  }
  { is_final, supers, comp }
}

fn emit_section(out : @buffer.Buffer, id : Byte, body : @buffer.Buffer) -> Unit {
  let bytes = body.to_bytes()
  out.write_byte(id)
  write_u32_leb(out, bytes.length().reinterpret_as_uint())
  out.write_bytes(bytes)
}

fn emit_custom_section(out : @buffer.Buffer, name : String, payload : @buffer.Buffer) -> Unit {
  let sec = @buffer.new(size_hint=64)
  write_utf8_name(sec, name)
  sec.write_bytes(payload.to_bytes())
  emit_section(out, b'\x00', sec)
}

pub fn encode_wasm_module(mod : WasmModule) -> Array[Byte] {
  let out = @buffer.new(size_hint=512)
  // Magic + Version 1
  out.write_byte(b'\x00'); out.write_byte(b'\x61'); out.write_byte(b'\x73'); out.write_byte(b'\x6d')
  out.write_byte(b'\x01'); out.write_byte(b'\x00'); out.write_byte(b'\x00'); out.write_byte(b'\x00')

  // Section 1: Type
  if mod.rec_groups.length() > 0 {
    let s = @buffer.new(size_hint=128)
    write_u32_leb(s, mod.rec_groups.length().reinterpret_as_uint())
    for rg in mod.rec_groups {
      if rg.types.length() > 1 {
        s.write_byte(b'\x4e')
        write_u32_leb(s, rg.types.length().reinterpret_as_uint())
      }
      for st in rg.types {
        write_subtype(s, st)
      }
    }
    emit_section(out, b'\x01', s)
  }

  // Section 3: Function
  if mod.func_types.length() > 0 {
    let s = @buffer.new(size_hint=32)
    write_u32_leb(s, mod.func_types.length().reinterpret_as_uint())
    for tidx in mod.func_types {
      write_u32_leb(s, tidx)
    }
    emit_section(out, b'\x03', s)
  }

  // Section 7: Export
  if mod.exports.length() > 0 {
    let s = @buffer.new(size_hint=64)
    write_u32_leb(s, mod.exports.length().reinterpret_as_uint())
    for ex in mod.exports {
      write_utf8_name(s, ex.name)
      s.write_byte(ex.kind)
      write_u32_leb(s, ex.index)
    }
    emit_section(out, b'\x07', s)
  }

  // Section 10: Code
  if mod.codes.length() > 0 {
    let s = @buffer.new(size_hint=128)
    write_u32_leb(s, mod.codes.length().reinterpret_as_uint())
    for cb in mod.codes {
      let fbuf = @buffer.new(size_hint=32)
      write_u32_leb(fbuf, cb.locals.length().reinterpret_as_uint())
      for loc in cb.locals {
        let (cnt, vt) = loc
        write_u32_leb(fbuf, cnt)
        write_valtype(fbuf, vt)
      }
      for b in cb.expr {
        fbuf.write_byte(b)
      }
      let fbytes = fbuf.to_bytes()
      write_u32_leb(s, fbytes.length().reinterpret_as_uint())
      s.write_bytes(fbytes)
    }
    emit_section(out, b'\x0a', s)
  }

  // Custom section: metadata.code.branch_hint
  if mod.branch_hints.length() > 0 {
    let bh = @buffer.new(size_hint=64)
    write_u32_leb(bh, mod.branch_hints.length().reinterpret_as_uint())
    for fh in mod.branch_hints {
      write_u32_leb(bh, fh.func_idx)
      write_u32_leb(bh, fh.hints.length().reinterpret_as_uint())
      for h in fh.hints {
        let (off, val) = h
        write_u32_leb(bh, off)
        write_u32_leb(bh, 1U)
        bh.write_byte(val)
      }
    }
    emit_custom_section(out, "metadata.code.branch_hint", bh)
  }

  // Custom section: name
  let has_names = match mod.name_sec.module_name {
    Some(_) => true
    None => mod.name_sec.func_names.length() > 0 || mod.name_sec.type_names.length() > 0
  }
  if has_names {
    let ns = @buffer.new(size_hint=64)
    match mod.name_sec.module_name {
      Some(mn) => {
        let sub = @buffer.new(size_hint=32)
        write_utf8_name(sub, mn)
        emit_section(ns, b'\x00', sub)
      }
      None => ()
    }
    if mod.name_sec.func_names.length() > 0 {
      let sub = @buffer.new(size_hint=64)
      write_u32_leb(sub, mod.name_sec.func_names.length().reinterpret_as_uint())
      for fn_entry in mod.name_sec.func_names {
        let (idx, nm) = fn_entry
        write_u32_leb(sub, idx)
        write_utf8_name(sub, nm)
      }
      emit_section(ns, b'\x01', sub)
    }
    if mod.name_sec.type_names.length() > 0 {
      let sub = @buffer.new(size_hint=64)
      write_u32_leb(sub, mod.name_sec.type_names.length().reinterpret_as_uint())
      for tn_entry in mod.name_sec.type_names {
        let (idx, nm) = tn_entry
        write_u32_leb(sub, idx)
        write_utf8_name(sub, nm)
      }
      emit_section(ns, b'\x04', sub)
    }
    emit_custom_section(out, "name", ns)
  }

  for raw in mod.other_customs {
    let p = @buffer.new(size_hint=raw.payload.length())
    for b in raw.payload {
      p.write_byte(b)
    }
    emit_custom_section(out, raw.name, p)
  }

  out.to_bytes().to_array()
}

pub fn decode_wasm_module(bytes : Array[Byte]) -> (Int, WasmModule) raise WasmDecodeError {
  let r = WasmReader::new(bytes)
  let magic = r.read_u32_le()
  let ver = r.read_u32_le()
  let hdr_guard = wasm_sec_guard_v3(
    magic.reinterpret_as_int(),
    ver.reinterpret_as_int(),
    0,
    0,
    r.remaining(),
  )
  if hdr_guard < 0 {
    if hdr_guard <= -1000 && hdr_guard > -2000 {
      raise InvalidMagic(magic)
    } else if hdr_guard <= -2000 && hdr_guard > -3000 {
      raise UnsupportedVersion(ver)
    } else {
      raise BoundsTrap(0, r.remaining())
    }
  }

  let rec_groups : Array[RecGroup] = []
  let func_types : Array[UInt] = []
  let exports : Array[ExportItem] = []
  let codes : Array[CodeBody] = []
  let name_sec : NameSection = { module_name: None, func_names: [], type_names: [] }
  let branch_hints : Array[FuncBranchHints] = []
  let other_customs : Array[RawCustomSection] = []

  let mut last_known_id = 0
  let mut guard_acc = hdr_guard

  while r.remaining() > 0 {
    let sec_id = r.read_byte()
    let sec_len = r.read_u32_leb().reinterpret_as_int()
    let g = wasm_sec_guard_v3(
      magic.reinterpret_as_int(),
      ver.reinterpret_as_int(),
      sec_id.to_int(),
      sec_len,
      r.remaining(),
    )
    if g < 0 {
      raise BoundsTrap(sec_len, r.remaining())
    }
    guard_acc = guard_acc ^ g

    let sec_start = r.pos
    let sec_end = sec_start + sec_len
    let sr = WasmReader::slice(bytes, sec_start, sec_end)

    if sec_id != b'\x00' {
      let sid = sec_id.to_int()
      if sid <= last_known_id {
        raise InvalidSectionOrder(sec_id)
      }
      last_known_id = sid
    }

    if sec_id == b'\x01' {
      let n = sr.read_u32_leb().reinterpret_as_int()
      for _i = 0; _i < n; _i = _i + 1 {
        let peek = sr.data[sr.pos]
        if peek == b'\x4e' {
          let _ = sr.read_byte()
          let rc = sr.read_u32_leb().reinterpret_as_int()
          let ts : Array[SubType] = []
          for _j = 0; _j < rc; _j = _j + 1 {
            ts.push(read_subtype(sr))
          }
          rec_groups.push({ types: ts })
        } else {
          rec_groups.push({ types: [read_subtype(sr)] })
        }
      }
    } else if sec_id == b'\x03' {
      let n = sr.read_u32_leb().reinterpret_as_int()
      for _i = 0; _i < n; _i = _i + 1 {
        func_types.push(sr.read_u32_leb())
      }
    } else if sec_id == b'\x07' {
      let n = sr.read_u32_leb().reinterpret_as_int()
      for _i = 0; _i < n; _i = _i + 1 {
        let name = sr.read_name()
        let kind = sr.read_byte()
        let index = sr.read_u32_leb()
        exports.push({ name, kind, index })
      }
    } else if sec_id == b'\x0a' {
      let n = sr.read_u32_leb().reinterpret_as_int()
      for _i = 0; _i < n; _i = _i + 1 {
        let blen = sr.read_u32_leb().reinterpret_as_int()
        if blen > sr.remaining() {
          raise BoundsTrap(blen, sr.remaining())
        }
        let body_end = sr.pos + blen
        let br = WasmReader::slice(bytes, sr.pos, body_end)
        let nl = br.read_u32_leb().reinterpret_as_int()
        let locals : Array[(UInt, ValType)] = []
        for _j = 0; _j < nl; _j = _j + 1 {
          let cnt = br.read_u32_leb()
          let vt = read_valtype(br)
          locals.push((cnt, vt))
        }
        let expr = br.read_bytes(br.remaining())
        codes.push({ locals, expr })
        sr.pos = body_end
      }
    } else if sec_id == b'\x00' {
      let cname = sr.read_name()
      if cname == "name" {
        while sr.remaining() > 0 {
          let sub_id = sr.read_byte()
          let sub_len = sr.read_u32_leb().reinterpret_as_int()
          if sub_len > sr.remaining() {
            raise BoundsTrap(sub_len, sr.remaining())
          }
          let sub_r = WasmReader::slice(bytes, sr.pos, sr.pos + sub_len)
          if sub_id == b'\x00' {
            name_sec.module_name = Some(sub_r.read_name())
          } else if sub_id == b'\x01' {
            let cnt = sub_r.read_u32_leb().reinterpret_as_int()
            for _i = 0; _i < cnt; _i = _i + 1 {
              let idx = sub_r.read_u32_leb()
              let nm = sub_r.read_name()
              name_sec.func_names.push((idx, nm))
            }
          } else if sub_id == b'\x04' {
            let cnt = sub_r.read_u32_leb().reinterpret_as_int()
            for _i = 0; _i < cnt; _i = _i + 1 {
              let idx = sub_r.read_u32_leb()
              let nm = sub_r.read_name()
              name_sec.type_names.push((idx, nm))
            }
          }
          sr.pos += sub_len
        }
      } else if cname == "metadata.code.branch_hint" {
        let nf = sr.read_u32_leb().reinterpret_as_int()
        for _i = 0; _i < nf; _i = _i + 1 {
          let func_idx = sr.read_u32_leb()
          let nh = sr.read_u32_leb().reinterpret_as_int()
          let hints : Array[(UInt, Byte)] = []
          for _j = 0; _j < nh; _j = _j + 1 {
            let off = sr.read_u32_leb()
            let hlen = sr.read_u32_leb().reinterpret_as_int()
            if hlen != 1 {
              raise InvalidEncoding(hlen)
            }
            let val = sr.read_byte()
            hints.push((off, val))
          }
          branch_hints.push({ func_idx, hints })
        }
      } else {
        other_customs.push({ name: cname, payload: sr.read_bytes(sr.remaining()) })
      }
    }

    r.pos = sec_end
  }

  (
    guard_acc,
    {
      rec_groups,
      func_types,
      exports,
      codes,
      name_sec,
      branch_hints,
      other_customs,
    },
  )
}
