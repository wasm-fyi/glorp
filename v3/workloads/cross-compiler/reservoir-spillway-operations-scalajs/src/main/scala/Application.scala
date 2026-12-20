import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Simulates daily river-cascade dispatch under turbine ramp limits, spill events, and minimum downstream flow.
  private val pool = new Array[Int](48)
  private val previous_release = new Array[Int](48)
  private val capacity = new Array[Int](48)
  private val irrigation_shortfall = new Array[Int](48)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var basin = 0
    while (basin < 24) {
      var station = 0
      while (station < 48) {
        capacity(station) = 11000 + (station * 1717 + basin * 1277) % 27001
        pool(station) = capacity(station) * 2 / 3
        previous_release(station) = 0
        irrigation_shortfall(station) = 0
        station = station + 1
      }
      var day = 0
      while (day < 365) {
        var upstream = 0
        var storm_cycle = (day * 13 + day / 17 + basin * 31) % 97
        var energy = 0
        var overflow = 0
        station = 0
        while (station < 48) {
          var inflow = (day * 151 + station * 83 + basin * 47) % 989
          if (storm_cycle > 78 && (station * 19 + day * 7) % 39 < 23) {
            inflow = inflow + 1017 + storm_cycle * 43
          }
          var demand = 850 + (station * 59 + basin * 173 + day * 23) % 2400
          var stored = pool(station) + upstream + inflow
          var reserve = capacity(station) / 7
          var target = (stored - reserve) / 6 + station % 11 * 73
          var release = target
          var ramp = 230 + (station * 17 + basin * 7) % 200
          if (release > previous_release(station) + ramp) {
            release = previous_release(station) + ramp
          }
          if (release < previous_release(station) - ramp) {
            release = previous_release(station) - ramp
          }
          if (release < 0) {
            release = 0
          }
          if (release > stored) {
            release = stored
          }
          if (release > 3460) {
            release = 3460
          }
          var remaining = stored - release
          var spill = 0
          if (remaining > capacity(station)) {
            spill = remaining - capacity(station)
            remaining = capacity(station)
          }
          var supply = release + spill
          if (supply < demand) {
            irrigation_shortfall(station) = irrigation_shortfall(station) + demand - supply
          }
          var allocation = demand
          if (allocation > supply / 3) {
            allocation = supply / 3
          }
          upstream = supply - allocation
          energy = energy + release * (12 + remaining / 1024)
          overflow = overflow + spill
          pool(station) = remaining
          previous_release(station) = release
          station = station + 1
        }
        digest = mix(digest, energy)
        digest = mix(digest, overflow)
        day = day + 1
      }
      station = 0
      while (station < 48) {
        digest = mix(digest, pool(station))
        digest = mix(digest, irrigation_shortfall(station))
        station = station + 1
      }
      basin = basin + 1
    }
    return digest
  }
}
