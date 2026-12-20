///|
/// RFC 4511/4515 LDAPv3 SearchRequest decoder, WasmGC recursive Filter AST,
/// and directory entry evaluator.

pub const LDAP_APP_SEARCH_REQUEST : Int = 3

pub const SCOPE_BASE_OBJECT : Int = 0
pub const SCOPE_SINGLE_LEVEL : Int = 1
pub const SCOPE_WHOLE_SUBTREE : Int = 2

///|
pub enum Filter {
  And(Array[Filter])
  Or(Array[Filter])
  Not(Filter)
  EqualityMatch(String, Array[Byte])
  Substrings(String, Array[Byte]?, Array[Array[Byte]], Array[Byte]?)
  GreaterOrEqual(String, Array[Byte])
  LessOrEqual(String, Array[Byte])
  Present(String)
  ApproxMatch(String, Array[Byte])
  ExtensibleMatch(String?, String?, Array[Byte], Bool)
}

///|
pub struct SearchRequest {
  message_id : Int
  base_object : String
  scope : Int
  deref_aliases : Int
  size_limit : Int
  time_limit : Int
  types_only : Bool
  filter : Filter
  attributes : Array[String]
}

///|
pub struct DirectoryEntry {
  dn : String
  dn_lower : String
  rdn_depth : Int
  attrs : @hashmap.HashMap[String, Array[Array[Byte]]]
}

///|
pub fn DirectoryEntry::new(
  dn : String,
  pairs : Array[(String, Array[String])],
) -> DirectoryEntry {
  let dn_lower = ascii_lower(dn)
  let mut commas = 0
  for i = 0; i < dn_lower.length(); i = i + 1 {
    if dn_lower[i] == ',' {
      commas = commas + 1
    }
  }
  let attrs : @hashmap.HashMap[String, Array[Array[Byte]]] = @hashmap.HashMap(
    [],
    capacity=16,
  )
  for i = 0; i < pairs.length(); i = i + 1 {
    let (k, vals) = pairs[i]
    let kl = ascii_lower(k)
    let bvals : Array[Array[Byte]] = []
    for j = 0; j < vals.length(); j = j + 1 {
      bvals.push(ascii_to_bytes(vals[j]))
    }
    attrs.set(kl, bvals)
  }
  { dn, dn_lower, rdn_depth: commas + 1, attrs }
}

///|
fn decode_ava(cur : BerCursor) -> (String, Array[Byte]) raise BerError {
  let attr = ascii_lower(bytes_to_ascii(cur.read_octet_string()))
  let val = cur.read_octet_string()
  if cur.has_more() {
    raise MalformedFilter
  }
  (attr, val)
}

///|
fn decode_substrings(cur : BerCursor) -> Filter raise BerError {
  let attr = ascii_lower(bytes_to_ascii(cur.read_octet_string()))
  let (seq_tag, seq_cur) = cur.read_tlv()
  if seq_tag.tag_class != TAG_CLASS_UNIVERSAL ||
    !seq_tag.constructed ||
    seq_tag.tag_num != UNI_SEQUENCE {
    raise UnexpectedClass
  }
  let mut initial : Array[Byte]? = None
  let any_parts : Array[Array[Byte]] = []
  let mut final_part : Array[Byte]? = None
  while seq_cur.has_more() {
    let (part_tag, part_cur) = seq_cur.read_tlv()
    if part_tag.tag_class != TAG_CLASS_CONTEXT || part_tag.constructed {
      raise MalformedFilter
    }
    let val = part_cur.read_bytes_body()
    match part_tag.tag_num {
      0 => {
        if initial is Some(_) || any_parts.length() > 0 || final_part is Some(_) {
          raise MalformedFilter
        }
        initial = Some(val)
      }
      1 => {
        if final_part is Some(_) {
          raise MalformedFilter
        }
        any_parts.push(val)
      }
      2 => {
        if final_part is Some(_) {
          raise MalformedFilter
        }
        final_part = Some(val)
      }
      _ => raise MalformedFilter
    }
  }
  if initial is None && any_parts.length() == 0 && final_part is None {
    raise MalformedFilter
  }
  Substrings(attr, initial, any_parts, final_part)
}

