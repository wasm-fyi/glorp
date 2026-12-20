module main;
import boids;

FlockState g_flock;

fn ulong fnv1a_u64(ulong h, ulong v) @inline
{
    h ^= v;
    return h * 1099511628211;
}

fn ulong benchmark() @export("benchmark")
{
    boids::flock_init(&g_flock, 0x424F494453353132);

    ulong h = 14695981039346656037;
    const int STEPS = 45;

    for (int step = 0; step < STEPS; step++)
    {
        boids::flock_step(&g_flock, 0.75f);

        if (step % 9 == 8)
        {
            for (int i = 0; i < boids::NUM_BOIDS; i += 8)
            {
                long qx = (long)(g_flock.px[i] * 1024.0f);
                long qy = (long)(g_flock.py[i] * 1024.0f);
                long qvx = (long)(g_flock.vx[i] * 1024.0f);
                long qvy = (long)(g_flock.vy[i] * 1024.0f);
                h = fnv1a_u64(h, (ulong)qx);
                h = fnv1a_u64(h, (ulong)qy);
                h = fnv1a_u64(h, (ulong)qvx);
                h = fnv1a_u64(h, (ulong)qvy);
            }
        }
    }

    // Final flock summary over all 512 boids
    float sum_speed = 0.0f;
    for (int i = 0; i < boids::NUM_BOIDS; i++)
    {
        sum_speed += boids::sqrt_fast(g_flock.vx[i] * g_flock.vx[i] + g_flock.vy[i] * g_flock.vy[i]);
        h = fnv1a_u64(h, (ulong)(long)(g_flock.px[i] * 256.0f));
        h = fnv1a_u64(h, (ulong)(long)(g_flock.py[i] * 256.0f));
    }
    h = fnv1a_u64(h, (ulong)(long)(sum_speed * 100.0f));
    return h;
}
