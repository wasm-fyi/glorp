import scala.scalajs.wasm.annotation.WasmExport

object Freight {
  sealed trait Event
  case class Receive(depot: String, cases: Int) extends Event
  case class Load(depot: String, cases: Int) extends Event

  private val ledger = List(
    Receive("south", 60), Receive("east", 18), Load("east", 5),
    Load("south", 75), Receive("east", 9), Load("south", 21),
    Receive("north", 23), Load("north", 23), Load("east", 8)
  )

  @WasmExport("benchmark")
  def reconcile(): Int = {
    val (stock, shortages) = ledger.foldLeft((Map.empty[String, Int], 0)) {
      case ((stock, shortages), Receive(depot, cases)) =>
        (stock.updated(depot, stock.getOrElse(depot, 0) + cases), shortages)
      case ((stock, shortages), Load(depot, cases)) =>
        val available = stock.getOrElse(depot, 0)
        if (available >= cases) (stock.updated(depot, available - cases), shortages)
        else (stock, shortages + 1)
    }
    shortages * 1000 + stock.values.sum
  }
}
