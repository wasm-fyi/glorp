module sim;

const uint MAX_PARTICLES = 1536;

struct Particle {
    float x, y, z;
    float vx, vy, vz;
    float age;
    float max_age;
    float base_size;
    float rot;
    uint kind; // 0=smoke, 1=fire, 2=fountain, 3=sparks
    bool alive;
}

struct SortEntry {
    uint key;
    uint index;
}

struct ParticleSystem {
    Particle[MAX_PARTICLES] pool;
    SortEntry[MAX_PARTICLES] sort_a;
    SortEntry[MAX_PARTICLES] sort_b;
    uint active_count;
    uint spawn_cursor;
    ulong rng;
}

fn ulong splitmix64(ulong* state) @inline {
    ulong z = (*state += 0x9e3779b97f4a7c15);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn float rand_f(ulong* state) @inline {
    uint v = (uint)(splitmix64(state) >> 40);
    return (float)v * (1.0f / 16777216.0f);
}

fn float fsqrt32(float x) @inline {
    if (x <= 0.0f) return 0.0f;
    float g = x > 1.0f ? x * 0.5f : 1.0f;
    for (int i = 0; i < 6; i++) g = 0.5f * (g + x / g);
    return g;
}

fn float wrap_pi(float a) @inline {
    const float PI = 3.14159265f;
    const float TAU = 6.28318530f;
    while (a > PI) a -= TAU;
    while (a < -PI) a += TAU;
    return a;
}

fn float fsin32(float a) @inline {
    float x = wrap_pi(a);
    float x2 = x * x;
    return x * (1.0f - x2 * (1.0f / 6.0f - x2 * (1.0f / 120.0f - x2 / 5040.0f)));
}

fn float fcos32(float a) @inline {
    return fsin32(a + 1.57079632f);
}

fn void ParticleSystem.init(&self) {
    self.rng = 0xCAFEBABE12345678;
    self.active_count = 0;
    self.spawn_cursor = 0;
    for (uint i = 0; i < MAX_PARTICLES; i++) {
        self.pool[i].alive = false;
    }
}

fn void ParticleSystem.spawn(&self, uint kind, float ox, float oy, float oz, float vx, float vy, float vz, float max_age, float size) {
    for (uint tries = 0; tries < MAX_PARTICLES; tries++) {
        uint idx = (self.spawn_cursor + tries) % MAX_PARTICLES;
        if (!self.pool[idx].alive) {
            self.spawn_cursor = (idx + 1) % MAX_PARTICLES;
            self.pool[idx] = {
                .x = ox, .y = oy, .z = oz,
                .vx = vx, .vy = vy, .vz = vz,
                .age = 0.0f,
                .max_age = max_age,
                .base_size = size,
                .rot = rand_f(&self.rng) * 6.2831853f,
                .kind = kind,
                .alive = true
            };
            return;
        }
    }
}

fn void ParticleSystem.step(&self, float dt, float sim_time) {
    // Emit bursts from 4 distinct 3D emitters
    for (uint k = 0; k < 8; k++) {
        // Emitter 0: campfire smoke plume at (-1.5, 0.2, 0.0)
        float rx = (rand_f(&self.rng) - 0.5f) * 0.6f;
        float rz = (rand_f(&self.rng) - 0.5f) * 0.6f;
        self.spawn(0, -1.5f + rx * 0.4f, 0.25f, rz * 0.4f, rx * 0.5f, 1.8f + rand_f(&self.rng) * 0.9f, rz * 0.5f, 2.2f, 0.55f);

        // Emitter 1: fire core at (-1.5, 0.15, 0.0)
        float fx = (rand_f(&self.rng) - 0.5f) * 0.45f;
        float fz = (rand_f(&self.rng) - 0.5f) * 0.45f;
        self.spawn(1, -1.5f + fx * 0.3f, 0.15f, fz * 0.3f, fx * 0.4f, 1.4f + rand_f(&self.rng) * 0.8f, fz * 0.4f, 0.95f, 0.42f);

        // Emitter 2: fountain spray at (1.5, 0.3, -0.4)
        float ang = rand_f(&self.rng) * 6.2831853f;
        float spd = 0.7f + rand_f(&self.rng) * 0.6f;
        self.spawn(2, 1.5f, 0.3f, -0.4f, fcos32(ang) * spd, 3.4f + rand_f(&self.rng) * 1.1f, fsin32(ang) * spd, 1.8f, 0.30f);

        // Emitter 3: swirling sparks around center
        float sa = sim_time * 2.1f + (float)k * 0.78f;
        self.spawn(3, fcos32(sa) * 0.6f, 0.4f, fsin32(sa) * 0.6f, -fsin32(sa) * 1.4f, 2.1f + rand_f(&self.rng) * 1.5f, fcos32(sa) * 1.4f, 1.2f, 0.22f);
    }

    uint alive = 0;
    for (uint i = 0; i < MAX_PARTICLES; i++) {
        Particle* p = &self.pool[i];
        if (!p.alive) continue;

        p.age += dt;
        if (p.age >= p.max_age) {
            p.alive = false;
            continue;
        }

        // Apply kind-specific forces (buoyancy vs gravity + curl drift)
        if (p.kind == 0 || p.kind == 1) {
            p.vy += 0.85f * dt; // warm buoyancy
            p.vx += fsin32(p.y * 2.2f + sim_time) * 0.55f * dt;
            p.vz += fcos32(p.y * 1.9f + sim_time * 0.8f) * 0.45f * dt;
        } else {
            p.vy -= 4.8f * dt; // gravity
        }

        // Aerodynamic damping
        float damp = 1.0f - 0.35f * dt;
        p.vx *= damp;
        p.vy *= damp;
        p.vz *= damp;

        p.x += p.vx * dt;
        p.y += p.vy * dt;
        p.z += p.vz * dt;

        // Ground bounce / slide
        if (p.y < 0.05f) {
            p.y = 0.05f;
            if (p.vy < 0.0f) p.vy = -p.vy * 0.3f;
        }
        p.rot += 0.9f * dt;
        alive++;
    }
    self.active_count = alive;
}
