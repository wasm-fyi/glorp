// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Constructs convex parcel boundaries using an integer monotone-chain hull over bucket-sorted survey points.
///|
pub fn benchmark() -> Int {
  let x_values : FixedArray[Int] = FixedArray::make(768, 0)
  let y_values : FixedArray[Int] = FixedArray::make(768, 0)
  let bucket_head : FixedArray[Int] = FixedArray::make(1024, 0)
  let bucket_next : FixedArray[Int] = FixedArray::make(769, 0)
  let hull_stack : FixedArray[Int] = FixedArray::make(1536, 0)
  let mut digest = 17
  let mut parcel = 0
  while (parcel < 26) {
    let mut x = 0
    while (x < 1024) {
      bucket_head[x] = 0
      x = x + 1
    }
    let mut point = 1
    while (point <= 768) {
      x = (point * 89 + parcel * 31) % 1024
      bucket_next[point] = bucket_head[x]
      bucket_head[x] = point
      point = point + 1
    }
    x = 0
    point = 0
    while (x < 1024) {
      let candidate = bucket_head[x]
      if (candidate > 0) {
        x_values[point] = x
        y_values[point] = (candidate * 83 + (candidate / 17) * 59 + parcel * 23) % 1024
        point = point + 1
      }
      x = x + 1
    }
    let mut used = 0
    let mut pass_id = 0
    while (pass_id < 2) {
      let mut c = 0
      let threshold = used
      while (c < point) {
        let mut i = c
        if (pass_id > 0) {
          i = point - c - 1
        }
        let mut dropping = 1
        while (used >= threshold + 2 && dropping > 0) {
          let a = hull_stack[used - 2]
          let b = hull_stack[used - 1]
          let turn = (x_values[b] - x_values[a]) * (y_values[i] - y_values[a]) - (y_values[b] - y_values[a]) * (x_values[i] - x_values[a])
          if (turn <= 0) {
            used = used - 1
          } else {
            dropping = 0
          }
        }
        hull_stack[used] = i
        used = used + 1
        c = c + 1
      }
      used = used - 1
      pass_id = pass_id + 1
    }
    let mut i = 0
    let mut area2 = 0
    while (i < used) {
      let current = hull_stack[i]
      let successor = hull_stack[(i + 1) % used]
      area2 = area2 + x_values[current] * y_values[successor] - y_values[current] * x_values[successor]
      i = i + 1
    }
    digest = mix(digest, used)
    digest = mix(digest, area2)
    parcel = parcel + 1
  }
  return digest
}
