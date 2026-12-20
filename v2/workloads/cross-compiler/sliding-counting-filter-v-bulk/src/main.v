module main

__global (
    recent []int
    exact []int
    hashed []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Tracks duplicate sensor sessions with three counting-filter projections and an exact active-window audit.
@[export: 'benchmark']
fn benchmark() int {
    if recent.len == 0 {
        recent = []int{len: 384, init: 0}
    }
    if exact.len == 0 {
        exact = []int{len: 4096, init: 0}
    }
    if hashed.len == 0 {
        hashed = []int{len: 1024, init: 0}
    }
  mut digest := 17
  mut site := 0
  for site < 30 {
    mut pos := 0
    for pos < 1024 {
      hashed[pos] = 0
      pos = pos + 1
    }
    pos = 0
    for pos < 4096 {
      exact[pos] = 0
      pos = pos + 1
    }
    mut packet := 0
    mut predicted := 0
    mut duplicate := 0
    mut false_positive := 0
    for packet < 8192 {
      mut slot := packet % 384
      if packet >= 384 {
        mut previous_id := recent[slot]
        mut a := (previous_id * 73 + (previous_id / 13) * 31 + site * 29) % 1024
        mut b := (previous_id * 19 + (previous_id / 31) * 47 + site * 17) % 1024
        mut c := (previous_id * 47 + (previous_id / 11) * 73 + site * 13) % 1024
        hashed[a] = hashed[a] - 1
        hashed[b] = hashed[b] - 1
        hashed[c] = hashed[c] - 1
        exact[previous_id] = exact[previous_id] - 1
      }
      mut device_id := (packet * 193 + (packet / 17) * 71 + site * 83) % 4096
      if (packet * 71 + site * 29) % 83 < 34 {
        device_id = (packet * 53 + (packet / 23) * 71 + site * 17) % 384
      }
      mut a := (device_id * 73 + (device_id / 13) * 31 + site * 29) % 1024
      mut b := (device_id * 19 + (device_id / 31) * 47 + site * 17) % 1024
      mut c := (device_id * 47 + (device_id / 11) * 73 + site * 13) % 1024
      if hashed[a] > 0 && hashed[b] > 0 && hashed[c] > 0 {
        predicted = predicted + 1
        if exact[device_id] == 0 {
          false_positive = false_positive + 1
        }
      }
      if exact[device_id] > 0 {
        duplicate = duplicate + 1
      }
      hashed[a] = hashed[a] + 1
      hashed[b] = hashed[b] + 1
      hashed[c] = hashed[c] + 1
      exact[device_id] = exact[device_id] + 1
      recent[slot] = device_id
      if packet % 67 == 0 {
        digest = mix(digest, predicted)
        digest = mix(digest, duplicate)
        digest = mix(digest, false_positive)
      }
      packet = packet + 1
    }
    digest = mix(digest, predicted)
    digest = mix(digest, duplicate)
    digest = mix(digest, false_positive)
    site = site + 1
  }
  return digest
}
