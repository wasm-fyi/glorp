package main

var word_width [384]int32
var break_fee [384]int32
var plan_cost [385]int32
var line_stop [384]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Lays out variable-width paragraphs using cubic raggedness, break penalties and line reconstruction.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var document int32 = 0
  for (document < 40) {
    var words int32 = 300 + (document * 47) % 85
    var margin int32 = 92 + document % 41
    var pos int32 = 0
    for (pos < words) {
      word_width[pos] = 2 + (pos * 13 + document * 7 + (pos / 11) * 19) % 19
      break_fee[pos] = (pos * 19 + document * 17) % 79
      pos = pos + 1
    }
    plan_cost[words] = 0
    pos = words
    for (pos > 0) {
      pos = pos - 1
      var width int32 = 0
      var best int32 = 100000000
      var best_end int32 = pos + 1
      var next_pos int32 = pos
      for (next_pos < words && width <= margin) {
        width = width + word_width[next_pos]
        if (width <= margin) {
          var remaining int32 = margin - width
          var fee int32 = plan_cost[next_pos + 1]
          if (next_pos + 1 < words) {
            fee = fee + remaining * remaining * remaining + break_fee[next_pos]
          }
          if (fee < best) {
            best = fee
            best_end = next_pos + 1
          }
        }
        width = width + 2
        next_pos = next_pos + 1
      }
      plan_cost[pos] = best
      line_stop[pos] = best_end
    }
    digest = mix(digest, plan_cost[0])
    pos = 0
    for (pos < words) {
      var next_pos int32 = line_stop[pos]
      digest = mix(digest, next_pos - pos)
      pos = next_pos
    }
    document = document + 1
  }
  return digest
}

func main() {}
