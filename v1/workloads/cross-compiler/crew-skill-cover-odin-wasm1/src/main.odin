package main

optimal: [512]i32
next_cost: [512]i32
merged_map: [512]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Finds minimum-cost maintenance crews for required skill masks using snapshot dynamic programming.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  project: i32 = 0
  for (project < 48) {
    subset: i32 = 0
    for (subset < 512) {
      optimal[subset] = 20000
      subset = subset + 1
    }
    optimal[0] = 0
    worker: i32 = 0
    for (worker < 57) {
      skills: i32 = (worker * 53 + project * 31 + (worker / 11) * 173) % 512
      charge: i32 = 31 + (worker * 71 + project * 13 + (worker / 5) * 19) % 877
      subset = 0
      for (subset < 512) {
        next_cost[subset] = optimal[subset]
        subset = subset + 1
      }
      merged_map[0] = skills
      stride: i32 = 1
      for (stride < 512) {
        added: i32 = 0
        if ((skills / stride) % 2 == 0) {
          added = stride
        }
        subset = 0
        for (subset < stride) {
          merged_map[subset + stride] = merged_map[subset] + added
          subset = subset + 1
        }
        stride = stride * 2
      }
      subset = 0
      for (subset < 512) {
        merged: i32 = merged_map[subset]
        quote: i32 = optimal[subset] + charge
        if (quote < next_cost[merged]) {
          next_cost[merged] = quote
        }
        subset = subset + 1
      }
      subset = 0
      for (subset < 512) {
        optimal[subset] = next_cost[subset]
        subset = subset + 1
      }
      worker = worker + 1
    }
    bit: i32 = 1
    for (bit < 512) {
      subset = 0
      for (subset < 512) {
        if ((subset / bit) % 2 == 0) {
          bigger: i32 = subset + bit
          if (optimal[bigger] < optimal[subset]) {
            optimal[subset] = optimal[bigger]
          }
        }
        subset = subset + 1
      }
      bit = bit * 2
    }
    subset = 0
    for (subset < 512) {
      digest = mix(digest, optimal[subset])
      subset = subset + 1
    }
    project = project + 1
  }
  return digest
}
