module boids;

const int NUM_BOIDS = 512;
const float ARENA_SIZE = 512.0f;
const float CELL_SIZE = 16.0f;
const int GRID_DIM = 32;
const int GRID_CELLS = GRID_DIM * GRID_DIM;
const int NUM_OBSTACLES = 4;

alias Vec4f = float[<4>];

struct Obstacle
{
    float x;
    float y;
    float radius;
    float strength;
}

struct FlockState
{
    float[NUM_BOIDS] px;
    float[NUM_BOIDS] py;
    float[NUM_BOIDS] vx;
    float[NUM_BOIDS] vy;
    float[NUM_BOIDS] next_px;
    float[NUM_BOIDS] next_py;
    float[NUM_BOIDS] next_vx;
    float[NUM_BOIDS] next_vy;
    int[GRID_CELLS] cell_head;
    int[NUM_BOIDS] next_in_cell;
    Obstacle[NUM_OBSTACLES] obstacles;
}

fn float sqrt_fast(float x) @inline
{
    if (x <= 0.0f) return 0.0f;
    float g = x > 1.0f ? x * 0.5f : 1.0f;
    g = 0.5f * (g + x / g);
    g = 0.5f * (g + x / g);
    g = 0.5f * (g + x / g);
    g = 0.5f * (g + x / g);
    g = 0.5f * (g + x / g);
    g = 0.5f * (g + x / g);
    return g;
}

fn ulong mix64(ulong x) @inline
{
    x += 0x9E3779B97F4A7C15;
    x = (x ^ (x >> 30)) * 0xBF58476D1CE4E5B9;
    x = (x ^ (x >> 27)) * 0x94D049BB133111EB;
    return x ^ (x >> 31);
}

fn void flock_init(FlockState* s, ulong seed)
{
    ulong rng = seed;
    for (int i = 0; i < NUM_BOIDS; i++)
    {
        rng = mix64(rng + (ulong)i);
        float rx = (float)(rng & 0xFFFF) / 65536.0f;
        float ry = (float)((rng >> 16) & 0xFFFF) / 65536.0f;
        float rv0 = (float)((rng >> 32) & 0xFFFF) / 65536.0f - 0.5f;
        float rv1 = (float)((rng >> 48) & 0xFFFF) / 65536.0f - 0.5f;

        s.px[i] = 32.0f + rx * (ARENA_SIZE - 64.0f);
        s.py[i] = 32.0f + ry * (ARENA_SIZE - 64.0f);
        s.vx[i] = rv0 * 5.0f;
        s.vy[i] = rv1 * 5.0f;
    }

    s.obstacles[0] = { 160.0f, 160.0f, 28.0f, 1.8f };
    s.obstacles[1] = { 352.0f, 160.0f, 32.0f, 2.0f };
    s.obstacles[2] = { 256.0f, 310.0f, 36.0f, 2.2f };
    s.obstacles[3] = { 140.0f, 380.0f, 24.0f, 1.6f };
}

fn int spatial_cell(float x, float y) @inline
{
    int cx = ((int)(x / CELL_SIZE)) & (GRID_DIM - 1);
    int cy = ((int)(y / CELL_SIZE)) & (GRID_DIM - 1);
    // Spatial hash mixer modulo GRID_CELLS (power-of-two)
    uint h = ((uint)cx * 73856093u) ^ ((uint)cy * 19349663u);
    return (int)(h & (uint)(GRID_CELLS - 1));
}

fn void rebuild_spatial_hash(FlockState* s)
{
    for (int c = 0; c < GRID_CELLS; c++)
    {
        s.cell_head[c] = -1;
    }
    for (int i = 0; i < NUM_BOIDS; i++)
    {
        int h = spatial_cell(s.px[i], s.py[i]);
        s.next_in_cell[i] = s.cell_head[h];
        s.cell_head[h] = i;
    }
}

fn Vec4f steer_towards(Vec4f desired, Vec4f cur_vel, float max_speed, float max_force) @inline
{
    float mag_sq = desired[0] * desired[0] + desired[1] * desired[1];
    if (mag_sq < 1e-8f) return { 0.0f, 0.0f, 0.0f, 0.0f };
    float inv_mag = 1.0f / sqrt_fast(mag_sq);
    Vec4f norm = desired * (Vec4f){ max_speed * inv_mag, max_speed * inv_mag, 0.0f, 0.0f };
    Vec4f steer = norm - cur_vel;
    float s_sq = steer[0] * steer[0] + steer[1] * steer[1];
    if (s_sq > max_force * max_force)
    {
        float inv_s = max_force / sqrt_fast(s_sq);
        steer *= (Vec4f){ inv_s, inv_s, 0.0f, 0.0f };
    }
    return steer;
}

