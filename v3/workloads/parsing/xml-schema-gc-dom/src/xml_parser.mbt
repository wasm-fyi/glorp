///|
/// Namespace-aware XML 1.0 Recursive-Descent Parser producing WasmGC DOM trees.
/// Enforces XML 1.0 well-formedness & XML Namespaces 1.0 scoping rules, raising
/// XmlError::WellFormedError on any syntax, entity, or namespace violation.
let xml_ns_uri : String = "http://www.w3.org/XML/1998/namespace"

///|
let xmlns_ns_uri : String = "http://www.w3.org/2000/xmlns/"

///|
priv struct XmlParser {
  src : String
  len : Int
  mut pos : Int
  mut line : Int
  mut col : Int
  mut node_count : Int
  ns_stack : Array[@hashmap.HashMap[String, String]]
}

///|
fn XmlParser::new(src : String) -> XmlParser {
  let root_ns : @hashmap.HashMap[String, String] = @hashmap.HashMap([])
  root_ns.set("xml", xml_ns_uri)
  root_ns.set("", "")
  { src, len: src.length(), pos: 0, line: 1, col: 1, node_count: 0, ns_stack: [root_ns] }
}

///|
fn XmlParser::eof(self : XmlParser) -> Bool {
  self.pos >= self.len
}

///|
fn XmlParser::peek(self : XmlParser) -> UInt16 {
  if self.pos < self.len { self.src[self.pos] } else { 0 }
}

///|
fn XmlParser::advance(self : XmlParser) -> UInt16 {
  let c = self.src[self.pos]
  self.pos += 1
  if c == '\n' {
    self.line += 1
    self.col = 1
  } else {
    self.col += 1
  }
  c
}

///|
fn XmlParser::starts_with(self : XmlParser, pat : String) -> Bool {
  let plen = pat.length()
  if self.pos + plen > self.len {
    return false
  }
  for i = 0; i < plen; i = i + 1 {
    if self.src[self.pos + i] != pat[i] {
      return false
    }
  }
  true
}

///|
fn XmlParser::consume_str(self : XmlParser, pat : String) -> Unit {
  for _i = 0; _i < pat.length(); _i = _i + 1 {
    let _ = self.advance()
  }
}

///|
fn is_xml_ws(c : UInt16) -> Bool {
  c == ' ' || c == '\t' || c == '\n' || c == '\r'
}

///|
fn is_name_start(c : UInt16) -> Bool {
  (c >= 'a' && c <= 'z') ||
  (c >= 'A' && c <= 'Z') ||
  c == '_' ||
  c == ':' ||
  c >= 0xC0
}

///|
fn is_name_char(c : UInt16) -> Bool {
  is_name_start(c) || (c >= '0' && c <= '9') || c == '-' || c == '.'
}

///|
fn XmlParser::skip_ws(self : XmlParser) -> Unit {
  while !self.eof() && is_xml_ws(self.peek()) {
    let _ = self.advance()
  }
}

///|
fn XmlParser::parse_name(self : XmlParser) -> String raise XmlError {
  if self.eof() || !is_name_start(self.peek()) {
    raise WellFormedError("expected XML NameStartChar", self.line, self.col)
  }
  let start = self.pos
  let _ = self.advance()
  while !self.eof() && is_name_char(self.peek()) {
    let _ = self.advance()
  }
  self.src[start:self.pos].to_owned()
}

///|
fn XmlParser::lookup_ns(self : XmlParser, prefix : String) -> String? {
  let mut idx = self.ns_stack.length() - 1
  while idx >= 0 {
    match self.ns_stack[idx].get(prefix) {
      Some(uri) => return Some(uri)
      None => idx -= 1
    }
  }
  None
}

