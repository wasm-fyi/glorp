import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Assigns pickup calls across an elevator bank using route direction, car readiness and empty-travel costs.
  private val floor_at = new Array[Int](12)
  private val ready_at = new Array[Int](12)
  private val trip_up = new Array[Int](12)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var shift = 0
    while (shift < 37) {
      var car = 0
      while (car < 12) {
        ready_at(car) = 0
        trip_up(car) = 0
        car = car + 1
      }
      car = 0
      while (car < 12) {
        floor_at(car) = (car * 19 + shift) % 46
        car = car + 1
      }
      var request = 0
      while (request < 950) {
        var time_slot = request / 8
        var from_floor = (request * 29 + request / 11 + 13 * shift) % 46
        var to_floor = (request * 11 + 5 * (request / 7) + shift) % 46
        var upward = 0
        if (to_floor > from_floor) {
          upward = 1
        }
        var best = 0
        var minimum = 1000000
        var best_board = 0
        car = 0
        while (car < 12) {
          var board = time_slot
          if (ready_at(car) > board) {
            board = ready_at(car)
          }
          var travel = floor_at(car) - from_floor
          if (travel < 0) {
            travel = -travel
          }
          board = board + travel
          var cost = board * 5 + travel * 2
          if (trip_up(car) != upward) {
            cost = cost + 11
          }
          if (cost < minimum) {
            minimum = cost
            best = car
            best_board = board
          }
          car = car + 1
        }
        var ride = to_floor - from_floor
        if (ride < 0) {
          ride = -ride
        }
        ready_at(best) = best_board + ride + 3
        floor_at(best) = to_floor
        trip_up(best) = upward
        digest = mix(digest, best_board - time_slot + 73 * best)
        request = request + 1
      }
      shift = shift + 1
    }
    return digest
  }
}
