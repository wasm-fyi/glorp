module rabbit;

struct RabbitCtx
{
    uint[<4>] x_even;
    uint[<4>] x_odd;
    uint[<4>] c_even;
    uint[<4>] c_odd;
    uint[<4>] mx_even;
    uint[<4>] mx_odd;
    uint[<4>] mc_even;
    uint[<4>] mc_odd;
    uint carry;
    uint master_carry;
}

const uint[<4>] A_EVEN = { 0x4D34D34D, 0x34D34D34, 0xD34D34D3, 0x4D34D34D };
const uint[<4>] A_ODD  = { 0xD34D34D3, 0x4D34D34D, 0x34D34D34, 0xD34D34D3 };

fn uint rotl(uint v, uint k) @inline
{
    return (v << k) | (v >> (32 - k));
}

fn uint[<4>] rotl_vec(uint[<4>] v, uint k) @inline
{
    return (v << k) | (v >> (32 - k));
}

fn uint g_func(uint u) @inline
{
    ulong sq = (ulong)u * (ulong)u;
    return (uint)sq ^ (uint)(sq >> 32);
}

fn uint le32(char* p) @inline
{
    return (uint)p[0] | ((uint)p[1] << 8) | ((uint)p[2] << 16) | ((uint)p[3] << 24);
}

fn void write_le32(char* p, uint v) @inline
{
    p[0] = (char)(v & 0xFF);
    p[1] = (char)((v >> 8) & 0xFF);
    p[2] = (char)((v >> 16) & 0xFF);
    p[3] = (char)((v >> 24) & 0xFF);
}

fn void next_state(RabbitCtx* ctx)
{
    uint b = ctx.carry;
    uint[8] c_arr;
    c_arr[0] = ctx.c_even[0];
    c_arr[1] = ctx.c_odd[0];
    c_arr[2] = ctx.c_even[1];
    c_arr[3] = ctx.c_odd[1];
    c_arr[4] = ctx.c_even[2];
    c_arr[5] = ctx.c_odd[2];
    c_arr[6] = ctx.c_even[3];
    c_arr[7] = ctx.c_odd[3];

    uint[8] a_arr = {
        0x4D34D34D, 0xD34D34D3, 0x34D34D34, 0x4D34D34D,
        0xD34D34D3, 0x34D34D34, 0x4D34D34D, 0xD34D34D3
    };

    for (int j = 0; j < 8; j++)
    {
        ulong t = (ulong)c_arr[j] + (ulong)a_arr[j] + (ulong)b;
        b = (uint)(t >> 32);
        c_arr[j] = (uint)t;
    }
    ctx.carry = b;

    ctx.c_even = { c_arr[0], c_arr[2], c_arr[4], c_arr[6] };
    ctx.c_odd  = { c_arr[1], c_arr[3], c_arr[5], c_arr[7] };

    // 4-lane SIMD addition for u = X + C mod 2^32.
    uint[<4>] u_even = ctx.x_even + ctx.c_even;
    uint[<4>] u_odd  = ctx.x_odd + ctx.c_odd;

    uint[<4>] g_even = {
        g_func(u_even[0]), g_func(u_even[1]), g_func(u_even[2]), g_func(u_even[3])
    };
    uint[<4>] g_odd = {
        g_func(u_odd[0]), g_func(u_odd[1]), g_func(u_odd[2]), g_func(u_odd[3])
    };

    // Coupled non-linear updates using 4-lane SIMD rotations and additions:
    // Even j (0,2,4,6): g[j] + rotl(g[(j+7)%8], 16) + rotl(g[(j+6)%8], 16)
    // Odd  j (1,3,5,7): g[j] + rotl(g[(j+7)%8], 8)  + g[(j+6)%8]
    uint[<4>] g_odd_prev  = { g_odd[3],  g_odd[0],  g_odd[1],  g_odd[2] };  // g[7, 1, 3, 5]
    uint[<4>] g_even_prev = { g_even[3], g_even[0], g_even[1], g_even[2] }; // g[6, 0, 2, 4]

    ctx.x_even = g_even + rotl_vec(g_odd_prev, 16) + rotl_vec(g_even_prev, 16);
    ctx.x_odd  = g_odd  + rotl_vec(g_even, 8)      + g_odd_prev;
}

