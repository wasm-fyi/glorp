// Fold benchmark outputs in the same order as the independent model.
function mix(digest: i32, value: i32): i32 {
  return (digest * 31 + value) % 16777213;
}

// Encodes narrow integer data pages with block bit widths and a sparse table of full-width exceptions.
const input_values = new StaticArray<i32>(2048);
const full_width = new StaticArray<i32>(33);
const packed_bytes = new StaticArray<i32>(4096);
const patches = new StaticArray<i32>(2048);
const patch_signatures = new StaticArray<i32>(2048);
export function benchmark(): i32 {
  let digest = 17;
  let page = 0;
  while (page < 32) {
    let pos = 0;
    while (pos < 2048) {
      let value = (pos * 73 + page * 97 + (pos / 31) * 191) % (31 + 29 * ((pos / 128 + page) % 13));
      if ((pos * 31 + page * 13) % 97 < 4) {
        value = value + 5300 + (pos * 131 + page * 173) % 32768;
      }
      input_values[pos] = value;
      pos = pos + 1;
    }
    let block_id = 0;
    let used = 0;
    let total_width = 0;
    let write_index = 0;
    let accumulator = 0;
    let factor = 1;
    while (block_id < 32) {
      let index = block_id * 64;
      let width = 0;
      let power = 1;
      let more = 1;
      while (more > 0) {
        let spikes = 0;
        let sample = 0;
        while (sample < 64) {
          if (input_values[index + sample] >= power) {
            spikes = spikes + 1;
          }
          sample = sample + 1;
        }
        if (spikes <= 8) {
          more = 0;
        } else {
          width = width + 1;
          power = power * 2;
        }
      }
      full_width[block_id] = power;
      total_width = total_width + 64 * width;
      let sample = 0;
      while (sample < 64) {
        let value = input_values[index + sample];
        accumulator = accumulator + (value % power) * factor;
        factor = factor * power;
        while (factor >= 256) {
          packed_bytes[write_index] = accumulator % 256;
          accumulator = accumulator / 256;
          factor = factor / 256;
          write_index = write_index + 1;
        }
        if (value >= power) {
          patches[used] = value;
          patch_signatures[used] = index + sample;
          used = used + 1;
        }
        sample = sample + 1;
      }
      block_id = block_id + 1;
    }
    if (factor > 1) {
      packed_bytes[write_index] = accumulator;
    }
    digest = mix(digest, total_width);
    digest = mix(digest, used);
    pos = 0;
    let next_patch = 0;
    let read_index = 0;
    accumulator = 0;
    factor = 1;
    while (pos < 2048) {
      let width_index = pos / 64;
      let power = full_width[width_index];
      while (factor < power) {
        accumulator = accumulator + packed_bytes[read_index] * factor;
        factor = factor * 256;
        read_index = read_index + 1;
      }
      let value = accumulator % power;
      accumulator = accumulator / power;
      factor = factor / power;
      if (next_patch < used) {
        if (patch_signatures[next_patch] == pos) {
          value = patches[next_patch];
          next_patch = next_patch + 1;
        }
      }
      digest = mix(digest, value);
      pos = pos + 1;
    }
    page = page + 1;
  }
  return digest;
}
