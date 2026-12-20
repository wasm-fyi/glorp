// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Parses nested assembly expressions into checked material costs, leaf counts and component depth.
///|
pub fn benchmark() -> Int {
  let token_stream : FixedArray[Int] = FixedArray::make(8192, 0)
  let costs : FixedArray[Int] = FixedArray::make(128, 0)
  let leaves : FixedArray[Int] = FixedArray::make(128, 0)
  let multiplier : FixedArray[Int] = FixedArray::make(128, 0)
  let mut digest = 17
  let mut plant = 0
  while (plant < 30) {
    let mut used = 0
    let mut batch = 0
    while (batch < 128) {
      let layers = 1 + (batch * 37 + plant * 13) % 9
      let mut level = 0
      while (level < layers) {
        let count = 1 + (batch * 7 + level * 17 + plant * 13) % 3
        token_stream[used] = 1000 + count
        token_stream[used + 1] = 13 + (batch * 19 + level * 31 + plant * 43) % 113
        used = used + 2
        level = level + 1
      }
      level = layers
      while (level > 0) {
        level = level - 1
        token_stream[used] = 21 + (batch * 17 + level * 13 + plant * 37) % 107
        token_stream[used + 1] = 0
        used = used + 2
      }
      batch = batch + 1
    }
    let mut pos = 0
    let mut depth = 0
    let mut most_nested = 0
    let mut total_cost = 0
    let mut total_leaves = 0
    while (pos < used) {
      let token = token_stream[pos]
      if (token >= 1000) {
        costs[depth] = 0
        leaves[depth] = 0
        multiplier[depth] = token - 1000
        depth = depth + 1
        if (depth > most_nested) {
          most_nested = depth
        }
      } else if (token == 0) {
        depth = depth - 1
        let product = costs[depth] * multiplier[depth]
        let count = leaves[depth] * multiplier[depth]
        if (depth == 0) {
          total_cost = total_cost + product
          total_leaves = total_leaves + count
          digest = mix(digest, product)
          digest = mix(digest, count)
        } else {
          costs[depth - 1] = costs[depth - 1] + product
          leaves[depth - 1] = leaves[depth - 1] + count
        }
      } else {
        costs[depth - 1] = costs[depth - 1] + token
        leaves[depth - 1] = leaves[depth - 1] + 1
      }
      pos = pos + 1
    }
    digest = mix(digest, total_cost % 16777213)
    digest = mix(digest, total_leaves)
    digest = mix(digest, most_nested)
    plant = plant + 1
  }
  return digest
}
