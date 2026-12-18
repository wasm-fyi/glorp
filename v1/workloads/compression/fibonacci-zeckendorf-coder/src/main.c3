module main;

import fibcode;

fn ulong fnv1a_u64(ulong h, ulong v) @inline
{
    h ^= v;
    return h * 0x00000100000001b3UL;
}

fn ulong fnv1a_bytes(ulong h, char* data, usz len)
{
    for (usz i = 0; i < len; i++)
    {
        h ^= (ulong)((uint)data[i] & 0xff);
        h *= 0x00000100000001b3UL;
    }
    return h;
}

fn ulong splitmix64(ulong* state) @inline
{
    *state += 0x9e3779b97f4a7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

fn ulong benchmark() @export("benchmark")
{
    const usz COUNT = 256;
    uint[COUNT] input @noinit;
    char[4096] encoded @noinit;
    ulong hash = 0xcbf29ce484222325UL;

    // 1. Seed corpus with Fibonacci boundaries, near-Fibonacci sums, geometric IDs, and 28-bit values.
    ulong rng = 0x4649424f4e414343UL;
    for (usz i = 0; i < COUNT; i++)
    {
        if (i < 44)
        {
            input[i] = fibcode::FIB_LUT[i];
        }
        else if (i < 88)
        {
            uint f = fibcode::FIB_LUT[i - 44];
            input[i] = (i & 1) == 0 ? (f + 1) : (f > 1 ? f - 1 : 1);
        }
        else if (i < 160)
        {
            ulong r = splitmix64(&rng);
            input[i] = (uint)(1 + (r & 0x3ff));
        }
        else
        {
            ulong r = splitmix64(&rng);
            input[i] = (uint)(1 + (r % 0x0fffffffUL));
        }
    }

    // 2. Encode all 256 integers into self-synchronizing Fibonacci bitstream.
    FibBitWriter w;
    w.init(&encoded[0], 4096);
    for (usz i = 0; i < COUNT; i++)
    {
        if (!fibcode::fib_encode(&w, input[i])) return 0xdead0001UL;
    }
    usz total_bits = w.total_bits;
    if (!w.flush()) return 0xdead0002UL;

    hash = fnv1a_u64(hash, (ulong)w.byte_pos);
    hash = fnv1a_u64(hash, (ulong)total_bits);
    hash = fnv1a_bytes(hash, &encoded[0], w.byte_pos);

    // 3. Decode all 256 integers and verify exact round-trip equality.
    FibBitReader r;
    r.init(&encoded[0], total_bits);
    for (usz i = 0; i < COUNT; i++)
    {
        uint decoded = 0;
        if (!fibcode::fib_decode(&r, &decoded)) return 0xdead0003UL;
        if (decoded != input[i]) return 0xdead0004UL;
        hash = fnv1a_u64(hash, (ulong)decoded);
    }
    if (r.bit_pos != total_bits) return 0xdead0005UL;

    // 4. Verify self-synchronization: encode 48 symbols, jump mid-stream, resync on '11', decode tail.
    char[512] sync_buf @noinit;
    uint[48] sync_vals @noinit;
    usz[48] start_bits @noinit;
    FibBitWriter sw;
    sw.init(&sync_buf[0], 512);
    for (usz i = 0; i < 48; i++)
    {
        sync_vals[i] = (uint)(3 + ((splitmix64(&rng)) & 0xffff));
        start_bits[i] = sw.total_bits;
        if (!fibcode::fib_encode(&sw, sync_vals[i])) return 0xdead0006UL;
    }
    usz sync_total_bits = sw.total_bits;
    if (!sw.flush()) return 0xdead0007UL;

    // Start decoding inside codeword #10 (at start_bits[10] + 1), resync past #10's '11', verify #11..#47.
    FibBitReader sr;
    sr.init(&sync_buf[0], sync_total_bits);
    sr.bit_pos = start_bits[10] + 1;
    if (!fibcode::fib_resync(&sr)) return 0xdead0008UL;
    for (usz i = 11; i < 48; i++)
    {
        uint v = 0;
        if (!fibcode::fib_decode(&sr, &v)) return 0xdead0009UL;
        if (v != sync_vals[i]) return 0xdead000aUL;
        hash = fnv1a_u64(hash, (ulong)v);
    }

    return hash;
}
