module main;
import types;
import fib_workload;

extern(C) @nogc nothrow:

private __gshared FibTable g_fib = void;

ulong benchmark() {
    return run_lpm_workload(&g_fib);
}
