// CSS Cascade, Inheritance, Color Resolution, and <use> Shadow Tree Expansion

pub struct PaintVal {
  kind : Int // 0 = none, 1 = rgba, 2 = url
  r : Int
  g : Int
  b : Int
  a : Int // 0..255
}

pub struct ComputedStyle {
  fill : PaintVal
  fill_opacity : Double
  fill_rule : Int // 0 = nonzero, 1 = evenodd
  stroke : PaintVal
  stroke_width : Double
  stroke_opacity : Double
  stroke_linecap : Int // 0 = butt, 1 = round, 2 = square
  stroke_linejoin : Int // 0 = miter, 1 = round, 2 = bevel
  stroke_dasharray_count : Int
  opacity : Double
  color : PaintVal
  font_size : Double
  display_none : Bool
  visible : Bool
  local_transform : Mat2D
}

pub struct ComputedNode {
  tag : String
  id_attr : String
  is_shadow : Bool
  style : ComputedStyle
  world_transform : Mat2D
  bbox : BBox
  children : Array[ComputedNode]
}

fn hex_digit(c : Int) -> Int {
  if c >= 48 && c <= 57 {
    c - 48
  } else if c >= 97 && c <= 102 {
    c - 87
  } else if c >= 65 && c <= 70 {
    c - 55
  } else {
    0
  }
}

fn parse_color(val_raw : String, current_color : PaintVal) -> PaintVal {
  let s = to_lower_ascii(trim_str(val_raw))
  if s == "none" || s == "transparent" {
    return { kind: 0, r: 0, g: 0, b: 0, a: 0 }
  }
  if s == "currentcolor" {
    return current_color
  }
  if s.has_prefix("url(") {
    return { kind: 2, r: 128, g: 128, b: 128, a: 255 }
  }
  if s.has_prefix("#") {
    let arr = to_chars(s)
    if arr.length() == 4 {
      let r = hex_digit(arr[1]) * 17
      let g = hex_digit(arr[2]) * 17
      let b = hex_digit(arr[3]) * 17
      return { kind: 1, r, g, b, a: 255 }
    } else if arr.length() >= 7 {
      let r = hex_digit(arr[1]) * 16 + hex_digit(arr[2])
      let g = hex_digit(arr[3]) * 16 + hex_digit(arr[4])
      let b = hex_digit(arr[5]) * 16 + hex_digit(arr[6])
      let a = if arr.length() >= 9 {
        hex_digit(arr[7]) * 16 + hex_digit(arr[8])
      } else {
        255
      }
      return { kind: 1, r, g, b, a }
    }
  }
  if s.has_prefix("rgb") {
    let arr = to_chars(s)
    let mut start = 0
    while start < arr.length() && arr[start] != 40 {
      start = start + 1
    }
    let nums = parse_number_list(chars_to_string(arr, start + 1, arr.length()))
    if nums.length() >= 3 {
      let r = nums[0].to_int()
      let g = nums[1].to_int()
      let b = nums[2].to_int()
      let a = if nums.length() >= 4 {
        (nums[3] * 255.0 + 0.5).to_int()
      } else {
        255
      }
      return { kind: 1, r, g, b, a }
    }
  }
  if s == "black" {
    { kind: 1, r: 0, g: 0, b: 0, a: 255 }
  } else if s == "white" {
    { kind: 1, r: 255, g: 255, b: 255, a: 255 }
  } else if s == "red" {
    { kind: 1, r: 255, g: 0, b: 0, a: 255 }
  } else if s == "green" {
    { kind: 1, r: 0, g: 128, b: 0, a: 255 }
  } else if s == "blue" {
    { kind: 1, r: 0, g: 0, b: 255, a: 255 }
  } else if s == "navy" {
    { kind: 1, r: 0, g: 0, b: 128, a: 255 }
  } else if s == "teal" {
    { kind: 1, r: 0, g: 128, b: 128, a: 255 }
  } else if s == "orange" {
    { kind: 1, r: 255, g: 165, b: 0, a: 255 }
  } else if s == "gold" {
    { kind: 1, r: 255, g: 215, b: 0, a: 255 }
  } else if s == "crimson" {
    { kind: 1, r: 220, g: 20, b: 60, a: 255 }
  } else if s == "slategray" {
    { kind: 1, r: 112, g: 128, b: 144, a: 255 }
  } else {
    { kind: 1, r: 34, g: 34, b: 34, a: 255 }
  }
}

