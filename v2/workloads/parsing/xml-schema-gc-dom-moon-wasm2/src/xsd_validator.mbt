///|
/// Full XSD 1.0 Subset Validator + Canonical WasmGC DOM Tree Hasher.
/// Validates namespaces, sequence/choice/all content models, occurs bounds,
/// attributes (required/prohibited/fixed), primitive datatypes & facets,
/// and document-wide xs:ID uniqueness, raising XmlError::SchemaError on failure.
pub struct ValidationStats {
  mut elements_validated : Int
  mut attrs_validated : Int
  mut ids_recorded : Int
  mut text_nodes : Int
  mut cdata_nodes : Int
  mut comment_nodes : Int
  mut pi_nodes : Int
  mut dom_hash : UInt64
}

///|
fn mix_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn mix_int(h : UInt64, v : Int) -> UInt64 {
  mix_u64(h, v.to_uint64())
}

///|
fn mix_str(h : UInt64, s : String) -> UInt64 {
  let mut acc = mix_int(h, s.length())
  for i = 0; i < s.length(); i = i + 1 {
    acc = mix_int(acc, s[i].to_int())
  }
  acc
}

///|
fn trim_xml_ws(s : String) -> String {
  let n = s.length()
  let mut start = 0
  while start < n && is_xml_ws(s[start]) {
    start += 1
  }
  let mut end = n
  while end > start && is_xml_ws(s[end - 1]) {
    end -= 1
  }
  s[start:end].to_owned()
}

///|
fn is_all_ws(s : String) -> Bool {
  for i = 0; i < s.length(); i = i + 1 {
    if !is_xml_ws(s[i]) {
      return false
    }
  }
  true
}

///|
fn validate_decimal(s : String) -> Bool {
  let n = s.length()
  if n == 0 {
    return false
  }
  let mut i = 0
  if s[0] == '+' || s[0] == '-' {
    i = 1
  }
  if i >= n {
    return false
  }
  let mut digits = 0
  let mut dots = 0
  while i < n {
    let c = s[i]
    if c >= '0' && c <= '9' {
      digits += 1
    } else if c == '.' {
      dots += 1
      if dots > 1 {
        return false
      }
    } else {
      return false
    }
    i += 1
  }
  digits > 0
}

///|
fn validate_date(s : String) -> Bool {
  // YYYY-MM-DD
  if s.length() != 10 || s[4] != '-' || s[7] != '-' {
    return false
  }
  match (
    parse_int_simple(s[0:4].to_owned()),
    parse_int_simple(s[5:7].to_owned()),
    parse_int_simple(s[8:10].to_owned()),
  ) {
    (Some(y), Some(m), Some(d)) =>
      y >= 1900 && y <= 2999 && m >= 1 && m <= 12 && d >= 1 && d <= 31
    _ => false
  }
}

///|
fn validate_ncname(s : String) -> Bool {
  if s.length() == 0 {
    return false
  }
  let c0 = s[0]
  if !is_name_start(c0) || c0 == ':' {
    return false
  }
  for i = 1; i < s.length(); i = i + 1 {
    let c = s[i]
    if !is_name_char(c) || c == ':' {
      return false
    }
  }
  true
}

///|
fn validate_any_uri(s : String) -> Bool {
  if s.length() == 0 {
    return false
  }
  for i = 0; i < s.length(); i = i + 1 {
    if is_xml_ws(s[i]) {
      return false
    }
  }
  true
}

///|
fn validate_builtin_value(
  bt : BuiltinType,
  raw : String,
  path : String,
  seen_ids : @hashset.HashSet[String],
  stats : ValidationStats
) -> Int? raise XmlError {
  let v = trim_xml_ws(raw)
  match bt {
    XsString => None
    XsInteger =>
      match parse_int_simple(v) {
        Some(n) => Some(n)
        None => raise SchemaError(path, "invalid xs:integer value: " + v, 310)
      }
    XsDecimal => {
      if !validate_decimal(v) {
        raise SchemaError(path, "invalid xs:decimal value: " + v, 311)
      }
      None
    }
    XsBoolean => {
      if v != "true" && v != "false" && v != "1" && v != "0" {
        raise SchemaError(path, "invalid xs:boolean value: " + v, 312)
      }
      None
    }
    XsDate => {
      if !validate_date(v) {
        raise SchemaError(path, "invalid xs:date value: " + v, 313)
      }
      None
    }
    XsNCName => {
      if !validate_ncname(v) {
        raise SchemaError(path, "invalid xs:NCName value: " + v, 314)
      }
      None
    }
    XsAnyURI => {
      if !validate_any_uri(v) {
        raise SchemaError(path, "invalid xs:anyURI value: " + v, 315)
      }
      None
    }
    XsID => {
      if !validate_ncname(v) {
        raise SchemaError(path, "invalid xs:ID NCName: " + v, 316)
      }
      if seen_ids.contains(v) {
        raise SchemaError(path, "duplicate xs:ID value in document: " + v, 317)
      }
      seen_ids.insert(v)
      stats.ids_recorded += 1
      None
    }
  }
}