///|
fn split_qname(raw : String, line : Int, col : Int) -> (String, String) raise XmlError {
  let n = raw.length()
  let mut colon_pos = -1
  for i = 0; i < n; i = i + 1 {
    if raw[i] == ':' {
      if colon_pos >= 0 {
        raise WellFormedError("multiple colons in QName: " + raw, line, col)
      }
      colon_pos = i
    }
  }
  if colon_pos == 0 || colon_pos == n - 1 {
    raise WellFormedError("malformed QName: " + raw, line, col)
  }
  if colon_pos < 0 {
    ("", raw)
  } else {
    (raw[0:colon_pos].to_owned(), raw[colon_pos + 1:n].to_owned())
  }
}

///|
fn XmlParser::resolve_elem_qname(self : XmlParser, raw : String, line : Int, col : Int) -> QName raise XmlError {
  let (prefix, local_name) = split_qname(raw, line, col)
  if prefix == "xmlns" {
    raise WellFormedError("element cannot use reserved 'xmlns' prefix", line, col)
  }
  if prefix == "" {
    let ns_uri = match self.lookup_ns("") {
      Some(u) => u
      None => ""
    }
    { prefix: "", local_name, ns_uri }
  } else {
    match self.lookup_ns(prefix) {
      Some(u) =>
        if u == "" {
          raise WellFormedError("unbound namespace prefix: " + prefix, line, col)
        } else {
          { prefix, local_name, ns_uri: u }
        }
      None => raise WellFormedError("unbound namespace prefix: " + prefix, line, col)
    }
  }
}

///|
fn XmlParser::resolve_attr_qname(self : XmlParser, raw : String, line : Int, col : Int) -> QName raise XmlError {
  let (prefix, local_name) = split_qname(raw, line, col)
  // Per XML Namespaces 1.0 §6.2: default namespace does NOT apply to unprefixed attributes!
  if prefix == "" {
    { prefix: "", local_name, ns_uri: "" }
  } else {
    match self.lookup_ns(prefix) {
      Some(u) =>
        if u == "" {
          raise WellFormedError("unbound attribute namespace prefix: " + prefix, line, col)
        } else {
          { prefix, local_name, ns_uri: u }
        }
      None => raise WellFormedError("unbound attribute namespace prefix: " + prefix, line, col)
    }
  }
}

///|
fn XmlParser::parse_entity_ref(self : XmlParser) -> Char raise XmlError {
  let sline = self.line
  let scol = self.col
  let _ = self.advance() // '&'
  let start = self.pos
  while !self.eof() && self.peek() != ';' && self.peek() != '<' && !is_xml_ws(self.peek()) {
    let _ = self.advance()
  }
  if self.eof() || self.peek() != ';' {
    raise WellFormedError("unterminated entity reference", sline, scol)
  }
  let name = self.src[start:self.pos].to_owned()
  let _ = self.advance() // ';'
  if name.length() == 0 {
    raise WellFormedError("empty entity reference", sline, scol)
  }
  if name[0] == '#' {
    let mut cp = 0
    if name.length() > 1 && (name[1] == 'x' || name[1] == 'X') {
      if name.length() < 3 {
        raise WellFormedError("empty hex character reference", sline, scol)
      }
      for i = 2; i < name.length(); i = i + 1 {
        let c = name[i]
        let d = if c >= '0' && c <= '9' {
          c.to_int() - '0'.to_int()
        } else if c >= 'a' && c <= 'f' {
          c.to_int() - 'a'.to_int() + 10
        } else if c >= 'A' && c <= 'F' {
          c.to_int() - 'A'.to_int() + 10
        } else {
          raise WellFormedError("invalid hex digit in char ref", sline, scol)
        }
        cp = (cp << 4) | d
        if cp > 0x10FFFF {
          raise WellFormedError("char ref exceeds U+10FFFF", sline, scol)
        }
      }
    } else {
      if name.length() < 2 {
        raise WellFormedError("empty decimal character reference", sline, scol)
      }
      for i = 1; i < name.length(); i = i + 1 {
        let c = name[i]
        if c < '0' || c > '9' {
          raise WellFormedError("invalid decimal digit in char ref", sline, scol)
        }
        cp = cp * 10 + (c.to_int() - '0'.to_int())
        if cp > 0x10FFFF {
          raise WellFormedError("char ref exceeds U+10FFFF", sline, scol)
        }
      }
    }
    // XML 1.0 Char production validation (reject NUL, control chars, UTF-16 surrogates, FFFE/FFFF)
    let valid_xml_char = cp == 0x9 ||
      cp == 0xA ||
      cp == 0xD ||
      (cp >= 0x20 && cp <= 0xD7FF) ||
      (cp >= 0xE000 && cp <= 0xFFFD) ||
      (cp >= 0x10000 && cp <= 0x10FFFF)
    if !valid_xml_char {
      raise WellFormedError("illegal XML 1.0 code point in character reference", sline, scol)
    }
    return Int::unsafe_to_char(cp)
  }
  match name {
    "amp" => '&'
    "lt" => '<'
    "gt" => '>'
    "quot" => '"'
    "apos" => '\''
    _ => raise WellFormedError("unknown entity reference: &" + name + ";", sline, scol)
  }
}

