// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Builds compressed adjacency for eight site crawls and computes fixed-point link rank.
///|
pub fn benchmark() -> Int {
  let offsets : FixedArray[Int] = FixedArray::make(769, 0)
  let links : FixedArray[Int] = FixedArray::make(6912, 0)
  let rank_scores : FixedArray[Int] = FixedArray::make(768, 0)
  let next_scores : FixedArray[Int] = FixedArray::make(768, 0)
  let mut digest = 17
  let mut crawl = 0
  while (crawl < 8) {
    let mut page = 0
    let mut used = 0
    while (page < 768) {
      offsets[page] = used
      let degree = (page * 7 + page / 11 + crawl * 3) % 10
      let mut j = 0
      while (j < degree) {
        let mut neighbor = (page * 13 + j * j * 31 + j * (crawl + 47) + crawl * 11) % 768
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
    let mut round = 0
    while (round < 36) {
      let mut dangling = 0
      page = 0
      while (page < 768) {
        next_scores[page] = 0
        page = page + 1
      }
      page = 0
      while (page < 768) {
        let mut j = offsets[page]
        let edge_end = offsets[page + 1]
        if (j == edge_end) {
          dangling = dangling + rank_scores[page]
        } else {
          let current_rank = rank_scores[page]
          let share = current_rank / (edge_end - j)
          while (j < edge_end) {
            let neighbor = links[j]
            next_scores[neighbor] = next_scores[neighbor] + share
            j = j + 1
          }
        }
        page = page + 1
      }
      page = 0
      while (page < 768) {
        rank_scores[page] = 1300 + (next_scores[page] + dangling / 768) * 87 / 100
        page = page + 1
      }
      digest = mix(digest, dangling)
      round = round + 1
    }
    page = 0
    while (page < 768) {
      digest = mix(digest, rank_scores[page])
      page = page + 1
    }
    crawl = crawl + 1
  }
  return digest
}
