module main;
import mem;
import programs;

fn ulong benchmark() @export("benchmark") {
    ulong checksum = 14695981039346656037;

    for (uint r = 0; r < 6; r++) {
        ulong h1 = programs::run_laziness_and_arithmetic();
        if (h1 == 0) return 0xDEAD0001 | (ulong)r;
        checksum = mem::fnv1a_u64(checksum, h1);

        ulong h2 = programs::run_infinite_streams_and_nf();
        if (h2 == 0) return 0xDEAD0002 | ((ulong)r << 8);
        checksum = mem::fnv1a_u64(checksum, h2);
    }

    return checksum;
}
