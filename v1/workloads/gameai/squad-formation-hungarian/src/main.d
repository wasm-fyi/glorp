module main;

import math_det;
import hungarian;
import formation;

extern(C) @nogc nothrow:

ulong benchmark() {
    ulong h = 14695981039346656037UL;

    // Scenario A: 24-unit tactical company executing 6 formation transitions along a curved maneuver
    // Scenario B: 16-unit flank platoon doing rapid wheel turns & perimeter defense
    int[2] counts = [24, 16];
    ulong[2] seeds = [0x9e3779b97f4a7c15UL, 0x517cc1b727220a95UL];

    for (int sc = 0; sc < 2; sc++) {
        initSquad(g_sim, counts[sc], seeds[sc]);
        if (!g_sim.allOptimal) return 0xDEAD0001UL;

        immutable double dt = 1.0 / 30.0;
        for (int tick = 0; tick < 360; tick++) {
            bool switched = false;
            if (tick > 0 && tick % 60 == 0) {
                uint nextKind = (cast(uint)(tick / 60)) % 6;
                g_sim.kind = cast(FormationKind)nextKind;
                buildFormationOffsets(g_sim.kind, g_sim.count, g_sim.localSlots);
                switched = true;
            }

            // Curved patrol path: alternate straight advance, left wheel, right S-curve, halt perimeter
            double speed = 6.5;
            double turn = 0.0;
            if (tick >= 60 && tick < 150) {
                turn = 0.45;
            } else if (tick >= 150 && tick < 240) {
                turn = -0.55;
            } else if (tick >= 300) {
                speed = 1.2;
                turn = 0.25;
            }

            bool rematch = switched || (tick % 15 == 0);
            stepSquadSimulation(g_sim, dt, speed, turn, rematch);

            if (!g_sim.allOptimal) {
                return 0xDEAD0002UL | cast(ulong)sc;
            }

            if (tick % 15 == 0) {
                h = fnv1a64(h, g_sim.lastMatchCost);
                h = fnv1a64(h, cast(ulong)cast(long)(g_sim.avgError * 1024.0));
                for (int i = 0; i < g_sim.count; i++) {
                    h = fnv1a64(h, cast(ulong)g_sim.units[i].assignedSlot);
                }
            }
        }

        h = fnv1a64(h, cast(ulong)g_sim.matchRuns);
        for (int i = 0; i < g_sim.count; i++) {
            ulong qx = cast(ulong)cast(long)(g_sim.units[i].pos.x * 256.0);
            ulong qy = cast(ulong)cast(long)(g_sim.units[i].pos.y * 256.0);
            ulong vx = cast(ulong)cast(long)(g_sim.units[i].vel.x * 256.0);
            ulong vy = cast(ulong)cast(long)(g_sim.units[i].vel.y * 256.0);
            h = fnv1a64(h, (qx << 32) ^ qy);
            h = fnv1a64(h, (vx << 32) ^ vy);
        }
    }

    return h;
}
