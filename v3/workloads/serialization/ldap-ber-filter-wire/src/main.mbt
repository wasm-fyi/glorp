///|
fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn hash_bytes(h : UInt64, b : Bytes) -> UInt64 {
  let mut acc = h
  for i = 0; i < b.length(); i = i + 1 {
    acc = fnv_mix(acc, b[i].to_int().to_uint64())
  }
  acc
}

///|
fn hash_str(h : UInt64, s : String) -> UInt64 {
  let mut acc = h
  for i = 0; i < s.length(); i = i + 1 {
    acc = fnv_mix(acc, s[i].to_int().to_uint64())
  }
  acc
}

///|
struct DirectoryEntry {
  dn : String
  attrs : Array[LdapAttr]
}

///|
fn starts_with(hay : String, prefix : String) -> Bool {
  if prefix.length() > hay.length() {
    return false
  }
  for i = 0; i < prefix.length(); i = i + 1 {
    if hay[i] != prefix[i] { return false }
  }
  true
}

///|
fn ends_with(hay : String, suffix : String) -> Bool {
  if suffix.length() > hay.length() {
    return false
  }
  let off = hay.length() - suffix.length()
  for i = 0; i < suffix.length(); i = i + 1 {
    if hay[off + i] != suffix[i] { return false }
  }
  true
}

///|
fn contains_sub_from(hay : String, needle : String, start : Int) -> Int {
  if needle.length() == 0 {
    return start
  }
  let limit = hay.length() - needle.length()
  for i = start; i <= limit; i = i + 1 {
    let mut ok = true
    for j = 0; j < needle.length(); j = j + 1 {
      if hay[i + j] != needle[j] {
        ok = false
        break
      }
    }
    if ok {
      return i + needle.length()
    }
  }
  -1
}

///|
fn parse_uint_str(s : String) -> Int {
  let mut v = 0
  for i = 0; i < s.length(); i = i + 1 {
    let c = s[i].to_int()
    if c >= 48 && c <= 57 {
      v = v * 10 + (c - 48)
    }
  }
  v
}

///|
fn eval_attr(entry : DirectoryEntry, attr_name : String, pred : (String) -> Bool) -> Bool {
  for i = 0; i < entry.attrs.length(); i = i + 1 {
    let a = entry.attrs[i]
    if a.attr_type == attr_name {
      for j = 0; j < a.vals.length(); j = j + 1 {
        if pred(a.vals[j]) {
          return true
        }
      }
    }
  }
  false
}

///|
fn eval_filter(f : Filter, entry : DirectoryEntry) -> Bool {
  match f {
    And(fs) => {
      for i = 0; i < fs.length(); i = i + 1 {
        if !eval_filter(fs[i], entry) { return false }
      }
      true
    }
    Or(fs) => {
      for i = 0; i < fs.length(); i = i + 1 {
        if eval_filter(fs[i], entry) { return true }
      }
      false
    }
    Not(inner) => !eval_filter(inner, entry)
    Eq(a, v) => eval_attr(entry, a, fn(s) { s == v })
    Approx(a, v) => eval_attr(entry, a, fn(s) { s == v })
    Present(a) => eval_attr(entry, a, fn(_s) { true })
    Ge(a, v) => {
      let target = parse_uint_str(v)
      eval_attr(entry, a, fn(s) { parse_uint_str(s) >= target })
    }
    Le(a, v) => {
      let target = parse_uint_str(v)
      eval_attr(entry, a, fn(s) { parse_uint_str(s) <= target })
    }
    Substr(a, ini, any_list, fin) =>
      eval_attr(entry, a, fn(s) {
        let mut cursor = 0
        match ini {
          Some(p) => {
            if !starts_with(s, p) { return false }
            cursor = p.length()
          }
          None => ()
        }
        for i = 0; i < any_list.length(); i = i + 1 {
          let nx = contains_sub_from(s, any_list[i], cursor)
          if nx < 0 { return false }
          cursor = nx
        }
        match fin {
          Some(suf) => cursor <= s.length() - suf.length() && ends_with(s, suf)
          None => true
        }
      })
  }
}

