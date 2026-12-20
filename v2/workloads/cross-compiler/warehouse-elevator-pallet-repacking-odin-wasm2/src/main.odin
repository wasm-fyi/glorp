package main

mass: [90]i32
overflow: [90]i32
transferred: [90]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Reconciles pallet mass against bay axle limits and moves overflow stock through a neighboring consolidation lane.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  run_id: i32 = 0
  for (run_id < 36) {
    mass = {}
    overflow = {}
    transferred = {}
    bay: i32 = 0
    load_id: i32 = 0
    for (load_id < 3810) {
      bay = (13 * load_id + 19 * (load_id / 7) + 23 * run_id) % 90
      pieces: i32 = 24 + (5 * load_id + 11 * run_id) % 263
      left: i32 = pieces
      routes: i32 = 0
      for (left > 0 && routes < 4) {
        headroom: i32 = 1078 + (61 * bay + 19 * run_id) % 642 - mass[bay]
        moved: i32 = left
        if (headroom < moved) {
          moved = headroom
        }
        mass[bay] = mass[bay] + moved
        transferred[bay] = transferred[bay] + routes * moved
        left = left - moved
        bay = (bay + 11) % 90
        routes = routes + 1
      }
      overflow[bay] = overflow[bay] + left
      if (load_id % 7 == 6) {
        served_bay: i32 = (37 * load_id + run_id) % 90
        mass[served_bay] = mass[served_bay] / 4
      }
      load_id = load_id + 1
    }
    bay = 0
    for (bay < 90) {
      digest = mix(digest, mass[bay] + 5 * overflow[bay] + transferred[bay])
      bay = bay + 1
    }
    run_id = run_id + 1
  }
  return digest
}
