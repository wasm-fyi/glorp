///|
/// RFC 4511 LDAP v3 WasmGC AST, BER wire codec, and RFC 4515 filter string parser.
pub enum Filter {
  And(Array[Filter])
  Or(Array[Filter])
  Not(Filter)
  Eq(String, String)
  Substr(String, String?, Array[String], String?)
  Ge(String, String)
  Le(String, String)
  Present(String)
  Approx(String, String)
}

///|
pub struct LdapAttr {
  attr_type : String
  vals : Array[String]
}

///|
pub struct ModifyChange {
  op : Int // 0=add, 1=delete, 2=replace
  attr : LdapAttr
}

///|
pub enum LdapOp {
  BindReq(Int, String, String) // version, dn, simple_secret
  BindResp(Int, String, String) // result_code, matched_dn, diag
  SearchReq(String, Int, Int, Int, Int, Bool, Filter, Array[String])
  SearchResEntry(String, Array[LdapAttr])
  SearchResDone(Int, String, String)
  ModifyReq(String, Array[ModifyChange])
}

///|
pub struct LdapMessage {
  message_id : Int
  op : LdapOp
}

///|
pub fn encode_filter(f : Filter) -> BerNode {
  match f {
    And(fs) => {
      let cs : Array[BerNode] = []
      for i = 0; i < fs.length(); i = i + 1 {
        cs.push(encode_filter(fs[i]))
      }
      BerNode::cons(0x80, 0, cs)
    }
    Or(fs) => {
      let cs : Array[BerNode] = []
      for i = 0; i < fs.length(); i = i + 1 {
        cs.push(encode_filter(fs[i]))
      }
      BerNode::cons(0x80, 1, cs)
    }
    Not(inner) => BerNode::cons(0x80, 2, [encode_filter(inner)])
    Eq(a, v) => BerNode::cons(0x80, 3, [BerNode::prim(0x00, 4, ascii_to_bytes(a)), BerNode::prim(0x00, 4, ascii_to_bytes(v))])
    Substr(a, ini, any_list, fin) => {
      let parts : Array[BerNode] = []
      match ini {
        Some(s) => parts.push(BerNode::prim(0x80, 0, ascii_to_bytes(s)))
        None => ()
      }
      for i = 0; i < any_list.length(); i = i + 1 {
        parts.push(BerNode::prim(0x80, 1, ascii_to_bytes(any_list[i])))
      }
      match fin {
        Some(s) => parts.push(BerNode::prim(0x80, 2, ascii_to_bytes(s)))
        None => ()
      }
      BerNode::cons(0x80, 4, [BerNode::prim(0x00, 4, ascii_to_bytes(a)), BerNode::cons(0x00, 16, parts)])
    }
    Ge(a, v) => BerNode::cons(0x80, 5, [BerNode::prim(0x00, 4, ascii_to_bytes(a)), BerNode::prim(0x00, 4, ascii_to_bytes(v))])
    Le(a, v) => BerNode::cons(0x80, 6, [BerNode::prim(0x00, 4, ascii_to_bytes(a)), BerNode::prim(0x00, 4, ascii_to_bytes(v))])
    Present(a) => BerNode::prim(0x80, 7, ascii_to_bytes(a))
    Approx(a, v) => BerNode::cons(0x80, 8, [BerNode::prim(0x00, 4, ascii_to_bytes(a)), BerNode::prim(0x00, 4, ascii_to_bytes(v))])
  }
}

