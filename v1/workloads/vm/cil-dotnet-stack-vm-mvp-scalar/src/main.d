module main;

import types;
import opcodes;
import heap;
import metadata;
import vm;
import programs;

extern(C):

/* Static VM arenas (reset cleanly at start of every benchmark() call for 100% idempotency) */
private __gshared CilImage        gImage;
private __gshared Metadata        gMeta;
private __gshared CilHeap         gHeap;
private __gshared CilVM           gVm;
private __gshared ProgramRegistry gReg;

private ulong fnvMix(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

export ulong benchmark() {
    imageReset(gImage);
    metadataInit(gMeta);
    heapReset(gHeap);
    buildAllCilPrograms(gImage, gMeta, gReg);
    vmInit(gVm, &gImage, &gMeta, &gHeap);

    ulong hash = 14695981039346656037UL;

    for (uint epoch = 0; epoch < 3; epoch++) {
        heapReset(gHeap);
        vmInit(gVm, &gImage, &gMeta, &gHeap);

        /* Suite 1: Value structs, bulk-memory CPOBJ, boxing/unboxing, constrained generics */
        EvalSlot[2] args1;
        args1[0].kind = StackKind.I4; args1[0].typeId = TID_I4; args1[0].i64Val = 64;
        args1[1].kind = StackKind.I4; args1[1].typeId = TID_I4; args1[1].i64Val = cast(long)(epoch * 19 + 7);
        EvalSlot r1 = vmInvoke(gVm, gReg.mSpatialSuite, gReg.giVec3, &args1[0], 2);
        hash = fnvMix(hash, cast(ulong)r1.i64Val);

        /* Suite 2: Generic Pair<i32, i64>[] insertion sort via constrained generic vtable */
        EvalSlot[2] args2;
        args2[0].kind = StackKind.I4; args2[0].typeId = TID_I4; args2[0].i64Val = 40;
        args2[1].kind = StackKind.I4; args2[1].typeId = TID_I4; args2[1].i64Val = cast(long)(epoch * 53 + 13);
        EvalSlot r2 = vmInvoke(gVm, gReg.mGenericHeapSuite, gReg.giPair, &args2[0], 2);
        hash = fnvMix(hash, cast(ulong)r2.i64Val);

        /* Suite 3: Polymorphic Shape hierarchy with NEWOBJ, CASTCLASS & CALLVIRT */
        EvalSlot[2] args3;
        args3[0].kind = StackKind.I4; args3[0].typeId = TID_I4; args3[0].i64Val = 72;
        args3[1].kind = StackKind.I8; args3[1].typeId = TID_I8; args3[1].i64Val = cast(long)(epoch + 3);
        EvalSlot r3 = vmInvoke(gVm, gReg.mPolyShapesSuite, 0, &args3[0], 2);
        hash = fnvMix(hash, cast(ulong)r3.i64Val);

        /* Suite 4: Nested try / catch / finally transactional audit & exception unwinding */
        EvalSlot[1] args4;
        args4[0].kind = StackKind.I4; args4[0].typeId = TID_I4; args4[0].i64Val = 48;
        EvalSlot r4 = vmInvoke(gVm, gReg.mTryFinallySuite, 0, &args4[0], 1);
        hash = fnvMix(hash, cast(ulong)r4.i64Val);

        /* Mix VM & heap telemetry to verify exact execution path */
        hash = fnvMix(hash, gVm.insnExecuted);
        hash = fnvMix(hash, gVm.throwsHandled);
        hash = fnvMix(hash, gVm.finallyExecuted);
        hash = fnvMix(hash, gVm.virtualCalls);
        hash = fnvMix(hash, gHeap.bulkCopyBytes);
        hash = fnvMix(hash, gHeap.boxCount);
        hash = fnvMix(hash, gHeap.unboxCount);
        hash = fnvMix(hash, gMeta.vtableDispatches);
        hash = fnvMix(hash, cast(ulong)gVm.unhandledException);
    }

    return hash;
}