///|
fn XmlParser::parse_attr_value(self : XmlParser) -> String raise XmlError {
  let sline = self.line
  let scol = self.col
  if self.eof() {
    raise WellFormedError("expected attribute value quote", sline, scol)
  }
  let quote = self.peek()
  if quote != '"' && quote != '\'' {
    raise WellFormedError("expected '\"' or ''' for attribute value", sline, scol)
  }
  let _ = self.advance()
  let buf = StringBuilder(capacity=32)
  while !self.eof() && self.peek() != quote {
    let c = self.peek()
    if c == '<' {
      raise WellFormedError("illegal '<' in attribute value", self.line, self.col)
    }
    if c == '&' {
      buf.write_char(self.parse_entity_ref())
    } else if c == '\t' || c == '\n' || c == '\r' {
      // XML 1.0 attribute value whitespace normalization
      let _ = self.advance()
      buf.write_char(' ')
    } else {
      let _ = self.advance()
      buf.write_char(Int::unsafe_to_char(c.to_int()))
    }
  }
  if self.eof() {
    raise WellFormedError("unterminated attribute value", sline, scol)
  }
  let _ = self.advance() // closing quote
  buf.to_string()
}

///|
fn XmlParser::parse_comment(self : XmlParser) -> String raise XmlError {
  let sline = self.line
  let scol = self.col
  self.consume_str("<!--")
  let start = self.pos
  while !self.eof() {
    if self.starts_with("-->") {
      let body = self.src[start:self.pos].to_owned()
      self.consume_str("-->")
      return body
    }
    // XML 1.0 §2.5: '--' is strictly forbidden inside comments
    if self.starts_with("--") {
      raise WellFormedError("illegal '--' inside XML comment", self.line, self.col)
    }
    let _ = self.advance()
  }
  raise WellFormedError("unterminated XML comment", sline, scol)
}

///|
fn XmlParser::parse_cdata(self : XmlParser) -> String raise XmlError {
  let sline = self.line
  let scol = self.col
  self.consume_str("<![CDATA[")
  let start = self.pos
  while !self.eof() {
    if self.starts_with("]]>") {
      let body = self.src[start:self.pos].to_owned()
      self.consume_str("]]>")
      return body
    }
    let _ = self.advance()
  }
  raise WellFormedError("unterminated CDATA section", sline, scol)
}

///|
fn XmlParser::parse_pi(self : XmlParser) -> (String, String) raise XmlError {
  let sline = self.line
  let scol = self.col
  self.consume_str("<?")
  let target = self.parse_name()
  self.skip_ws()
  let start = self.pos
  while !self.eof() {
    if self.starts_with("?>") {
      let data = self.src[start:self.pos].to_owned()
      self.consume_str("?>")
      return (target, data)
    }
    let _ = self.advance()
  }
  raise WellFormedError("unterminated processing instruction", sline, scol)
}

