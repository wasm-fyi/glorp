// SVG DOM representation and recursive-descent XML/SVG parser on WasmGC

pub struct SvgNode {
  id_num : Int
  tag : String
  id_attr : String
  classes : Array[String]
  attrs : @hashmap.HashMap[String, String]
  inline_style : String
  mut text_content : String
  children : Array[SvgNode]
  parent_id : Int
  mut sibling_index : Int
  mut sibling_count : Int
}

pub struct SvgDoc {
  root : SvgNode
  nodes_by_id_num : Array[SvgNode]
  id_map : @hashmap.HashMap[String, SvgNode]
  stylesheets : Array[String]
}

fn to_chars(s : String) -> Array[Int] {
  let arr : Array[Int] = []
  for ch in s {
    arr.push(ch.to_int())
  }
  arr
}

fn chars_to_string(arr : Array[Int], start : Int, end : Int) -> String {
  let sb = StringBuilder()
  for i = start; i < end; i = i + 1 {
    sb.write_char(arr[i].unsafe_to_char())
  }
  sb.to_string()
}

fn is_ws(c : Int) -> Bool {
  c == 32 || c == 9 || c == 10 || c == 13
}

fn is_name_char(c : Int) -> Bool {
  (c >= 97 && c <= 122) ||
  (c >= 65 && c <= 90) ||
  (c >= 48 && c <= 57) ||
  c == 45 || // '-'
  c == 95 || // '_'
  c == 58    // ':'
}

fn trim_str(s : String) -> String {
  let arr = to_chars(s)
  let mut a = 0
  let mut b = arr.length()
  while a < b && is_ws(arr[a]) {
    a = a + 1
  }
  while b > a && is_ws(arr[b - 1]) {
    b = b - 1
  }
  chars_to_string(arr, a, b)
}

fn split_ws(s : String) -> Array[String] {
  let arr = to_chars(s)
  let out : Array[String] = []
  let mut i = 0
  let n = arr.length()
  while i < n {
    while i < n && is_ws(arr[i]) {
      i = i + 1
    }
    if i >= n {
      break
    }
    let start = i
    while i < n && !is_ws(arr[i]) {
      i = i + 1
    }
    out.push(chars_to_string(arr, start, i))
  }
  out
}

fn to_lower_ascii(s : String) -> String {
  let sb = StringBuilder()
  for ch in s {
    let c = ch.to_int()
    if c >= 65 && c <= 90 {
      sb.write_char((c + 32).unsafe_to_char())
    } else {
      sb.write_char(ch)
    }
  }
  sb.to_string()
}