///|
pub fn decode_filter(node : BerNode) -> Filter? {
  if node.tag_class != 0x80 {
    return None
  }
  match node.tag_num {
    0 => {
      let out : Array[Filter] = []
      for i = 0; i < node.children.length(); i = i + 1 {
        match decode_filter(node.children[i]) {
          Some(f) => out.push(f)
          None => return None
        }
      }
      Some(And(out))
    }
    1 => {
      let out : Array[Filter] = []
      for i = 0; i < node.children.length(); i = i + 1 {
        match decode_filter(node.children[i]) {
          Some(f) => out.push(f)
          None => return None
        }
      }
      Some(Or(out))
    }
    2 => {
      if node.children.length() != 1 {
        return None
      }
      match decode_filter(node.children[0]) {
        Some(f) => Some(Not(f))
        None => None
      }
    }
    3 => {
      if node.children.length() != 2 {
        return None
      }
      Some(Eq(bytes_to_ascii(node.children[0].raw_value), bytes_to_ascii(node.children[1].raw_value)))
    }
    4 => {
      if node.children.length() != 2 {
        return None
      }
      let attr = bytes_to_ascii(node.children[0].raw_value)
      let seq = node.children[1].children
      let mut ini : String? = None
      let any_list : Array[String] = []
      let mut fin : String? = None
      for i = 0; i < seq.length(); i = i + 1 {
        let p = seq[i]
        let s = bytes_to_ascii(p.raw_value)
        if p.tag_num == 0 {
          ini = Some(s)
        } else if p.tag_num == 1 {
          any_list.push(s)
        } else if p.tag_num == 2 {
          fin = Some(s)
        }
      }
      Some(Substr(attr, ini, any_list, fin))
    }
    5 => {
      if node.children.length() != 2 {
        return None
      }
      Some(Ge(bytes_to_ascii(node.children[0].raw_value), bytes_to_ascii(node.children[1].raw_value)))
    }
    6 => {
      if node.children.length() != 2 {
        return None
      }
      Some(Le(bytes_to_ascii(node.children[0].raw_value), bytes_to_ascii(node.children[1].raw_value)))
    }
    7 => Some(Present(bytes_to_ascii(node.raw_value)))
    8 => {
      if node.children.length() != 2 {
        return None
      }
      Some(Approx(bytes_to_ascii(node.children[0].raw_value), bytes_to_ascii(node.children[1].raw_value)))
    }
    _ => None
  }
}

///|
fn encode_attrs_seq(attrs : Array[LdapAttr]) -> BerNode {
  let list : Array[BerNode] = []
  for i = 0; i < attrs.length(); i = i + 1 {
    let a = attrs[i]
    let vals : Array[BerNode] = []
    for j = 0; j < a.vals.length(); j = j + 1 {
      vals.push(BerNode::prim(0x00, 4, ascii_to_bytes(a.vals[j])))
    }
    list.push(BerNode::cons(0x00, 16, [BerNode::prim(0x00, 4, ascii_to_bytes(a.attr_type)), BerNode::cons(0x00, 17, vals)]))
  }
  BerNode::cons(0x00, 16, list)
}

///|
pub fn encode_ldap_message(msg : LdapMessage) -> Bytes {
  let op_node = match msg.op {
    BindReq(ver, dn, secret) =>
      BerNode::cons(0x40, 0, [
        BerNode::prim(0x00, 2, ber_int_bytes(ver.to_int64())),
        BerNode::prim(0x00, 4, ascii_to_bytes(dn)),
        BerNode::prim(0x80, 0, ascii_to_bytes(secret)),
      ])
    BindResp(rc, matched, diag) =>
      BerNode::cons(0x40, 1, [
        BerNode::prim(0x00, 10, ber_int_bytes(rc.to_int64())),
        BerNode::prim(0x00, 4, ascii_to_bytes(matched)),
        BerNode::prim(0x00, 4, ascii_to_bytes(diag)),
      ])
    SearchReq(base, scope, deref, sz_lim, tm_lim, types_only, filter, attrs) => {
      let attr_nodes : Array[BerNode] = []
      for i = 0; i < attrs.length(); i = i + 1 {
        attr_nodes.push(BerNode::prim(0x00, 4, ascii_to_bytes(attrs[i])))
      }
      BerNode::cons(0x40, 3, [
        BerNode::prim(0x00, 4, ascii_to_bytes(base)),
        BerNode::prim(0x00, 10, ber_int_bytes(scope.to_int64())),
        BerNode::prim(0x00, 10, ber_int_bytes(deref.to_int64())),
        BerNode::prim(0x00, 2, ber_int_bytes(sz_lim.to_int64())),
        BerNode::prim(0x00, 2, ber_int_bytes(tm_lim.to_int64())),
        BerNode::prim(0x00, 1, if types_only { b"\xff" } else { b"\x00" }),
        encode_filter(filter),
        BerNode::cons(0x00, 16, attr_nodes),
      ])
    }
    SearchResEntry(dn, attrs) =>
      BerNode::cons(0x40, 4, [
        BerNode::prim(0x00, 4, ascii_to_bytes(dn)),
        encode_attrs_seq(attrs),
      ])
    SearchResDone(rc, matched, diag) =>
      BerNode::cons(0x40, 5, [
        BerNode::prim(0x00, 10, ber_int_bytes(rc.to_int64())),
        BerNode::prim(0x00, 4, ascii_to_bytes(matched)),
        BerNode::prim(0x00, 4, ascii_to_bytes(diag)),
      ])
    ModifyReq(dn, changes) => {
      let ch_nodes : Array[BerNode] = []
      for i = 0; i < changes.length(); i = i + 1 {
        let ch = changes[i]
        let vals : Array[BerNode] = []
        for j = 0; j < ch.attr.vals.length(); j = j + 1 {
          vals.push(BerNode::prim(0x00, 4, ascii_to_bytes(ch.attr.vals[j])))
        }
        let pa = BerNode::cons(0x00, 16, [
          BerNode::prim(0x00, 4, ascii_to_bytes(ch.attr.attr_type)),
          BerNode::cons(0x00, 17, vals),
        ])
        ch_nodes.push(BerNode::cons(0x00, 16, [
          BerNode::prim(0x00, 10, ber_int_bytes(ch.op.to_int64())),
          pa,
        ]))
      }
      BerNode::cons(0x40, 6, [
        BerNode::prim(0x00, 4, ascii_to_bytes(dn)),
        BerNode::cons(0x00, 16, ch_nodes),
      ])
    }
  }
  let root = BerNode::cons(0x00, 16, [
    BerNode::prim(0x00, 2, ber_int_bytes(msg.message_id.to_int64())),
    op_node,
  ])
  encode_ber(root)
}