pub fn initial_style() -> ComputedStyle {
  {
    fill: { kind: 1, r: 0, g: 0, b: 0, a: 255 },
    fill_opacity: 1.0,
    fill_rule: 0,
    stroke: { kind: 0, r: 0, g: 0, b: 0, a: 0 },
    stroke_width: 1.0,
    stroke_opacity: 1.0,
    stroke_linecap: 0,
    stroke_linejoin: 0,
    stroke_dasharray_count: 0,
    opacity: 1.0,
    color: { kind: 1, r: 0, g: 0, b: 0, a: 255 },
    font_size: 16.0,
    display_none: false,
    visible: true,
    local_transform: Mat2D::identity(),
  }
}

priv struct WinnerDecl {
  value : String
  priority_key : Int64 // packed (important, origin, spec_a, spec_b, spec_c, order)
}

fn make_priority_key(
  important : Bool,
  origin : Int, // 0 = presentation attr, 1 = author stylesheet, 2 = inline style
  sa : Int,
  sb : Int,
  sc : Int,
  order : Int,
) -> Int64 {
  let imp_bit = if important { 1L } else { 0L }
  (imp_bit << 56) |
  (origin.to_int64() << 52) |
  (sa.to_int64() << 42) |
  (sb.to_int64() << 30) |
  (sc.to_int64() << 18) |
  order.to_int64()
}

fn apply_winner(
  winners : @hashmap.HashMap[String, WinnerDecl],
  prop : String,
  value : String,
  pkey : Int64,
) -> Unit {
  match winners.get(prop) {
    None => winners.set(prop, { value, priority_key: pkey })
    Some(existing) =>
      if pkey >= existing.priority_key {
        winners.set(prop, { value, priority_key: pkey })
      }
  }
}

let presentation_props : Array[String] = [
  "fill", "fill-opacity", "fill-rule", "stroke", "stroke-width",
  "stroke-opacity", "stroke-linecap", "stroke-linejoin", "stroke-dasharray",
  "opacity", "color", "font-size", "display", "visibility", "transform",
]

