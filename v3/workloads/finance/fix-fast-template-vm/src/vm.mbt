pub enum DictState {
  DUndefined
  DEmpty
  DAssigned(FieldValue)
}

pub struct DecodedField {
  id : Int
  val : FieldValue
}

pub struct DecodedMessage {
  template_id : Int
  fields : Array[DecodedField]
  seq_items : Array[Array[DecodedField]]
}

pub struct FastVm {
  templates : @hashmap.HashMap[Int, Template]
  dict : @hashmap.HashMap[Int, DictState]
  mut last_template_id : Int
}

pub fn FastVm::new() -> FastVm {
  {
    templates: build_fast_templates(),
    dict: @hashmap.HashMap([], capacity=32),
    last_template_id: 101,
  }
}

pub fn FastVm::reset_dictionary(self : FastVm) -> Unit {
  self.dict.clear()
}

fn FastVm::get_dict(self : FastVm, key : Int) -> DictState {
  match self.dict.get(key) {
    Some(st) => st
    None => DUndefined
  }
}

fn FastVm::set_dict(self : FastVm, key : Int, st : DictState) -> Unit {
  self.dict[key] = st
}

fn apply_ascii_tail(base : Bytes, tail : Bytes) -> Bytes {
  if tail.length() >= base.length() {
    return tail
  }
  let keep = base.length() - tail.length()
  let buf = Buffer()
  for i = 0; i < keep; i = i + 1 {
    buf.write_byte(base[i])
  }
  buf.write_bytes(tail)
  buf.to_bytes()
}

fn apply_ascii_delta(base : Bytes, sub_len : Int64, delta : Bytes) -> Bytes {
  if sub_len < 0L {
    // Negative subtraction length strips from front in FAST 1.1
    let drop_front = (-sub_len - 1L).to_int()
    let buf = Buffer()
    buf.write_bytes(delta)
    for i = drop_front; i < base.length(); i = i + 1 {
      buf.write_byte(base[i])
    }
    return buf.to_bytes()
  }
  let keep = base.length() - sub_len.to_int()
  let buf = Buffer()
  for i = 0; i < keep && i < base.length(); i = i + 1 {
    buf.write_byte(base[i])
  }
  buf.write_bytes(delta)
  buf.to_bytes()
}

fn read_raw_scalar(
  reader : WireReader,
  kind : FieldKind,
  optional : Bool,
) -> FieldValue raise FastError {
  match kind {
    KuInt64 => {
      if optional {
        match reader.read_nullable_uint64() {
          Some(v) => VUInt(v)
          None => VNull
        }
      } else {
        VUInt(reader.read_stop_bit_uint64())
      }
    }
    KInt64 => {
      if optional {
        match reader.read_nullable_int64() {
          Some(v) => VInt(v)
          None => VNull
        }
      } else {
        VInt(reader.read_stop_bit_int64())
      }
    }
    KDecimal => {
      let exp_opt = if optional {
        reader.read_nullable_int64()
      } else {
        Some(reader.read_stop_bit_int64())
      }
      match exp_opt {
        None => VNull
        Some(exp) => {
          let man = reader.read_stop_bit_int64()
          VDecimal(exp, man)
        }
      }
    }
    KAscii => VBytes(reader.read_ascii())
    KSequence(_) => VNull
  }
}

