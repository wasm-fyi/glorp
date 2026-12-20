import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Runs neighborhood streetlight dimming with feeder caps, illumination constraints and temporally smoothed readings.
  private val electrical_load = new Array[Int](128)
  private val illumination = new Array[Int](128)
  private val dimming = new Array[Int](128)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var city = 0
    while (city < 26) {
      var lamp = 0
      while (lamp < 128) {
        electrical_load(lamp) = 0
        dimming(lamp) = 0
        lamp = lamp + 1
      }
      var step_id = 0
      while (step_id < 217) {
        lamp = 0
        while (lamp < 128) {
          illumination(lamp) = 36 + (31 * lamp + 13 * step_id + 79 * city) % 144
          lamp = lamp + 1
        }
        var feeder = 0
        while (feeder < 16) {
          var consumed = 0
          var idx = 0
          while (idx < 8) {
            lamp = 8 * feeder + idx
            var need = (illumination(lamp) + illumination((lamp + 127) % 128)) / 2
            if (need < 100 && dimming(lamp) < 7 && consumed < 182) {
              dimming(lamp) = dimming(lamp) + 1
            } else if ((need > 110 || consumed > 194) && dimming(lamp) > 0) {
              dimming(lamp) = dimming(lamp) - 1
            }
            var power = 3 + 5 * dimming(lamp)
            electrical_load(lamp) = (electrical_load(lamp) * 7 + power * 16) / 8
            consumed = consumed + power
            idx = idx + 1
          }
          feeder = feeder + 1
        }
        step_id = step_id + 1
      }
      lamp = 0
      while (lamp < 128) {
        digest = mix(digest, electrical_load(lamp) * 9 + dimming(lamp))
        lamp = lamp + 1
      }
      city = city + 1
    }
    return digest
  }
}
