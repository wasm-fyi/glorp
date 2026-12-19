pub struct Rect {
  x : Double
  y : Double
  w : Double
  h : Double
}

pub struct TreeNode {
  id : Int
  mut weight : Double
  children : Array[TreeNode]
  mut rect : Rect
}

pub fn new_leaf(id : Int, weight : Double) -> TreeNode {
  { id, weight, children: [], rect: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 } }
}

pub fn new_branch(id : Int, children : Array[TreeNode]) -> TreeNode {
  { id, weight: 0.0, children, rect: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 } }
}

pub fn compute_weights(node : TreeNode) -> Double {
  if node.children.length() == 0 {
    return node.weight
  }
  let mut sum = 0.0
  for i = 0; i < node.children.length(); i = i + 1 {
    sum = sum + compute_weights(node.children[i])
  }
  node.weight = sum
  sum
}

fn sort_desc(nodes : Array[TreeNode]) -> Unit {
  let n = nodes.length()
  for i = 1; i < n; i = i + 1 {
    let key = nodes[i]
    let mut j = i - 1
    while j >= 0 && nodes[j].weight < key.weight {
      nodes[j + 1] = nodes[j]
      j = j - 1
    }
    nodes[j + 1] = key
  }
}

fn worst_ratio(row_areas : Array[Double], row_sum : Double, side : Double) -> Double {
  if row_areas.length() == 0 || side <= 1.0e-12 || row_sum <= 1.0e-12 {
    return 1.0e30
  }
  let mut r_min = row_areas[0]
  let mut r_max = row_areas[0]
  for i = 1; i < row_areas.length(); i = i + 1 {
    let a = row_areas[i]
    if a < r_min { r_min = a }
    if a > r_max { r_max = a }
  }
  let s2 = row_sum * row_sum
  let w2 = side * side
  let a = (w2 * r_max) / s2
  let b = s2 / (w2 * r_min)
  if a > b { a } else { b }
}

fn commit_row(
  nodes : Array[TreeNode],
  areas : Array[Double],
  start_idx : Int,
  count : Int,
  row_sum : Double,
  bx : Double,
  by : Double,
  bw : Double,
  bh : Double
) -> Rect {
  if bw >= bh {
    // Lay out vertical column along left edge of remaining rect
    let col_w = row_sum / bh
    let mut cur_y = by
    for i = 0; i < count; i = i + 1 {
      let idx = start_idx + i
      let h = areas[idx] / col_w
      nodes[idx].rect = { x: bx, y: cur_y, w: col_w, h }
      cur_y = cur_y + h
    }
    { x: bx + col_w, y: by, w: bw - col_w, h: bh }
  } else {
    // Lay out horizontal row along top edge of remaining rect
    let row_h = row_sum / bw
    let mut cur_x = bx
    for i = 0; i < count; i = i + 1 {
      let idx = start_idx + i
      let w = areas[idx] / row_h
      nodes[idx].rect = { x: cur_x, y: by, w, h: row_h }
      cur_x = cur_x + w
    }
    { x: bx, y: by + row_h, w: bw, h: bh - row_h }
  }
}

fn squarify_children(node : TreeNode, box : Rect) -> Unit {
  let n = node.children.length()
  if n == 0 || node.weight <= 0.0 || box.w <= 0.0 || box.h <= 0.0 {
    return
  }
  sort_desc(node.children)

  let total_area = box.w * box.h
  let scale = total_area / node.weight
  let areas : Array[Double] = []
  for i = 0; i < n; i = i + 1 {
    areas.push(node.children[i].weight * scale)
  }

  let mut rem = box
  let mut idx = 0
  let row_areas : Array[Double] = []

  while idx < n {
    let side = if rem.w < rem.h { rem.w } else { rem.h }
    row_areas.clear()
    let first_area = areas[idx]
    row_areas.push(first_area)
    let mut row_sum = first_area
    let mut cur_worst = worst_ratio(row_areas, row_sum, side)
    let mut count = 1

    while idx + count < n {
      let next_area = areas[idx + count]
      row_areas.push(next_area)
      let next_sum = row_sum + next_area
      let next_worst = worst_ratio(row_areas, next_sum, side)
      if next_worst <= cur_worst {
        row_sum = next_sum
        cur_worst = next_worst
        count = count + 1
      } else {
        let _ = row_areas.pop()
        break
      }
    }

    rem = commit_row(
      node.children,
      areas,
      idx,
      count,
      row_sum,
      rem.x,
      rem.y,
      rem.w,
      rem.h
    )
    idx = idx + count
  }
}

pub fn layout_treemap(node : TreeNode, box : Rect, pad : Double) -> Unit {
  node.rect = box
  if node.children.length() == 0 {
    return
  }
  let inner_w = box.w - 2.0 * pad
  let inner_h = box.h - 2.0 * pad
  let inner : Rect = if inner_w > 2.0 && inner_h > 2.0 {
    { x: box.x + pad, y: box.y + pad, w: inner_w, h: inner_h }
  } else {
    box
  }
  squarify_children(node, inner)
  for i = 0; i < node.children.length(); i = i + 1 {
    let child = node.children[i]
    layout_treemap(child, child.rect, pad * 0.5)
  }
}
