// Strict RFC 8941 §4.1 Canonical Serializer & Typed-Funcref AST Transformer

let b64_alphabet : Bytes = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

fn write_ascii(buf : @buffer.Buffer, s : String) -> Unit {
  let n = s.length()
  let mut i = 0
  while i < n {
    buf.write_byte(s.code_unit_at(i).to_int().to_byte())
    i = i + 1
  }
}

fn write_int64_dec(buf : @buffer.Buffer, v : Int64) -> Unit {
  if v == 0L {
    buf.write_byte(b'0')
    return
  }
  let mut n = v
  if n < 0L {
    buf.write_byte(b'-')
    n = -n
  }
  let digits : Array[Byte] = []
  while n > 0L {
    digits.push(((n % 10L) + 48L).to_int().to_byte())
    n = n / 10L
  }
  let mut i = digits.length() - 1
  while i >= 0 {
    buf.write_byte(digits[i])
    i = i - 1
  }
}

fn write_sf_decimal(buf : @buffer.Buffer, scaled : Int64) -> Unit {
  if scaled == 0L {
    write_ascii(buf, "0.0")
    return
  }
  let mut v = scaled
  if v < 0L {
    buf.write_byte(b'-')
    v = -v
  }
  let int_part = v / 1000L
  let frac = (v % 1000L).to_int()
  write_int64_dec(buf, int_part)
  buf.write_byte(b'.')
  if frac == 0 {
    buf.write_byte(b'0')
  } else {
    let d1 = frac / 100
    let d2 = (frac / 10) % 10
    let d3 = frac % 10
    buf.write_byte((d1 + 48).to_byte())
    if d2 != 0 || d3 != 0 {
      buf.write_byte((d2 + 48).to_byte())
      if d3 != 0 {
        buf.write_byte((d3 + 48).to_byte())
      }
    }
  }
}

fn write_base64(buf : @buffer.Buffer, data : Array[Byte]) -> Unit {
  buf.write_byte(b':')
  let n = data.length()
  let mut i = 0
  while i < n {
    let b0 = data[i].to_int()
    let has1 = i + 1 < n
    let has2 = i + 2 < n
    let b1 = if has1 { data[i + 1].to_int() } else { 0 }
    let b2 = if has2 { data[i + 2].to_int() } else { 0 }
    let triple = (b0 << 16) | (b1 << 8) | b2
    buf.write_byte(b64_alphabet[(triple >> 18) & 0x3f])
    buf.write_byte(b64_alphabet[(triple >> 12) & 0x3f])
    buf.write_byte(if has1 { b64_alphabet[(triple >> 6) & 0x3f] } else { b'=' })
    buf.write_byte(if has2 { b64_alphabet[triple & 0x3f] } else { b'=' })
    i = i + 3
  }
  buf.write_byte(b':')
}

fn serialize_bare(buf : @buffer.Buffer, bare : SfBareItem) -> Unit {
  match bare {
    SfInt(v) => write_int64_dec(buf, v)
    SfDec(scaled) => write_sf_decimal(buf, scaled)
    SfStr(s) => {
      buf.write_byte(b'"')
      let n = s.length()
      let mut i = 0
      while i < n {
        let c = s.code_unit_at(i).to_int()
        if c == 0x22 || c == 0x5c {
          buf.write_byte(b'\\')
        }
        buf.write_byte(c.to_byte())
        i = i + 1
      }
      buf.write_byte(b'"')
    }
    SfTok(t) => write_ascii(buf, t)
    SfBytes(bs) => write_base64(buf, bs)
    SfBool(b) => {
      buf.write_byte(b'?')
      buf.write_byte(if b { b'1' } else { b'0' })
    }
  }
}

fn serialize_params(buf : @buffer.Buffer, params : Array[SfParam]) -> Unit {
  let mut i = 0
  while i < params.length() {
    let p = params[i]
    buf.write_byte(b';')
    write_ascii(buf, p.key)
    match p.val {
      SfBool(true) => () // RFC 8941 §4.1.1.2: omit =?1
      other => {
        buf.write_byte(b'=')
        serialize_bare(buf, other)
      }
    }
    i = i + 1
  }
}

fn serialize_item(buf : @buffer.Buffer, item : SfItem) -> Unit {
  serialize_bare(buf, item.bare)
  serialize_params(buf, item.params)
}

fn serialize_inner_list(buf : @buffer.Buffer, il : SfInnerList) -> Unit {
  buf.write_byte(b'(')
  let mut i = 0
  while i < il.items.length() {
    if i > 0 {
      buf.write_byte(b' ')
    }
    serialize_item(buf, il.items[i])
    i = i + 1
  }
  buf.write_byte(b')')
  serialize_params(buf, il.params)
}

fn serialize_member(buf : @buffer.Buffer, mem : SfMember) -> Unit {
  match mem {
    MemberItem(item) => serialize_item(buf, item)
    MemberInnerList(il) => serialize_inner_list(buf, il)
  }
}

fn serialize_field(field : SfField) -> Bytes {
  let buf = @buffer.new()
  match field {
    FieldItem(item) => serialize_item(buf, item)
    FieldList(members) => {
      let mut i = 0
      while i < members.length() {
        if i > 0 {
          write_ascii(buf, ", ")
        }
        serialize_member(buf, members[i])
        i = i + 1
      }
    }
    FieldDict(entries) => {
      let mut i = 0
      while i < entries.length() {
        if i > 0 {
          write_ascii(buf, ", ")
        }
        let e = entries[i]
        write_ascii(buf, e.key)
        match e.member {
          MemberItem({ bare: SfBool(true), params }) => serialize_params(buf, params)
          other => {
            buf.write_byte(b'=')
            serialize_member(buf, other)
          }
        }
        i = i + 1
      }
    }
  }
  buf.to_bytes()
}

fn bytes_to_ascii_string(bs : Bytes) -> String {
  let sb = StringBuilder::new()
  let mut i = 0
  while i < bs.length() {
    sb.write_char(bs[i].to_int().unsafe_to_char())
    i = i + 1
  }
  sb.to_string()
}

// Higher-order WasmGC typed-function-reference AST transform
fn map_field_items(field : SfField, f : (SfItem) -> SfItem) -> SfField {
  match field {
    FieldItem(item) => FieldItem(f(item))
    FieldList(members) => {
      let out : Array[SfMember] = []
      let mut i = 0
      while i < members.length() {
        match members[i] {
          MemberItem(it) => out.push(MemberItem(f(it)))
          MemberInnerList(il) => {
            let items : Array[SfItem] = []
            let mut j = 0
            while j < il.items.length() {
              items.push(f(il.items[j]))
              j = j + 1
            }
            out.push(MemberInnerList({ items, params: il.params }))
          }
        }
        i = i + 1
      }
      FieldList(out)
    }
    FieldDict(entries) => {
      let out : Array[SfDictEntry] = []
      let mut i = 0
      while i < entries.length() {
        let e = entries[i]
        let mem = match e.member {
          MemberItem(it) => MemberItem(f(it))
          MemberInnerList(il) => {
            let items : Array[SfItem] = []
            let mut j = 0
            while j < il.items.length() {
              items.push(f(il.items[j]))
              j = j + 1
            }
            MemberInnerList({ items, params: il.params })
          }
        }
        out.push({ key: e.key, member: mem })
        i = i + 1
      }
      FieldDict(out)
    }
  }
}
