module morton;

fn uint[<4>] splat4(uint v) @inline
{
    return { v, v, v, v };
}

fn uint[<4>] part1by1_simd4(uint[<4>] x) @inline
{
    x &= splat4(0x0000FFFFu);
    x = (x | (x << splat4(8u))) & splat4(0x00FF00FFu);
    x = (x | (x << splat4(4u))) & splat4(0x0F0F0F0Fu);
    x = (x | (x << splat4(2u))) & splat4(0x33333333u);
    x = (x | (x << splat4(1u))) & splat4(0x55555555u);
    return x;
}

fn uint[<4>] unpart1by1_simd4(uint[<4>] x) @inline
{
    x &= splat4(0x55555555u);
    x = (x ^ (x >> splat4(1u))) & splat4(0x33333333u);
    x = (x ^ (x >> splat4(2u))) & splat4(0x0F0F0F0Fu);
    x = (x ^ (x >> splat4(4u))) & splat4(0x00FF00FFu);
    x = (x ^ (x >> splat4(8u))) & splat4(0x0000FFFFu);
    return x;
}

fn uint[<4>] morton2d_encode_simd4(uint[<4>] x, uint[<4>] y) @noinline
{
    return part1by1_simd4(x) | (part1by1_simd4(y) << splat4(1u));
}

fn void morton2d_decode_simd4(uint[<4>] code, uint[<4>]* out_x, uint[<4>]* out_y) @noinline
{
    *out_x = unpart1by1_simd4(code);
    *out_y = unpart1by1_simd4(code >> splat4(1u));
}

fn uint[<4>] part1by2_simd4(uint[<4>] x) @inline
{
    x &= splat4(0x000003FFu);
    x = (x | (x << splat4(16u))) & splat4(0x030000FFu);
    x = (x | (x << splat4(8u)))  & splat4(0x0300F00Fu);
    x = (x | (x << splat4(4u)))  & splat4(0x030C30C3u);
    x = (x | (x << splat4(2u)))  & splat4(0x09249249u);
    return x;
}

fn uint[<4>] unpart1by2_simd4(uint[<4>] x) @inline
{
    x &= splat4(0x09249249u);
    x = (x ^ (x >> splat4(2u)))  & splat4(0x030C30C3u);
    x = (x ^ (x >> splat4(4u)))  & splat4(0x0300F00Fu);
    x = (x ^ (x >> splat4(8u)))  & splat4(0x030000FFu);
    x = (x ^ (x >> splat4(16u))) & splat4(0x000003FFu);
    return x;
}

fn uint[<4>] morton3d_encode_simd4(uint[<4>] x, uint[<4>] y, uint[<4>] z) @noinline
{
    return part1by2_simd4(x) | (part1by2_simd4(y) << splat4(1u)) | (part1by2_simd4(z) << splat4(2u));
}

fn void morton3d_decode_simd4(uint[<4>] code, uint[<4>]* out_x, uint[<4>]* out_y, uint[<4>]* out_z) @noinline
{
    *out_x = unpart1by2_simd4(code);
    *out_y = unpart1by2_simd4(code >> splat4(1u));
    *out_z = unpart1by2_simd4(code >> splat4(2u));
}

fn uint morton2d_encode_scalar(uint x, uint y) @inline
{
    uint[<4>] vx = { x, 0, 0, 0 };
    uint[<4>] vy = { y, 0, 0, 0 };
    uint[<4>] c = morton2d_encode_simd4(vx, vy);
    return c[0];
}
