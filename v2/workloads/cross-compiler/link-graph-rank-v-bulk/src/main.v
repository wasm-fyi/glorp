module main

__global (
    offsets []int
    links []int
    rank_scores []int
    next_scores []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Builds compressed adjacency for eight site crawls and computes fixed-point link rank.
@[export: 'benchmark']
fn benchmark() int {
    if offsets.len == 0 {
        offsets = []int{len: 769, init: 0}
    }
    if links.len == 0 {
        links = []int{len: 6912, init: 0}
    }
    if rank_scores.len == 0 {
        rank_scores = []int{len: 768, init: 0}
    }
    if next_scores.len == 0 {
        next_scores = []int{len: 768, init: 0}
    }
  mut digest := 17
  mut crawl := 0
  for crawl < 8 {
    mut page := 0
    mut used := 0
    for page < 768 {
      offsets[page] = used
      mut degree := (page * 7 + page / 11 + crawl * 3) % 10
      mut j := 0
      for j < degree {
        mut neighbor := (page * 13 + j * j * 31 + j * (crawl + 47) + crawl * 11) % 768
        if j < 3 {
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
    mut round := 0
    for round < 36 {
      mut dangling := 0
      page = 0
      for page < 768 {
        next_scores[page] = 0
        page = page + 1
      }
      page = 0
      for page < 768 {
        mut j := offsets[page]
        mut edge_end := offsets[page + 1]
        if j == edge_end {
          dangling = dangling + rank_scores[page]
        } else {
          mut current_rank := rank_scores[page]
          mut share := current_rank / (edge_end - j)
          for j < edge_end {
            mut neighbor := links[j]
            next_scores[neighbor] = next_scores[neighbor] + share
            j = j + 1
          }
        }
        page = page + 1
      }
      page = 0
      for page < 768 {
        rank_scores[page] = 1300 + (next_scores[page] + dangling / 768) * 87 / 100
        page = page + 1
      }
      digest = mix(digest, dangling)
      round = round + 1
    }
    page = 0
    for page < 768 {
      digest = mix(digest, rank_scores[page])
      page = page + 1
    }
    crawl = crawl + 1
  }
  return digest
}
