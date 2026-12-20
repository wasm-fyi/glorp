///|
/// XSD 1.0 Subset Schema Model & Compiler (compiles real `<xs:schema>` WasmGC DOMs
/// into typed content models, simpleType restriction facets, and attribute rules).
let xsd_ns : String = "http://www.w3.org/2001/XMLSchema"

///|
pub enum BuiltinType {
  XsString
  XsInteger
  XsDecimal
  XsBoolean
  XsDate
  XsNCName
  XsAnyURI
  XsID
}

///|
pub struct SimpleTypeDef {
  name : String
  base : BuiltinType
  enums : Array[String]
  min_inclusive : Int?
  max_inclusive : Int?
  min_length : Int?
  max_length : Int?
}

///|
pub enum AttrUse {
  AttrOptional
  AttrRequired
  AttrProhibited
}

///|
pub struct AttrDecl {
  name : String
  type_name : String
  use_kind : AttrUse
  fixed_val : String?
  default_val : String?
}

///|
pub struct ElemParticle {
  name : String
  type_ref : String
  inline_complex : ComplexTypeDef?
  inline_simple : SimpleTypeDef?
  min_occurs : Int
  max_occurs : Int // -1 means unbounded
}

///|
pub enum ContentModel {
  EmptyContent
  SimpleContent(String)
  SequenceModel(Array[ElemParticle])
  ChoiceModel(Array[ElemParticle])
  AllModel(Array[ElemParticle])
}

///|
pub struct ComplexTypeDef {
  name : String
  mixed : Bool
  content : ContentModel
  attrs : Array[AttrDecl]
}

///|
pub struct XsdSchema {
  target_ns : String
  element_form_qualified : Bool
  simple_types : @hashmap.HashMap[String, SimpleTypeDef]
  complex_types : @hashmap.HashMap[String, ComplexTypeDef]
  global_elements : @hashmap.HashMap[String, ElemParticle]
}

///|
fn strip_qname_prefix(raw : String) -> String {
  for i = 0; i < raw.length(); i = i + 1 {
    if raw[i] == ':' {
      return raw[i + 1:raw.length()].to_owned()
    }
  }
  raw
}

///|
fn parse_int_simple(s : String) -> Int? {
  let n = s.length()
  if n == 0 {
    return None
  }
  let mut i = 0
  let mut neg = false
  if s[0] == '-' {
    neg = true
    i = 1
  } else if s[0] == '+' {
    i = 1
  }
  if i >= n {
    return None
  }
  let mut acc = 0
  while i < n {
    let c = s[i]
    if c < '0' || c > '9' {
      return None
    }
    acc = acc * 10 + (c.to_int() - '0'.to_int())
    i += 1
  }
  Some(if neg { -acc } else { acc })
}

///|
fn parse_occurs(opt : String?, default_val : Int) -> Int raise XmlError {
  match opt {
    None => default_val
    Some(v) =>
      if v == "unbounded" {
        -1
      } else {
        match parse_int_simple(v) {
          Some(n) => if n >= 0 { n } else { raise SchemaError("<xs:schema>", "negative occurs: " + v, 201) }
          None => raise SchemaError("<xs:schema>", "invalid occurs value: " + v, 201)
        }
      }
  }
}

///|
fn parse_builtin_type(raw : String) -> BuiltinType {
  match strip_qname_prefix(raw) {
    "integer" | "int" | "long" | "positiveInteger" | "nonNegativeInteger" => XsInteger
    "decimal" | "float" | "double" => XsDecimal
    "boolean" => XsBoolean
    "date" => XsDate
    "NCName" => XsNCName
    "anyURI" => XsAnyURI
    "ID" => XsID
    _ => XsString
  }
}

///|
fn compile_simple_type(el : ElemNode) -> SimpleTypeDef {
  let name = match el.get_attr("name") {
    Some(n) => n
    None => ""
  }
  let mut base = XsString
  let enums : Array[String] = []
  let mut min_inclusive : Int? = None
  let mut max_inclusive : Int? = None
  let mut min_length : Int? = None
  let mut max_length : Int? = None

  let kids = el.child_elements()
  for i = 0; i < kids.length(); i = i + 1 {
    let k = kids[i]
    if k.qname.ns_uri == xsd_ns && k.qname.local_name == "restriction" {
      match k.get_attr("base") {
        Some(b) => base = parse_builtin_type(b)
        None => ()
      }
      let facets = k.child_elements()
      for j = 0; j < facets.length(); j = j + 1 {
        let f = facets[j]
        if f.qname.ns_uri != xsd_ns {
          continue
        }
        let fval = match f.get_attr("value") {
          Some(v) => v
          None => ""
        }
        match f.qname.local_name {
          "enumeration" => enums.push(fval)
          "minInclusive" => min_inclusive = parse_int_simple(fval)
          "maxInclusive" => max_inclusive = parse_int_simple(fval)
          "minLength" => min_length = parse_int_simple(fval)
          "maxLength" => max_length = parse_int_simple(fval)
          _ => ()
        }
      }
    }
  }
  { name, base, enums, min_inclusive, max_inclusive, min_length, max_length }
}

