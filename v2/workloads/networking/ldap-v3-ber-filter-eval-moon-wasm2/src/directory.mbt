///|
/// Enterprise LDAP Directory Information Tree (DIT) generator and
/// RFC 4511 SearchRequest BER wire encoders.

pub fn build_enterprise_dit() -> Array[DirectoryEntry] {
  let entries : Array[DirectoryEntry] = []
  entries.push(
    DirectoryEntry::new("dc=glorp,dc=org", [
      ("objectClass", ["top", "domain"]),
      ("dc", ["glorp"]),
    ]),
  )
  let ous = ["people", "groups", "services", "devices"]
  for i = 0; i < ous.length(); i = i + 1 {
    entries.push(
      DirectoryEntry::new("ou=" + ous[i] + ",dc=glorp,dc=org", [
        ("objectClass", ["top", "organizationalUnit"]),
        ("ou", [ous[i]]),
      ]),
    )
  }

  let firsts = [
    "Alice", "Bob", "Carol", "Dave", "Elena", "Frank", "Grace", "Henry",
    "Iris", "Jonas", "Kira", "Liam", "Maya", "Noah", "Olivia", "Paul",
  ]
  let lasts = [
    "Vance", "Kowalski", "Patel", "Nakamura", "Okafor", "Lindqvist", "Morales",
    "Chen",
  ]
  let domains = ["eng.glorp.org", "sec.glorp.org", "ops.glorp.org", "corp.glorp.org"]
  let titles = ["Principal Engineer", "Staff SRE", "Security Architect", "NetOps Lead"]

  // 48 inetOrgPerson entries under ou=people,dc=glorp,dc=org
  for i = 0; i < 48; i = i + 1 {
    let fn_s = firsts[i % firsts.length()]
    let ln_s = lasts[(i * 3 + 1) % lasts.length()]
    let uid = ascii_lower(fn_s) + "." + ascii_lower(ln_s) + "." + i.to_string()
    let dom = domains[(i + i / 4) % domains.length()]
    let dept = (100 + (i * 37) % 400).to_string()
    let uid_num = (10000 + i).to_string()
    let gid_num = (500 + (i % 6)).to_string()
    let expire = (18500 + (i * 191) % 3000).to_string()
    let cn = fn_s + " " + ln_s
    let mail = uid + "@" + dom
    let grp = if i % 3 == 0 {
      "cn=netadmins,ou=groups,dc=glorp,dc=org"
    } else if i % 3 == 1 {
      "cn=developers,ou=groups,dc=glorp,dc=org"
    } else {
      "cn=auditors,ou=groups,dc=glorp,dc=org"
    }
    let sub_ou = if i % 2 == 0 { "ou=eng" } else { "ou=ops" }
    entries.push(
      DirectoryEntry::new(
        "uid=" + uid + "," + sub_ou + ",ou=people,dc=glorp,dc=org",
        [
          ("objectClass", ["top", "person", "organizationalPerson", "inetOrgPerson"]),
          ("uid", [uid]),
          ("cn", [cn]),
          ("sn", [ln_s]),
          ("mail", [mail]),
          ("departmentNumber", [dept]),
          ("uidNumber", [uid_num]),
          ("gidNumber", [gid_num]),
          ("shadowExpire", [expire]),
          ("title", [titles[i % titles.length()]]),
          ("memberOf", [grp]),
          ("description", ["Staff #" + i.to_string() + " zone-" + dom]),
        ],
      ),
    )
  }

  // 8 group entries
  let group_names = [
    "netadmins", "developers", "auditors", "secops", "k8s-roots", "ldap-sync",
    "vpn-users", "read-only",
  ]
  for i = 0; i < group_names.length(); i = i + 1 {
    entries.push(
      DirectoryEntry::new("cn=" + group_names[i] + ",ou=groups,dc=glorp,dc=org", [
        ("objectClass", ["top", "groupOfNames"]),
        ("cn", [group_names[i]]),
        ("gidNumber", [(500 + i).to_string()]),
        ("member", ["uid=alice.kowalski.0,ou=eng,ou=people,dc=glorp,dc=org"]),
      ]),
    )
  }

  // 8 service principals
  let svc_names = [
    "radius-auth", "kerberos-kdc", "gitlab-sso", "envoy-extauth",
    "vault-ldap", "grafana-oidc", "postfix-relay", "openvpn-gw",
  ]
  for i = 0; i < svc_names.length(); i = i + 1 {
    entries.push(
      DirectoryEntry::new("cn=" + svc_names[i] + ",ou=services,dc=glorp,dc=org", [
        ("objectClass", ["top", "applicationProcess", "simpleSecurityObject"]),
        ("cn", [svc_names[i]]),
        ("uidNumber", [(2000 + i).to_string()]),
        ("description", ["TLS mTLS bind service " + svc_names[i]]),
      ]),
    )
  }
  entries
}

///|
pub fn f_ava(tag_num : Int, attr : String, val : String) -> Array[Byte] {
  let body = concat_chunks([encode_ber_octet(attr), encode_ber_octet(val)])
  encode_ber_tlv(TAG_CLASS_CONTEXT, true, tag_num, body)
}