///|
pub fn decode_ldap_message(wire : Bytes) -> LdapMessage? {
  let pos_ref : Ref[Int] = { val: 0 }
  let root = match decode_ber(wire, pos_ref) {
    Some(n) => n
    None => return None
  }
  if root.children.length() < 2 {
    return None
  }
  let msg_id = ber_decode_int(root.children[0].raw_value).to_int()
  let op_n = root.children[1]
  if op_n.tag_class != 0x40 {
    return None
  }
  let op = match op_n.tag_num {
    0 => {
      if op_n.children.length() < 3 { return None }
      BindReq(
        ber_decode_int(op_n.children[0].raw_value).to_int(),
        bytes_to_ascii(op_n.children[1].raw_value),
        bytes_to_ascii(op_n.children[2].raw_value),
      )
    }
    1 => {
      if op_n.children.length() < 3 { return None }
      BindResp(
        ber_decode_int(op_n.children[0].raw_value).to_int(),
        bytes_to_ascii(op_n.children[1].raw_value),
        bytes_to_ascii(op_n.children[2].raw_value),
      )
    }
    3 => {
      if op_n.children.length() < 8 { return None }
      let f = match decode_filter(op_n.children[6]) {
        Some(flt) => flt
        None => return None
      }
      let attrs : Array[String] = []
      let ac = op_n.children[7].children
      for i = 0; i < ac.length(); i = i + 1 {
        attrs.push(bytes_to_ascii(ac[i].raw_value))
      }
      SearchReq(
        bytes_to_ascii(op_n.children[0].raw_value),
        ber_decode_int(op_n.children[1].raw_value).to_int(),
        ber_decode_int(op_n.children[2].raw_value).to_int(),
        ber_decode_int(op_n.children[3].raw_value).to_int(),
        ber_decode_int(op_n.children[4].raw_value).to_int(),
        op_n.children[5].raw_value.length() > 0 && op_n.children[5].raw_value[0] != b'\x00',
        f,
        attrs,
      )
    }
    4 => {
      if op_n.children.length() < 2 { return None }
      let attrs : Array[LdapAttr] = []
      let pa_list = op_n.children[1].children
      for i = 0; i < pa_list.length(); i = i + 1 {
        let pa = pa_list[i]
        if pa.children.length() >= 2 {
          let vals : Array[String] = []
          for j = 0; j < pa.children[1].children.length(); j = j + 1 {
            vals.push(bytes_to_ascii(pa.children[1].children[j].raw_value))
          }
          attrs.push({ attr_type: bytes_to_ascii(pa.children[0].raw_value), vals })
        }
      }
      SearchResEntry(bytes_to_ascii(op_n.children[0].raw_value), attrs)
    }
    5 => {
      if op_n.children.length() < 3 { return None }
      SearchResDone(
        ber_decode_int(op_n.children[0].raw_value).to_int(),
        bytes_to_ascii(op_n.children[1].raw_value),
        bytes_to_ascii(op_n.children[2].raw_value),
      )
    }
    6 => {
      if op_n.children.length() < 2 { return None }
      let changes : Array[ModifyChange] = []
      let chs = op_n.children[1].children
      for i = 0; i < chs.length(); i = i + 1 {
        let ch = chs[i]
        if ch.children.length() >= 2 && ch.children[1].children.length() >= 2 {
          let pa = ch.children[1]
          let vals : Array[String] = []
          for j = 0; j < pa.children[1].children.length(); j = j + 1 {
            vals.push(bytes_to_ascii(pa.children[1].children[j].raw_value))
          }
          changes.push({
            op: ber_decode_int(ch.children[0].raw_value).to_int(),
            attr: { attr_type: bytes_to_ascii(pa.children[0].raw_value), vals },
          })
        }
      }
      ModifyReq(bytes_to_ascii(op_n.children[0].raw_value), changes)
    }
    _ => return None
  }
  Some({ message_id: msg_id, op })
}

