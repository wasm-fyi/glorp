import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Clears dated transit fare events with transfer windows, zone upgrades, daily caps, and operator settlement.
  private val last_time = new Array[Int](1536)
  private val last_zone = new Array[Int](1536)
  private val paid_today = new Array[Int](1536)
  private val day_of_card = new Array[Int](1536)
  private val operator_money = new Array[Int](12)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var trace = 0
    while (trace < 20) {
      var card = 0
      while (card < 1536) {
        day_of_card(card) = -1
        last_time(card) = -720
        last_zone(card) = 0
        paid_today(card) = 0
        card = card + 1
      }
      var day = 0
      while (day < 21) {
        var operator = 0
        while (operator < 12) {
          operator_money(operator) = 0
          operator = operator + 1
        }
        var event = 0
        var waived = 0
        while (event < 6144) {
          var minute = event * 15 / 64
          var timepoint = day * 1440 + minute
          var region = (trace * 29 + day * 7 + event / 96) % 37
          card = (event * 109 + event / 13 * 37 + region * 41) % 1536
          operator = (card * 19 + event / 7 + trace) % 12
          var zone = (event / 17 + operator * 3 + day * 5) % 8
          var baseline = 140 + 53 * zone + 7 * (operator % 3)
          var cap = 850 + 45 * (card % 5)
          if (card % 11 < 4) {
            baseline = baseline * 2 / 3
            cap = cap * 2 / 3
          }
          if (day_of_card(card) != day) {
            day_of_card(card) = day
            paid_today(card) = 0
          }
          var fare = baseline
          if (timepoint - last_time(card) <= 87) {
            var upgrade = zone - last_zone(card)
            fare = 0
            if (upgrade > 0) {
              fare = 53 * upgrade
            }
            if (fare > baseline) {
              fare = baseline
            }
          }
          if (paid_today(card) + fare > cap) {
            fare = cap - paid_today(card)
          }
          waived = waived + baseline - fare
          operator_money(operator) = operator_money(operator) + fare
          paid_today(card) = paid_today(card) + fare
          last_time(card) = timepoint
          last_zone(card) = zone
          event = event + 1
        }
        digest = mix(digest, waived)
        operator = 0
        while (operator < 12) {
          digest = mix(digest, operator_money(operator))
          operator = operator + 1
        }
        day = day + 1
      }
      trace = trace + 1
    }
    return digest
  }
}
