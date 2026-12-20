module physics;

import mem;
import island;

const uint MAX_CONTACTS = 512;
const uint MAX_SHELVES = 12;
const double SLEEP_ENERGY_THRESH = 0.012;
const uint SLEEP_FRAMES_REQUIRED = 18;

struct RigidBody {
    double x, y, angle;
    double vx, vy, omega;
    double radius;
    double mass;
    double inv_mass;
    double inv_inertia;
    double restitution;
    double friction;
    bool sleeping;
    bool is_static;
    island::EnergyRing energy;
}

struct Shelf {
    double min_x, min_y, max_x, max_y;
}

struct Contact {
    int a, b; // b == -1 means static shelf/ground
    double nx, ny;
    double px, py;
    double penetration;
    double jn;
    double jt;
}

struct StepStats {
    uint active_bodies;
    uint sleeping_bodies;
    uint islands_total;
    uint islands_sleeping;
    uint contacts_solved;
    uint pair_checks_skipped;
}

struct PhysicsWorld {
    RigidBody[island::MAX_BODIES] bodies;
    uint num_bodies;

    Shelf[MAX_SHELVES] shelves;
    uint num_shelves;

    Contact[MAX_CONTACTS] contacts;
    uint num_contacts;

    island::IslandGraph graph;
    double gravity;
    double linear_damping;
    double angular_damping;
}

fn void PhysicsWorld.init(&self, double g) {
    self.num_bodies = 0;
    self.num_shelves = 0;
    self.num_contacts = 0;
    self.gravity = g;
    self.linear_damping = 0.18;
    self.angular_damping = 0.25;
}

fn int PhysicsWorld.add_disc(&self, double x, double y, double r, double density, double rest, double fric) {
    if (self.num_bodies >= island::MAX_BODIES) return -1;
    uint idx = self.num_bodies++;
    double m = 3.141592653589793 * r * r * density;
    double inertia = 0.5 * m * r * r;
    self.bodies[idx] = {
        .x = x, .y = y, .angle = 0.0,
        .vx = 0.0, .vy = 0.0, .omega = 0.0,
        .radius = r,
        .mass = m,
        .inv_mass = m > 0.0 ? 1.0 / m : 0.0,
        .inv_inertia = inertia > 0.0 ? 1.0 / inertia : 0.0,
        .restitution = rest,
        .friction = fric,
        .sleeping = false,
        .is_static = (density <= 0.0),
    };
    self.bodies[idx].energy.init(1.0);
    return (int)idx;
}

fn void PhysicsWorld.add_shelf(&self, double min_x, double min_y, double max_x, double max_y) {
    if (self.num_shelves >= MAX_SHELVES) return;
    self.shelves[self.num_shelves++] = {
        .min_x = min_x, .min_y = min_y,
        .max_x = max_x, .max_y = max_y
    };
}

fn void PhysicsWorld.wake_body(&self, int idx) {
    if (idx < 0 || (uint)idx >= self.num_bodies) return;
    if (self.bodies[idx].is_static) return;
    self.bodies[idx].sleeping = false;
    self.bodies[idx].energy.init(1.0);
}

fn void PhysicsWorld.apply_impulse(&self, int idx, double ix, double iy) {
    if (idx < 0 || (uint)idx >= self.num_bodies) return;
    self.wake_body(idx);
    self.bodies[idx].vx += ix * self.bodies[idx].inv_mass;
    self.bodies[idx].vy += iy * self.bodies[idx].inv_mass;
}

fn void PhysicsWorld.push_contact(&self, int a, int b, double nx, double ny, double px, double py, double pen) {
    if (self.num_contacts >= MAX_CONTACTS) return;
    self.contacts[self.num_contacts++] = {
        .a = a, .b = b,
        .nx = nx, .ny = ny,
        .px = px, .py = py,
        .penetration = pen,
        .jn = 0.0, .jt = 0.0
    };
}

