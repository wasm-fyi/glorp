package main

accepted: [64]i32
waits: [64]i32
active_staff: [64]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Smooths per-depot dispatch demand under volume windows, short retry queues and hysteretic staffing limits.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  cycle: i32 = 0
  for (cycle < 33) {
    accepted = {}
    waits = {}
    active_staff = {}
    depot: i32 = 0
    minute: i32 = 0
    for (minute < 360) {
      depot = 0
      for (depot < 64) {
        inbound: i32 = (31 * depot + 29 * minute + (minute / 17) * cycle) % 91
        waiting: i32 = waits[depot] + inbound
        if (waiting > 81 && active_staff[depot] < 6) {
          active_staff[depot] = active_staff[depot] + 1
        } else if (waiting < 29 && active_staff[depot] > 0) {
          active_staff[depot] = active_staff[depot] - 1
        }
        shipped: i32 = 14 + active_staff[depot] * 6 + depot % 11
        if (shipped > waiting) {
          shipped = waiting
        }
        waits[depot] = waiting - shipped
        if (waits[depot] > 137) {
          waits[depot] = 137
        }
        accepted[depot] = accepted[depot] + shipped
        depot = depot + 1
      }
      minute = minute + 1
    }
    depot = 0
    for (depot < 64) {
      digest = mix(digest, accepted[depot] + 91 * waits[depot] + active_staff[depot])
      depot = depot + 1
    }
    cycle = cycle + 1
  }
  return digest
}
