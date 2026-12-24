// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Builds compressed adjacency for eight site crawls and computes fixed-point link rank.
const offsets = new Int32Array(769)
const links = new Int32Array(6912)
const rank_scores = new Int32Array(768)
const next_scores = new Int32Array(768)

function __workloadChecksum() {
  let digest = 17
  let crawl = 0
  while (crawl < 8) {
    let page = 0
    let used = 0
    while (page < 768) {
      offsets[page] = used
      let degree = (page * 7 + Math.trunc(page/11) + crawl * 3) % 10
      let j = 0
      while (j < degree) {
        let neighbor = (page * 13 + j * j * 31 + j * (crawl + 47) + crawl * 11) % 768
        if (j < 3) {
          neighbor = (Math.trunc(page/24)) * 24 + (page * 7 + j * 5 + crawl) % 24
        }
        links[used] = neighbor
        used = used + 1
        j = j + 1
      }
      rank_scores[page] = 10000
      page = page + 1
    }
    offsets[768] = used
    let round = 0
    while (round < 36) {
      let dangling = 0
      page = 0
      while (page < 768) {
        next_scores[page] = 0
        page = page + 1
      }
      page = 0
      while (page < 768) {
        let j = offsets[page]
        let edge_end = offsets[page + 1]
        if (j == edge_end) {
          dangling = dangling + rank_scores[page]
        } else {
          let current_rank = rank_scores[page]
          let share = Math.trunc(current_rank/(edge_end - j))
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
        rank_scores[page] = 1300 + Math.trunc((next_scores[page] + Math.trunc(dangling / 768)) * 87 / 100)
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


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
