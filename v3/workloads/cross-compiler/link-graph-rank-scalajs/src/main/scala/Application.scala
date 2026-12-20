import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Builds compressed adjacency for eight site crawls and computes fixed-point link rank.
  private val offsets = new Array[Int](769)
  private val links = new Array[Int](6912)
  private val rank_scores = new Array[Int](768)
  private val next_scores = new Array[Int](768)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var crawl = 0
    while (crawl < 8) {
      var page = 0
      var used = 0
      while (page < 768) {
        offsets(page) = used
        var degree = (page * 7 + page / 11 + crawl * 3) % 10
        var j = 0
        while (j < degree) {
          var neighbor = (page * 13 + j * j * 31 + j * (crawl + 47) + crawl * 11) % 768
          if (j < 3) {
            neighbor = (page / 24) * 24 + (page * 7 + j * 5 + crawl) % 24
          }
          links(used) = neighbor
          used = used + 1
          j = j + 1
        }
        rank_scores(page) = 10000
        page = page + 1
      }
      offsets(768) = used
      var round = 0
      while (round < 36) {
        var dangling = 0
        page = 0
        while (page < 768) {
          next_scores(page) = 0
          page = page + 1
        }
        page = 0
        while (page < 768) {
          var j = offsets(page)
          var edge_end = offsets(page + 1)
          if (j == edge_end) {
            dangling = dangling + rank_scores(page)
          } else {
            var current_rank = rank_scores(page)
            var share = current_rank / (edge_end - j)
            while (j < edge_end) {
              var neighbor = links(j)
              next_scores(neighbor) = next_scores(neighbor) + share
              j = j + 1
            }
          }
          page = page + 1
        }
        page = 0
        while (page < 768) {
          rank_scores(page) = 1300 + (next_scores(page) + dangling / 768) * 87 / 100
          page = page + 1
        }
        digest = mix(digest, dangling)
        round = round + 1
      }
      page = 0
      while (page < 768) {
        digest = mix(digest, rank_scores(page))
        page = page + 1
      }
      crawl = crawl + 1
    }
    return digest
  }
}
