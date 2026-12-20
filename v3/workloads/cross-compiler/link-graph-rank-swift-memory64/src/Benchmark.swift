private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Builds compressed adjacency for eight site crawls and computes fixed-point link rank.
private var offsets = InlineArray<769, Int32>(repeating: 0)
private var links = InlineArray<6912, Int32>(repeating: 0)
private var rank_scores = InlineArray<768, Int32>(repeating: 0)
private var next_scores = InlineArray<768, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var crawl: Int32 = 0
  while (crawl < 8) {
    var page: Int32 = 0
    var used: Int32 = 0
    while (page < 768) {
      offsets[Int(page)] = used
      var degree: Int32 = (page * 7 + page / 11 + crawl * 3) % 10
      var j: Int32 = 0
      while (j < degree) {
        var neighbor: Int32 = (page * 13 + j * j * 31 + j * (crawl + 47) + crawl * 11) % 768
        if (j < 3) {
          neighbor = (page / 24) * 24 + (page * 7 + j * 5 + crawl) % 24
        }
        links[Int(used)] = neighbor
        used = used + 1
        j = j + 1
      }
      rank_scores[Int(page)] = 10000
      page = page + 1
    }
    offsets[Int(768)] = used
    var round: Int32 = 0
    while (round < 36) {
      var dangling: Int32 = 0
      page = 0
      while (page < 768) {
        next_scores[Int(page)] = 0
        page = page + 1
      }
      page = 0
      while (page < 768) {
        var j: Int32 = offsets[Int(page)]
        var edge_end: Int32 = offsets[Int(page + 1)]
        if (j == edge_end) {
          dangling = dangling + rank_scores[Int(page)]
        } else {
          var current_rank: Int32 = rank_scores[Int(page)]
          var share: Int32 = current_rank / (edge_end - j)
          while (j < edge_end) {
            var neighbor: Int32 = links[Int(j)]
            next_scores[Int(neighbor)] = next_scores[Int(neighbor)] + share
            j = j + 1
          }
        }
        page = page + 1
      }
      page = 0
      while (page < 768) {
        rank_scores[Int(page)] = 1300 + (next_scores[Int(page)] + dangling / 768) * 87 / 100
        page = page + 1
      }
      digest = mix(digest, dangling)
      round = round + 1
    }
    page = 0
    while (page < 768) {
      digest = mix(digest, rank_scores[Int(page)])
      page = page + 1
    }
    crawl = crawl + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
