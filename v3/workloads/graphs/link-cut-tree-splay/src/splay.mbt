// Auxiliary Splay Tree operations on preferred paths

fn is_right_child(x : LctNode, p : LctNode) -> Bool {
  match p.right {
    Some(r) => r.id == x.id
    None => false
  }
}

fn rotate(x : LctNode) -> Unit {
  let y = x.parent.unwrap()
  let z_opt = y.parent
  let y_was_root = y.is_root()
  let x_is_right = is_right_child(x, y)

  if x_is_right {
    let b = x.left
    y.right = b
    match b {
      Some(bn) => bn.parent = Some(y)
      None => ()
    }
    x.left = Some(y)
  } else {
    let b = x.right
    y.left = b
    match b {
      Some(bn) => bn.parent = Some(y)
      None => ()
    }
    x.right = Some(y)
  }

  y.parent = Some(x)
  x.parent = z_opt

  if !y_was_root {
    let z = z_opt.unwrap()
    if is_right_child(y, z) {
      z.right = Some(x)
    } else {
      z.left = Some(x)
    }
  }

  y.pull_up()
  x.pull_up()
}

fn push_all_down(x : LctNode, stack : Array[LctNode]) -> Unit {
  stack.clear()
  let mut cur = x
  stack.push(cur)
  while !cur.is_root() {
    cur = cur.parent.unwrap()
    stack.push(cur)
  }
  let mut i = stack.length()
  while i > 0 {
    i = i - 1
    stack[i].push_down()
  }
}

fn splay(x : LctNode, stack : Array[LctNode]) -> Unit {
  push_all_down(x, stack)
  while !x.is_root() {
    let y = x.parent.unwrap()
    if !y.is_root() {
      let z = y.parent.unwrap()
      if is_right_child(x, y) == is_right_child(y, z) {
        rotate(y)
      } else {
        rotate(x)
      }
    }
    rotate(x)
  }
}