///|
fn validate_simple_def(
  st : SimpleTypeDef,
  raw : String,
  path : String,
  seen_ids : @hashset.HashSet[String],
  stats : ValidationStats
) -> Unit raise XmlError {
  let num_opt = validate_builtin_value(st.base, raw, path, seen_ids, stats)
  let v = trim_xml_ws(raw)
  if st.enums.length() > 0 {
    let mut matched = false
    for i = 0; i < st.enums.length(); i = i + 1 {
      if st.enums[i] == v {
        matched = true
        break
      }
    }
    if !matched {
      raise SchemaError(path, "value '" + v + "' not in xs:enumeration", 320)
    }
  }
  match st.min_length {
    Some(ml) =>
      if v.length() < ml {
        raise SchemaError(path, "value shorter than xs:minLength", 321)
      }
    None => ()
  }
  match st.max_length {
    Some(ml) =>
      if v.length() > ml {
        raise SchemaError(path, "value longer than xs:maxLength", 322)
      }
    None => ()
  }
  match num_opt {
    Some(n) => {
      match st.min_inclusive {
        Some(lo) =>
          if n < lo {
            raise SchemaError(path, "integer below xs:minInclusive", 323)
          }
        None => ()
      }
      match st.max_inclusive {
        Some(hi) =>
          if n > hi {
            raise SchemaError(path, "integer above xs:maxInclusive", 324)
          }
        None => ()
      }
    }
    None => ()
  }
}

///|
fn validate_simple_by_name(
  type_name : String,
  raw : String,
  path : String,
  schema : XsdSchema,
  seen_ids : @hashset.HashSet[String],
  stats : ValidationStats
) -> Unit raise XmlError {
  match schema.simple_types.get(type_name) {
    Some(st) => validate_simple_def(st, raw, path, seen_ids, stats)
    None => {
      let bt = parse_builtin_type(type_name)
      let _ = validate_builtin_value(bt, raw, path, seen_ids, stats)
    }
  }
}

///|
fn validate_attributes(
  el : ElemNode,
  decls : Array[AttrDecl],
  path : String,
  schema : XsdSchema,
  seen_ids : @hashset.HashSet[String],
  stats : ValidationStats
) -> Unit raise XmlError {
  let decl_map : @hashmap.HashMap[String, AttrDecl] = @hashmap.HashMap([])
  for i = 0; i < decls.length(); i = i + 1 {
    decl_map.set(decls[i].name, decls[i])
  }

  let present : @hashset.HashSet[String] = @hashset.HashSet([])
  for i = 0; i < el.attrs.length(); i = i + 1 {
    let a = el.attrs[i]
    // Ignore xsi:* and xml:* meta attributes
    if a.qname.ns_uri == xml_ns_uri || a.qname.ns_uri == "http://www.w3.org/2001/XMLSchema-instance" {
      continue
    }
    let aname = a.qname.local_name
    present.insert(aname)
    match decl_map.get(aname) {
      None => raise SchemaError(path, "undeclared attribute @" + aname, 330)
      Some(ad) => {
        match ad.use_kind {
          AttrProhibited => raise SchemaError(path, "prohibited attribute @" + aname, 331)
          _ => ()
        }
        match ad.fixed_val {
          Some(fv) =>
            if a.value != fv {
              raise SchemaError(path, "attribute @" + aname + " must equal fixed value " + fv, 332)
            }
          None => ()
        }
        validate_simple_by_name(ad.type_name, a.value, path + "/@" + aname, schema, seen_ids, stats)
        stats.attrs_validated += 1
      }
    }
  }

  // Enforce required attributes
  for i = 0; i < decls.length(); i = i + 1 {
    match decls[i].use_kind {
      AttrRequired =>
        if !present.contains(decls[i].name) {
          raise SchemaError(path, "missing required attribute @" + decls[i].name, 333)
        }
      _ => ()
    }
  }
}

///|
fn check_child_ns(el : ElemNode, schema : XsdSchema, path : String) -> Unit raise XmlError {
  let expected_ns = if schema.element_form_qualified { schema.target_ns } else { "" }
  if el.qname.ns_uri != expected_ns {
    raise SchemaError(
      path,
      "namespace mismatch on <" + el.qname.local_name + ">: expected '" + expected_ns + "'",
      301,
    )
  }
}

