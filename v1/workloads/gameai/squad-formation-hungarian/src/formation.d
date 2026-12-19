module formation;

import math_det;
import hungarian;

extern(C) @nogc nothrow:

enum FormationKind : uint {
    WEDGE = 0,
    LINE_ABREAST = 1,
    COLUMN = 2,
    PHALANX = 3,
    ECHELON_RIGHT = 4,
    PERIMETER_RING = 5,
}

struct SquadMember {
    Vec2 pos;
    Vec2 vel;
    int assignedSlot = 0;
}

struct SquadAnchor {
    Vec2 pos;
    Vec2 vel;
    double heading = 0.0;
    double angularVel = 0.0;
}

struct SquadSim {
    int count = 0;
    FormationKind kind = FormationKind.WEDGE;
    SquadAnchor anchor;
    SquadMember[MAX_SQUAD] units;
    Vec2[MAX_SQUAD] localSlots;
    Vec2[MAX_SQUAD] worldSlots;
    Vec2[MAX_SQUAD] slotVels;
    long[MAX_SQUAD][MAX_SQUAD] costMatrix;
    uint matchRuns = 0;
    ulong lastMatchCost = 0;
    double avgError = 0.0;
    bool allOptimal = true;
}

__gshared SquadSim g_sim;

void buildFormationOffsets(FormationKind kind, int n, ref Vec2[MAX_SQUAD] offsets) {
    double spacing = 3.2;
    for (int i = 0; i < n; i++) {
        final switch (kind) {
            case FormationKind.WEDGE: {
                if (i == 0) {
                    offsets[i] = Vec2(4.0, 0.0);
                } else {
                    int rank = (i + 1) / 2;
                    int side = (i % 2 == 1) ? -1 : 1;
                    offsets[i] = Vec2(4.0 - cast(double)rank * spacing * 0.85, cast(double)side * cast(double)rank * spacing * 0.78);
                }
                break;
            }
            case FormationKind.LINE_ABREAST: {
                int cols = (n + 1) / 2;
                int row = i / cols;
                int col = i % cols;
                double cy = (cast(double)col - 0.5 * cast(double)(cols - 1)) * spacing;
                double cx = (0.5 - cast(double)row) * spacing * 1.1;
                offsets[i] = Vec2(cx, cy);
                break;
            }
            case FormationKind.COLUMN: {
                int rows = (n + 1) / 2;
                int file = i % 2;
                int rank = i / 2;
                double cx = (0.5 * cast(double)(rows - 1) - cast(double)rank) * spacing;
                double cy = (cast(double)file - 0.5) * spacing * 0.9;
                offsets[i] = Vec2(cx, cy);
                break;
            }
            case FormationKind.PHALANX: {
                int cols = 6;
                int rows = (n + cols - 1) / cols;
                int r = i / cols;
                int c = i % cols;
                double cx = (0.5 * cast(double)(rows - 1) - cast(double)r) * spacing * 0.9;
                double cy = (cast(double)c - 0.5 * cast(double)(cols - 1)) * spacing * 0.9;
                offsets[i] = Vec2(cx, cy);
                break;
            }
            case FormationKind.ECHELON_RIGHT: {
                int rank = i / 2;
                int file = i % 2;
                double cx = (0.4 * cast(double)n - cast(double)rank * 1.1 - cast(double)file * 0.4) * spacing * 0.55;
                double cy = (cast(double)rank * 0.95 - cast(double)file * 1.2 - 0.25 * cast(double)n) * spacing * 0.65;
                offsets[i] = Vec2(cx, cy);
                break;
            }
            case FormationKind.PERIMETER_RING: {
                double radius = spacing * cast(double)n / TWO_PI * 1.15;
                double ang = TWO_PI * cast(double)i / cast(double)n;
                offsets[i] = Vec2(radius * cos_d(ang), radius * sin_d(ang));
                break;
            }
        }
    }
}

void updateWorldSlots(ref SquadSim sim) {
    double c = cos_d(sim.anchor.heading);
    double s = sin_d(sim.anchor.heading);
    for (int j = 0; j < sim.count; j++) {
        Vec2 r = sim.localSlots[j].rotate(c, s);
        sim.worldSlots[j] = sim.anchor.pos.add(r);
        // Rigid-body slot velocity: v_anchor + omega x r
        Vec2 rotVel = Vec2(-sim.anchor.angularVel * r.y, sim.anchor.angularVel * r.x);
        sim.slotVels[j] = sim.anchor.vel.add(rotVel);
    }
}

