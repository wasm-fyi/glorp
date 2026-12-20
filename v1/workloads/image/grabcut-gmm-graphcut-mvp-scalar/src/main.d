module main;

import types;
import scene;
import grabcut;

nothrow @nogc:

private __gshared Scene g_scene;
private __gshared GrabCutResult g_result;

extern(C) ulong benchmark() {
    ulong h = fnv1a64Init();

    for (int sceneId = 0; sceneId < 2; ++sceneId) {
        synthesizeScene(sceneId, g_scene);
        runGrabCut(g_scene, 5, g_result, h);

        h = fnv1a64Bytes(h, g_result.mask.ptr, N_PIX);
        h = fnv1a64U64(h, cast(ulong)g_result.fgPixels);
        h = fnv1a64U64(h, cast(ulong)g_result.iterationsRun);
        h = fnv1a64U64(h, cast(ulong)g_result.iouQ12);
        h = fnv1a64U64(h, cast(ulong)cast(long)(g_result.finalFlow * 16.0));
        h = fnv1a64U64(h, cast(ulong)cast(long)(g_result.gibbsEnergy * 16.0));
    }

    return h;
}