pub fn resolve_node_style(
  doc : SvgDoc,
  node : SvgNode,
  rules : Array[CssRule],
  parent_style : ComputedStyle,
) -> ComputedStyle {
  let winners : @hashmap.HashMap[String, WinnerDecl] = @hashmap.HashMap([])

  // 1. SVG presentation attributes (origin 0)
  for i = 0; i < presentation_props.length(); i = i + 1 {
    let p = presentation_props[i]
    match node.attrs.get(p) {
      Some(v) => apply_winner(winners, p, v, make_priority_key(false, 0, 0, 0, 0, i))
      None => ()
    }
  }

  // 2. Author stylesheet rules matching DOM node (origin 1)
  for r_idx = 0; r_idx < rules.length(); r_idx = r_idx + 1 {
    let rule = rules[r_idx]
    if selector_matches(doc, node, rule.selector) {
      let s = rule.selector
      for d_idx = 0; d_idx < rule.decls.length(); d_idx = d_idx + 1 {
        let decl = rule.decls[d_idx]
        let pkey = make_priority_key(
          decl.important,
          1,
          s.spec_a,
          s.spec_b,
          s.spec_c,
          rule.order,
        )
        apply_winner(winners, decl.prop, decl.value, pkey)
      }
    }
  }

  // 3. Inline style declarations (origin 2)
  if node.inline_style.length() > 0 {
    let inline_decls = parse_declarations(node.inline_style)
    for d_idx = 0; d_idx < inline_decls.length(); d_idx = d_idx + 1 {
      let decl = inline_decls[d_idx]
      let pkey = make_priority_key(decl.important, 2, 0, 0, 0, d_idx)
      apply_winner(winners, decl.prop, decl.value, pkey)
    }
  }

  // Resolve font-size & color first (needed for em units and currentColor)
  let font_size = match winners.get("font-size") {
    None => parent_style.font_size
    Some(w) => {
      let lv = to_lower_ascii(w.value)
      if lv == "inherit" {
        parent_style.font_size
      } else if lv == "initial" {
        16.0
      } else {
        parse_length_px(lv, parent_style.font_size, parent_style.font_size)
      }
    }
  }

  let color = match winners.get("color") {
    None => parent_style.color
    Some(w) => {
      let lv = to_lower_ascii(w.value)
      if lv == "inherit" {
        parent_style.color
      } else if lv == "initial" {
        { kind: 1, r: 0, g: 0, b: 0, a: 255 }
      } else {
        parse_color(lv, parent_style.color)
      }
    }
  }

  let fill = match winners.get("fill") {
    None => parent_style.fill
    Some(w) => {
      let lv = to_lower_ascii(w.value)
      if lv == "inherit" {
        parent_style.fill
      } else if lv == "initial" {
        { kind: 1, r: 0, g: 0, b: 0, a: 255 }
      } else {
        parse_color(lv, color)
      }
    }
  }

  let fill_opacity = match winners.get("fill-opacity") {
    None => parent_style.fill_opacity
    Some(w) =>
      if to_lower_ascii(w.value) == "inherit" {
        parent_style.fill_opacity
      } else {
        parse_double(w.value, 1.0)
      }
  }

  let fill_rule = match winners.get("fill-rule") {
    None => parent_style.fill_rule
    Some(w) => {
      let lv = to_lower_ascii(w.value)
      if lv == "inherit" {
        parent_style.fill_rule
      } else if lv == "evenodd" {
        1
      } else {
        0
      }
    }
  }

  let stroke = match winners.get("stroke") {
    None => parent_style.stroke
    Some(w) => {
      let lv = to_lower_ascii(w.value)
      if lv == "inherit" {
        parent_style.stroke
      } else if lv == "initial" {
        { kind: 0, r: 0, g: 0, b: 0, a: 0 }
      } else {
        parse_color(lv, color)
      }
    }
  }

  let stroke_width = match winners.get("stroke-width") {
    None => parent_style.stroke_width
    Some(w) => {
      let lv = to_lower_ascii(w.value)
      if lv == "inherit" {
        parent_style.stroke_width
      } else if lv == "initial" {
        1.0
      } else {
        parse_length_px(lv, font_size, 1.0)
      }
    }
  }

  let stroke_opacity = match winners.get("stroke-opacity") {
    None => parent_style.stroke_opacity
    Some(w) =>
      if to_lower_ascii(w.value) == "inherit" {
        parent_style.stroke_opacity
      } else {
        parse_double(w.value, 1.0)
      }
  }

  let stroke_linecap = match winners.get("stroke-linecap") {
    None => parent_style.stroke_linecap
    Some(w) => {
      let lv = to_lower_ascii(w.value)
      if lv == "inherit" {
        parent_style.stroke_linecap
      } else if lv == "round" {
        1
      } else if lv == "square" {
        2
      } else {
        0
      }
    }
  }

  let stroke_linejoin = match winners.get("stroke-linejoin") {
    None => parent_style.stroke_linejoin
    Some(w) => {
      let lv = to_lower_ascii(w.value)
      if lv == "inherit" {
        parent_style.stroke_linejoin
      } else if lv == "round" {
        1
      } else if lv == "bevel" {
        2
      } else {
        0
      }
    }
  }

  let stroke_dasharray_count = match winners.get("stroke-dasharray") {
    None => parent_style.stroke_dasharray_count
    Some(w) => {
      let lv = to_lower_ascii(w.value)
      if lv == "inherit" {
        parent_style.stroke_dasharray_count
      } else if lv == "none" {
        0
      } else {
        parse_number_list(lv).length()
      }
    }
  }

  // Non-inherited properties: opacity, display, transform
  let opacity = match winners.get("opacity") {
    None => 1.0
    Some(w) =>
      if to_lower_ascii(w.value) == "inherit" {
        parent_style.opacity
      } else {
        parse_double(w.value, 1.0)
      }
  }

  let display_none = match winners.get("display") {
    None => false
    Some(w) => to_lower_ascii(w.value) == "none"
  }

  let visible = match winners.get("visibility") {
    None => parent_style.visible
    Some(w) => {
      let lv = to_lower_ascii(w.value)
      if lv == "inherit" {
        parent_style.visible
      } else {
        lv == "visible"
      }
    }
  }

  let local_transform = match winners.get("transform") {
    None => Mat2D::identity()
    Some(w) => parse_transform(w.value)
  }

  {
    fill,
    fill_opacity,
    fill_rule,
    stroke,
    stroke_width,
    stroke_opacity,
    stroke_linecap,
    stroke_linejoin,
    stroke_dasharray_count,
    opacity,
    color,
    font_size,
    display_none,
    visible,
    local_transform,
  }
}

