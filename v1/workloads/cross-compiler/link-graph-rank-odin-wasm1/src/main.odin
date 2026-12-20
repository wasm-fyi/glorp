package main

offsets: [769]i32
links: [6912]i32
rank_scores: [768]i32
next_scores: [768]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Builds compressed adjacency for eight site crawls and computes fixed-point link rank.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  crawl: i32 = 0
  for (crawl < 8) {
    page: i32 = 0
    used: i32 = 0
    for (page < 768) {
      offsets[page] = used
      degree: i32 = (page * 7 + page / 11 + crawl * 3) % 10
      j: i32 = 0
      for (j < degree) {
        neighbor: i32 = (page * 13 + j * j * 31 + j * (crawl + 47) + crawl * 11) % 768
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
    round: i32 = 0
    for (round < 36) {
      dangling: i32 = 0
      page = 0
      for (page < 768) {
        next_scores[page] = 0
        page = page + 1
      }
      page = 0
      for (page < 768) {
        j: i32 = offsets[page]
        edge_end: i32 = offsets[page + 1]
        if (j == edge_end) {
          dangling = dangling + rank_scores[page]
        } else {
          current_rank: i32 = rank_scores[page]
          share: i32 = current_rank / (edge_end - j)
          for (j < edge_end) {
            neighbor: i32 = links[j]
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
