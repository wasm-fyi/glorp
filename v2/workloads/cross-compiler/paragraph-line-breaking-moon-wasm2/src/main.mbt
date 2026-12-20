// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Lays out variable-width paragraphs using cubic raggedness, break penalties and line reconstruction.
///|
pub fn benchmark() -> Int {
  let word_width : FixedArray[Int] = FixedArray::make(384, 0)
  let break_fee : FixedArray[Int] = FixedArray::make(384, 0)
  let plan_cost : FixedArray[Int] = FixedArray::make(385, 0)
  let line_stop : FixedArray[Int] = FixedArray::make(384, 0)
  let mut digest = 17
  let mut document = 0
  while (document < 40) {
    let words = 300 + (document * 47) % 85
    let margin = 92 + document % 41
    let mut pos = 0
    while (pos < words) {
      word_width[pos] = 2 + (pos * 13 + document * 7 + (pos / 11) * 19) % 19
      break_fee[pos] = (pos * 19 + document * 17) % 79
      pos = pos + 1
    }
    plan_cost[words] = 0
    pos = words
    while (pos > 0) {
      pos = pos - 1
      let mut width = 0
      let mut best = 100000000
      let mut best_end = pos + 1
      let mut next_pos = pos
      while (next_pos < words && width <= margin) {
        width = width + word_width[next_pos]
        if (width <= margin) {
          let remaining = margin - width
          let mut fee = plan_cost[next_pos + 1]
          if (next_pos + 1 < words) {
            fee = fee + remaining * remaining * remaining + break_fee[next_pos]
          }
          if (fee < best) {
            best = fee
            best_end = next_pos + 1
          }
        }
        width = width + 2
        next_pos = next_pos + 1
      }
      plan_cost[pos] = best
      line_stop[pos] = best_end
    }
    digest = mix(digest, plan_cost[0])
    pos = 0
    while (pos < words) {
      let next_pos = line_stop[pos]
      digest = mix(digest, next_pos - pos)
      pos = next_pos
    }
    document = document + 1
  }
  return digest
}
