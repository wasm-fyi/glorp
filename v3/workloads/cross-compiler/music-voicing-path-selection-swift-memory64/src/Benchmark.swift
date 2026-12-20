private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Chooses playable four-part chord voicings with phrase anchors, hand-span limits, and smooth movement.
private var candidate_low = InlineArray<96, Int32>(repeating: 0)
private var candidate_high = InlineArray<96, Int32>(repeating: 0)
private var previous_score = InlineArray<96, Int32>(repeating: 0)
private var next_score = InlineArray<96, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var piece: Int32 = 0
  while (piece < 28) {
    var item: Int32 = 0
    while (item < 96) {
      candidate_low[Int(item)] = 0
      candidate_high[Int(item)] = 0
      previous_score[Int(item)] = 0
      item = item + 1
    }
    var beat: Int32 = 0
    while (beat < 384) {
      var root: Int32 = (beat * 17 + beat / 5 * 3 + piece * 11) % 12
      var quality: Int32 = (beat / 7 + piece * 11) % 4
      var phrase: Int32 = beat % 16
      item = 0
      while (item < 96) {
        var low: Int32 = 39 + root + (item * 7 + piece * 11) % 25
        var high: Int32 = low + 7 + (quality * 71 + item * 17) % 22
        var score: Int32 = 1000000
        if (high - low <= 22 && high < 92) {
          var local_cost: Int32 = (high / 3 + low / 5 + quality * 17) % 23
          if (phrase == 15 && item % 4 != 0) {
            local_cost = local_cost + 47
          }
          if (beat == 0) {
            score = local_cost
          } else {
            var previous: Int32 = 0
            while (previous < 96) {
              var lower_jump: Int32 = low - candidate_low[Int(previous)]
              var upper_jump: Int32 = high - candidate_high[Int(previous)]
              if (lower_jump < 0) {
                lower_jump = 0 - lower_jump
              }
              if (upper_jump < 0) {
                upper_jump = 0 - upper_jump
              }
              var step: Int32 = previous_score[Int(previous)] + 3 * lower_jump + 5 * upper_jump + local_cost
              if (lower_jump + upper_jump < 21 && step < score) {
                score = step
              }
              previous = previous + 1
            }
          }
        }
        next_score[Int(item)] = score
        item = item + 1
      }
      var best: Int32 = 1000000
      item = 0
      while (item < 96) {
        candidate_low[Int(item)] = 39 + root + (item * 7 + piece * 11) % 25
        candidate_high[Int(item)] = candidate_low[Int(item)] + 7 + (quality * 71 + item * 17) % 22
        previous_score[Int(item)] = next_score[Int(item)]
        if (next_score[Int(item)] < best) {
          best = next_score[Int(item)]
        }
        item = item + 1
      }
      digest = mix(digest, best)
      beat = beat + 1
    }
    piece = piece + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