///|
fn decode_extensible(cur : BerCursor) -> Filter raise BerError {
  let mut matching_rule : String? = None
  let mut attr_type : String? = None
  let mut match_value : Array[Byte]? = None
  let mut dn_attributes = false
  while cur.has_more() {
    let (t, sub) = cur.read_tlv()
    if t.tag_class != TAG_CLASS_CONTEXT || t.constructed {
      raise MalformedFilter
    }
    match t.tag_num {
      1 => matching_rule = Some(ascii_lower(bytes_to_ascii(sub.read_bytes_body())))
      2 => attr_type = Some(ascii_lower(bytes_to_ascii(sub.read_bytes_body())))
      3 => match_value = Some(sub.read_bytes_body())
      4 => {
        if sub.remaining() != 1 {
          raise Overflow
        }
        dn_attributes = sub.read_byte().to_int() != 0
      }
      _ => raise MalformedFilter
    }
  }
  match match_value {
    Some(mv) => ExtensibleMatch(matching_rule, attr_type, mv, dn_attributes)
    None => raise MalformedFilter
  }
}

///|
pub fn decode_filter(cur : BerCursor, depth : Int) -> Filter raise BerError {
  if depth > 32 {
    raise Overflow
  }
  let (tag, body) = cur.read_tlv()
  if tag.tag_class != TAG_CLASS_CONTEXT {
    raise MalformedFilter
  }
  match tag.tag_num {
    0 => {
      if !tag.constructed {
        raise MalformedFilter
      }
      let items : Array[Filter] = []
      while body.has_more() {
        items.push(decode_filter(body, depth + 1))
      }
      if items.length() == 0 {
        raise MalformedFilter
      }
      And(items)
    }
    1 => {
      if !tag.constructed {
        raise MalformedFilter
      }
      let items : Array[Filter] = []
      while body.has_more() {
        items.push(decode_filter(body, depth + 1))
      }
      if items.length() == 0 {
        raise MalformedFilter
      }
      Or(items)
    }
    2 => {
      if !tag.constructed {
        raise MalformedFilter
      }
      let inner = decode_filter(body, depth + 1)
      if body.has_more() {
        raise MalformedFilter
      }
      Not(inner)
    }
    3 => {
      if !tag.constructed {
        raise MalformedFilter
      }
      let (a, v) = decode_ava(body)
      EqualityMatch(a, v)
    }
    4 => {
      if !tag.constructed {
        raise MalformedFilter
      }
      decode_substrings(body)
    }
    5 => {
      if !tag.constructed {
        raise MalformedFilter
      }
      let (a, v) = decode_ava(body)
      GreaterOrEqual(a, v)
    }
    6 => {
      if !tag.constructed {
        raise MalformedFilter
      }
      let (a, v) = decode_ava(body)
      LessOrEqual(a, v)
    }
    7 => {
      if tag.constructed {
        raise MalformedFilter
      }
      Present(ascii_lower(bytes_to_ascii(body.read_bytes_body())))
    }
    8 => {
      if !tag.constructed {
        raise MalformedFilter
      }
      let (a, v) = decode_ava(body)
      ApproxMatch(a, v)
    }
    9 => {
      if !tag.constructed {
        raise MalformedFilter
      }
      decode_extensible(body)
    }
    _ => raise MalformedFilter
  }
}

///|
pub fn decode_search_request(pdu : Array[Byte]) -> SearchRequest raise BerError {
  let root = BerCursor::new(pdu)
  let (msg_tag, msg_cur) = root.read_tlv()
  if msg_tag.tag_class != TAG_CLASS_UNIVERSAL ||
    !msg_tag.constructed ||
    msg_tag.tag_num != UNI_SEQUENCE {
    raise UnexpectedClass
  }
  let message_id = msg_cur.read_integer()
  let (op_tag, op_cur) = msg_cur.read_tlv()
  if op_tag.tag_class != TAG_CLASS_APPLICATION ||
    !op_tag.constructed ||
    op_tag.tag_num != LDAP_APP_SEARCH_REQUEST {
    raise UnexpectedClass
  }
  let base_object = ascii_lower(bytes_to_ascii(op_cur.read_octet_string()))
  let scope = op_cur.read_integer()
  if scope < 0 || scope > 2 {
    raise MalformedFilter
  }
  let deref_aliases = op_cur.read_integer()
  let size_limit = op_cur.read_integer()
  let time_limit = op_cur.read_integer()
  let types_only = op_cur.read_bool()
  let filter = decode_filter(op_cur, 0)
  let (attrs_tag, attrs_cur) = op_cur.read_tlv()
  if attrs_tag.tag_class != TAG_CLASS_UNIVERSAL ||
    !attrs_tag.constructed ||
    attrs_tag.tag_num != UNI_SEQUENCE {
    raise UnexpectedClass
  }
  let attributes : Array[String] = []
  while attrs_cur.has_more() {
    attributes.push(ascii_lower(bytes_to_ascii(attrs_cur.read_octet_string())))
  }
  {
    message_id,
    base_object,
    scope,
    deref_aliases,
    size_limit,
    time_limit,
    types_only,
    filter,
    attributes,
  }
}