///|
fn XmlParser::parse_element(self : XmlParser) -> ElemNode raise XmlError {
  let elem_line = self.line
  let elem_col = self.col
  let _ = self.advance() // '<'
  let raw_tag = self.parse_name()

  // Collect raw attributes first so xmlns declarations on this element apply
  // to the element itself and all sibling attributes!
  let raw_attrs : Array[(String, String, Int, Int)] = []
  let seen_raw : @hashset.HashSet[String] = @hashset.HashSet([])
  let mut self_closing = false

  while true {
    let had_ws = !self.eof() && is_xml_ws(self.peek())
    self.skip_ws()
    if self.eof() {
      raise WellFormedError("unterminated start tag <" + raw_tag + ">", elem_line, elem_col)
    }
    if self.starts_with("/>") {
      self.consume_str("/>")
      self_closing = true
      break
    }
    if self.peek() == '>' {
      let _ = self.advance()
      break
    }
    if !had_ws && raw_attrs.length() > 0 {
      raise WellFormedError("missing whitespace between attributes", self.line, self.col)
    }
    let aline = self.line
    let acol = self.col
    let aname = self.parse_name()
    if seen_raw.contains(aname) {
      raise WellFormedError("duplicate attribute: " + aname, aline, acol)
    }
    seen_raw.insert(aname)
    self.skip_ws()
    if self.eof() || self.peek() != '=' {
      raise WellFormedError("expected '=' after attribute name " + aname, self.line, self.col)
    }
    let _ = self.advance()
    self.skip_ws()
    let aval = self.parse_attr_value()
    raw_attrs.push((aname, aval, aline, acol))
  }

  // Push namespace scope & process xmlns / xmlns:prefix declarations
  let scope : @hashmap.HashMap[String, String] = @hashmap.HashMap([])
  let ns_decls : Array[(String, String)] = []
  let non_ns_attrs : Array[(String, String, Int, Int)] = []

  for i = 0; i < raw_attrs.length(); i = i + 1 {
    let (aname, aval, aline, acol) = raw_attrs[i]
    if aname == "xmlns" {
      if aval == xml_ns_uri || aval == xmlns_ns_uri {
        raise WellFormedError("cannot bind reserved namespace URI to default xmlns", aline, acol)
      }
      scope.set("", aval)
      ns_decls.push(("", aval))
    } else if aname.length() > 6 && aname[0:6].to_owned() == "xmlns:" {
      let pfx = aname[6:aname.length()].to_owned()
      if pfx == "xmlns" {
        raise WellFormedError("cannot rebind reserved 'xmlns' prefix", aline, acol)
      }
      if pfx == "xml" && aval != xml_ns_uri {
        raise WellFormedError("illegal rebinding of reserved 'xml' prefix", aline, acol)
      }
      if aval == "" {
        raise WellFormedError("XML 1.0 forbids empty URI in xmlns:" + pfx, aline, acol)
      }
      scope.set(pfx, aval)
      ns_decls.push((pfx, aval))
    } else {
      non_ns_attrs.push((aname, aval, aline, acol))
    }
  }

  self.ns_stack.push(scope)

  // Resolve element QName and non-namespace attributes in the new scope
  let qname = self.resolve_elem_qname(raw_tag, elem_line, elem_col)
  let attrs : Array[Attr] = []
  let expanded_attrs : @hashset.HashSet[String] = @hashset.HashSet([])
  for i = 0; i < non_ns_attrs.length(); i = i + 1 {
    let (aname, aval, aline, acol) = non_ns_attrs[i]
    let aq = self.resolve_attr_qname(aname, aline, acol)
    let exp_key = "{" + aq.ns_uri + "}" + aq.local_name
    if expanded_attrs.contains(exp_key) {
      raise WellFormedError("duplicate expanded attribute name: " + exp_key, aline, acol)
    }
    expanded_attrs.insert(exp_key)
    attrs.push({ qname: aq, value: aval })
  }

  let children : Array[DomNode] = []
  self.node_count += 1

  if !self_closing {
    while true {
      if self.eof() {
        raise WellFormedError("unclosed element <" + raw_tag + ">", elem_line, elem_col)
      }
      if self.starts_with("</") {
        let cline = self.line
        let ccol = self.col
        self.consume_str("</")
        let close_raw = self.parse_name()
        self.skip_ws()
        if self.eof() || self.peek() != '>' {
          raise WellFormedError("expected '>' in closing tag </" + close_raw + ">", cline, ccol)
        }
        let _ = self.advance()
        if close_raw != raw_tag {
          raise WellFormedError(
            "mismatched closing tag </" + close_raw + "> for <" + raw_tag + ">",
            cline,
            ccol,
          )
        }
        break
      } else if self.starts_with("<!--") {
        let body = self.parse_comment()
        self.node_count += 1
        children.push(Comment(body))
      } else if self.starts_with("<![CDATA[") {
        let body = self.parse_cdata()
        self.node_count += 1
        children.push(CData(body))
      } else if self.starts_with("<?") {
        let (target, data) = self.parse_pi()
        self.node_count += 1
        children.push(ProcInstr(target, data))
      } else if self.peek() == '<' {
        let child = self.parse_element()
        children.push(Element(child))
      } else {
        // Character data with entity/char-ref expansion & illegal ']]>' check
        let buf = StringBuilder(capacity=32)
        while !self.eof() && self.peek() != '<' {
          if self.starts_with("]]>") {
            raise WellFormedError("illegal ']]>' in character data", self.line, self.col)
          }
          if self.peek() == '&' {
            buf.write_char(self.parse_entity_ref())
          } else {
            let c = self.advance()
            buf.write_char(Int::unsafe_to_char(c.to_int()))
          }
        }
        let text = buf.to_string()
        if text.length() > 0 {
          self.node_count += 1
          children.push(Text(text))
        }
      }
    }
  }

  let _ = self.ns_stack.pop()
  { qname, attrs, ns_decls, children, line: elem_line }
}

