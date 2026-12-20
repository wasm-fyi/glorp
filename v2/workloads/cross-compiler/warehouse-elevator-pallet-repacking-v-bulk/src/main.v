module main

__global (
    mass []int
    overflow []int
    transferred []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Reconciles pallet mass against bay axle limits and moves overflow stock through a neighboring consolidation lane.
@[export: 'benchmark']
fn benchmark() int {
    if mass.len == 0 {
        mass = []int{len: 90, init: 0}
    }
    if overflow.len == 0 {
        overflow = []int{len: 90, init: 0}
    }
    if transferred.len == 0 {
        transferred = []int{len: 90, init: 0}
    }
  mut digest := 17
  mut run_id := 0
  for run_id < 36 {
    mut bay := 0
    for bay < 90 {
      mass[bay] = 0
      overflow[bay] = 0
      transferred[bay] = 0
      bay = bay + 1
    }
    mut load_id := 0
    for load_id < 3810 {
      bay = (13 * load_id + 19 * (load_id / 7) + 23 * run_id) % 90
      mut pieces := 24 + (5 * load_id + 11 * run_id) % 263
      mut left := pieces
      mut routes := 0
      for left > 0 && routes < 4 {
        mut headroom := 1078 + (61 * bay + 19 * run_id) % 642 - mass[bay]
        mut moved := left
        if headroom < moved {
          moved = headroom
        }
        mass[bay] = mass[bay] + moved
        transferred[bay] = transferred[bay] + routes * moved
        left = left - moved
        bay = (bay + 11) % 90
        routes = routes + 1
      }
      overflow[bay] = overflow[bay] + left
      if load_id % 7 == 6 {
        mut served_bay := (37 * load_id + run_id) % 90
        mass[served_bay] = mass[served_bay] / 4
      }
      load_id = load_id + 1
    }
    bay = 0
    for bay < 90 {
      digest = mix(digest, mass[bay] + 5 * overflow[bay] + transferred[bay])
      bay = bay + 1
    }
    run_id = run_id + 1
  }
  return digest
}