///|
/// RFC 4515 string filter parser: parses `(&(a=b)(|(c=x*y)(!(d=*))))` into WasmGC Filter AST.
pub fn parse_rfc4515_filter(s : String, pos_ref : Ref[Int]) -> Filter? {
  if pos_ref.val >= s.length() || s[pos_ref.val] != '(' {
    return None
  }
  pos_ref.val = pos_ref.val + 1
  if pos_ref.val >= s.length() {
    return None
  }
  let ch = s[pos_ref.val]
  if ch == '&' || ch == '|' {
    pos_ref.val = pos_ref.val + 1
    let items : Array[Filter] = []
    while pos_ref.val < s.length() && s[pos_ref.val] == '(' {
      match parse_rfc4515_filter(s, pos_ref) {
        Some(sub) => items.push(sub)
        None => return None
      }
    }
    if pos_ref.val >= s.length() || s[pos_ref.val] != ')' {
      return None
    }
    pos_ref.val = pos_ref.val + 1
    return Some(if ch == '&' { And(items) } else { Or(items) })
  }
  if ch == '!' {
    pos_ref.val = pos_ref.val + 1
    let inner = match parse_rfc4515_filter(s, pos_ref) {
      Some(sub) => sub
      None => return None
    }
    if pos_ref.val >= s.length() || s[pos_ref.val] != ')' {
      return None
    }
    pos_ref.val = pos_ref.val + 1
    return Some(Not(inner))
  }

  // Simple item: attr OP val ')'
  let start = pos_ref.val
  while pos_ref.val < s.length() && s[pos_ref.val] != ')' {
    pos_ref.val = pos_ref.val + 1
  }
  if pos_ref.val >= s.length() {
    return None
  }
  let body = s[start:pos_ref.val].to_string()
  pos_ref.val = pos_ref.val + 1

  let mut eq_idx = -1
  for i = 0; i < body.length(); i = i + 1 {
    if body[i] == '=' {
      eq_idx = i
      break
    }
  }
  if eq_idx <= 0 {
    return None
  }
  let prev_ch = body[eq_idx - 1]
  if prev_ch == '>' {
    return Some(Ge(body[0:eq_idx - 1].to_string(), body[eq_idx + 1:body.length()].to_string()))
  } else if prev_ch == '<' {
    return Some(Le(body[0:eq_idx - 1].to_string(), body[eq_idx + 1:body.length()].to_string()))
  } else if prev_ch == '~' {
    return Some(Approx(body[0:eq_idx - 1].to_string(), body[eq_idx + 1:body.length()].to_string()))
  }

  let attr = body[0:eq_idx].to_string()
  let val = body[eq_idx + 1:body.length()].to_string()
  if val == "*" {
    return Some(Present(attr))
  }
  let mut has_star = false
  for i = 0; i < val.length(); i = i + 1 {
    if val[i] == '*' {
      has_star = true
      break
    }
  }
  if !has_star {
    return Some(Eq(attr, val))
  }

  // Split by '*' into initial, any[], final
  let parts : Array[String] = []
  let mut seg_start = 0
  for i = 0; i <= val.length(); i = i + 1 {
    if i == val.length() || val[i] == '*' {
      parts.push(val[seg_start:i].to_string())
      seg_start = i + 1
    }
  }
  let ini : String? = if parts[0].length() > 0 { Some(parts[0]) } else { None }
  let fin : String? = if parts[parts.length() - 1].length() > 0 {
    Some(parts[parts.length() - 1])
  } else {
    None
  }
  let any_list : Array[String] = []
  for i = 1; i < parts.length() - 1; i = i + 1 {
    if parts[i].length() > 0 {
      any_list.push(parts[i])
    }
  }
  Some(Substr(attr, ini, any_list, fin))
}
