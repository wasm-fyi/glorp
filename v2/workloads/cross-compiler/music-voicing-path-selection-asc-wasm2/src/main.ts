// Fold benchmark outputs in the same order as the independent model.
function mix(digest: i32, value: i32): i32 {
  return (digest * 31 + value) % 16777213;
}

// Chooses playable four-part chord voicings with phrase anchors, hand-span limits, and smooth movement.
const candidate_low = new StaticArray<i32>(96);
const candidate_high = new StaticArray<i32>(96);
const previous_score = new StaticArray<i32>(96);
const next_score = new StaticArray<i32>(96);
export function benchmark(): i32 {
  let digest = 17;
  let piece = 0;
  while (piece < 28) {
    memory.fill(changetype<usize>(candidate_low), 0, 96 * sizeof<i32>());
    memory.fill(changetype<usize>(candidate_high), 0, 96 * sizeof<i32>());
    memory.fill(changetype<usize>(previous_score), 0, 96 * sizeof<i32>());
    let item = 0;
    let beat = 0;
    while (beat < 384) {
      let root = (beat * 17 + beat / 5 * 3 + piece * 11) % 12;
      let quality = (beat / 7 + piece * 11) % 4;
      let phrase = beat % 16;
      item = 0;
      while (item < 96) {
        let low = 39 + root + (item * 7 + piece * 11) % 25;
        let high = low + 7 + (quality * 71 + item * 17) % 22;
        let score = 1000000;
        if (high - low <= 22 && high < 92) {
          let local_cost = (high / 3 + low / 5 + quality * 17) % 23;
          if (phrase == 15 && item % 4 != 0) {
            local_cost = local_cost + 47;
          }
          if (beat == 0) {
            score = local_cost;
          } else {
            let previous = 0;
            while (previous < 96) {
              let lower_jump = low - candidate_low[previous];
              let upper_jump = high - candidate_high[previous];
              if (lower_jump < 0) {
                lower_jump = 0 - lower_jump;
              }
              if (upper_jump < 0) {
                upper_jump = 0 - upper_jump;
              }
              let step = previous_score[previous] + 3 * lower_jump + 5 * upper_jump + local_cost;
              if (lower_jump + upper_jump < 21 && step < score) {
                score = step;
              }
              previous = previous + 1;
            }
          }
        }
        next_score[item] = score;
        item = item + 1;
      }
      let best = 1000000;
      item = 0;
      while (item < 96) {
        candidate_low[item] = 39 + root + (item * 7 + piece * 11) % 25;
        candidate_high[item] = candidate_low[item] + 7 + (quality * 71 + item * 17) % 22;
        previous_score[item] = next_score[item];
        if (next_score[item] < best) {
          best = next_score[item];
        }
        item = item + 1;
      }
      digest = mix(digest, best);
      beat = beat + 1;
    }
    piece = piece + 1;
  }
  return digest;
}
