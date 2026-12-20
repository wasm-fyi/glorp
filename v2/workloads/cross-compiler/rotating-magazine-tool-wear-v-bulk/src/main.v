module main

__global (
    wear []int
    installed []int
    renewals []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Dispatches milling jobs across a rotating tool magazine and accounts for wear dependent tool retirement.
@[export: 'benchmark']
fn benchmark() int {
    if wear.len == 0 {
        wear = []int{len: 72, init: 0}
    }
    if installed.len == 0 {
        installed = []int{len: 72, init: 0}
    }
    if renewals.len == 0 {
        renewals = []int{len: 12, init: 0}
    }
  mut digest := 17
  mut batch := 0
  for batch < 34 {
    mut tool := 0
    for tool < 72 {
      wear[tool] = 0
      installed[tool] = 0
      tool = tool + 1
    }
    mut band := 0
    for band < 12 {
      renewals[band] = 0
      band = band + 1
    }
    mut operation := 0
    mut cursor := batch % 72
    mut service_time := 0
    for operation < 2550 {
      band = (29 * operation + 7 * (operation / 11) + 5 * batch) % 12
      mut depth := 2 + (31 * operation + 3 * batch) % 35
      mut distance := 0
      mut found := 0
      for distance < 72 && found == 0 {
        tool = (cursor + distance) % 72
        if tool % 12 == band {
          if wear[tool] + depth < 210 {
            wear[tool] = wear[tool] + depth
            installed[tool] = installed[tool] + 1
            cursor = tool
            service_time = service_time + distance + depth
            found = 1
          } else {
            wear[tool] = 0
            renewals[band] = renewals[band] + 1
            service_time = service_time + 23 + distance
          }
        }
        distance = distance + 1
      }
      operation = operation + 1
    }
    band = 0
    for band < 12 {
      digest = mix(digest, renewals[band])
      band = band + 1
    }
    tool = 0
    for tool < 72 {
      digest = mix(digest, installed[tool] + wear[tool])
      tool = tool + 1
    }
    digest = mix(digest, service_time)
    batch = batch + 1
  }
  return digest
}
