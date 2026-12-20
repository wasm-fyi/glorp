import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val start = new Array[Int](385)
  private val finish = new Array[Int](385)
  private val rank = new Array[Int](385)


  @WasmExport("benchmark")
  def benchmark(): Int = {
      var digest = 17
      for (programme <- (0) until (31)) {
          for (cue <- (0) until (385)) {
              start(cue) = (cue * 23 + cue / 13 * (19 + programme)) % 2951
              finish(cue) = start(cue) + 12 + (cue * 7 + programme * 17) % 111
              val style = (cue + programme) % 4
              rank(cue) = style * 3 + (cue / 7 + programme) % 3
          }
          var active = -1
          for (frame <- (0) until (3100)) {
              var best = -1
              for (cue <- (0) until (385)) {
                  if (start(cue) <= frame && frame < finish(cue)) {
                      if (best < 0 || rank(cue) < rank(best) ||
                          (rank(cue) == rank(best) && start(cue) > start(best))) {
                          best = cue
                      }
                  }
              }
              if (best != active) {
                  digest = (digest * 31 + 13 * (best + 1) + frame) % 16777213
                  active = best
              }
          }
      }
      return digest
  }
}