///|
fn validate_element_against_particle(
  el : ElemNode,
  particle : ElemParticle,
  path : String,
  schema : XsdSchema,
  seen_ids : @hashset.HashSet[String],
  stats : ValidationStats
) -> Unit raise XmlError {
  stats.elements_validated += 1

  // Inline complexType takes precedence, then inline simpleType, then named type_ref
  match particle.inline_complex {
    Some(ct) => {
      validate_complex_elem(el, ct, path, schema, seen_ids, stats)
      return
    }
    None => ()
  }
  match particle.inline_simple {
    Some(st) => {
      if el.child_elements().length() > 0 {
        raise SchemaError(path, "simpleType element cannot contain child elements", 340)
      }
      validate_simple_def(st, el.text_content(), path, seen_ids, stats)
      return
    }
    None => ()
  }
  if particle.type_ref != "" {
    match schema.complex_types.get(particle.type_ref) {
      Some(ct) => {
        validate_complex_elem(el, ct, path, schema, seen_ids, stats)
        return
      }
      None => {
        if el.child_elements().length() > 0 {
          raise SchemaError(path, "simpleType element cannot contain child elements", 340)
        }
        validate_simple_by_name(particle.type_ref, el.text_content(), path, schema, seen_ids, stats)
        return
      }
    }
  }
}

///|
fn validate_complex_elem(
  el : ElemNode,
  ct : ComplexTypeDef,
  path : String,
  schema : XsdSchema,
  seen_ids : @hashset.HashSet[String],
  stats : ValidationStats
) -> Unit raise XmlError {
  validate_attributes(el, ct.attrs, path, schema, seen_ids, stats)

  // Reject non-whitespace text in non-mixed element-only content models
  match ct.content {
    SimpleContent(base_ty) => {
      if el.child_elements().length() > 0 {
        raise SchemaError(path, "simpleContent cannot contain child elements", 341)
      }
      validate_simple_by_name(base_ty, el.text_content(), path, schema, seen_ids, stats)
      return
    }
    _ =>
      if !ct.mixed {
        for i = 0; i < el.children.length(); i = i + 1 {
          match el.children[i] {
            Text(t) =>
              if !is_all_ws(t) {
                raise SchemaError(path, "unexpected character data in element-only complexType", 342)
              }
            CData(t) =>
              if !is_all_ws(t) {
                raise SchemaError(path, "unexpected CDATA in element-only complexType", 342)
              }
            _ => ()
          }
        }
      }
  }

  let kids = el.child_elements()
  match ct.content {
    EmptyContent =>
      if kids.length() > 0 {
        raise SchemaError(path, "empty complexType cannot have child elements", 343)
      }
    SimpleContent(_) => ()
    SequenceModel(particles) => {
      let mut ci = 0
      for pi = 0; pi < particles.length(); pi = pi + 1 {
        let p = particles[pi]
        let mut count = 0
        while ci < kids.length() && kids[ci].qname.local_name == p.name {
          if p.max_occurs >= 0 && count >= p.max_occurs {
            raise SchemaError(path, "element <" + p.name + "> exceeds maxOccurs", 350)
          }
          let cpath = path + "/" + p.name
          check_child_ns(kids[ci], schema, cpath)
          validate_element_against_particle(kids[ci], p, cpath, schema, seen_ids, stats)
          count += 1
          ci += 1
        }
        if count < p.min_occurs {
          raise SchemaError(path, "missing required sequence element <" + p.name + "> (below minOccurs)", 351)
        }
      }
      if ci < kids.length() {
        raise SchemaError(path, "unexpected element <" + kids[ci].qname.local_name + "> in sequence", 352)
      }
    }
    ChoiceModel(particles) => {
      if kids.length() == 0 {
        let mut allows_empty = false
        for pi = 0; pi < particles.length(); pi = pi + 1 {
          if particles[pi].min_occurs == 0 {
            allows_empty = true
            break
          }
        }
        if !allows_empty {
          raise SchemaError(path, "empty xs:choice requires at least one branch", 353)
        }
      } else {
        // First child picks the active choice branch; all children must match that branch within occurs
        let chosen_name = kids[0].qname.local_name
        let mut matched_p : ElemParticle? = None
        for pi = 0; pi < particles.length(); pi = pi + 1 {
          if particles[pi].name == chosen_name {
            matched_p = Some(particles[pi])
            break
          }
        }
        match matched_p {
          None => raise SchemaError(path, "element <" + chosen_name + "> not allowed in xs:choice", 354)
          Some(p) => {
            if p.max_occurs >= 0 && kids.length() > p.max_occurs {
              raise SchemaError(path, "xs:choice branch <" + p.name + "> exceeds maxOccurs", 355)
            }
            if kids.length() < p.min_occurs {
              raise SchemaError(path, "xs:choice branch <" + p.name + "> below minOccurs", 356)
            }
            for ci = 0; ci < kids.length(); ci = ci + 1 {
              if kids[ci].qname.local_name != p.name {
                raise SchemaError(path, "mixed branches inside single xs:choice", 357)
              }
              let cpath = path + "/" + p.name
              check_child_ns(kids[ci], schema, cpath)
              validate_element_against_particle(kids[ci], p, cpath, schema, seen_ids, stats)
            }
          }
        }
      }
    }
    AllModel(particles) => {
      let pmap : @hashmap.HashMap[String, ElemParticle] = @hashmap.HashMap([])
      let counts : @hashmap.HashMap[String, Int] = @hashmap.HashMap([])
      for pi = 0; pi < particles.length(); pi = pi + 1 {
        pmap.set(particles[pi].name, particles[pi])
        counts.set(particles[pi].name, 0)
      }
      for ci = 0; ci < kids.length(); ci = ci + 1 {
        let cname = kids[ci].qname.local_name
        match pmap.get(cname) {
          None => raise SchemaError(path, "unexpected element <" + cname + "> in xs:all", 358)
          Some(p) => {
            let prev = match counts.get(cname) {
              Some(v) => v
              None => 0
            }
            let next = prev + 1
            if p.max_occurs >= 0 && next > p.max_occurs {
              raise SchemaError(path, "duplicate element <" + cname + "> exceeds maxOccurs in xs:all", 359)
            }
            counts.set(cname, next)
            let cpath = path + "/" + cname
            check_child_ns(kids[ci], schema, cpath)
            validate_element_against_particle(kids[ci], p, cpath, schema, seen_ids, stats)
          }
        }
      }
      for pi = 0; pi < particles.length(); pi = pi + 1 {
        let p = particles[pi]
        let cnt = match counts.get(p.name) {
          Some(v) => v
          None => 0
        }
        if cnt < p.min_occurs {
          raise SchemaError(path, "missing required element <" + p.name + "> in xs:all", 360)
        }
      }
    }
  }
}

