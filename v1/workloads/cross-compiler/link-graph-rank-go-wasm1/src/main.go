package main

var offsets [769]int32
var links [6912]int32
var rank_scores [768]int32
var next_scores [768]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Builds compressed adjacency for eight site crawls and computes fixed-point link rank.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var crawl int32 = 0
  for (crawl < 8) {
    var page int32 = 0
    var used int32 = 0
    for (page < 768) {
      offsets[page] = used
      var degree int32 = (page * 7 + page / 11 + crawl * 3) % 10
      var j int32 = 0
      for (j < degree) {
        var neighbor int32 = (page * 13 + j * j * 31 + j * (crawl + 47) + crawl * 11) % 768
        if (j < 3) {
          neighbor = (page / 24) * 24 + (page * 7 + j * 5 + crawl) % 24
        }
        links[used] = neighbor
        used = used + 1
        j = j + 1
      }
      rank_scores[page] = 10000
      page = page + 1
    }
    offsets[768] = used
    var round int32 = 0
    for (round < 36) {
      var dangling int32 = 0
      page = 0
      for (page < 768) {
        next_scores[page] = 0
        page = page + 1
      }
      page = 0
      for (page < 768) {
        var j int32 = offsets[page]
        var edge_end int32 = offsets[page + 1]
        if (j == edge_end) {
          dangling = dangling + rank_scores[page]
        } else {
          var current_rank int32 = rank_scores[page]
          var share int32 = current_rank / (edge_end - j)
          for (j < edge_end) {
            var neighbor int32 = links[j]
            next_scores[neighbor] = next_scores[neighbor] + share
            j = j + 1
          }
        }
        page = page + 1
      }
      page = 0
      for (page < 768) {
        rank_scores[page] = 1300 + (next_scores[page] + dangling / 768) * 87 / 100
        page = page + 1
      }
      digest = mix(digest, dangling)
      round = round + 1
    }
    page = 0
    for (page < 768) {
      digest = mix(digest, rank_scores[page])
      page = page + 1
    }
    crawl = crawl + 1
  }
  return digest
}

func main() {}