fn FastVm::decode_scalar_field(
  self : FastVm,
  f : FieldDef,
  reader : WireReader,
  pmap : PmapCursor,
) -> FieldValue raise FastError {
  match f.op {
    OpConstant(cv) => {
      if f.optional {
        let present = pmap.next_bit()
        if present { cv } else { VNull }
      } else {
        cv
      }
    }
    OpDefault(dv) => {
      let present = pmap.next_bit()
      if not_b(present) {
        dv
      } else {
        read_raw_scalar(reader, f.kind, f.optional)
      }
    }
    OpCopy => {
      let present = pmap.next_bit()
      if present {
        let val = read_raw_scalar(reader, f.kind, f.optional)
        match val {
          VNull => self.set_dict(f.dict_key, DEmpty)
          _ => self.set_dict(f.dict_key, DAssigned(val))
        }
        val
      } else {
        match self.get_dict(f.dict_key) {
          DAssigned(prev) => prev
          DEmpty => if f.optional { VNull } else { raise MissingRequiredField(f.id) }
          DUndefined => {
            if f.default_val != VNull {
              self.set_dict(f.dict_key, DAssigned(f.default_val))
              f.default_val
            } else if f.optional {
              VNull
            } else {
              raise MissingRequiredField(f.id)
            }
          }
        }
      }
    }
    OpIncrement => {
      let present = pmap.next_bit()
      if present {
        let val = read_raw_scalar(reader, f.kind, f.optional)
        self.set_dict(f.dict_key, DAssigned(val))
        val
      } else {
        let next_v = match self.get_dict(f.dict_key) {
          DAssigned(VUInt(prev)) => VUInt(prev + 1UL)
          DAssigned(VInt(prev)) => VInt(prev + 1L)
          DUndefined => f.default_val
          _ => raise DictionaryTypeMismatch(f.id)
        }
        self.set_dict(f.dict_key, DAssigned(next_v))
        next_v
      }
    }
    OpDelta => {
      let base = match self.get_dict(f.dict_key) {
        DAssigned(v) => v
        _ => f.default_val
      }
      match f.kind {
        KuInt64 => {
          let d = if f.optional {
            reader.read_nullable_int64()
          } else {
            Some(reader.read_stop_bit_int64())
          }
          match (d, base) {
            (None, _) => VNull
            (Some(dv), VUInt(bv)) => {
              let nv = VUInt((bv.reinterpret_as_int64() + dv).reinterpret_as_uint64())
              self.set_dict(f.dict_key, DAssigned(nv))
              nv
            }
            _ => raise DictionaryTypeMismatch(f.id)
          }
        }
        KInt64 => {
          let d = if f.optional {
            reader.read_nullable_int64()
          } else {
            Some(reader.read_stop_bit_int64())
          }
          match (d, base) {
            (None, _) => VNull
            (Some(dv), VInt(bv)) => {
              let nv = VInt(bv + dv)
              self.set_dict(f.dict_key, DAssigned(nv))
              nv
            }
            _ => raise DictionaryTypeMismatch(f.id)
          }
        }
        KDecimal => {
          let de_opt = if f.optional {
            reader.read_nullable_int64()
          } else {
            Some(reader.read_stop_bit_int64())
          }
          match (de_opt, base) {
            (None, _) => VNull
            (Some(de), VDecimal(be, bm)) => {
              let dm = reader.read_stop_bit_int64()
              let nv = VDecimal(be + de, bm + dm)
              self.set_dict(f.dict_key, DAssigned(nv))
              nv
            }
            _ => raise DictionaryTypeMismatch(f.id)
          }
        }
        KAscii => {
          let sub = reader.read_stop_bit_int64()
          let tail = reader.read_ascii()
          match base {
            VBytes(bs) => {
              let nv = VBytes(apply_ascii_delta(bs, sub, tail))
              self.set_dict(f.dict_key, DAssigned(nv))
              nv
            }
            _ => raise DictionaryTypeMismatch(f.id)
          }
        }
        KSequence(_) => VNull
      }
    }
    OpTail => {
      let present = pmap.next_bit()
      if present {
        let tail = reader.read_ascii()
        let base = match self.get_dict(f.dict_key) {
          DAssigned(VBytes(bs)) => bs
          _ => match f.default_val {
            VBytes(bs) => bs
            _ => b""
          }
        }
        let nv = VBytes(apply_ascii_tail(base, tail))
        self.set_dict(f.dict_key, DAssigned(nv))
        nv
      } else {
        match self.get_dict(f.dict_key) {
          DAssigned(prev) => prev
          _ => f.default_val
        }
      }
    }
    OpNone => read_raw_scalar(reader, f.kind, f.optional)
  }
}

fn not_b(b : Bool) -> Bool {
  !b
}

pub fn FastVm::decode_message(self : FastVm, reader : WireReader) -> DecodedMessage raise FastError {
  let msg_pmap_bytes = reader.read_pmap()
  let msg_pmap = PmapCursor::new(msg_pmap_bytes)
  let tid_present = msg_pmap.next_bit()
  let tid = if tid_present {
    let t = reader.read_stop_bit_uint64().to_int()
    self.last_template_id = t
    t
  } else {
    self.last_template_id
  }

  let tmpl = match self.templates.get(tid) {
    Some(t) => t
    None => raise UnknownTemplate(tid)
  }

  let fields : Array[DecodedField] = []
  let seq_items : Array[Array[DecodedField]] = []

  for i = 0; i < tmpl.fields.length(); i = i + 1 {
    let f = tmpl.fields[i]
    match f.kind {
      KSequence(item_defs) => {
        let len = reader.read_stop_bit_uint64().to_int()
        fields.push({ id: f.id, val: VUInt(len.to_uint64()) })
        for _item = 0; _item < len; _item = _item + 1 {
          let item_pmap_bytes = reader.read_pmap()
          let item_pmap = PmapCursor::new(item_pmap_bytes)
          let row : Array[DecodedField] = []
          for j = 0; j < item_defs.length(); j = j + 1 {
            let sub = item_defs[j]
            let v = self.decode_scalar_field(sub, reader, item_pmap)
            row.push({ id: sub.id, val: v })
          }
          seq_items.push(row)
        }
      }
      _ => {
        let v = self.decode_scalar_field(f, reader, msg_pmap)
        fields.push({ id: f.id, val: v })
      }
    }
  }

  { template_id: tid, fields, seq_items }
}