///|
pub fn f_eq(attr : String, val : String) -> Array[Byte] {
  f_ava(3, attr, val)
}

///|
pub fn f_ge(attr : String, val : String) -> Array[Byte] {
  f_ava(5, attr, val)
}

///|
pub fn f_le(attr : String, val : String) -> Array[Byte] {
  f_ava(6, attr, val)
}

///|
pub fn f_approx(attr : String, val : String) -> Array[Byte] {
  f_ava(8, attr, val)
}

///|
pub fn f_present(attr : String) -> Array[Byte] {
  encode_ber_tlv(TAG_CLASS_CONTEXT, false, 7, ascii_to_bytes(attr))
}

///|
pub fn f_substrings(
  attr : String,
  initial : String?,
  any_parts : Array[String],
  final_part : String?,
) -> Array[Byte] {
  let parts : Array[Array[Byte]] = []
  match initial {
    Some(s) =>
      parts.push(encode_ber_tlv(TAG_CLASS_CONTEXT, false, 0, ascii_to_bytes(s)))
    None => ()
  }
  for i = 0; i < any_parts.length(); i = i + 1 {
    parts.push(
      encode_ber_tlv(TAG_CLASS_CONTEXT, false, 1, ascii_to_bytes(any_parts[i])),
    )
  }
  match final_part {
    Some(s) =>
      parts.push(encode_ber_tlv(TAG_CLASS_CONTEXT, false, 2, ascii_to_bytes(s)))
    None => ()
  }
  let seq = encode_ber_tlv(
    TAG_CLASS_UNIVERSAL,
    true,
    UNI_SEQUENCE,
    concat_chunks(parts),
  )
  encode_ber_tlv(
    TAG_CLASS_CONTEXT,
    true,
    4,
    concat_chunks([encode_ber_octet(attr), seq]),
  )
}

///|
pub fn f_extensible(
  rule : String?,
  attr : String?,
  val : String,
  dn_attrs : Bool,
) -> Array[Byte] {
  let parts : Array[Array[Byte]] = []
  match rule {
    Some(r) =>
      parts.push(encode_ber_tlv(TAG_CLASS_CONTEXT, false, 1, ascii_to_bytes(r)))
    None => ()
  }
  match attr {
    Some(a) =>
      parts.push(encode_ber_tlv(TAG_CLASS_CONTEXT, false, 2, ascii_to_bytes(a)))
    None => ()
  }
  parts.push(encode_ber_tlv(TAG_CLASS_CONTEXT, false, 3, ascii_to_bytes(val)))
  if dn_attrs {
    parts.push(encode_ber_tlv(TAG_CLASS_CONTEXT, false, 4, [b'\xff']))
  }
  encode_ber_tlv(TAG_CLASS_CONTEXT, true, 9, concat_chunks(parts))
}

///|
pub fn f_and(items : Array[Array[Byte]]) -> Array[Byte] {
  encode_ber_tlv(TAG_CLASS_CONTEXT, true, 0, concat_chunks(items))
}

///|
pub fn f_or(items : Array[Array[Byte]]) -> Array[Byte] {
  encode_ber_tlv(TAG_CLASS_CONTEXT, true, 1, concat_chunks(items))
}

///|
pub fn f_not(inner : Array[Byte]) -> Array[Byte] {
  encode_ber_tlv(TAG_CLASS_CONTEXT, true, 2, inner)
}

///|
pub fn build_search_pdu(
  msg_id : Int,
  base_dn : String,
  scope : Int,
  size_limit : Int,
  types_only : Bool,
  filter_ber : Array[Byte],
  attrs : Array[String],
) -> Array[Byte] {
  let attr_items : Array[Array[Byte]] = []
  for i = 0; i < attrs.length(); i = i + 1 {
    attr_items.push(encode_ber_octet(attrs[i]))
  }
  let attr_seq = encode_ber_tlv(
    TAG_CLASS_UNIVERSAL,
    true,
    UNI_SEQUENCE,
    concat_chunks(attr_items),
  )
  let req_body = concat_chunks([
    encode_ber_octet(base_dn),
    encode_ber_int_tagged(UNI_ENUMERATED, scope),
    encode_ber_int_tagged(UNI_ENUMERATED, 0),
    encode_ber_int_tagged(UNI_INTEGER, size_limit),
    encode_ber_int_tagged(UNI_INTEGER, 30),
    encode_ber_bool(types_only),
    filter_ber,
    attr_seq,
  ])
  let search_op = encode_ber_tlv(
    TAG_CLASS_APPLICATION,
    true,
    LDAP_APP_SEARCH_REQUEST,
    req_body,
  )
  let msg_body = concat_chunks([
    encode_ber_int_tagged(UNI_INTEGER, msg_id),
    search_op,
  ])
  encode_ber_tlv(TAG_CLASS_UNIVERSAL, true, UNI_SEQUENCE, msg_body)
}
