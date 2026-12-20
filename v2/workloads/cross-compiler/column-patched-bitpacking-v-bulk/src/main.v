module main

__global (
    input_values []int
    full_width []int
    packed_bytes []int
    patches []int
    patch_signatures []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Encodes narrow integer data pages with block bit widths and a sparse table of full-width exceptions.
@[export: 'benchmark']
fn benchmark() int {
    if input_values.len == 0 {
        input_values = []int{len: 2048, init: 0}
    }
    if full_width.len == 0 {
        full_width = []int{len: 33, init: 0}
    }
    if packed_bytes.len == 0 {
        packed_bytes = []int{len: 4096, init: 0}
    }
    if patches.len == 0 {
        patches = []int{len: 2048, init: 0}
    }
    if patch_signatures.len == 0 {
        patch_signatures = []int{len: 2048, init: 0}
    }
  mut digest := 17
  mut page := 0
  for page < 32 {
    mut pos := 0
    for pos < 2048 {
      mut value := (pos * 73 + page * 97 + (pos / 31) * 191) % (31 + 29 * ((pos / 128 + page) % 13))
      if (pos * 31 + page * 13) % 97 < 4 {
        value = value + 5300 + (pos * 131 + page * 173) % 32768
      }
      input_values[pos] = value
      pos = pos + 1
    }
    mut block_id := 0
    mut used := 0
    mut total_width := 0
    mut write_index := 0
    mut accumulator := 0
    mut factor := 1
    for block_id < 32 {
      mut index := block_id * 64
      mut width := 0
      mut power := 1
      mut more := 1
      for more > 0 {
        mut spikes := 0
        mut sample := 0
        for sample < 64 {
          if input_values[index + sample] >= power {
            spikes = spikes + 1
          }
          sample = sample + 1
        }
        if spikes <= 8 {
          more = 0
        } else {
          width = width + 1
          power = power * 2
        }
      }
      full_width[block_id] = power
      total_width = total_width + 64 * width
      mut sample := 0
      for sample < 64 {
        mut value := input_values[index + sample]
        accumulator = accumulator + (value % power) * factor
        factor = factor * power
        for factor >= 256 {
          packed_bytes[write_index] = accumulator % 256
          accumulator = accumulator / 256
          factor = factor / 256
          write_index = write_index + 1
        }
        if value >= power {
          patches[used] = value
          patch_signatures[used] = index + sample
          used = used + 1
        }
        sample = sample + 1
      }
      block_id = block_id + 1
    }
    if factor > 1 {
      packed_bytes[write_index] = accumulator
    }
    digest = mix(digest, total_width)
    digest = mix(digest, used)
    pos = 0
    mut next_patch := 0
    mut read_index := 0
    accumulator = 0
    factor = 1
    for pos < 2048 {
      mut width_index := pos / 64
      mut power := full_width[width_index]
      for factor < power {
        accumulator = accumulator + packed_bytes[read_index] * factor
        factor = factor * 256
        read_index = read_index + 1
      }
      mut value := accumulator % power
      accumulator = accumulator / power
      factor = factor / power
      if next_patch < used {
        if patch_signatures[next_patch] == pos {
          value = patches[next_patch]
          next_patch = next_patch + 1
        }
      }
      digest = mix(digest, value)
      pos = pos + 1
    }
    page = page + 1
  }
  return digest
}
