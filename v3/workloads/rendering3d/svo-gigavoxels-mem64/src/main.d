module main;

import math_pure;
import voxel_scene;
import svdag;
import raycaster;

@nogc nothrow:

__gshared DagEngine gEngine;

private ulong fnvMix(ulong h, ulong v) {
    h ^= v;
    h *= 0x100000001b3UL;
    return h;
}

extern(C) ulong benchmark() {
    gEngine.buildScene();

    RenderStats rs = renderFrame(&gEngine, 96, 72);

    ulong h = 0xcbf29ce484222325UL;
    h = fnvMix(h, gEngine.dagCount);
    h = fnvMix(h, gEngine.dagChildCount);
    h = fnvMix(h, gEngine.totalBuildCalls);
    if (gEngine.rootDagId != uint.max) {
        h = fnvMix(h, gEngine.dagNodes[gEngine.rootDagId].voxelCount);
        h = fnvMix(h, gEngine.dagNodes[gEngine.rootDagId].hash);
    }
    for (uint i = 0; i <= MAX_DEPTH; i++) {
        h = fnvMix(h, gEngine.svoPerLevel[i]);
        h = fnvMix(h, gEngine.dagPerLevel[i]);
    }
    h = fnvMix(h, rs.primaryHits);
    h = fnvMix(h, rs.shadowHits);
    h = fnvMix(h, rs.totalSteps);
    h = fnvMix(h, rs.pixelDigest);
    return h;
}
