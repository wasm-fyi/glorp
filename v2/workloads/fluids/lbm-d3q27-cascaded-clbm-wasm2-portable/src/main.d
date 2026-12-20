module main;

import d3q27;
import cascaded_cm;
import streaming_bc;
import turbulence;

nothrow @nogc:

extern(C) ulong benchmark() {
    initHighReFlow();

    double dragSum = 0.0;
    double liftSum = 0.0;
    enum size_t NUM_STEPS = 18;
    enum double FX_DRIVE = 1.5e-5;

    for (size_t step = 0; step < NUM_STEPS; step++) {
        if ((step & 1) == 0) {
            collideAllCascaded(fA, FX_DRIVE, 0.0, 0.0);
            streamAndApplyBC(fA, fB);
        } else {
            collideAllCascaded(fB, FX_DRIVE, 0.0, 0.0);
            streamAndApplyBC(fB, fA);
        }
        dragSum += memForceX;
        liftSum += memForceY + memForceZ;
    }

    // Final collision pass to refresh macroscopic fields on the latest streamed volume
    if ((NUM_STEPS & 1) == 0) {
        collideAllCascaded(fA, FX_DRIVE, 0.0, 0.0);
    } else {
        collideAllCascaded(fB, FX_DRIVE, 0.0, 0.0);
    }

    return computeTurbulenceDigest(dragSum, liftSum);
}
