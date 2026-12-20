///|
/// Typed exception hierarchy for XML 1.0 well-formedness, namespace scoping,
/// and XSD 1.0 subset content-model / datatype validation errors.
pub suberror XmlError {
  WellFormedError(String, Int, Int)
  SchemaError(String, String, Int)
}

///|
/// Namespace-resolved XML Qualified Name.
pub struct QName {
  prefix : String
  local_name : String
  ns_uri : String
}

///|
/// WasmGC XML Attribute node.
pub struct Attr {
  qname : QName
  value : String
}

///|
/// WasmGC XML Element node with resolved QName, attributes, local xmlns declarations,
/// and ordered child DOM nodes.
pub struct ElemNode {
  qname : QName
  attrs : Array[Attr]
  ns_decls : Array[(String, String)]
  children : Array[DomNode]
  line : Int
}

///|
/// WasmGC algebraic DOM tree node.
pub enum DomNode {
  Element(ElemNode)
  Text(String)
  CData(String)
  Comment(String)
  ProcInstr(String, String)
}

///|
/// Parsed XML 1.0 Document root container.
pub struct XmlDocument {
  version : String
  encoding : String
  root : ElemNode
  node_count : Int
}

///|
pub fn ElemNode::get_attr(self : ElemNode, local_name : String) -> String? {
  for i = 0; i < self.attrs.length(); i = i + 1 {
    if self.attrs[i].qname.ns_uri == "" && self.attrs[i].qname.local_name == local_name {
      return Some(self.attrs[i].value)
    }
  }
  None
}

///|
pub fn ElemNode::child_elements(self : ElemNode) -> Array[ElemNode] {
  let out : Array[ElemNode] = []
  for i = 0; i < self.children.length(); i = i + 1 {
    match self.children[i] {
      Element(el) => out.push(el)
      _ => ()
    }
  }
  out
}

///|
pub fn ElemNode::text_content(self : ElemNode) -> String {
  let buf = StringBuilder(capacity=32)
  for i = 0; i < self.children.length(); i = i + 1 {
    match self.children[i] {
      Text(t) => buf.write_string(t)
      CData(t) => buf.write_string(t)
      _ => ()
    }
  }
  buf.to_string()
}
