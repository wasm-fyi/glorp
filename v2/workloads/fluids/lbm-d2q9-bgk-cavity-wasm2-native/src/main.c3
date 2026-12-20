module main;
import lbm;

fn ulong benchmark() @export("benchmark") {
    return lbm::run_cavity();
}
