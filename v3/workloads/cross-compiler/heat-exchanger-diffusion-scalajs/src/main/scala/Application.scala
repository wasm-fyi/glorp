import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Advances a two-material heat exchanger with a conservative stencil, inlet conditions and buffered time steps.
  private val temperatures = new Array[Int](2304)
  private val next_temperature = new Array[Int](2304)
  private val conductivity = new Array[Int](2304)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var experiment = 0
    while (experiment < 18) {
      var cell = 0
      while (cell < 2304) {
        var x = cell % 48
        var y = cell / 48
        temperatures(cell) = 1150 + (x * 19 + y * 31 + experiment * 37) % 630
        conductivity(cell) = 1 + ((x / 7) * (y / 5) + experiment) % 4
        cell = cell + 1
      }
      var tick = 0
      while (tick < 32) {
        cell = 0
        while (cell < 2304) {
          var x = cell % 48
          var y = cell / 48
          var here = temperatures(cell)
          var update = 0
          if (x > 0) {
            var conduct = conductivity(cell) + conductivity(cell - 1)
            update = update + conduct * (temperatures(cell - 1) - here)
          } else {
            update = update + 3 * (500 - here)
          }
          if (x < 47) {
            var conduct = conductivity(cell) + conductivity(cell + 1)
            update = update + conduct * (temperatures(cell + 1) - here)
          } else {
            update = update + 3 * (800 - here)
          }
          if (y > 0) {
            var conduct = conductivity(cell) + conductivity(cell - 48)
            update = update + conduct * (temperatures(cell - 48) - here)
          } else {
            update = update + 2 * (3200 + (tick * experiment + x * 31) % 440 - here)
          }
          if (y < 47) {
            var conduct = conductivity(cell) + conductivity(cell + 48)
            update = update + conduct * (temperatures(cell + 48) - here)
          } else {
            update = update + 2 * (2940 + (x * experiment + tick * 17) % 390 - here)
          }
          next_temperature(cell) = here + update / 40
          cell = cell + 1
        }
        cell = 0
        while (cell < 2304) {
          temperatures(cell) = next_temperature(cell)
          cell = cell + 1
        }
        tick = tick + 1
      }
      cell = 0
      while (cell < 2304) {
        digest = mix(digest, temperatures(cell))
        cell = cell + 1
      }
      experiment = experiment + 1
    }
    return digest
  }
}
