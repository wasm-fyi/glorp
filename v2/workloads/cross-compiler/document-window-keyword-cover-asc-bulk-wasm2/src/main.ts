// Fold benchmark outputs in the same order as the independent model.
function mix(digest: i32, value: i32): i32 {
  return (digest * 31 + value) % 16777213;
}

// Locates shortest keyword-multiset windows in classified document blocks with streaming frequency updates.
const terms = new StaticArray<i32>(2048);
const required = new StaticArray<i32>(64);
const seen = new StaticArray<i32>(64);
export function benchmark(): i32 {
  let digest = 17;
  let volume = 0;
  while (volume < 26) {
    let pos = 0;
    while (pos < 2048) {
      terms[pos] = (pos * 23 + (pos / 11) * 73 + volume * 19 + (pos / 91) * volume) % 64;
      pos = pos + 1;
    }
    let request = 0;
    while (request < 80) {
      memory.fill(changetype<usize>(required), 0, 64 * 4);
      memory.fill(changetype<usize>(seen), 0, 64 * 4);
      let term = 64;
      let remaining = 5 + request % 11;
      let size = remaining;
      let keyword = 0;
      while (keyword < size) {
        term = (request * 137 + keyword * 71 + (keyword / 3) * 31 + volume * 97) % 64;
        required[term] = required[term] + 1;
        keyword = keyword + 1;
      }
      let left = 0;
      let right = 0;
      let best = 2049;
      let earliest = 2048;
      while (right < 2048) {
        term = terms[right];
        if (seen[term] < required[term]) {
          remaining = remaining - 1;
        }
        seen[term] = seen[term] + 1;
        while (remaining == 0) {
          let length = right - left + 1;
          if (length < best) {
            best = length;
            earliest = left;
          }
          term = terms[left];
          seen[term] = seen[term] - 1;
          if (seen[term] < required[term]) {
            remaining = remaining + 1;
          }
          left = left + 1;
        }
        right = right + 1;
      }
      digest = mix(digest, earliest);
      digest = mix(digest, best);
      request = request + 1;
    }
    volume = volume + 1;
  }
  return digest;
}
