// 2D Affine transforms, viewBox mapping, and SVG path/shape bounding box evaluator

pub struct Mat2D {
  a : Double
  b : Double
  c : Double
  d : Double
  e : Double
  f : Double
}

pub fn Mat2D::identity() -> Mat2D {
  { a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: 0.0, f: 0.0 }
}

pub fn Mat2D::mul(self : Mat2D, rhs : Mat2D) -> Mat2D {
  {
    a: self.a * rhs.a + self.c * rhs.b,
    b: self.b * rhs.a + self.d * rhs.b,
    c: self.a * rhs.c + self.c * rhs.d,
    d: self.b * rhs.c + self.d * rhs.d,
    e: self.a * rhs.e + self.c * rhs.f + self.e,
    f: self.b * rhs.e + self.d * rhs.f + self.f,
  }
}

pub fn Mat2D::apply(self : Mat2D, x : Double, y : Double) -> (Double, Double) {
  (self.a * x + self.c * y + self.e, self.b * x + self.d * y + self.f)
}

pub struct BBox {
  mut min_x : Double
  mut min_y : Double
  mut max_x : Double
  mut max_y : Double
  mut valid : Bool
}

pub fn BBox::empty() -> BBox {
  { min_x: 1.0e18, min_y: 1.0e18, max_x: -1.0e18, max_y: -1.0e18, valid: false }
}

pub fn BBox::include_pt(self : BBox, x : Double, y : Double) -> Unit {
  if !self.valid {
    self.min_x = x
    self.max_x = x
    self.min_y = y
    self.max_y = y
    self.valid = true
  } else {
    if x < self.min_x {
      self.min_x = x
    }
    if x > self.max_x {
      self.max_x = x
    }
    if y < self.min_y {
      self.min_y = y
    }
    if y > self.max_y {
      self.max_y = y
    }
  }
}

pub fn BBox::merge(self : BBox, other : BBox) -> Unit {
  if other.valid {
    self.include_pt(other.min_x, other.min_y)
    self.include_pt(other.max_x, other.max_y)
  }
}

fn parse_number_from_chars(arr : Array[Int], pos : Ref[Int]) -> Double? {
  let n = arr.length()
  while pos.val < n && (is_ws(arr[pos.val]) || arr[pos.val] == 44) {
    pos.val = pos.val + 1
  }
  if pos.val >= n {
    return None
  }
  let mut sign = 1.0
  if arr[pos.val] == 45 { // '-'
    sign = -1.0
    pos.val = pos.val + 1
  } else if arr[pos.val] == 43 { // '+'
    pos.val = pos.val + 1
  }
  let mut int_part = 0.0
  let mut has_digit = false
  while pos.val < n && arr[pos.val] >= 48 && arr[pos.val] <= 57 {
    int_part = int_part * 10.0 + (arr[pos.val] - 48).to_double()
    has_digit = true
    pos.val = pos.val + 1
  }
  let mut frac_part = 0.0
  let mut frac_div = 1.0
  if pos.val < n && arr[pos.val] == 46 { // '.'
    pos.val = pos.val + 1
    while pos.val < n && arr[pos.val] >= 48 && arr[pos.val] <= 57 {
      frac_part = frac_part * 10.0 + (arr[pos.val] - 48).to_double()
      frac_div = frac_div * 10.0
      has_digit = true
      pos.val = pos.val + 1
    }
  }
  if !has_digit {
    return None
  }
  let mut val = sign * (int_part + frac_part / frac_div)
  if pos.val < n && (arr[pos.val] == 101 || arr[pos.val] == 69) { // 'e' or 'E'
    let save = pos.val
    pos.val = pos.val + 1
    let mut exp_sign = 1
    if pos.val < n && arr[pos.val] == 45 {
      exp_sign = -1
      pos.val = pos.val + 1
    } else if pos.val < n && arr[pos.val] == 43 {
      pos.val = pos.val + 1
    }
    let mut exp_val = 0
    let mut exp_digits = false
    while pos.val < n && arr[pos.val] >= 48 && arr[pos.val] <= 57 {
      exp_val = exp_val * 10 + (arr[pos.val] - 48)
      exp_digits = true
      pos.val = pos.val + 1
    }
    if !exp_digits {
      pos.val = save
    } else {
      let mut factor = 1.0
      for _k = 0; _k < exp_val; _k = _k + 1 {
        factor = factor * 10.0
      }
      if exp_sign < 0 {
        val = val / factor
      } else {
        val = val * factor
      }
    }
  }
  Some(val)
}

