module main;

import frame_gen;
import cdef_filter;

fn ulong benchmark() @export("benchmark") {
    frame_gen::generate_ringing_frame();
    ulong h1 = cdef_filter::run_cdef_frame(24, 8, 5);
    ulong h2 = cdef_filter::run_cdef_frame(40, 12, 6);
    return h1 ^ (h2 * 0x9E3779B97F4A7C15UL);
}
