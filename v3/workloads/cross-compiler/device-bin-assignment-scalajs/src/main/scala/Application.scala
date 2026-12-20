import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Solves minimum-cost device-to-dock assignment with successive shortest augmenting paths and dual potentials.
  private val cost_matrix = new Array[Int](4225)
  private val row_potential = new Array[Int](65)
  private val col_potential = new Array[Int](65)
  private val assignment = new Array[Int](65)
  private val predecessor = new Array[Int](65)
  private val best_slack = new Array[Int](65)
  private val visited = new Array[Int](65)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var shift_id = 0
    while (shift_id < 22) {
      var row = 0
      while (row <= 64) {
        assignment(row) = 0
        row_potential(row) = 0
        col_potential(row) = 0
        var col = 1
        while (col <= 64) {
          var distance = row - col
          var congestion = (row * 19 + col * 31 + shift_id * 13) % 103
          cost_matrix(row * 65 + col) = distance * distance + congestion + (row * col + shift_id) % 127
          col = col + 1
        }
        row = row + 1
      }
      row = 1
      while (row <= 64) {
        assignment(0) = row
        var cursor = 0
        var col = 0
        while (col <= 64) {
          visited(col) = 0
          best_slack(col) = 1000000
          col = col + 1
        }
        var searching = 1
        while (searching > 0) {
          visited(cursor) = 1
          var candidate_row = assignment(cursor)
          var increment = 1000000
          var next_cursor = 0
          col = 1
          while (col <= 64) {
            if (visited(col) == 0) {
              var reduced = cost_matrix(candidate_row * 65 + col) - row_potential(candidate_row) - col_potential(col)
              if (reduced < best_slack(col)) {
                best_slack(col) = reduced
                predecessor(col) = cursor
              }
              if (best_slack(col) < increment) {
                increment = best_slack(col)
                next_cursor = col
              }
            }
            col = col + 1
          }
          col = 0
          while (col <= 64) {
            if (visited(col) > 0) {
              var assigned_row = assignment(col)
              row_potential(assigned_row) = row_potential(assigned_row) + increment
              col_potential(col) = col_potential(col) - increment
            } else {
              best_slack(col) = best_slack(col) - increment
            }
            col = col + 1
          }
          cursor = next_cursor
          if (assignment(cursor) == 0) {
            searching = 0
          }
        }
        while (cursor > 0) {
          var previous_col = predecessor(cursor)
          assignment(cursor) = assignment(previous_col)
          cursor = previous_col
        }
        row = row + 1
      }
      var col = 1
      var total = 0
      while (col <= 64) {
        row = assignment(col)
        total = total + cost_matrix(row * 65 + col)
        col = col + 1
      }
      digest = mix(digest, total)
      shift_id = shift_id + 1
    }
    return digest
  }
}
