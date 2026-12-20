module main

__global (
    accepted []int
    waits []int
    active_staff []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Smooths per-depot dispatch demand under volume windows, short retry queues and hysteretic staffing limits.
@[export: 'benchmark']
fn benchmark() int {
    if accepted.len == 0 {
        accepted = []int{len: 64, init: 0}
    }
    if waits.len == 0 {
        waits = []int{len: 64, init: 0}
    }
    if active_staff.len == 0 {
        active_staff = []int{len: 64, init: 0}
    }
  mut digest := 17
  mut cycle := 0
  for cycle < 33 {
    mut depot := 0
    for depot < 64 {
      accepted[depot] = 0
      waits[depot] = 0
      active_staff[depot] = 0
      depot = depot + 1
    }
    mut minute := 0
    for minute < 360 {
      depot = 0
      for depot < 64 {
        mut inbound := (31 * depot + 29 * minute + (minute / 17) * cycle) % 91
        mut waiting := waits[depot] + inbound
        if waiting > 81 && active_staff[depot] < 6 {
          active_staff[depot] = active_staff[depot] + 1
        } else if waiting < 29 && active_staff[depot] > 0 {
          active_staff[depot] = active_staff[depot] - 1
        }
        mut shipped := 14 + active_staff[depot] * 6 + depot % 11
        if shipped > waiting {
          shipped = waiting
        }
        waits[depot] = waiting - shipped
        if waits[depot] > 137 {
          waits[depot] = 137
        }
        accepted[depot] = accepted[depot] + shipped
        depot = depot + 1
      }
      minute = minute + 1
    }
    depot = 0
    for depot < 64 {
      digest = mix(digest, accepted[depot] + 91 * waits[depot] + active_staff[depot])
      depot = depot + 1
    }
    cycle = cycle + 1
  }
  return digest
}