fn StepStats PhysicsWorld.step(&self, double dt) {
    StepStats stats = {};
    self.num_contacts = 0;
    self.graph.reset(self.num_bodies);

    // 1. Symplectic Euler velocity update (ONLY on awake dynamic bodies)
    double ldamp = 1.0 / (1.0 + self.linear_damping * dt);
    double adamp = 1.0 / (1.0 + self.angular_damping * dt);
    for (uint i = 0; i < self.num_bodies; i++) {
        if (self.bodies[i].is_static || self.bodies[i].sleeping) continue;
        self.bodies[i].vy = (self.bodies[i].vy - self.gravity * dt) * ldamp;
        self.bodies[i].vx *= ldamp;
        self.bodies[i].omega *= adamp;
    }

    // 2. Contact detection + island graph edge construction
    for (uint i = 0; i < self.num_bodies; i++) {
        RigidBody* ba = &self.bodies[i];
        if (ba.is_static) continue;

        // Disc vs static shelves (skip if sleeping)
        if (!ba.sleeping) {
            for (uint s = 0; s < self.num_shelves; s++) {
                Shelf* sh = &self.shelves[s];
                double cx = mem::clamp_d(ba.x, sh.min_x, sh.max_x);
                double cy = mem::clamp_d(ba.y, sh.min_y, sh.max_y);
                double dx = ba.x - cx;
                double dy = ba.y - cy;
                double d2 = dx * dx + dy * dy;
                if (d2 < ba.radius * ba.radius) {
                    double d = mem::sqrt_d(d2);
                    double nx = d > 1e-10 ? dx / d : 0.0;
                    double ny = d > 1e-10 ? dy / d : 1.0;
                    // Normal points from shelf(-1) toward body(i)
                    self.push_contact(-1, (int)i, nx, ny, cx, cy, ba.radius - d);
                }
            }
        }

        // Disc vs Disc
        for (uint j = i + 1; j < self.num_bodies; j++) {
            RigidBody* bb = &self.bodies[j];
            if (ba.sleeping && bb.sleeping) {
                stats.pair_checks_skipped++;
                // Still link sleeping neighbors in graph so island topology stays intact
                double dx = bb.x - ba.x;
                double dy = bb.y - ba.y;
                double rsum = ba.radius + bb.radius + 0.015;
                if (dx * dx + dy * dy <= rsum * rsum) {
                    self.graph.add_contact_edge((int)i, (int)j);
                }
                continue;
            }

            double dx = bb.x - ba.x;
            double dy = bb.y - ba.y;
            double rsum = ba.radius + bb.radius;
            double d2 = dx * dx + dy * dy;
            if (d2 <= (rsum + 0.015) * (rsum + 0.015)) {
                self.graph.add_contact_edge((int)i, (int)j);
                // If an awake body touches a sleeping body with meaningful relative velocity, wake it!
                if (ba.sleeping != bb.sleeping) {
                    double rel_v2 = (bb.vx - ba.vx) * (bb.vx - ba.vx) + (bb.vy - ba.vy) * (bb.vy - ba.vy);
                    if (rel_v2 > 0.02 || d2 < (rsum - 0.004) * (rsum - 0.004)) {
                        if (ba.sleeping) self.wake_body((int)i);
                        if (bb.sleeping) self.wake_body((int)j);
                    }
                }
            }

            if (d2 < rsum * rsum) {
                double d = mem::sqrt_d(d2);
                double nx = d > 1e-10 ? dx / d : 1.0;
                double ny = d > 1e-10 ? dy / d : 0.0;
                double px = ba.x + nx * ba.radius;
                double py = ba.y + ny * ba.radius;
                self.push_contact((int)i, (int)j, nx, ny, px, py, rsum - d);
            }
        }
    }

    // 3. Sequential impulse solver (10 iterations)
    stats.contacts_solved = self.num_contacts;
    for (uint iter = 0; iter < 10; iter++) {
        for (uint c = 0; c < self.num_contacts; c++) {
            Contact* ct = &self.contacts[c];
            bool hasA = ct.a >= 0;
            RigidBody* b = &self.bodies[ct.b];
            if ((!hasA || self.bodies[ct.a].sleeping) && b.sleeping) continue;

            double invMa = hasA ? self.bodies[ct.a].inv_mass : 0.0;
            double invIa = hasA ? self.bodies[ct.a].inv_inertia : 0.0;
            double invMb = b.inv_mass;
            double invIb = b.inv_inertia;

            double rax = hasA ? (ct.px - self.bodies[ct.a].x) : 0.0;
            double ray = hasA ? (ct.py - self.bodies[ct.a].y) : 0.0;
            double rbx = ct.px - b.x;
            double rby = ct.py - b.y;

            double vax = hasA ? (self.bodies[ct.a].vx - self.bodies[ct.a].omega * ray) : 0.0;
            double vay = hasA ? (self.bodies[ct.a].vy + self.bodies[ct.a].omega * rax) : 0.0;
            double vbx = b.vx - b.omega * rby;
            double vby = b.vy + b.omega * rbx;

            double vn = (vbx - vax) * ct.nx + (vby - vay) * ct.ny;
            double rnA = rax * ct.ny - ray * ct.nx;
            double rnB = rbx * ct.ny - rby * ct.nx;
            double kN = invMa + invMb + rnA * rnA * invIa + rnB * rnB * invIb;
            if (kN <= 1e-12) continue;

            double slop = 0.002;
            double bias = (0.18 / dt) * mem::max_d(ct.penetration - slop, 0.0);
            double rest = hasA ? mem::min_d(self.bodies[ct.a].restitution, b.restitution) : b.restitution;
            double bounce = vn < -0.8 ? -rest * vn : 0.0;

            double dJn = (-vn + bias + bounce) / kN;
            double oldJn = ct.jn;
            ct.jn = mem::max_d(oldJn + dJn, 0.0);
            dJn = ct.jn - oldJn;

            double pnx = dJn * ct.nx;
            double pny = dJn * ct.ny;
            if (hasA) {
                self.bodies[ct.a].vx -= pnx * invMa;
                self.bodies[ct.a].vy -= pny * invMa;
                self.bodies[ct.a].omega -= (rax * pny - ray * pnx) * invIa;
            }
            b.vx += pnx * invMb;
            b.vy += pny * invMb;
            b.omega += (rbx * pny - rby * pnx) * invIb;

            // Tangent friction
            double tx = -ct.ny;
            double ty = ct.nx;
            vax = hasA ? (self.bodies[ct.a].vx - self.bodies[ct.a].omega * ray) : 0.0;
            vay = hasA ? (self.bodies[ct.a].vy + self.bodies[ct.a].omega * rax) : 0.0;
            vbx = b.vx - b.omega * rby;
            vby = b.vy + b.omega * rbx;
            double vt = (vbx - vax) * tx + (vby - vay) * ty;
            double rtA = rax * ty - ray * tx;
            double rtB = rbx * ty - rby * tx;
            double kT = invMa + invMb + rtA * rtA * invIa + rtB * rtB * invIb;
            if (kT > 1e-12) {
                double mu = hasA ? mem::sqrt_d(self.bodies[ct.a].friction * b.friction) : b.friction;
                double maxF = mu * ct.jn;
                double dJt = -vt / kT;
                double oldJt = ct.jt;
                ct.jt = mem::clamp_d(oldJt + dJt, -maxF, maxF);
                dJt = ct.jt - oldJt;
                double ptx = dJt * tx;
                double pty = dJt * ty;
                if (hasA) {
                    self.bodies[ct.a].vx -= ptx * invMa;
                    self.bodies[ct.a].vy -= pty * invMa;
                    self.bodies[ct.a].omega -= (rax * pty - ray * ptx) * invIa;
                }
                b.vx += ptx * invMb;
                b.vy += pty * invMb;
                b.omega += (rbx * pty - rby * ptx) * invIb;
            }
        }
    }

    // 4. Symplectic Euler position integration + motion-energy ring update
    for (uint i = 0; i < self.num_bodies; i++) {
        RigidBody* b = &self.bodies[i];
        if (b.is_static || b.sleeping) continue;

        b.x += b.vx * dt;
        b.y += b.vy * dt;
        b.angle += b.omega * dt;

        double v2 = b.vx * b.vx + b.vy * b.vy;
        double inertia = b.inv_inertia > 0.0 ? (1.0 / b.inv_inertia) : 0.0;
        double rot_e = inertia * b.omega * b.omega;
        double inst_energy = v2 + rot_e;
        b.energy.push(inst_energy, SLEEP_ENERGY_THRESH);
    }

    // 5. DFS island sleep evaluation: freeze entire connected component only if ALL members are calm
    for (uint i = 0; i < self.num_bodies; i++) {
        if (self.bodies[i].is_static || self.graph.visited[i]) continue;
        uint comp_sz = self.graph.dfs_collect((int)i);
        if (comp_sz == 0) continue;
        stats.islands_total++;

        bool can_sleep = true;
        bool any_awake = false;
        for (uint k = 0; k < comp_sz; k++) {
            int m = self.graph.island_members[k];
            if (!self.bodies[m].sleeping) any_awake = true;
            if (self.bodies[m].energy.calm_frames < SLEEP_FRAMES_REQUIRED) {
                can_sleep = false;
            }
        }

        if (can_sleep) {
            stats.islands_sleeping++;
            for (uint k = 0; k < comp_sz; k++) {
                int m = self.graph.island_members[k];
                self.bodies[m].sleeping = true;
                self.bodies[m].vx = 0.0;
                self.bodies[m].vy = 0.0;
                self.bodies[m].omega = 0.0;
            }
        } else if (any_awake) {
            // Ensure mixed island wakes all members consistently
            for (uint k = 0; k < comp_sz; k++) {
                int m = self.graph.island_members[k];
                if (self.bodies[m].sleeping) {
                    self.wake_body(m);
                }
            }
        }
    }

    for (uint i = 0; i < self.num_bodies; i++) {
        if (self.bodies[i].is_static) continue;
        if (self.bodies[i].sleeping) { stats.sleeping_bodies++; }
        else { stats.active_bodies++; }
    }
    return stats;
}
