import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Extracts nondominated capacity options across cost, latency and energy using an ordered dominance index.
  private val list_head = new Array[Int](128)
  private val list_next = new Array[Int](1025)
  private val latency = new Array[Int](1025)
  private val energy = new Array[Int](1025)
  private val min_energy = new Array[Int](128)
  private val accepted = new Array[Int](1025)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var scenario = 0
    while (scenario < 38) {
      var price = 0
      while (price < 128) {
        list_head(price) = 0
        min_energy(price) = 256
        price = price + 1
      }
      var item = 1
      while (item <= 1024) {
        price = (item * 47 + (item / 19) * 31 + scenario * 53) % 128
        latency(item) = (item * 13 + (item / 29) * 17 + scenario * 79) % 128
        energy(item) = (item * 37 + (item / 11) * 13 + scenario * 43) % 256
        list_next(item) = list_head(price)
        list_head(price) = item
        accepted(item) = 0
        item = item + 1
      }
      price = 0
      while (price < 128) {
        item = list_head(price)
        while (item > 0) {
          var delay = latency(item)
          var watts = energy(item)
          var can_take = 1
          var delay_cut = 0
          while (delay_cut <= delay) {
            if (min_energy(delay_cut) <= watts) {
              can_take = 0
            }
            delay_cut = delay_cut + 1
          }
          var neighbor = list_head(price)
          while (neighbor > 0 && can_take > 0) {
            var friend_delay = latency(neighbor)
            var friend_watts = energy(neighbor)
            if (friend_delay <= delay && friend_watts <= watts) {
              if (friend_delay < delay || friend_watts < watts) {
                can_take = 0
              }
            }
            neighbor = list_next(neighbor)
          }
          accepted(item) = can_take
          item = list_next(item)
        }
        item = list_head(price)
        while (item > 0) {
          var delay = latency(item)
          var watts = energy(item)
          if (watts < min_energy(delay)) {
            min_energy(delay) = watts
          }
          item = list_next(item)
        }
        price = price + 1
      }
      item = 1
      while (item <= 1024) {
        if (accepted(item) == 1) {
          digest = mix(digest, item)
          digest = mix(digest, latency(item) * 256 + energy(item))
        }
        item = item + 1
      }
      digest = mix(digest, scenario)
      scenario = scenario + 1
    }
    return digest
  }
}
