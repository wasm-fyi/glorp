///|
/// RFC 4511/4515 LDAPv3 BER Decoder & Filter Evaluation Benchmark

fn build_search_suite(epoch : Int) -> Array[Array[Byte]] {
  let pdus : Array[Array[Byte]] = []

  // 1. Complex nested AND/OR/NOT with range & substring filters
  let f1 = f_and([
    f_eq("objectClass", "inetOrgPerson"),
    f_or([
      f_ge("departmentNumber", (250 + epoch * 10).to_string()),
      f_substrings("mail", None, ["@eng."], Some("org")),
    ]),
    f_not(f_le("shadowExpire", "19200")),
    f_present("title"),
  ])
  pdus.push(
    build_search_pdu(
      100 + epoch,
      "ou=people,dc=glorp,dc=org",
      SCOPE_WHOLE_SUBTREE,
      0,
      false,
      f1,
      ["uid", "cn", "mail", "departmentNumber"],
    ),
  )

  // 2. Multi-segment substring filter (initial + multiple any + final)
  let f2 = f_and([
    f_substrings("description", Some("Staff #"), ["zone-"], Some(".org")),
    f_or([
      f_substrings("cn", Some("A"), [" "], None),
      f_substrings("cn", Some("E"), [" "], None),
      f_substrings("cn", None, [".k", "m"], None),
    ]),
  ])
  pdus.push(
    build_search_pdu(
      200 + epoch,
      "dc=glorp,dc=org",
      SCOPE_WHOLE_SUBTREE,
      16,
      false,
      f2,
      ["uid", "cn", "description"],
    ),
  )

  // 3. Extensible match with dnAttributes = true (match OU in DN) + CaseExact rule
  let f3 = f_and([
    f_extensible(None, Some("ou"), "eng", true),
    f_or([
      f_extensible(Some("caseExactMatch"), Some("uid"), "alice.kowalski.0", false),
      f_approx("sn", "Kowalsky"),
      f_approx("sn", "Morales"),
    ]),
  ])
  pdus.push(
    build_search_pdu(
      300 + epoch,
      "ou=people,dc=glorp,dc=org",
      SCOPE_WHOLE_SUBTREE,
      0,
      false,
      f3,
      ["dn", "uid", "sn"],
    ),
  )

  // 4. SingleLevel scope over dc=glorp,dc=org
  let f4 = f_and([
    f_eq("objectClass", "organizationalUnit"),
    f_present("ou"),
  ])
  pdus.push(
    build_search_pdu(
      400 + epoch,
      "dc=glorp,dc=org",
      SCOPE_SINGLE_LEVEL,
      0,
      true,
      f4,
      [],
    ),
  )

  // 5. BaseObject exact entry lookup
  let f5 = f_or([f_eq("cn", "netadmins"), f_eq("gidNumber", "500")])
  pdus.push(
    build_search_pdu(
      500 + epoch,
      "cn=netadmins,ou=groups,dc=glorp,dc=org",
      SCOPE_BASE_OBJECT,
      1,
      false,
      f5,
      ["cn", "gidNumber", "member"],
    ),
  )

  // 6. Service principal discovery with numeric bounds and NOT
  let f6 = f_and([
    f_eq("objectClass", "simpleSecurityObject"),
    f_ge("uidNumber", "2002"),
    f_le("uidNumber", "2006"),
    f_not(f_substrings("cn", None, ["vault"], None)),
  ])
  pdus.push(
    build_search_pdu(
      600 + epoch,
      "ou=services,dc=glorp,dc=org",
      SCOPE_SINGLE_LEVEL,
      0,
      false,
      f6,
      ["cn", "uidNumber", "description"],
    ),
  )

  // 7. Deeply nested boolean tree (4 levels)
  let f7 = f_and([
    f_or([
      f_and([f_eq("gidNumber", "501"), f_ge("uidNumber", "10010")]),
      f_and([f_eq("gidNumber", "504"), f_le("uidNumber", "10040")]),
    ]),
    f_not(
      f_or([
        f_eq("memberOf", "cn=auditors,ou=groups,dc=glorp,dc=org"),
        f_substrings("mail", None, ["@corp."], None),
      ]),
    ),
  ])
  pdus.push(
    build_search_pdu(
      700 + epoch,
      "ou=people,dc=glorp,dc=org",
      SCOPE_WHOLE_SUBTREE,
      0,
      false,
      f7,
      ["uid", "gidNumber", "memberOf"],
    ),
  )

  pdus
}

///|
fn build_malformed_pdus() -> Array[Array[Byte]] {
  // 1. Truncated BER TLV
  let m1 : Array[Byte] = [b'\x30', b'\x20', b'\x02', b'\x01', b'\x01']
  // 2. Indefinite length (forbidden in DER/LDAP BER)
  let m2 : Array[Byte] = [b'\x30', b'\x80', b'\x02', b'\x01', b'\x01', b'\x00', b'\x00']
  // 3. Invalid high-tag-number (leading 0x80)
  let m3 : Array[Byte] = [b'\x3f', b'\x80', b'\x01', b'\x00']
  // 4. Malformed empty AND filter
  let bad_and = encode_ber_tlv(TAG_CLASS_CONTEXT, true, 0, [])
  let m4 = build_search_pdu(999, "dc=glorp,dc=org", SCOPE_WHOLE_SUBTREE, 0, false, bad_and, [])
  [m1, m2, m3, m4]
}

///|
pub fn benchmark() -> UInt64 {
  let dit = build_enterprise_dit()
  let mut acc = fnv1a_init()

  for epoch = 0; epoch < 6; epoch = epoch + 1 {
    let suite = build_search_suite(epoch)
    for q = 0; q < suite.length(); q = q + 1 {
      try execute_search(dit, suite[q]) catch {
        e => acc = fnv1a_u64(acc, ber_error_code(e))
      } noraise {
        stats => {
          acc = fnv1a_int(acc, stats.matched_count)
          acc = fnv1a_int(acc, stats.returned_count)
          acc = fnv1a_int(acc, stats.projected_attrs)
          acc = fnv1a_u64(acc, stats.digest)
        }
      }
    }
  }

  let malformed = build_malformed_pdus()
  for m = 0; m < malformed.length(); m = m + 1 {
    try execute_search(dit, malformed[m]) catch {
      e => acc = fnv1a_u64(acc, ber_error_code(e))
    } noraise {
      stats => acc = fnv1a_u64(acc, stats.digest)
    }
  }

  acc
}
