module main;
import rabbit;

fn ulong mix64(ulong x) @inline
{
    x += 0x9E3779B97F4A7C15;
    x = (x ^ (x >> 30)) * 0xBF58476D1CE4E5B9;
    x = (x ^ (x >> 27)) * 0x94D049BB133111EB;
    return x ^ (x >> 31);
}

fn bool check_rfc4503()
{
    // RFC 4503 Appendix A.1 test vector 1: 128-bit all-zero key, no IV.
    char[16] key = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
    char[48] zeros;
    char[48] out;
    for (int i = 0; i < 48; i++) zeros[i] = 0;

    RabbitCtx ctx;
    rabbit::key_setup(&ctx, &key[0]);
    rabbit::xor_crypt(&ctx, &zeros[0], &out[0], 48);

    // Expected first 16 bytes from RFC 4503 A.1 (LE stream order):
    // 02 F7 4A 1C 26 45 6B F5 EC D6 A5 36 F0 54 57 B1
    char[16] exp0 = {
        0x02, 0xF7, 0x4A, 0x1C, 0x26, 0x45, 0x6B, 0xF5,
        0xEC, 0xD6, 0xA5, 0x36, 0xF0, 0x54, 0x57, 0xB1
    };
    for (int i = 0; i < 16; i++)
    {
        if (out[i] != exp0[i]) return false;
    }

    // RFC 4503 Appendix A.2 test vector 1: zero key + zero IV (LE stream order).
    char[8] iv = { 0, 0, 0, 0, 0, 0, 0, 0 };
    rabbit::iv_setup(&ctx, &iv[0]);
    rabbit::xor_crypt(&ctx, &zeros[0], &out[0], 16);
    char[16] exp1 = {
        0xED, 0xB7, 0x05, 0x67, 0x37, 0x5D, 0xCD, 0x7C,
        0xD8, 0x95, 0x54, 0xF8, 0x5E, 0x27, 0xA7, 0xC6
    };
    for (int i = 0; i < 16; i++)
    {
        if (out[i] != exp1[i]) return false;
    }
    return true;
}

fn ulong benchmark() @export("benchmark")
{
    if (!check_rfc4503()) return 0xDEAD0001;

    char[4096] pt;
    char[4096] ct;
    char[4096] dec;

    ulong rng = 0x5241424249543031;
    for (int i = 0; i < 4096; i++)
    {
        rng = mix64(rng + (ulong)i);
        pt[i] = (char)(rng & 0xFF);
    }

    ulong checksum = 0x243F6A8885A308D3;
    char[16] key;
    char[8] iv;
    RabbitCtx ctx;

    for (int round = 0; round < 32; round++)
    {
        for (int i = 0; i < 16; i++)
        {
            rng = mix64(rng ^ (ulong)i);
            key[i] = (char)(rng >> 8);
        }
        rabbit::key_setup(&ctx, &key[0]);

        for (int iv_idx = 0; iv_idx < 4; iv_idx++)
        {
            for (int i = 0; i < 8; i++)
            {
                rng = mix64(rng + (ulong)iv_idx);
                iv[i] = (char)(rng >> 16);
            }

            rabbit::iv_setup(&ctx, &iv[0]);
            rabbit::xor_crypt(&ctx, &pt[0], &ct[0], 4096);

            // Re-sync and decrypt to verify synchronous round-trip.
            rabbit::iv_setup(&ctx, &iv[0]);
            rabbit::xor_crypt(&ctx, &ct[0], &dec[0], 4096);

            for (int i = 0; i < 4096; i++)
            {
                if (dec[i] != pt[i]) return 0xDEAD0002;
                if ((i & 63) == 0)
                {
                    checksum = mix64(checksum ^ (ulong)ct[i] ^ ((ulong)round << 16));
                }
            }
            pt[round & 4095] ^= ct[iv_idx * 131];
        }
    }

    return checksum;
}
