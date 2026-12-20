{.push checks: off.}

var offsets: array[769, int32]
var links: array[6912, int32]
var rank_scores: array[768, int32]
var next_scores: array[768, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Builds compressed adjacency for eight site crawls and computes fixed-point link rank.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var crawl: int32 = 0
  while (crawl < 8):
    var page: int32 = 0
    var used: int32 = 0
    while (page < 768):
      offsets[page] = used
      var degree: int32 = (page * 7 + page div 11 + crawl * 3) mod 10
      var j: int32 = 0
      while (j < degree):
        var neighbor: int32 = (page * 13 + j * j * 31 + j * (crawl + 47) + crawl * 11) mod 768
        if (j < 3):
          neighbor = (page div 24) * 24 + (page * 7 + j * 5 + crawl) mod 24
        links[used] = neighbor
        used = used + 1
        j = j + 1
      rank_scores[page] = 10000
      page = page + 1
    offsets[768] = used
    var round: int32 = 0
    while (round < 36):
      var dangling: int32 = 0
      page = 0
      while (page < 768):
        next_scores[page] = 0
        page = page + 1
      page = 0
      while (page < 768):
        var j: int32 = offsets[page]
        var edge_end: int32 = offsets[page + 1]
        if (j == edge_end):
          dangling = dangling + rank_scores[page]
        else:
          var current_rank: int32 = rank_scores[page]
          var share: int32 = current_rank div (edge_end - j)
          while (j < edge_end):
            var neighbor: int32 = links[j]
            next_scores[neighbor] = next_scores[neighbor] + share
            j = j + 1
        page = page + 1
      page = 0
      while (page < 768):
        rank_scores[page] = 1300 + (next_scores[page] + dangling div 768) * 87 div 100
        page = page + 1
      digest = mix(digest, dangling)
      round = round + 1
    page = 0
    while (page < 768):
      digest = mix(digest, rank_scores[page])
      page = page + 1
    crawl = crawl + 1
  return digest