///|
/// Parse a full XML 1.0 document with optional XML declaration, prolog comments/PIs,
/// single root element, and trailing misc nodes into a WasmGC XmlDocument.
pub fn parse_xml(src : String) -> XmlDocument raise XmlError {
  let p = XmlParser::new(src)
  // Skip optional UTF-8 BOM
  if !p.eof() && p.peek() == 0xFEFF {
    let _ = p.advance()
  }
  let mut version = "1.0"
  let mut encoding = "UTF-8"

  p.skip_ws()
  if p.starts_with("<?xml") && p.pos + 5 < p.len && is_xml_ws(p.src[p.pos + 5]) {
    let (_t, decl_body) = p.parse_pi()
    if decl_body.length() > 0 {
      version = "1.0"
      encoding = "UTF-8"
    }
  }

  // Prolog comments / PIs
  while true {
    p.skip_ws()
    if p.starts_with("<!--") {
      let _ = p.parse_comment()
    } else if p.starts_with("<?") {
      let _ = p.parse_pi()
    } else {
      break
    }
  }

  if p.eof() || p.peek() != '<' {
    raise WellFormedError("expected root XML element", p.line, p.col)
  }
  let root = p.parse_element()

  // Trailing misc: only whitespace, comments, PIs permitted after root
  while true {
    p.skip_ws()
    if p.eof() {
      break
    }
    if p.starts_with("<!--") {
      let _ = p.parse_comment()
    } else if p.starts_with("<?") {
      let _ = p.parse_pi()
    } else {
      raise WellFormedError("unexpected content after root element", p.line, p.col)
    }
  }

  { version, encoding, root, node_count: p.node_count }
}
