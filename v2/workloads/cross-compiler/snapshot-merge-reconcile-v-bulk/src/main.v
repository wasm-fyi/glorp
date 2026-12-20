module main

__global (
    keys []int
    clocks []int
    entries []int
    heads []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Reconciles three ordered catalog replicas using revision precedence, deletion tombstones and streamed checksums.
@[export: 'benchmark']
fn benchmark() int {
    if keys.len == 0 {
        keys = []int{len: 3072, init: 0}
    }
    if clocks.len == 0 {
        clocks = []int{len: 3072, init: 0}
    }
    if entries.len == 0 {
        entries = []int{len: 3072, init: 0}
    }
    if heads.len == 0 {
        heads = []int{len: 3, init: 0}
    }
  mut digest := 17
  mut shard := 0
  for shard < 32 {
    mut replica := 0
    for replica < 3 {
      heads[replica] = 0
      mut key := 0
      mut index := 0
      for index < 1024 {
        key = key + (index * 29 + shard * 13 + replica * 7) % 4
        mut offset := replica * 1024 + index
        keys[offset] = key
        clocks[offset] = 1 + (key * 17 + index * 37 + shard * 13 + replica * 23) % 213
        entries[offset] = (key * 13 + index * 19 + replica * 31) % 107
        if (key + replica * 7 + index) % 11 == 0 {
          entries[offset] = 0
        }
        index = index + 1
      }
      replica = replica + 1
    }
    mut pending := 1
    for pending > 0 {
      mut key := 8192
      replica = 0
      for replica < 3 {
        mut cursor := heads[replica]
        if cursor < 1024 {
          mut offset := replica * 1024 + cursor
          if keys[offset] < key {
            key = keys[offset]
          }
        }
        replica = replica + 1
      }
      if key == 8192 {
        pending = 0
      } else {
        mut winning_clock := 0
        mut winning_value := 0
        replica = 0
        for replica < 3 {
          mut cursor := heads[replica]
          mut reading := 1
          for cursor < 1024 && reading > 0 {
            mut offset := replica * 1024 + cursor
            if keys[offset] == key {
              if clocks[offset] >= winning_clock {
                winning_clock = clocks[offset]
                winning_value = entries[offset]
              }
              cursor = cursor + 1
            } else {
              reading = 0
            }
          }
          heads[replica] = cursor
          replica = replica + 1
        }
        if winning_value > 0 {
          digest = mix(digest, key)
          digest = mix(digest, winning_clock * 113 + winning_value)
        }
      }
    }
    digest = mix(digest, shard)
    shard = shard + 1
  }
  return digest
}