pub fn parse_svg(xml : String) -> SvgDoc {
  let chars = to_chars(xml)
  let n = chars.length()
  let mut pos = 0
  let nodes_by_id_num : Array[SvgNode] = []
  let id_map : @hashmap.HashMap[String, SvgNode] = @hashmap.HashMap([])
  let stylesheets : Array[String] = []
  let stack : Array[SvgNode] = []

  let doc_root : SvgNode = {
    id_num: 0,
    tag: "#document",
    id_attr: "",
    classes: [],
    attrs: @hashmap.HashMap([]),
    inline_style: "",
    text_content: "",
    children: [],
    parent_id: -1,
    sibling_index: 0,
    sibling_count: 1,
  }
  nodes_by_id_num.push(doc_root)
  stack.push(doc_root)

  while pos < n {
    if chars[pos] == 60 { // '<'
      if pos + 3 < n &&
         chars[pos + 1] == 33 &&
         chars[pos + 2] == 45 &&
         chars[pos + 3] == 45 {
        // XML comment <!-- ... -->
        pos = pos + 4
        while pos + 2 < n {
          if chars[pos] == 45 && chars[pos + 1] == 45 && chars[pos + 2] == 62 {
            pos = pos + 3
            break
          }
          pos = pos + 1
        }
        continue
      }
      if pos + 1 < n && chars[pos + 1] == 47 {
        // Closing tag </tag>
        pos = pos + 2
        let tstart = pos
        while pos < n && is_name_char(chars[pos]) {
          pos = pos + 1
        }
        let close_tag = to_lower_ascii(chars_to_string(chars, tstart, pos))
        while pos < n && chars[pos] != 62 {
          pos = pos + 1
        }
        if pos < n {
          pos = pos + 1
        }
        // Pop matching element from stack
        if stack.length() > 1 {
          let top = stack[stack.length() - 1]
          if top.tag == close_tag {
            if close_tag == "style" && top.text_content.length() > 0 {
              stylesheets.push(top.text_content)
            }
            let _ = stack.pop()
          } else {
            // Walk up if slightly mismatched
            let mut found = -1
            let mut k = stack.length() - 1
            while k >= 1 {
              if stack[k].tag == close_tag {
                found = k
                break
              }
              k = k - 1
            }
            if found >= 1 {
              while stack.length() > found {
                let popped = stack.pop()
                match popped {
                  Some(nd) =>
                    if nd.tag == "style" && nd.text_content.length() > 0 {
                      stylesheets.push(nd.text_content)
                    }
                  None => ()
                }
              }
            }
          }
        }
        continue
      }
      if pos + 1 < n && (chars[pos + 1] == 63 || chars[pos + 1] == 33) {
        // <?...?> or <!DOCTYPE ...>
        pos = pos + 2
        while pos < n && chars[pos] != 62 {
          pos = pos + 1
        }
        if pos < n {
          pos = pos + 1
        }
        continue
      }
      // Opening tag <tag ...>
      pos = pos + 1
      while pos < n && is_ws(chars[pos]) {
        pos = pos + 1
      }
      let tstart = pos
      while pos < n && is_name_char(chars[pos]) {
        pos = pos + 1
      }
      let tag_name = to_lower_ascii(chars_to_string(chars, tstart, pos))
      let attrs : @hashmap.HashMap[String, String] = @hashmap.HashMap([])
      let mut id_attr = ""
      let mut classes : Array[String] = []
      let mut inline_style = ""
      let mut self_close = false

      while pos < n {
        while pos < n && is_ws(chars[pos]) {
          pos = pos + 1
        }
        if pos >= n {
          break
        }
        if chars[pos] == 47 && pos + 1 < n && chars[pos + 1] == 62 {
          self_close = true
          pos = pos + 2
          break
        }
        if chars[pos] == 62 {
          pos = pos + 1
          break
        }
        let astart = pos
        while pos < n && is_name_char(chars[pos]) {
          pos = pos + 1
        }
        if pos == astart {
          pos = pos + 1
          continue
        }
        let attr_name = to_lower_ascii(chars_to_string(chars, astart, pos))
        while pos < n && is_ws(chars[pos]) {
          pos = pos + 1
        }
        let mut attr_val = ""
        if pos < n && chars[pos] == 61 {
          pos = pos + 1
          while pos < n && is_ws(chars[pos]) {
            pos = pos + 1
          }
          if pos < n && (chars[pos] == 34 || chars[pos] == 39) {
            let quote = chars[pos]
            pos = pos + 1
            let vstart = pos
            while pos < n && chars[pos] != quote {
              pos = pos + 1
            }
            attr_val = chars_to_string(chars, vstart, pos)
            if pos < n {
              pos = pos + 1
            }
          } else {
            let vstart = pos
            while pos < n && !is_ws(chars[pos]) && chars[pos] != 62 && chars[pos] != 47 {
              pos = pos + 1
            }
            attr_val = chars_to_string(chars, vstart, pos)
          }
        }
        attrs.set(attr_name, attr_val)
        if attr_name == "id" {
          id_attr = attr_val
        } else if attr_name == "class" {
          classes = split_ws(attr_val)
        } else if attr_name == "style" {
          inline_style = attr_val
        }
      }

      let parent = stack[stack.length() - 1]
      let node_id = nodes_by_id_num.length()
      let node : SvgNode = {
        id_num: node_id,
        tag: tag_name,
        id_attr,
        classes,
        attrs,
        inline_style,
        text_content: "",
        children: [],
        parent_id: parent.id_num,
        sibling_index: parent.children.length(),
        sibling_count: 1,
      }
      nodes_by_id_num.push(node)
      parent.children.push(node)
      if id_attr.length() > 0 {
        id_map.set(id_attr, node)
      }
      if !self_close {
        stack.push(node)
      }
    } else {
      // Text content
      let start = pos
      while pos < n && chars[pos] != 60 {
        pos = pos + 1
      }
      let txt = chars_to_string(chars, start, pos)
      let trimmed = trim_str(txt)
      if trimmed.length() > 0 && stack.length() > 0 {
        let top = stack[stack.length() - 1]
        if top.text_content.length() == 0 {
          top.text_content = txt
        } else {
          top.text_content = top.text_content + txt
        }
      }
    }
  }

  // Finalize sibling counts across all DOM nodes
  for i = 0; i < nodes_by_id_num.length(); i = i + 1 {
    let nd = nodes_by_id_num[i]
    let cnt = nd.children.length()
    for j = 0; j < cnt; j = j + 1 {
      nd.children[j].sibling_index = j
      nd.children[j].sibling_count = cnt
    }
  }

  // Locate <svg> root element if present
  let mut svg_root = doc_root
  for i = 0; i < doc_root.children.length(); i = i + 1 {
    if doc_root.children[i].tag == "svg" {
      svg_root = doc_root.children[i]
      break
    }
  }

  { root: svg_root, nodes_by_id_num, id_map, stylesheets }
}