fn void flock_step(FlockState* s, float dt)
{
    rebuild_spatial_hash(s);

    const float SEP_R2 = 14.0f * 14.0f;
    const float PERCEPT_R2 = 34.0f * 34.0f;
    const float MAX_SPEED = 4.2f;
    const float MIN_SPEED = 1.4f;
    const float MAX_FORCE = 0.24f;

    for (int i = 0; i < NUM_BOIDS; i++)
    {
        float px_i = s.px[i];
        float py_i = s.py[i];
        float vx_i = s.vx[i];
        float vy_i = s.vy[i];
        Vec4f vel_i = { vx_i, vy_i, 0.0f, 0.0f };

        int base_cx = (int)(px_i / CELL_SIZE);
        int base_cy = (int)(py_i / CELL_SIZE);

        Vec4f sep_sum = { 0.0f, 0.0f, 0.0f, 0.0f };
        Vec4f ali_sum = { 0.0f, 0.0f, 0.0f, 0.0f };
        Vec4f coh_sum = { 0.0f, 0.0f, 0.0f, 0.0f };
        int sep_cnt = 0;
        int flock_cnt = 0;

        // 3x3 neighborhood cells around boid i
        for (int dy = -1; dy <= 1; dy++)
        {
            int cy = (base_cy + dy) & (GRID_DIM - 1);
            for (int dx = -1; dx <= 1; dx++)
            {
                int cx = (base_cx + dx) & (GRID_DIM - 1);
                uint h = (((uint)cx * 73856093u) ^ ((uint)cy * 19349663u)) & (uint)(GRID_CELLS - 1);
                int j = s.cell_head[h];
                while (j >= 0)
                {
                    if (j != i)
                    {
                        float rx = px_i - s.px[j];
                        float ry = py_i - s.py[j];
                        // Shortest toroidal delta
                        if (rx > ARENA_SIZE * 0.5f) rx -= ARENA_SIZE;
                        if (rx < -ARENA_SIZE * 0.5f) rx += ARENA_SIZE;
                        if (ry > ARENA_SIZE * 0.5f) ry -= ARENA_SIZE;
                        if (ry < -ARENA_SIZE * 0.5f) ry += ARENA_SIZE;

                        float d2 = rx * rx + ry * ry;
                        if (d2 > 1e-6f && d2 < PERCEPT_R2)
                        {
                            ali_sum += (Vec4f){ s.vx[j], s.vy[j], 0.0f, 0.0f };
                            coh_sum += (Vec4f){ s.px[j], s.py[j], 0.0f, 0.0f };
                            flock_cnt++;
                            if (d2 < SEP_R2)
                            {
                                float inv_d2 = 1.0f / d2;
                                sep_sum += (Vec4f){ rx * inv_d2, ry * inv_d2, 0.0f, 0.0f };
                                sep_cnt++;
                            }
                        }
                    }
                    j = s.next_in_cell[j];
                }
            }
        }

        Vec4f accel = { 0.0f, 0.0f, 0.0f, 0.0f };
        if (sep_cnt > 0)
        {
            float inv = 1.0f / (float)sep_cnt;
            Vec4f sep_steer = steer_towards(sep_sum * (Vec4f){ inv, inv, 0.0f, 0.0f }, vel_i, MAX_SPEED, MAX_FORCE);
            accel += sep_steer * (Vec4f){ 1.65f, 1.65f, 0.0f, 0.0f };
        }
        if (flock_cnt > 0)
        {
            float inv = 1.0f / (float)flock_cnt;
            Vec4f ali_steer = steer_towards(ali_sum * (Vec4f){ inv, inv, 0.0f, 0.0f }, vel_i, MAX_SPEED, MAX_FORCE);
            Vec4f center = coh_sum * (Vec4f){ inv, inv, 0.0f, 0.0f };
            Vec4f to_center = center - (Vec4f){ px_i, py_i, 0.0f, 0.0f };
            Vec4f coh_steer = steer_towards(to_center, vel_i, MAX_SPEED, MAX_FORCE);
            accel += ali_steer * (Vec4f){ 1.05f, 1.05f, 0.0f, 0.0f };
            accel += coh_steer * (Vec4f){ 0.90f, 0.90f, 0.0f, 0.0f };
        }

        // Obstacle avoidance forces
        for (int o = 0; o < NUM_OBSTACLES; o++)
        {
            float ox = px_i - s.obstacles[o].x;
            float oy = py_i - s.obstacles[o].y;
            float d2 = ox * ox + oy * oy;
            float avoid_r = s.obstacles[o].radius + 26.0f;
            if (d2 > 1e-5f && d2 < avoid_r * avoid_r)
            {
                float d = sqrt_fast(d2);
                float push = s.obstacles[o].strength * ((avoid_r - d) / avoid_r);
                float inv_d = push / d;
                accel += (Vec4f){ ox * inv_d, oy * inv_d, 0.0f, 0.0f };
            }
        }

        // Integrate velocity + speed bounds using SIMD vector
        Vec4f nv = vel_i + accel * (Vec4f){ dt, dt, 0.0f, 0.0f };
        float sp2 = nv[0] * nv[0] + nv[1] * nv[1];
        if (sp2 > MAX_SPEED * MAX_SPEED)
        {
            float scale = MAX_SPEED / sqrt_fast(sp2);
            nv *= (Vec4f){ scale, scale, 0.0f, 0.0f };
        }
        else if (sp2 > 1e-6f && sp2 < MIN_SPEED * MIN_SPEED)
        {
            float scale = MIN_SPEED / sqrt_fast(sp2);
            nv *= (Vec4f){ scale, scale, 0.0f, 0.0f };
        }

        float nx = px_i + nv[0] * dt;
        float ny = py_i + nv[1] * dt;
        if (nx >= ARENA_SIZE) nx -= ARENA_SIZE;
        if (nx < 0.0f) nx += ARENA_SIZE;
        if (ny >= ARENA_SIZE) ny -= ARENA_SIZE;
        if (ny < 0.0f) ny += ARENA_SIZE;

        s.next_px[i] = nx;
        s.next_py[i] = ny;
        s.next_vx[i] = nv[0];
        s.next_vy[i] = nv[1];
    }

    for (int i = 0; i < NUM_BOIDS; i++)
    {
        s.px[i] = s.next_px[i];
        s.py[i] = s.next_py[i];
        s.vx[i] = s.next_vx[i];
        s.vy[i] = s.next_vy[i];
    }
}