///|
/// Canonical WasmGC DOM tree traversal & deterministic 64-bit FNV-1a checksum.
fn hash_dom_elem(el : ElemNode, stats : ValidationStats) -> Unit {
  let mut h = mix_int(stats.dom_hash, 0xE1)
  h = mix_str(h, el.qname.ns_uri)
  h = mix_str(h, el.qname.local_name)
  h = mix_int(h, el.attrs.length())
  for i = 0; i < el.attrs.length(); i = i + 1 {
    h = mix_str(h, el.attrs[i].qname.ns_uri)
    h = mix_str(h, el.attrs[i].qname.local_name)
    h = mix_str(h, el.attrs[i].value)
  }
  stats.dom_hash = h
  for i = 0; i < el.children.length(); i = i + 1 {
    match el.children[i] {
      Element(child) => hash_dom_elem(child, stats)
      Text(t) => {
        stats.text_nodes += 1
        let tr = trim_xml_ws(t)
        if tr.length() > 0 {
          stats.dom_hash = mix_str(mix_int(stats.dom_hash, 0x71), tr)
        }
      }
      CData(t) => {
        stats.cdata_nodes += 1
        stats.dom_hash = mix_str(mix_int(stats.dom_hash, 0x72), t)
      }
      Comment(t) => {
        stats.comment_nodes += 1
        stats.dom_hash = mix_str(mix_int(stats.dom_hash, 0x73), t)
      }
      ProcInstr(target, data) => {
        stats.pi_nodes += 1
        stats.dom_hash = mix_str(mix_str(mix_int(stats.dom_hash, 0x74), target), data)
      }
    }
  }
  stats.dom_hash = mix_int(stats.dom_hash, 0xE2)
}

///|
/// Validate a parsed WasmGC XmlDocument against a compiled XsdSchema and compute
/// its canonical DOM digest.
pub fn validate_xml_against_xsd(doc : XmlDocument, schema : XsdSchema) -> ValidationStats raise XmlError {
  let stats : ValidationStats = {
    elements_validated: 0,
    attrs_validated: 0,
    ids_recorded: 0,
    text_nodes: 0,
    cdata_nodes: 0,
    comment_nodes: 0,
    pi_nodes: 0,
    dom_hash: 14695981039346656037UL,
  }
  let root = doc.root
  let root_path = "/" + root.qname.local_name
  if root.qname.ns_uri != schema.target_ns {
    raise SchemaError(root_path, "root namespace does not match schema targetNamespace", 300)
  }
  let seen_ids : @hashset.HashSet[String] = @hashset.HashSet([])
  match schema.global_elements.get(root.qname.local_name) {
    None => raise SchemaError(root_path, "undeclared root element <" + root.qname.local_name + ">", 302)
    Some(root_particle) =>
      validate_element_against_particle(root, root_particle, root_path, schema, seen_ids, stats)
  }
  hash_dom_elem(root, stats)
  stats
}