///|
fn fold_ascii_byte(b : Byte) -> Int {
  let v = b.to_int()
  if v >= 65 && v <= 90 {
    v + 32
  } else {
    v
  }
}

///|
fn bytes_eq_ci(a : Array[Byte], b : Array[Byte]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i = 0; i < a.length(); i = i + 1 {
    if fold_ascii_byte(a[i]) != fold_ascii_byte(b[i]) {
      return false
    }
  }
  true
}

///|
fn bytes_cmp_ci(a : Array[Byte], b : Array[Byte]) -> Int {
  let na = parse_ascii_int(a)
  let nb = parse_ascii_int(b)
  match (na, nb) {
    (Some(ia), Some(ib)) => if ia < ib { -1 } else if ia > ib { 1 } else { 0 }
    _ => {
      let min_len = if a.length() < b.length() { a.length() } else { b.length() }
      for i = 0; i < min_len; i = i + 1 {
        let ca = fold_ascii_byte(a[i])
        let cb = fold_ascii_byte(b[i])
        if ca < cb {
          return -1
        }
        if ca > cb {
          return 1
        }
      }
      if a.length() < b.length() {
        -1
      } else if a.length() > b.length() {
        1
      } else {
        0
      }
    }
  }
}

///|
fn parse_ascii_int(a : Array[Byte]) -> Int? {
  if a.length() == 0 || a.length() > 9 {
    return None
  }
  let mut idx = 0
  let mut neg = false
  if a[0] == b'-' {
    if a.length() == 1 {
      return None
    }
    neg = true
    idx = 1
  }
  let mut acc = 0
  while idx < a.length() {
    let c = a[idx].to_int()
    if c < 48 || c > 57 {
      return None
    }
    acc = acc * 10 + (c - 48)
    idx = idx + 1
  }
  Some(if neg { -acc } else { acc })
}

///|
fn match_at(hay : Array[Byte], offset : Int, needle : Array[Byte]) -> Bool {
  if offset + needle.length() > hay.length() {
    return false
  }
  for i = 0; i < needle.length(); i = i + 1 {
    if fold_ascii_byte(hay[offset + i]) != fold_ascii_byte(needle[i]) {
      return false
    }
  }
  true
}

///|
fn match_substrings(
  val : Array[Byte],
  initial : Array[Byte]?,
  any_parts : Array[Array[Byte]],
  final_part : Array[Byte]?,
) -> Bool {
  let mut cursor = 0
  match initial {
    Some(init) => {
      if !match_at(val, 0, init) {
        return false
      }
      cursor = init.length()
    }
    None => ()
  }
  let min_tail = match final_part {
    Some(fin) => fin.length()
    None => 0
  }
  for p = 0; p < any_parts.length(); p = p + 1 {
    let pat = any_parts[p]
    let limit = val.length() - min_tail - pat.length()
    let mut found = -1
    let mut pos = cursor
    while pos <= limit {
      if match_at(val, pos, pat) {
        found = pos
        break
      }
      pos = pos + 1
    }
    if found < 0 {
      return false
    }
    cursor = found + pat.length()
  }
  match final_part {
    Some(fin) => {
      if val.length() - cursor < fin.length() {
        return false
      }
      match_at(val, val.length() - fin.length(), fin)
    }
    None => true
  }
}

