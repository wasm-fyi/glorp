package main

input_values: [2048]i32
full_width: [33]i32
packed_bytes: [4096]i32
patches: [2048]i32
patch_signatures: [2048]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Encodes narrow integer data pages with block bit widths and a sparse table of full-width exceptions.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  page: i32 = 0
  for (page < 32) {
    pos: i32 = 0
    for (pos < 2048) {
      value: i32 = (pos * 73 + page * 97 + (pos / 31) * 191) % (31 + 29 * ((pos / 128 + page) % 13))
      if ((pos * 31 + page * 13) % 97 < 4) {
        value = value + 5300 + (pos * 131 + page * 173) % 32768
      }
      input_values[pos] = value
      pos = pos + 1
    }
    block_id: i32 = 0
    used: i32 = 0
    total_width: i32 = 0
    write_index: i32 = 0
    accumulator: i32 = 0
    factor: i32 = 1
    for (block_id < 32) {
      index: i32 = block_id * 64
      width: i32 = 0
      power: i32 = 1
      more: i32 = 1
      for (more > 0) {
        spikes: i32 = 0
        sample: i32 = 0
        for (sample < 64) {
          if (input_values[index + sample] >= power) {
            spikes = spikes + 1
          }
          sample = sample + 1
        }
        if (spikes <= 8) {
          more = 0
        } else {
          width = width + 1
          power = power * 2
        }
      }
      full_width[block_id] = power
      total_width = total_width + 64 * width
      sample: i32 = 0
      for (sample < 64) {
        value: i32 = input_values[index + sample]
        accumulator = accumulator + (value % power) * factor
        factor = factor * power
        for (factor >= 256) {
          packed_bytes[write_index] = accumulator % 256
          accumulator = accumulator / 256
          factor = factor / 256
          write_index = write_index + 1
        }
        if (value >= power) {
          patches[used] = value
          patch_signatures[used] = index + sample
          used = used + 1
        }
        sample = sample + 1
      }
      block_id = block_id + 1
    }
    if (factor > 1) {
      packed_bytes[write_index] = accumulator
    }
    digest = mix(digest, total_width)
    digest = mix(digest, used)
    pos = 0
    next_patch: i32 = 0
    read_index: i32 = 0
    accumulator = 0
    factor = 1
    for (pos < 2048) {
      width_index: i32 = pos / 64
      power: i32 = full_width[width_index]
      for (factor < power) {
        accumulator = accumulator + packed_bytes[read_index] * factor
        factor = factor * 256
        read_index = read_index + 1
      }
      value: i32 = accumulator % power
      accumulator = accumulator / power
      factor = factor / power
      if (next_patch < used) {
        if (patch_signatures[next_patch] == pos) {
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
