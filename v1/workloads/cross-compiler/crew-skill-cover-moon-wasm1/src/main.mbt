// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Finds minimum-cost maintenance crews for required skill masks using snapshot dynamic programming.
///|
pub fn benchmark() -> Int {
  let optimal : FixedArray[Int] = FixedArray::make(512, 0)
  let next_cost : FixedArray[Int] = FixedArray::make(512, 0)
  let merged_map : FixedArray[Int] = FixedArray::make(512, 0)
  let mut digest = 17
  let mut project = 0
  while (project < 48) {
    let mut subset = 0
    while (subset < 512) {
      optimal[subset] = 20000
      subset = subset + 1
    }
    optimal[0] = 0
    let mut worker = 0
    while (worker < 57) {
      let skills = (worker * 53 + project * 31 + (worker / 11) * 173) % 512
      let charge = 31 + (worker * 71 + project * 13 + (worker / 5) * 19) % 877
      subset = 0
      while (subset < 512) {
        next_cost[subset] = optimal[subset]
        subset = subset + 1
      }
      merged_map[0] = skills
      let mut stride = 1
      while (stride < 512) {
        let mut added = 0
        if ((skills / stride) % 2 == 0) {
          added = stride
        }
        subset = 0
        while (subset < stride) {
          merged_map[subset + stride] = merged_map[subset] + added
          subset = subset + 1
        }
        stride = stride * 2
      }
      subset = 0
      while (subset < 512) {
        let merged = merged_map[subset]
        let quote = optimal[subset] + charge
        if (quote < next_cost[merged]) {
          next_cost[merged] = quote
        }
        subset = subset + 1
      }
      subset = 0
      while (subset < 512) {
        optimal[subset] = next_cost[subset]
        subset = subset + 1
      }
      worker = worker + 1
    }
    let mut bit = 1
    while (bit < 512) {
      subset = 0
      while (subset < 512) {
        if ((subset / bit) % 2 == 0) {
          let bigger = subset + bit
          if (optimal[bigger] < optimal[subset]) {
            optimal[subset] = optimal[bigger]
          }
        }
        subset = subset + 1
      }
      bit = bit * 2
    }
    subset = 0
    while (subset < 512) {
      digest = mix(digest, optimal[subset])
      subset = subset + 1
    }
    project = project + 1
  }
  return digest
}
