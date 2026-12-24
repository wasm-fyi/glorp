// Segmented odd-only Sieve of Eratosthenes up to 65,536, hashing prime gaps.

const LIMIT: u32 = 65536;
const SEG_ODD: usize = 2048; // covers 4096 integers per segment
const SMALL_LIMIT: usize = 256;

export fn benchmark() u32 {
    var small_comp: [SMALL_LIMIT]u8 = undefined;
    var small_primes: [64]u32 = undefined;
    var prime_copy: [64]u32 = undefined;
    var num_small: usize = 0;

    for (0..SMALL_LIMIT) |i| small_comp[i] = 0;
    var p: usize = 3;
    while (p < SMALL_LIMIT) : (p += 2) {
        if (small_comp[p] == 0) {
            small_primes[num_small] = @intCast(p);
            num_small += 1;
            var m = p * p;
            while (m < SMALL_LIMIT) : (m += p * 2) {
                small_comp[m] = 1;
            }
        }
    }
    @memcpy(prime_copy[0..num_small], small_primes[0..num_small]);

    var seg: [SEG_ODD]u8 = undefined;
    var prime_count: u32 = 1; // include 2
    var prev_prime: u32 = 2;
    var gap_hash: u32 = 0x1357_9BDF;

    var low: u32 = 3;
    while (low < LIMIT) : (low += @as(u32, SEG_ODD) * 2) {
        for (0..SEG_ODD) |i| seg[i] = 0;
        const high = low + @as(u32, SEG_ODD) * 2;

        for (0..num_small) |i| {
            const sp = prime_copy[i];
            var start = sp *% sp;
            if (start >= high) break;
            if (start < low) {
                const rem = low % sp;
                start = if (rem == 0) low else low +% (sp -% rem);
                if ((start & 1) == 0) start +%= sp;
            }
            var j = (start -% low) >> 1;
            while (j < SEG_ODD) : (j += sp) {
                seg[j] = 1;
            }
        }

        for (0..SEG_ODD) |i| {
            const val = low +% @as(u32, @intCast(i * 2));
            if (val >= LIMIT) break;
            if (seg[i] == 0) {
                const gap = val -% prev_prime;
                prev_prime = val;
                prime_count +%= 1;
                gap_hash = (gap_hash *% 33) ^ gap;
            }
        }
    }
    return gap_hash ^ (prime_count *% 0x9E37_79B9);
}
