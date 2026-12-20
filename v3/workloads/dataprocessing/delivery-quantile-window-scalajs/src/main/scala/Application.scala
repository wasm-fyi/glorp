import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val buckets = new Array[Int](257)
  private val recent = new Array[Int](91)


  private def index_change(value: Int, delta: Int): Unit = {
      var index = value + 1
      while (index < 257) {
          buckets(index) += delta
          index += index & -index
      }
  }

  def select_rank(target: Int): Int = {
      var total = 0
      var found = 0
      var step = 128
      while (step > 0) {
          val position = found + step
          if (position < 257 && total + buckets(position) < target) {
              found = position
              total += buckets(position)
          }
          step /= 2
      }
      return found
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
      var digest = 17
      for (route <- (0) until (31)) {
          for (index <- (0) until (257)) {
              buckets(index) = 0
          }
          for (delivery <- (0) until (2700)) {
              val slot = delivery % 91
              if (delivery >= 91) {
                  index_change(recent(slot), -1)
              }
              val waiting = (route * 7 + delivery / 19 * 13 + delivery * 31) % 83 +
                  (if (delivery % 37 < 9) 87 else 0)
              recent(slot) = waiting
              index_change(waiting, 1)
              if (delivery >= 91 - 1 && delivery % 11 == 0) {
                  val percentile = select_rank(82)
                  val median = select_rank(46)
                  digest = (digest * 31 + 19 * percentile + 3 * median) % 16777213
              }
          }
      }
      return digest
  }
}
