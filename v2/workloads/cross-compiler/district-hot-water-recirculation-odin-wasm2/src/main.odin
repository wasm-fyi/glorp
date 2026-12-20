package main

supply: [192]i32
return_water: [192]i32
demand: [192]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Solves hot water delivery and return temperatures across a district ring with weather driven withdrawal.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  weather: i32 = 0
  for (weather < 30) {
    supply = {}
    return_water = {}
    node: i32 = 0
    node = 0
    for (node < 192) {
      supply[node] = 520 + (13 * node + 31 * weather) % 270
      demand[node] = 8 + (11 * node + 5 * (weather / 3)) % 83
      node = node + 1
    }
    sweep: i32 = 0
    for (sweep < 22) {
      node = 0
      for (node < 192) {
        inlet: i32 = supply[(node + 191) % 192]
        outlet: i32 = (3 * supply[node] + inlet + 4 * (780 - demand[node])) / 8
        return_water[node] = (3 * outlet + return_water[(node + 1) % 192]) / 4
        supply[node] = outlet
        node = node + 1
      }
      sweep = sweep + 1
    }
    node = 0
    for (node < 192) {
      digest = mix(digest, supply[node] - return_water[node] + 900)
      node = node + 1
    }
    weather = weather + 1
  }
  return digest
}