///|
fn approx_norm_hash(a : Array[Byte]) -> UInt64 {
  // Collapse whitespace/punctuation and fold vowels for RFC 4511 approx match
  let mut h = fnv1a_init()
  let mut prev_cons = 0
  for i = 0; i < a.length(); i = i + 1 {
    let c = fold_ascii_byte(a[i])
    let is_alnum = (c >= 97 && c <= 122) || (c >= 48 && c <= 57)
    if !is_alnum {
      continue
    }
    let mapped = if c == 97 || c == 101 || c == 105 || c == 111 || c == 117 || c == 121 {
      97 // fold vowels
    } else if c == 112 || c == 98 {
      98
    } else if c == 99 || c == 107 || c == 113 {
      107
    } else if c == 100 || c == 116 {
      100
    } else if c == 115 || c == 122 {
      115
    } else {
      c
    }
    if mapped != prev_cons {
      h = fnv1a_int(h, mapped)
      prev_cons = mapped
    }
  }
  h
}

///|
fn check_dn_components(entry : DirectoryEntry, attr_filter : String?, val : Array[Byte]) -> Bool {
  // Split entry.dn_lower by ',' and match RDN `attr=value`
  let s = entry.dn_lower
  let val_str = ascii_lower(bytes_to_ascii(val))
  let mut start = 0
  let n = s.length()
  while start <= n {
    let mut comma = n
    for i = start; i < n; i = i + 1 {
      if s[i] == ',' {
        comma = i
        break
      }
    }
    let mut eq = -1
    for i = start; i < comma; i = i + 1 {
      if s[i] == '=' {
        eq = i
        break
      }
    }
    if eq > start {
      let key_sb = StringBuilder()
      for i = start; i < eq; i = i + 1 {
        key_sb.write_char(Int::unsafe_to_char(s[i].to_int()))
      }
      let rdn_val_sb = StringBuilder()
      for i = eq + 1; i < comma; i = i + 1 {
        rdn_val_sb.write_char(Int::unsafe_to_char(s[i].to_int()))
      }
      let key_ok = match attr_filter {
        Some(af) => key_sb.to_string() == af
        None => true
      }
      if key_ok && rdn_val_sb.to_string() == val_str {
        return true
      }
    }
    start = comma + 1
  }
  false
}

///|
pub fn eval_filter(f : Filter, entry : DirectoryEntry) -> Bool {
  match f {
    And(children) => {
      for i = 0; i < children.length(); i = i + 1 {
        if !eval_filter(children[i], entry) {
          return false
        }
      }
      true
    }
    Or(children) => {
      for i = 0; i < children.length(); i = i + 1 {
        if eval_filter(children[i], entry) {
          return true
        }
      }
      false
    }
    Not(inner) => !eval_filter(inner, entry)
    Present(attr) => {
      if attr == "objectclass" || entry.attrs.contains(attr) {
        true
      } else {
        false
      }
    }
    EqualityMatch(attr, target) =>
      match entry.attrs.get(attr) {
        Some(vals) => {
          for i = 0; i < vals.length(); i = i + 1 {
            if bytes_eq_ci(vals[i], target) {
              return true
            }
          }
          false
        }
        None => false
      }
    Substrings(attr, initial, any_parts, final_part) =>
      match entry.attrs.get(attr) {
        Some(vals) => {
          for i = 0; i < vals.length(); i = i + 1 {
            if match_substrings(vals[i], initial, any_parts, final_part) {
              return true
            }
          }
          false
        }
        None => false
      }
    GreaterOrEqual(attr, target) =>
      match entry.attrs.get(attr) {
        Some(vals) => {
          for i = 0; i < vals.length(); i = i + 1 {
            if bytes_cmp_ci(vals[i], target) >= 0 {
              return true
            }
          }
          false
        }
        None => false
      }
    LessOrEqual(attr, target) =>
      match entry.attrs.get(attr) {
        Some(vals) => {
          for i = 0; i < vals.length(); i = i + 1 {
            if bytes_cmp_ci(vals[i], target) <= 0 {
              return true
            }
          }
          false
        }
        None => false
      }
    ApproxMatch(attr, target) => {
      let th = approx_norm_hash(target)
      match entry.attrs.get(attr) {
        Some(vals) => {
          for i = 0; i < vals.length(); i = i + 1 {
            if approx_norm_hash(vals[i]) == th {
              return true
            }
          }
          false
        }
        None => false
      }
    }
    ExtensibleMatch(rule, attr_opt, target, dn_attrs) => {
      let check_val = fn(v : Array[Byte]) -> Bool {
        match rule {
          Some(r) =>
            if r == "2.5.13.5" || r == "caseexactmatch" {
              if v.length() != target.length() {
                false
              } else {
                let mut eq = true
                for i = 0; i < v.length(); i = i + 1 {
                  if v[i] != target[i] {
                    eq = false
                    break
                  }
                }
                eq
              }
            } else {
              bytes_eq_ci(v, target)
            }
          None => bytes_eq_ci(v, target)
        }
      }
      let matched_attr = match attr_opt {
        Some(attr) =>
          match entry.attrs.get(attr) {
            Some(vals) => {
              let mut hit = false
              for i = 0; i < vals.length(); i = i + 1 {
                if check_val(vals[i]) {
                  hit = true
                  break
                }
              }
              hit
            }
            None => false
          }
        None => {
          let mut hit = false
          entry.attrs.each(fn(_k, vals) {
            if !hit {
              for i = 0; i < vals.length(); i = i + 1 {
                if check_val(vals[i]) {
                  hit = true
                  break
                }
              }
            }
          })
          hit
        }
      }
      if matched_attr {
        true
      } else if dn_attrs {
        check_dn_components(entry, attr_opt, target)
      } else {
        false
      }
    }
  }
}