fn extract_use_target_id(node : SvgNode) -> String {
  let raw = match node.attrs.get("href") {
    Some(v) => v
    None => node.attrs.get("xlink:href").unwrap_or("")
  }
  let t = trim_str(raw)
  if t.has_prefix("#") {
    let arr = to_chars(t)
    chars_to_string(arr, 1, arr.length())
  } else {
    t
  }
}

fn build_computed_subtree(
  doc : SvgDoc,
  node : SvgNode,
  rules : Array[CssRule],
  parent_style : ComputedStyle,
  parent_world : Mat2D,
  is_shadow : Bool,
  visited_ids : Array[String],
) -> ComputedNode? {
  // Skip non-rendered definition containers when traversed directly
  if !is_shadow && (node.tag == "defs" || node.tag == "style" || node.tag == "symbol") {
    return None
  }

  let style = resolve_node_style(doc, node, rules, parent_style)
  if style.display_none {
    return None
  }

  let mut world = parent_world.mul(style.local_transform)
  if node.tag == "svg" {
    let vw = parse_double(node.attrs.get("width").unwrap_or("800"), 800.0)
    let vh = parse_double(node.attrs.get("height").unwrap_or("600"), 600.0)
    match node.attrs.get("viewbox") {
      Some(vb) => {
        let par = node.attrs.get("preserveaspectratio").unwrap_or("xMidYMid meet")
        world = world.mul(viewbox_transform(vb, vw, vh, par))
      }
      None => ()
    }
  }

  let bbox = eval_shape_bbox(node, world)
  let children : Array[ComputedNode] = []

  if node.tag == "use" {
    let ux = parse_double(node.attrs.get("x").unwrap_or("0"), 0.0)
    let uy = parse_double(node.attrs.get("y").unwrap_or("0"), 0.0)
    let use_offset : Mat2D = { a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: ux, f: uy }
    let mut shadow_world = world.mul(use_offset)

    let target_id = extract_use_target_id(node)
    if target_id.length() > 0 {
      let mut cycle = false
      for i = 0; i < visited_ids.length(); i = i + 1 {
        if visited_ids[i] == target_id {
          cycle = true
          break
        }
      }
      if !cycle {
        match doc.id_map.get(target_id) {
          Some(target_node) => {
            visited_ids.push(target_id)
            if target_node.tag == "symbol" {
              let uw = parse_double(node.attrs.get("width").unwrap_or("64"), 64.0)
              let uh = parse_double(node.attrs.get("height").unwrap_or("64"), 64.0)
              match target_node.attrs.get("viewbox") {
                Some(vb) => {
                  let par = target_node.attrs.get("preserveaspectratio").unwrap_or("xMidYMid meet")
                  shadow_world = shadow_world.mul(viewbox_transform(vb, uw, uh, par))
                }
                None => ()
              }
            }
            match build_computed_subtree(
              doc,
              target_node,
              rules,
              style,
              shadow_world,
              true,
              visited_ids,
            ) {
              Some(cn) => {
                bbox.merge(cn.bbox)
                children.push(cn)
              }
              None => ()
            }
            let _ = visited_ids.pop()
          }
          None => ()
        }
      }
    }
  } else {
    for i = 0; i < node.children.length(); i = i + 1 {
      match build_computed_subtree(
        doc,
        node.children[i],
        rules,
        style,
        world,
        is_shadow,
        visited_ids,
      ) {
        Some(cn) => {
          bbox.merge(cn.bbox)
          children.push(cn)
        }
        None => ()
      }
    }
  }

  Some({
    tag: node.tag,
    id_attr: node.id_attr,
    is_shadow,
    style,
    world_transform: world,
    bbox,
    children,
  })
}

pub fn build_computed_tree(doc : SvgDoc) -> ComputedNode? {
  let all_rules : Array[CssRule] = []
  let mut order_offset = 0
  for i = 0; i < doc.stylesheets.length(); i = i + 1 {
    let sheet_rules = parse_stylesheet(doc.stylesheets[i])
    for j = 0; j < sheet_rules.length(); j = j + 1 {
      let r = sheet_rules[j]
      all_rules.push({
        selector: r.selector,
        decls: r.decls,
        order: order_offset + r.order,
      })
    }
    order_offset = order_offset + sheet_rules.length() + 1
  }
  let visited : Array[String] = []
  build_computed_subtree(
    doc,
    doc.root,
    all_rules,
    initial_style(),
    Mat2D::identity(),
    false,
    visited,
  )
}