///|
fn build_directory() -> Array[DirectoryEntry] {
  let entries : Array[DirectoryEntry] = []
  let depts = ["eng", "infra", "sec", "ml"]
  let roles = ["admin", "sre", "dev", "auditor"]
  for i = 0; i < 32; i = i + 1 {
    let uid = "user" + i.to_string()
    let dept = depts[i % 4]
    let role = roles[i % 4]
    let status = if i % 7 == 0 { "disabled" } else { "active" }
    let uid_num = (1000 + i * 17).to_string()
    let attrs : Array[LdapAttr] = [
      { attr_type: "objectClass", vals: ["top", "person", "inetOrgPerson"] },
      { attr_type: "uid", vals: [uid] },
      { attr_type: "cn", vals: [dept + "-member-" + i.to_string()] },
      { attr_type: "mail", vals: [uid + "@" + dept + ".glorp.org"] },
      { attr_type: "ou", vals: [dept] },
      { attr_type: "role", vals: [role] },
      { attr_type: "status", vals: [status] },
      { attr_type: "uidNumber", vals: [uid_num] },
    ]
    if i % 3 == 0 {
      attrs.push({ attr_type: "sshPublicKey", vals: ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5"] })
    }
    entries.push({ dn: "uid=" + uid + ",ou=People,dc=glorp,dc=org", attrs })
  }
  entries
}

///|
pub fn benchmark() -> UInt64 {
  let dir = build_directory()
  let mut acc = 14695981039346656037UL

  // 1. BindRequest & BindResponse BER round-trip
  let bind_req : LdapMessage = {
    message_id: 1,
    op: BindReq(3, "cn=ldap-sync,dc=glorp,dc=org", "s3cr3t-bind-pw"),
  }
  let bind_wire = encode_ldap_message(bind_req)
  acc = hash_bytes(acc, bind_wire)
  match decode_ldap_message(bind_wire) {
    Some(m) => match m.op {
      BindReq(v, dn, _) => {
        if v != 3 { return 0xBAD10001UL }
        acc = hash_str(acc, dn)
      }
      _ => return 0xBAD10002UL
    }
    None => return 0xBAD10003UL
  }

  let bind_resp : LdapMessage = { message_id: 1, op: BindResp(0, "", "OK") }
  acc = hash_bytes(acc, encode_ldap_message(bind_resp))

  // 2. Parse RFC 4515 filters, encode SearchRequests, decode BER packets, evaluate directory
  let queries = [
    "(&(objectClass=inetOrgPerson)(|(ou=eng)(ou=sec))(!(status=disabled))(uidNumber>=1050)(sshPublicKey=*))",
    "(&(mail=*@infra.glorp.org)(cn=infra-*)(uidNumber<=1400))",
    "(|(role=admin)(&(role=sre)(sshPublicKey=*)))",
    "(&(objectClass=person)(!(ou=ml))(mail=user*glorp.org))",
  ]

  for qi = 0; qi < queries.length(); qi = qi + 1 {
    let pos_ref : Ref[Int] = { val: 0 }
    let flt = match parse_rfc4515_filter(queries[qi], pos_ref) {
      Some(f) => f
      None => return 0xBAD20001UL
    }
    let sreq : LdapMessage = {
      message_id: 10 + qi,
      op: SearchReq("ou=People,dc=glorp,dc=org", 2, 0, 100, 30, false, flt, ["uid", "mail", "uidNumber"]),
    }
    let sreq_wire = encode_ldap_message(sreq)
    acc = hash_bytes(acc, sreq_wire)

    let decoded_flt = match decode_ldap_message(sreq_wire) {
      Some(m) => match m.op {
        SearchReq(_, _, _, _, _, _, df, _) => df
        _ => return 0xBAD20002UL
      }
      None => return 0xBAD20003UL
    }

    let mut match_cnt = 0
    for ei = 0; ei < dir.length(); ei = ei + 1 {
      let e = dir[ei]
      if eval_filter(decoded_flt, e) {
        match_cnt = match_cnt + 1
        let res_entry : LdapMessage = {
          message_id: 10 + qi,
          op: SearchResEntry(e.dn, e.attrs),
        }
        let ew = encode_ldap_message(res_entry)
        acc = hash_bytes(acc, ew)
        match decode_ldap_message(ew) {
          Some(dm) => match dm.op {
            SearchResEntry(dn_out, attrs_out) => {
              acc = hash_str(acc, dn_out)
              acc = fnv_mix(acc, attrs_out.length().to_uint64())
            }
            _ => return 0xBAD20004UL
          }
          None => return 0xBAD20005UL
        }
      }
    }
    let done_msg : LdapMessage = {
      message_id: 10 + qi,
      op: SearchResDone(0, "", "matched=" + match_cnt.to_string()),
    }
    acc = hash_bytes(acc, encode_ldap_message(done_msg))
    acc = fnv_mix(acc, match_cnt.to_uint64())
  }

  // 3. ModifyRequest BER round-trip
  let mod_req : LdapMessage = {
    message_id: 99,
    op: ModifyReq("uid=user7,ou=People,dc=glorp,dc=org", [
      { op: 2, attr: { attr_type: "status", vals: ["active"] } },
      { op: 0, attr: { attr_type: "sshPublicKey", vals: ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5_NEW"] } },
    ]),
  }
  let mod_wire = encode_ldap_message(mod_req)
  acc = hash_bytes(acc, mod_wire)
  match decode_ldap_message(mod_wire) {
    Some(dm) => match dm.op {
      ModifyReq(dn_m, chs) => {
        acc = hash_str(acc, dn_m)
        acc = fnv_mix(acc, chs.length().to_uint64())
      }
      _ => return 0xBAD30001UL
    }
    None => return 0xBAD30002UL
  }

  acc
}