///|
fn compile_attr_decl(el : ElemNode) -> AttrDecl raise XmlError {
  let name = match el.get_attr("name") {
    Some(n) => n
    None => raise SchemaError("<xs:attribute>", "attribute missing name", 202)
  }
  let type_name = match el.get_attr("type") {
    Some(t) => strip_qname_prefix(t)
    None => "string"
  }
  let use_kind = match el.get_attr("use") {
    Some("required") => AttrRequired
    Some("prohibited") => AttrProhibited
    _ => AttrOptional
  }
  let fixed_val = el.get_attr("fixed")
  let default_val = el.get_attr("default")
  { name, type_name, use_kind, fixed_val, default_val }
}

///|
fn compile_elem_particle(el : ElemNode) -> ElemParticle raise XmlError {
  let name = match el.get_attr("name") {
    Some(n) => n
    None => raise SchemaError("<xs:element>", "element declaration missing name", 203)
  }
  let type_ref = match el.get_attr("type") {
    Some(t) => strip_qname_prefix(t)
    None => ""
  }
  let min_occurs = parse_occurs(el.get_attr("minOccurs"), 1)
  let max_occurs = parse_occurs(el.get_attr("maxOccurs"), 1)
  let mut inline_complex : ComplexTypeDef? = None
  let mut inline_simple : SimpleTypeDef? = None

  let kids = el.child_elements()
  for i = 0; i < kids.length(); i = i + 1 {
    let k = kids[i]
    if k.qname.ns_uri == xsd_ns && k.qname.local_name == "complexType" {
      inline_complex = Some(compile_complex_type(k))
    } else if k.qname.ns_uri == xsd_ns && k.qname.local_name == "simpleType" {
      inline_simple = Some(compile_simple_type(k))
    }
  }
  { name, type_ref, inline_complex, inline_simple, min_occurs, max_occurs }
}

///|
fn compile_particle_group(group_el : ElemNode) -> Array[ElemParticle] raise XmlError {
  let out : Array[ElemParticle] = []
  let kids = group_el.child_elements()
  for i = 0; i < kids.length(); i = i + 1 {
    let k = kids[i]
    if k.qname.ns_uri == xsd_ns && k.qname.local_name == "element" {
      out.push(compile_elem_particle(k))
    }
  }
  out
}

///|
fn compile_complex_type(el : ElemNode) -> ComplexTypeDef raise XmlError {
  let name = match el.get_attr("name") {
    Some(n) => n
    None => ""
  }
  let mixed = match el.get_attr("mixed") {
    Some("true") => true
    _ => false
  }
  let mut content = EmptyContent
  let attrs : Array[AttrDecl] = []

  let kids = el.child_elements()
  for i = 0; i < kids.length(); i = i + 1 {
    let k = kids[i]
    if k.qname.ns_uri != xsd_ns {
      continue
    }
    match k.qname.local_name {
      "sequence" => content = SequenceModel(compile_particle_group(k))
      "choice" => content = ChoiceModel(compile_particle_group(k))
      "all" => content = AllModel(compile_particle_group(k))
      "attribute" => attrs.push(compile_attr_decl(k))
      "simpleContent" => {
        let skids = k.child_elements()
        for j = 0; j < skids.length(); j = j + 1 {
          let sk = skids[j]
          if sk.qname.ns_uri == xsd_ns && sk.qname.local_name == "extension" {
            let base = match sk.get_attr("base") {
              Some(b) => strip_qname_prefix(b)
              None => "string"
            }
            content = SimpleContent(base)
            let ekids = sk.child_elements()
            for m = 0; m < ekids.length(); m = m + 1 {
              if ekids[m].qname.ns_uri == xsd_ns && ekids[m].qname.local_name == "attribute" {
                attrs.push(compile_attr_decl(ekids[m]))
              }
            }
          }
        }
      }
      _ => ()
    }
  }
  { name, mixed, content, attrs }
}

///|
/// Parse an XSD XML document into a WasmGC DOM and compile it into an XsdSchema.
pub fn compile_xsd(xsd_src : String) -> XsdSchema raise XmlError {
  let doc = parse_xml(xsd_src)
  let root = doc.root
  if root.qname.ns_uri != xsd_ns || root.qname.local_name != "schema" {
    raise SchemaError("/", "XSD root must be {http://www.w3.org/2001/XMLSchema}schema", 200)
  }
  let target_ns = match root.get_attr("targetNamespace") {
    Some(ns) => ns
    None => ""
  }
  let element_form_qualified = match root.get_attr("elementFormDefault") {
    Some("qualified") => true
    _ => false
  }
  let simple_types : @hashmap.HashMap[String, SimpleTypeDef] = @hashmap.HashMap([])
  let complex_types : @hashmap.HashMap[String, ComplexTypeDef] = @hashmap.HashMap([])
  let global_elements : @hashmap.HashMap[String, ElemParticle] = @hashmap.HashMap([])

  let kids = root.child_elements()
  for i = 0; i < kids.length(); i = i + 1 {
    let k = kids[i]
    if k.qname.ns_uri != xsd_ns {
      continue
    }
    match k.qname.local_name {
      "simpleType" => {
        let st = compile_simple_type(k)
        simple_types.set(st.name, st)
      }
      "complexType" => {
        let ct = compile_complex_type(k)
        complex_types.set(ct.name, ct)
      }
      "element" => {
        let ep = compile_elem_particle(k)
        global_elements.set(ep.name, ep)
      }
      _ => ()
    }
  }

  { target_ns, element_form_qualified, simple_types, complex_types, global_elements }
}