///|
fn count_rdn_depth(dn : String) -> Int {
  if dn.length() == 0 {
    return 0
  }
  let mut c = 1
  for i = 0; i < dn.length(); i = i + 1 {
    if dn[i] == ',' {
      c = c + 1
    }
  }
  c
}

///|
fn ends_with_dn(dn : String, base : String) -> Bool {
  if base.length() == 0 {
    return true
  }
  if dn.length() < base.length() {
    return false
  }
  if dn.length() == base.length() {
    return dn == base
  }
  let offset = dn.length() - base.length()
  if dn[offset - 1] != ',' {
    return false
  }
  for i = 0; i < base.length(); i = i + 1 {
    if dn[offset + i] != base[i] {
      return false
    }
  }
  true
}

///|
fn in_scope(entry : DirectoryEntry, base : String, scope : Int) -> Bool {
  if !ends_with_dn(entry.dn_lower, base) {
    return false
  }
  let base_depth = count_rdn_depth(base)
  match scope {
    0 => entry.dn_lower == base
    1 => entry.rdn_depth == base_depth + 1
    _ => true
  }
}

///|
pub struct SearchStats {
  matched_count : Int
  returned_count : Int
  projected_attrs : Int
  digest : UInt64
}

///|
pub fn execute_search(
  entries : Array[DirectoryEntry],
  pdu : Array[Byte],
) -> SearchStats raise BerError {
  let req = decode_search_request(pdu)
  let mut matched = 0
  let mut returned = 0
  let mut projected = 0
  let mut h = fnv1a_int(fnv1a_init(), req.message_id)
  h = fnv1a_int(h, req.scope)
  let limit = if req.size_limit <= 0 { 1000000 } else { req.size_limit }
  for i = 0; i < entries.length(); i = i + 1 {
    let e = entries[i]
    if !in_scope(e, req.base_object, req.scope) {
      continue
    }
    if eval_filter(req.filter, e) {
      matched = matched + 1
      if returned < limit {
        returned = returned + 1
        h = fnv1a_string(h, e.dn)
        if req.attributes.length() == 0 {
          e.attrs.each(fn(k, vals) {
            projected = projected + vals.length()
            h = fnv1a_string(h, k)
            if !req.types_only {
              for v = 0; v < vals.length(); v = v + 1 {
                h = fnv1a_int(h, vals[v].length())
              }
            }
          })
        } else {
          for a = 0; a < req.attributes.length(); a = a + 1 {
            let aname = req.attributes[a]
            match e.attrs.get(aname) {
              Some(vals) => {
                projected = projected + vals.length()
                h = fnv1a_string(h, aname)
                if !req.types_only {
                  for v = 0; v < vals.length(); v = v + 1 {
                    for b = 0; b < vals[v].length(); b = b + 1 {
                      h = fnv1a_int(h, vals[v][b].to_int())
                    }
                  }
                }
              }
              None => ()
            }
          }
        }
      }
    }
  }
  {
    matched_count: matched,
    returned_count: returned,
    projected_attrs: projected,
    digest: h,
  }
}