pub fn parse_double(s : String, default_val : Double) -> Double {
  let arr = to_chars(s)
  let pos : Ref[Int] = { val: 0 }
  match parse_number_from_chars(arr, pos) {
    Some(v) => v
    None => default_val
  }
}

pub fn parse_length_px(s : String, font_size : Double, default_val : Double) -> Double {
  let t = trim_str(to_lower_ascii(s))
  if t.length() == 0 {
    return default_val
  }
  let arr = to_chars(t)
  let pos : Ref[Int] = { val: 0 }
  match parse_number_from_chars(arr, pos) {
    None => default_val
    Some(v) => {
      let unit = chars_to_string(arr, pos.val, arr.length())
      if unit == "em" {
        v * font_size
      } else if unit == "rem" {
        v * 16.0
      } else if unit == "pt" {
        v * 1.3333333333333333
      } else if unit == "%" {
        v * 0.01 * font_size
      } else {
        v
      }
    }
  }
}

pub fn parse_number_list(s : String) -> Array[Double] {
  let arr = to_chars(s)
  let pos : Ref[Int] = { val: 0 }
  let out : Array[Double] = []
  while pos.val < arr.length() {
    match parse_number_from_chars(arr, pos) {
      Some(v) => out.push(v)
      None => pos.val = pos.val + 1
    }
  }
  out
}

pub fn parse_transform(s : String) -> Mat2D {
  let t = trim_str(s)
  if t.length() == 0 || t == "none" {
    return Mat2D::identity()
  }
  let arr = to_chars(t)
  let n = arr.length()
  let mut pos = 0
  let mut mat = Mat2D::identity()
  let deg_to_rad = 3.141592653589793 / 180.0

  while pos < n {
    while pos < n && (is_ws(arr[pos]) || arr[pos] == 44) {
      pos = pos + 1
    }
    if pos >= n {
      break
    }
    let fn_start = pos
    while pos < n && arr[pos] != 40 { // '('
      pos = pos + 1
    }
    if pos >= n {
      break
    }
    let fn_name = to_lower_ascii(trim_str(chars_to_string(arr, fn_start, pos)))
    pos = pos + 1 // skip '('
    let args_start = pos
    while pos < n && arr[pos] != 41 { // ')'
      pos = pos + 1
    }
    let args = parse_number_list(chars_to_string(arr, args_start, pos))
    if pos < n {
      pos = pos + 1
    }

    let mut op = Mat2D::identity()
    if fn_name == "translate" {
      let tx = if args.length() >= 1 { args[0] } else { 0.0 }
      let ty = if args.length() >= 2 { args[1] } else { 0.0 }
      op = { a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: tx, f: ty }
    } else if fn_name == "scale" {
      let sx = if args.length() >= 1 { args[0] } else { 1.0 }
      let sy = if args.length() >= 2 { args[1] } else { sx }
      op = { a: sx, b: 0.0, c: 0.0, d: sy, e: 0.0, f: 0.0 }
    } else if fn_name == "rotate" {
      let ang = if args.length() >= 1 { args[0] * deg_to_rad } else { 0.0 }
      let c = @math.cos(ang)
      let s_ang = @math.sin(ang)
      let rot : Mat2D = { a: c, b: s_ang, c: -s_ang, d: c, e: 0.0, f: 0.0 }
      if args.length() >= 3 {
        let cx = args[1]
        let cy = args[2]
        let t1 : Mat2D = { a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: cx, f: cy }
        let t2 : Mat2D = { a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: -cx, f: -cy }
        op = t1.mul(rot).mul(t2)
      } else {
        op = rot
      }
    } else if fn_name == "skewx" {
      let ang = if args.length() >= 1 { args[0] * deg_to_rad } else { 0.0 }
      op = { a: 1.0, b: 0.0, c: @math.tan(ang), d: 1.0, e: 0.0, f: 0.0 }
    } else if fn_name == "skewy" {
      let ang = if args.length() >= 1 { args[0] * deg_to_rad } else { 0.0 }
      op = { a: 1.0, b: @math.tan(ang), c: 0.0, d: 1.0, e: 0.0, f: 0.0 }
    } else if fn_name == "matrix" && args.length() >= 6 {
      op = {
        a: args[0],
        b: args[1],
        c: args[2],
        d: args[3],
        e: args[4],
        f: args[5],
      }
    }
    mat = mat.mul(op)
  }
  mat
}