void reassignSlotsHungarian(ref SquadSim sim) {
    double c = cos_d(sim.anchor.heading);
    double s = sin_d(sim.anchor.heading);
    Vec2 fwd = Vec2(c, s);

    for (int i = 0; i < sim.count; i++) {
        for (int j = 0; j < sim.count; j++) {
            Vec2 diff = sim.worldSlots[j].sub(sim.units[i].pos);
            double dist2 = diff.lenSq();
            Vec2 vdiff = sim.slotVels[j].sub(sim.units[i].vel);
            double vpen = vdiff.lenSq() * 0.35;

            // Slight lateral/crossing penalty against squad forward axis to discourage flank swaps
            double lateralMove = fabs_d(diff.cross(fwd));
            double total = dist2 + vpen + lateralMove * 0.45;
            sim.costMatrix[i][j] = cast(long)(total * 256.0 + 0.5);
        }
    }

    HungarianResult hr = solveHungarian(sim.costMatrix, sim.count);
    if (!hr.dualOptimal) {
        sim.allOptimal = false;
    }
    for (int i = 0; i < sim.count; i++) {
        sim.units[i].assignedSlot = hr.assignSlot[i];
    }
    sim.matchRuns++;
    sim.lastMatchCost = cast(ulong)hr.totalCost;
}

void initSquad(ref SquadSim sim, int n, ulong seed) {
    sim.count = n;
    sim.kind = FormationKind.WEDGE;
    sim.anchor = SquadAnchor(Vec2(0.0, 0.0), Vec2(6.0, 0.0), 0.0, 0.0);
    sim.matchRuns = 0;
    sim.lastMatchCost = 0;
    sim.avgError = 0.0;
    sim.allOptimal = true;

    ulong rng = seed;
    buildFormationOffsets(sim.kind, n, sim.localSlots);
    updateWorldSlots(sim);

    // Scatter units deterministically behind/around initial anchor
    for (int i = 0; i < n; i++) {
        double rx = (cast(double)(splitmix64(rng) % 2400) / 100.0) - 18.0;
        double ry = (cast(double)(splitmix64(rng) % 2400) / 100.0) - 12.0;
        double vx = (cast(double)(splitmix64(rng) % 400) / 100.0);
        double vy = (cast(double)(splitmix64(rng) % 400) / 100.0) - 2.0;
        sim.units[i].pos = Vec2(rx, ry);
        sim.units[i].vel = Vec2(vx, vy);
        sim.units[i].assignedSlot = i;
    }

    reassignSlotsHungarian(sim);
}

void stepSquadSimulation(ref SquadSim sim, double dt, double targetSpeed, double turnRate, bool rematch) {
    // Update anchor kinematics
    sim.anchor.heading += turnRate * dt;
    sim.anchor.angularVel = turnRate;
    double c = cos_d(sim.anchor.heading);
    double s = sin_d(sim.anchor.heading);
    sim.anchor.vel = Vec2(c * targetSpeed, s * targetSpeed);
    sim.anchor.pos = sim.anchor.pos.add(sim.anchor.vel.mul(dt));

    updateWorldSlots(sim);

    if (rematch) {
        reassignSlotsHungarian(sim);
    }

    // Critically-damped spring steering + pairwise separation
    immutable double kp = 14.0;
    immutable double kd = 2.0 * fsqrt_d(kp);
    immutable double maxAccel = 26.0;
    immutable double maxSpeed = 16.0;
    immutable double sepRadius = 1.65;
    immutable double sepRadius2 = sepRadius * sepRadius;

    double errSum = 0.0;
    Vec2[MAX_SQUAD] nextVel;

    for (int i = 0; i < sim.count; i++) {
        int slot = sim.units[i].assignedSlot;
        Vec2 posErr = sim.worldSlots[slot].sub(sim.units[i].pos);
        Vec2 velErr = sim.slotVels[slot].sub(sim.units[i].vel);
        errSum += posErr.len();

        Vec2 accel = posErr.mul(kp).add(velErr.mul(kd));

        // Soft separation from neighbors
        for (int j = 0; j < sim.count; j++) {
            if (i == j) continue;
            Vec2 away = sim.units[i].pos.sub(sim.units[j].pos);
            double d2 = away.lenSq();
            if (d2 < sepRadius2 && d2 > 1e-8) {
                double d = fsqrt_d(d2);
                double strength = (sepRadius - d) / sepRadius * 18.0;
                accel = accel.add(away.mul(strength / d));
            }
        }

        accel = accel.clamped(maxAccel);
        nextVel[i] = sim.units[i].vel.add(accel.mul(dt)).clamped(maxSpeed);
    }

    for (int i = 0; i < sim.count; i++) {
        sim.units[i].vel = nextVel[i];
        sim.units[i].pos = sim.units[i].pos.add(nextVel[i].mul(dt));
    }

    sim.avgError = errSum / cast(double)sim.count;
}
