module main;
import morton;

const int NUM_POINTS = 2048;

uint[NUM_POINTS] g_x2d;
uint[NUM_POINTS] g_y2d;
uint[NUM_POINTS] g_zcode2d;

uint[NUM_POINTS] g_x3d;
uint[NUM_POINTS] g_y3d;
uint[NUM_POINTS] g_z3d;
uint[NUM_POINTS] g_zcode3d;

fn ulong splitmix64(ulong* state) @inline
{
    ulong z = (*state += 0x9E3779B97F4A7C15UL);
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
    return z ^ (z >> 31);
}

fn ulong fnv1a_u64(ulong h, ulong v) @inline
{
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

fn ulong benchmark() @export("benchmark")
{
    ulong rng = 0x4D4F52544F4E5A31UL;

    for (int i = 0; i < NUM_POINTS; i++)
    {
        ulong r1 = splitmix64(&rng);
        ulong r2 = splitmix64(&rng);
        g_x2d[i] = (uint)(r1 & 0xFFFFUL);
        g_y2d[i] = (uint)((r1 >> 16) & 0xFFFFUL);
        g_x3d[i] = (uint)(r2 & 0x3FFUL);
        g_y3d[i] = (uint)((r2 >> 10) & 0x3FFUL);
        g_z3d[i] = (uint)((r2 >> 20) & 0x3FFUL);
    }

    /* 4-lane SIMD128 2D & 3D Morton encoding + lossless decode verification */
    for (int i = 0; i < NUM_POINTS; i += 4)
    {
        uint[<4>] vx2 = *(uint[<4>]*)&g_x2d[i];
        uint[<4>] vy2 = *(uint[<4>]*)&g_y2d[i];
        uint[<4>] c2  = morton::morton2d_encode_simd4(vx2, vy2);
        *(uint[<4>]*)&g_zcode2d[i] = c2;

        uint[<4>] dx2, dy2;
        morton::morton2d_decode_simd4(c2, &dx2, &dy2);
        for (int k = 0; k < 4; k++)
        {
            if (dx2[k] != vx2[k] || dy2[k] != vy2[k]) return 0xDEAD0001UL;
        }

        uint[<4>] vx3 = *(uint[<4>]*)&g_x3d[i];
        uint[<4>] vy3 = *(uint[<4>]*)&g_y3d[i];
        uint[<4>] vz3 = *(uint[<4>]*)&g_z3d[i];
        uint[<4>] c3  = morton::morton3d_encode_simd4(vx3, vy3, vz3);
        *(uint[<4>]*)&g_zcode3d[i] = c3;

        uint[<4>] dx3, dy3, dz3;
        morton::morton3d_decode_simd4(c3, &dx3, &dy3, &dz3);
        for (int k = 0; k < 4; k++)
        {
            if (dx3[k] != vx3[k] || dy3[k] != vy3[k] || dz3[k] != vz3[k]) return 0xDEAD0002UL;
        }
    }

    /* Spatial 2D Z-order bounding-box range filtering + quadtree cell bucket counts */
    uint z_min = morton::morton2d_encode_scalar(8192u, 8192u);
    uint z_max = morton::morton2d_encode_scalar(49151u, 49151u);

    uint[64] cell_hist;
    for (int i = 0; i < 64; i++) cell_hist[i] = 0;

    uint in_z_range = 0;
    uint in_bbox = 0;
    ulong h = 14695981039346656037UL;

    for (int i = 0; i < NUM_POINTS; i++)
    {
        uint z2 = g_zcode2d[i];
        uint z3 = g_zcode3d[i];
        h = fnv1a_u64(h, ((ulong)z2 << 32) | (ulong)z3);
        cell_hist[z2 >> 26] += 1u;
        if (z2 >= z_min && z2 <= z_max)
        {
            in_z_range++;
            if (g_x2d[i] >= 8192u && g_x2d[i] <= 49151u && g_y2d[i] >= 8192u && g_y2d[i] <= 49151u)
            {
                in_bbox++;
            }
        }
    }

    for (int i = 0; i < 64; i++)
    {
        h = fnv1a_u64(h, (ulong)cell_hist[i]);
    }
    h = fnv1a_u64(h, ((ulong)in_z_range << 32) | (ulong)in_bbox);
    return h;
}