pub fn viewbox_transform(
  vb_str : String,
  vw : Double,
  vh : Double,
  par_str : String,
) -> Mat2D {
  let nums = parse_number_list(vb_str)
  if nums.length() < 4 || nums[2] <= 0.0 || nums[3] <= 0.0 {
    return Mat2D::identity()
  }
  let vbx = nums[0]
  let vby = nums[1]
  let vbw = nums[2]
  let vbh = nums[3]
  let sx_raw = vw / vbw
  let sy_raw = vh / vbh
  let par = to_lower_ascii(trim_str(par_str))
  let mut sx = sx_raw
  let mut sy = sy_raw
  let mut tx = -vbx * sx
  let mut ty = -vby * sy
  if par != "none" {
    let is_slice = par.contains("slice")
    let u = if is_slice {
      if sx_raw > sy_raw { sx_raw } else { sy_raw }
    } else {
      if sx_raw < sy_raw { sx_raw } else { sy_raw }
    }
    sx = u
    sy = u
    tx = -vbx * u + (vw - vbw * u) * 0.5
    ty = -vby * u + (vh - vbh * u) * 0.5
  }
  { a: sx, b: 0.0, c: 0.0, d: sy, e: tx, f: ty }
}

pub fn eval_shape_bbox(node : SvgNode, world : Mat2D) -> BBox {
  let box = BBox::empty()
  let tag = node.tag
  if tag == "rect" {
    let x = parse_double(node.attrs.get("x").unwrap_or("0"), 0.0)
    let y = parse_double(node.attrs.get("y").unwrap_or("0"), 0.0)
    let w = parse_double(node.attrs.get("width").unwrap_or("0"), 0.0)
    let h = parse_double(node.attrs.get("height").unwrap_or("0"), 0.0)
    let (x0, y0) = world.apply(x, y)
    let (x1, y1) = world.apply(x + w, y)
    let (x2, y2) = world.apply(x + w, y + h)
    let (x3, y3) = world.apply(x, y + h)
    box.include_pt(x0, y0)
    box.include_pt(x1, y1)
    box.include_pt(x2, y2)
    box.include_pt(x3, y3)
  } else if tag == "circle" {
    let cx = parse_double(node.attrs.get("cx").unwrap_or("0"), 0.0)
    let cy = parse_double(node.attrs.get("cy").unwrap_or("0"), 0.0)
    let r = parse_double(node.attrs.get("r").unwrap_or("0"), 0.0)
    let (x0, y0) = world.apply(cx - r, cy - r)
    let (x1, y1) = world.apply(cx + r, cy - r)
    let (x2, y2) = world.apply(cx + r, cy + r)
    let (x3, y3) = world.apply(cx - r, cy + r)
    box.include_pt(x0, y0)
    box.include_pt(x1, y1)
    box.include_pt(x2, y2)
    box.include_pt(x3, y3)
  } else if tag == "ellipse" {
    let cx = parse_double(node.attrs.get("cx").unwrap_or("0"), 0.0)
    let cy = parse_double(node.attrs.get("cy").unwrap_or("0"), 0.0)
    let rx = parse_double(node.attrs.get("rx").unwrap_or("0"), 0.0)
    let ry = parse_double(node.attrs.get("ry").unwrap_or("0"), 0.0)
    let (x0, y0) = world.apply(cx - rx, cy - ry)
    let (x1, y1) = world.apply(cx + rx, cy + ry)
    box.include_pt(x0, y0)
    box.include_pt(x1, y1)
  } else if tag == "line" {
    let x1 = parse_double(node.attrs.get("x1").unwrap_or("0"), 0.0)
    let y1 = parse_double(node.attrs.get("y1").unwrap_or("0"), 0.0)
    let x2 = parse_double(node.attrs.get("x2").unwrap_or("0"), 0.0)
    let y2 = parse_double(node.attrs.get("y2").unwrap_or("0"), 0.0)
    let (ax, ay) = world.apply(x1, y1)
    let (bx, by) = world.apply(x2, y2)
    box.include_pt(ax, ay)
    box.include_pt(bx, by)
  } else if tag == "polygon" || tag == "polyline" {
    let nums = parse_number_list(node.attrs.get("points").unwrap_or(""))
    let mut i = 0
    while i + 1 < nums.length() {
      let (px, py) = world.apply(nums[i], nums[i + 1])
      box.include_pt(px, py)
      i = i + 2
    }
  } else if tag == "path" {
    let d = node.attrs.get("d").unwrap_or("")
    let arr = to_chars(d)
    let n = arr.length()
    let pos : Ref[Int] = { val: 0 }
    let mut cx = 0.0
    let mut cy = 0.0
    let mut sx = 0.0
    let mut sy = 0.0
    let mut cmd = 77 // 'M'
    while pos.val < n {
      while pos.val < n && (is_ws(arr[pos.val]) || arr[pos.val] == 44) {
        pos.val = pos.val + 1
      }
      if pos.val >= n {
        break
      }
      let ch = arr[pos.val]
      if (ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122) {
        cmd = ch
        pos.val = pos.val + 1
        if cmd == 90 || cmd == 122 { // Z/z
          cx = sx
          cy = sy
          let (wx, wy) = world.apply(cx, cy)
          box.include_pt(wx, wy)
          continue
        }
      }
      if cmd == 77 || cmd == 109 || cmd == 76 || cmd == 108 || cmd == 84 || cmd == 116 {
        let x = parse_number_from_chars(arr, pos)
        let y = parse_number_from_chars(arr, pos)
        match (x, y) {
          (Some(vx), Some(vy)) => {
            if cmd == 109 || cmd == 108 || cmd == 116 {
              cx = cx + vx
              cy = cy + vy
            } else {
              cx = vx
              cy = vy
            }
            if cmd == 77 || cmd == 109 {
              sx = cx
              sy = cy
              cmd = if cmd == 77 { 76 } else { 108 }
            }
            let (wx, wy) = world.apply(cx, cy)
            box.include_pt(wx, wy)
          }
          _ => pos.val = pos.val + 1
        }
      } else if cmd == 72 || cmd == 104 { // H/h
        match parse_number_from_chars(arr, pos) {
          Some(vx) => {
            cx = if cmd == 104 { cx + vx } else { vx }
            let (wx, wy) = world.apply(cx, cy)
            box.include_pt(wx, wy)
          }
          None => pos.val = pos.val + 1
        }
      } else if cmd == 86 || cmd == 118 { // V/v
        match parse_number_from_chars(arr, pos) {
          Some(vy) => {
            cy = if cmd == 118 { cy + vy } else { vy }
            let (wx, wy) = world.apply(cx, cy)
            box.include_pt(wx, wy)
          }
          None => pos.val = pos.val + 1
        }
      } else if cmd == 67 || cmd == 99 { // C/c
        let nums : Array[Double] = []
        for _k = 0; _k < 6; _k = _k + 1 {
          match parse_number_from_chars(arr, pos) {
            Some(v) => nums.push(v)
            None => break
          }
        }
        if nums.length() == 6 {
          let rel = cmd == 99
          let x1 = if rel { cx + nums[0] } else { nums[0] }
          let y1 = if rel { cy + nums[1] } else { nums[1] }
          let x2 = if rel { cx + nums[2] } else { nums[2] }
          let y2 = if rel { cy + nums[3] } else { nums[3] }
          let x3 = if rel { cx + nums[4] } else { nums[4] }
          let y3 = if rel { cy + nums[5] } else { nums[5] }
          let (w1x, w1y) = world.apply(x1, y1)
          let (w2x, w2y) = world.apply(x2, y2)
          let (w3x, w3y) = world.apply(x3, y3)
          box.include_pt(w1x, w1y)
          box.include_pt(w2x, w2y)
          box.include_pt(w3x, w3y)
          cx = x3
          cy = y3
        } else {
          pos.val = pos.val + 1
        }
      } else if cmd == 81 || cmd == 113 || cmd == 83 || cmd == 115 { // Q/q/S/s
        let nums : Array[Double] = []
        for _k = 0; _k < 4; _k = _k + 1 {
          match parse_number_from_chars(arr, pos) {
            Some(v) => nums.push(v)
            None => break
          }
        }
        if nums.length() == 4 {
          let rel = cmd == 113 || cmd == 115
          let x1 = if rel { cx + nums[0] } else { nums[0] }
          let y1 = if rel { cy + nums[1] } else { nums[1] }
          let x2 = if rel { cx + nums[2] } else { nums[2] }
          let y2 = if rel { cy + nums[3] } else { nums[3] }
          let (w1x, w1y) = world.apply(x1, y1)
          let (w2x, w2y) = world.apply(x2, y2)
          box.include_pt(w1x, w1y)
          box.include_pt(w2x, w2y)
          cx = x2
          cy = y2
        } else {
          pos.val = pos.val + 1
        }
      } else if cmd == 65 || cmd == 97 { // A/a
        let nums : Array[Double] = []
        for _k = 0; _k < 7; _k = _k + 1 {
          match parse_number_from_chars(arr, pos) {
            Some(v) => nums.push(v)
            None => break
          }
        }
        if nums.length() == 7 {
          cx = if cmd == 97 { cx + nums[5] } else { nums[5] }
          cy = if cmd == 97 { cy + nums[6] } else { nums[6] }
          let (wx, wy) = world.apply(cx, cy)
          box.include_pt(wx, wy)
        } else {
          pos.val = pos.val + 1
        }
      } else {
        pos.val = pos.val + 1
      }
    }
  }
  box
}