fn void key_setup(RabbitCtx* ctx, char* key)
{
    uint k0 = le32(key);
    uint k1 = le32(key + 4);
    uint k2 = le32(key + 8);
    uint k3 = le32(key + 12);

    ctx.x_even = { k0, k1, k2, k3 };
    ctx.x_odd  = {
        (k3 << 16) | (k2 >> 16),
        (k0 << 16) | (k3 >> 16),
        (k1 << 16) | (k0 >> 16),
        (k2 << 16) | (k1 >> 16)
    };

    ctx.c_even = {
        (k2 << 16) | (k2 >> 16),
        (k3 << 16) | (k3 >> 16),
        (k0 << 16) | (k0 >> 16),
        (k1 << 16) | (k1 >> 16)
    };
    ctx.c_odd = {
        (k0 & 0xFFFF0000) | (k1 & 0x0000FFFF),
        (k1 & 0xFFFF0000) | (k2 & 0x0000FFFF),
        (k2 & 0xFFFF0000) | (k3 & 0x0000FFFF),
        (k3 & 0xFFFF0000) | (k0 & 0x0000FFFF)
    };
    ctx.carry = 0;

    for (int i = 0; i < 4; i++)
    {
        next_state(ctx);
    }

    // Re-initialize counters: c[j] ^= x[(j+4)%8]
    uint[<4>] x_even_rot = { ctx.x_even[2], ctx.x_even[3], ctx.x_even[0], ctx.x_even[1] };
    uint[<4>] x_odd_rot  = { ctx.x_odd[2],  ctx.x_odd[3],  ctx.x_odd[0],  ctx.x_odd[1] };
    ctx.c_even ^= x_even_rot;
    ctx.c_odd  ^= x_odd_rot;

    ctx.mx_even = ctx.x_even;
    ctx.mx_odd  = ctx.x_odd;
    ctx.mc_even = ctx.c_even;
    ctx.mc_odd  = ctx.c_odd;
    ctx.master_carry = ctx.carry;
}

fn void iv_setup(RabbitCtx* ctx, char* iv)
{
    uint i0 = le32(iv);
    uint i2 = le32(iv + 4);
    uint i1 = (i0 >> 16) | (i2 & 0xFFFF0000);
    uint i3 = (i2 << 16) | (i0 & 0x0000FFFF);

    uint[<4>] iv_even = { i0, i2, i0, i2 };
    uint[<4>] iv_odd  = { i1, i3, i1, i3 };

    ctx.x_even = ctx.mx_even;
    ctx.x_odd  = ctx.mx_odd;
    ctx.c_even = ctx.mc_even ^ iv_even;
    ctx.c_odd  = ctx.mc_odd  ^ iv_odd;
    ctx.carry  = ctx.master_carry;

    for (int i = 0; i < 4; i++)
    {
        next_state(ctx);
    }
}

fn uint[<4>] keystream_block(RabbitCtx* ctx)
{
    next_state(ctx);
    uint[<4>] odd_hi = { ctx.x_odd[2], ctx.x_odd[3], ctx.x_odd[0], ctx.x_odd[1] }; // x5, x7, x1, x3
    uint[<4>] odd_lo = { ctx.x_odd[1], ctx.x_odd[2], ctx.x_odd[3], ctx.x_odd[0] }; // x3, x5, x7, x1
    return ctx.x_even ^ (odd_hi >> 16) ^ (odd_lo << 16);
}

fn void xor_crypt(RabbitCtx* ctx, char* src, char* dst, usz len)
{
    usz off = 0;
    while (off + 16 <= len)
    {
        uint[<4>] ks = keystream_block(ctx);
        uint[<4>] pt = {
            le32(src + off),
            le32(src + off + 4),
            le32(src + off + 8),
            le32(src + off + 12)
        };
        uint[<4>] ct = pt ^ ks;
        write_le32(dst + off,      ct[0]);
        write_le32(dst + off + 4,  ct[1]);
        write_le32(dst + off + 8,  ct[2]);
        write_le32(dst + off + 12, ct[3]);
        off += 16;
    }
    if (off < len)
    {
        uint[<4>] ks = keystream_block(ctx);
        char[16] ks_bytes;
        write_le32(&ks_bytes[0], ks[0]);
        write_le32(&ks_bytes[4], ks[1]);
        write_le32(&ks_bytes[8], ks[2]);
        write_le32(&ks_bytes[12], ks[3]);
        for (usz i = 0; off + i < len; i++)
        {
            dst[off + i] = src[off + i] ^ ks_bytes[i];
        }
    }
}
