import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val local_minute = new Array[Int](419)


  def utc_offset(utc: Int, spring: Int, autumn: Int): Int = {
      return if (utc >= spring && utc < autumn) { -240 } else { -300 }
  }

  def resolve(wall: Int, spring: Int, autumn: Int, take_later: Boolean): Int = {
      val standard = wall + 300
      val daylight = wall + 240
      val standard_ok = standard + utc_offset(standard, spring, autumn) == wall
      val daylight_ok = daylight + utc_offset(daylight, spring, autumn) == wall
      if (standard_ok && (!daylight_ok || take_later)) {
          return standard
      }
      if (daylight_ok) {
          return daylight
      }
      return -1
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
      var digest = 17
      for (airport <- (0) until (31)) {
          val spring = (65 + airport % 8) * 1440 + 420
          val autumn = (302 + airport % 6) * 1440 + 360
          for (season <- (0) until (2)) {
              val transition = if (season == 0) { spring - 300 } else { autumn - 300 }
              for (slot <- (0) until (419)) {
                  val delta = (slot * 119 + slot / 37 * 31 + airport * 9) % 3201 - 1600
                  local_minute(slot) = transition + delta
              }
              for (row <- (0) until (419)) {
                  val time = resolve(local_minute(row), spring, autumn, row % 3 == 0)
                  val contribution = if (time < 0) { 19 } else { time % 1440 + 73 }
                  digest = (digest * 31 + contribution * 3 + row % 17) % 16777213
              }
          }
      }
      return digest
  }
}
