module programs;

import types;
import opcodes;
import heap;
import metadata;
import vm;

extern(C):

struct ProgramRegistry {
    /* Virtual methods */
    uint mCircleMetric;
    uint mRectShapeMetric;
    uint mTriShapeMetric;
    uint mVec3NormGeneric;
    uint mRectAreaGeneric;
    uint mPairCompareGeneric;

    /* Generic instantiation IDs */
    uint giVec3;
    uint giRect;
    uint giPair;

    /* Top-level benchmark entrypoints */
    uint mSpatialSuite;
    uint mGenericHeapSuite;
    uint mPolyShapesSuite;
    uint mTryFinallySuite;
}

void buildAllCilPrograms(ref CilImage img, ref Metadata md, ref ProgramRegistry reg) {
    /* =========================================================================
     * Virtual & Generic Methods (dispatched via CALLVIRT / CONSTRAINED_CALLVIRT)
     * ========================================================================= */

    /* Method: CircleShape.ComputeMetric(this, scale) -> i8 */
    reg.mCircleMetric = beginMethod(img, 2, 0);
    emit(img, reg.mCircleMetric, CilOp.LDARG, 0);
    emit(img, reg.mCircleMetric, CilOp.LDARG, 1);
    emit(img, reg.mCircleMetric, CilOp.LDC_I8, 0, 0, 17);
    emit(img, reg.mCircleMetric, CilOp.CALL_NATIVE_VTABLE, 0xFFFFu); /* dynamic native slot from type */
    emit(img, reg.mCircleMetric, CilOp.RET);
    endMethod(img, reg.mCircleMetric);

    /* Method: RectShape.ComputeMetric(this, scale) -> i8 */
    reg.mRectShapeMetric = beginMethod(img, 2, 0);
    emit(img, reg.mRectShapeMetric, CilOp.LDARG, 0);
    emit(img, reg.mRectShapeMetric, CilOp.LDARG, 1);
    emit(img, reg.mRectShapeMetric, CilOp.LDC_I8, 0, 0, 29);
    emit(img, reg.mRectShapeMetric, CilOp.CALL_NATIVE_VTABLE, 0xFFFFu);
    emit(img, reg.mRectShapeMetric, CilOp.RET);
    endMethod(img, reg.mRectShapeMetric);

    /* Method: TriangleShape.ComputeMetric(this, scale) -> i8 */
    reg.mTriShapeMetric = beginMethod(img, 2, 0);
    emit(img, reg.mTriShapeMetric, CilOp.LDARG, 0);
    emit(img, reg.mTriShapeMetric, CilOp.LDARG, 1);
    emit(img, reg.mTriShapeMetric, CilOp.LDC_I8, 0, 0, 43);
    emit(img, reg.mTriShapeMetric, CilOp.CALL_NATIVE_VTABLE, 0xFFFFu);
    emit(img, reg.mTriShapeMetric, CilOp.RET);
    endMethod(img, reg.mTriShapeMetric);

    /* Wire up class vtables */
    setTypeVtable(md, TID_CIRCLE_SHAPE, reg.mCircleMetric, reg.mCircleMetric);
    setTypeVtable(md, TID_RECT_SHAPE,   reg.mRectShapeMetric, reg.mRectShapeMetric);
    setTypeVtable(md, TID_TRI_SHAPE,    reg.mTriShapeMetric, reg.mTriShapeMetric);

    /* Generic constrained method for Vec3: ComputeHash(ref Vec3, salt) -> i8 */
    reg.mVec3NormGeneric = beginMethod(img, 2, 0);
    emit(img, reg.mVec3NormGeneric, CilOp.LDARG, 0);
    emit(img, reg.mVec3NormGeneric, CilOp.LDARG, 1);
    emit(img, reg.mVec3NormGeneric, CilOp.LDC_I8, 0, 0, 7);
    emit(img, reg.mVec3NormGeneric, CilOp.CALL_NATIVE_VTABLE, 1); /* nativeVec3NormSq */
    emit(img, reg.mVec3NormGeneric, CilOp.RET);
    endMethod(img, reg.mVec3NormGeneric);

    /* Generic constrained method for FixedRect: ComputeArea(ref FixedRect, salt) -> i8 */
    reg.mRectAreaGeneric = beginMethod(img, 2, 0);
    emit(img, reg.mRectAreaGeneric, CilOp.LDARG, 0);
    emit(img, reg.mRectAreaGeneric, CilOp.LDARG, 1);
    emit(img, reg.mRectAreaGeneric, CilOp.LDC_I8, 0, 0, 11);
    emit(img, reg.mRectAreaGeneric, CilOp.CALL_NATIVE_VTABLE, 2); /* nativeRectArea */
    emit(img, reg.mRectAreaGeneric, CilOp.RET);
    endMethod(img, reg.mRectAreaGeneric);

    /* Generic constrained method for Pair<i32, i64>: CompareTo(ref Pair, otherKey, otherVal) -> i8 */
    reg.mPairCompareGeneric = beginMethod(img, 3, 0);
    emit(img, reg.mPairCompareGeneric, CilOp.LDARG, 0);
    emit(img, reg.mPairCompareGeneric, CilOp.LDARG, 1);
    emit(img, reg.mPairCompareGeneric, CilOp.LDARG, 2);
    emit(img, reg.mPairCompareGeneric, CilOp.CALL_NATIVE_VTABLE, 3); /* nativePairCompare */
    emit(img, reg.mPairCompareGeneric, CilOp.RET);
    endMethod(img, reg.mPairCompareGeneric);

    /* Register concrete generic instantiations */
    reg.giVec3 = registerGenericInst(md, TID_VEC3_STRUCT,  TID_I4, TID_I4, TID_VEC3_STRUCT,  reg.mVec3NormGeneric,    reg.mVec3NormGeneric, 1);
    reg.giRect = registerGenericInst(md, TID_RECT_STRUCT,  TID_I4, TID_I4, TID_RECT_STRUCT,  reg.mRectAreaGeneric,    reg.mRectAreaGeneric, 2);
    reg.giPair = registerGenericInst(md, TID_PAIR_I32_I64, TID_I4, TID_I8, TID_PAIR_I32_I64, reg.mPairCompareGeneric, reg.mPairCompareGeneric, 3);

    /* =========================================================================
     * Suite 1: Value-Type Structs, Bulk-Memory CPOBJ, Boxing/Unboxing &
     *          Constrained Generic Dispatch (args: count, seed)
     * Locals:
     *   loc0: Vec3 vA
     *   loc1: Vec3 vB (copied via CPOBJ!)
     *   loc2: FixedRect rA
     *   loc3: object[] boxedArr
     *   loc4: i4 loop i
     *   loc5: i8 acc
     *   loc6: ObjRef curObj
     * ========================================================================= */
    uint m1 = beginMethod(img, 2, 7, reg.giVec3);
    reg.mSpatialSuite = m1;

    /* boxedArr = new object[count] */
    emit(img, m1, CilOp.LDARG, 0);
    emit(img, m1, CilOp.NEWARR, TID_OBJ_ARRAY);
    emit(img, m1, CilOp.STLOC, 3);

    emit(img, m1, CilOp.LDC_I8, 0, 0, 0);
    emit(img, m1, CilOp.STLOC, 5); /* acc = 0 */
    emit(img, m1, CilOp.LDC_I4, 0, 0, 0);
    emit(img, m1, CilOp.STLOC, 4); /* i = 0 */

    /* Loop 1: construct value structs, cpobj, constrained.callvirt, box into object[] */
    uint s1Loop = emit(img, m1, CilOp.LDLOC, 4);
    emit(img, m1, CilOp.LDARG, 0);
    uint s1Done = emit(img, m1, CilOp.BGE, 0);

    /* initobj Vec3 loc0 */
    emit(img, m1, CilOp.LDLOCA, 0);
    emit(img, m1, CilOp.INITOBJ, TID_VEC3_STRUCT, reg.giVec3);
    /* loc0.x = i * 7 + seed; loc0.y = i * 13 - 5; loc0.z = i * 3 + 11 */
    emit(img, m1, CilOp.LDLOCA, 0);
    emit(img, m1, CilOp.LDLOC, 4);
    emit(img, m1, CilOp.LDC_I4, 0, 0, 7);
    emit(img, m1, CilOp.MUL);
    emit(img, m1, CilOp.LDARG, 1);
    emit(img, m1, CilOp.ADD);
    emit(img, m1, CilOp.STFLD, TID_VEC3_STRUCT, 0);

    emit(img, m1, CilOp.LDLOCA, 0);
    emit(img, m1, CilOp.LDLOC, 4);
    emit(img, m1, CilOp.LDC_I4, 0, 0, 13);
    emit(img, m1, CilOp.MUL);
    emit(img, m1, CilOp.LDC_I4, 0, 0, 5);
    emit(img, m1, CilOp.SUB);
    emit(img, m1, CilOp.STFLD, TID_VEC3_STRUCT, 1);

    emit(img, m1, CilOp.LDLOCA, 0);
    emit(img, m1, CilOp.LDLOC, 4);
    emit(img, m1, CilOp.LDC_I4, 0, 0, 3);
    emit(img, m1, CilOp.MUL);
    emit(img, m1, CilOp.LDC_I4, 0, 0, 11);
    emit(img, m1, CilOp.ADD);
    emit(img, m1, CilOp.STFLD, TID_VEC3_STRUCT, 2);

    /* Bulk-memory struct copy: cpobj(&loc1, &loc0) */
    emit(img, m1, CilOp.LDLOCA, 1);
    emit(img, m1, CilOp.LDLOCA, 0);
    emit(img, m1, CilOp.CPOBJ, TID_VEC3_STRUCT);

    /* Constrained generic callvirt on &loc1 without boxing! */
    emit(img, m1, CilOp.LDLOCA, 1);
    emit(img, m1, CilOp.LDC_I8, 0, 0, 3);
    emit(img, m1, CilOp.CONSTRAINED_CALLVIRT, 0, reg.giVec3);
    emit(img, m1, CilOp.LDLOC, 5);
    emit(img, m1, CilOp.ADD);
    emit(img, m1, CilOp.STLOC, 5);

    /* Even i: box Vec3 into boxedArr[i]; Odd i: init FixedRect, constrained call, box into boxedArr[i] */
    emit(img, m1, CilOp.LDLOC, 4);
    emit(img, m1, CilOp.LDC_I4, 0, 0, 1);
    emit(img, m1, CilOp.AND);
    uint brOdd = emit(img, m1, CilOp.BRTRUE, 0);

    /* Even branch: box loc1 */
    emit(img, m1, CilOp.LDLOC, 3);
    emit(img, m1, CilOp.LDLOC, 4);
    emit(img, m1, CilOp.LDLOCA, 1);
    emit(img, m1, CilOp.LDOBJ, TID_VEC3_STRUCT);
    emit(img, m1, CilOp.BOX, TID_VEC3_STRUCT, reg.giVec3);
    emit(img, m1, CilOp.STELEM, TID_OBJECT);
    uint brNext1 = emit(img, m1, CilOp.BR, 0);

    /* Odd branch: build FixedRect loc2, constrained callvirt, box into boxedArr[i] */
    uint oddLbl = emit(img, m1, CilOp.LDLOCA, 2);
    patchBranch(img, m1, brOdd, oddLbl);
    emit(img, m1, CilOp.INITOBJ, TID_RECT_STRUCT, reg.giRect);
    emit(img, m1, CilOp.LDLOCA, 2);
    emit(img, m1, CilOp.LDLOC, 4);
    emit(img, m1, CilOp.STFLD, TID_RECT_STRUCT, 0);
    emit(img, m1, CilOp.LDLOCA, 2);
    emit(img, m1, CilOp.LDLOC, 4);
    emit(img, m1, CilOp.LDC_I4, 0, 0, 2);
    emit(img, m1, CilOp.MUL);
    emit(img, m1, CilOp.STFLD, TID_RECT_STRUCT, 1);
    emit(img, m1, CilOp.LDLOCA, 2);
    emit(img, m1, CilOp.LDLOC, 4);
    emit(img, m1, CilOp.LDC_I4, 0, 0, 19);
    emit(img, m1, CilOp.ADD);
    emit(img, m1, CilOp.STFLD, TID_RECT_STRUCT, 2);
    emit(img, m1, CilOp.LDLOCA, 2);
    emit(img, m1, CilOp.LDLOC, 4);
    emit(img, m1, CilOp.LDC_I4, 0, 0, 31);
    emit(img, m1, CilOp.ADD);
    emit(img, m1, CilOp.STFLD, TID_RECT_STRUCT, 3);

    emit(img, m1, CilOp.LDLOCA, 2);
    emit(img, m1, CilOp.LDC_I8, 0, 0, 5);
    emit(img, m1, CilOp.CONSTRAINED_CALLVIRT, 0, reg.giRect);
    emit(img, m1, CilOp.LDLOC, 5);
    emit(img, m1, CilOp.ADD);
    emit(img, m1, CilOp.STLOC, 5);

    emit(img, m1, CilOp.LDLOC, 3);
    emit(img, m1, CilOp.LDLOC, 4);
    emit(img, m1, CilOp.LDLOC, 2);
    emit(img, m1, CilOp.BOX, TID_RECT_STRUCT, reg.giRect);
    emit(img, m1, CilOp.STELEM, TID_OBJECT);

    uint next1 = emit(img, m1, CilOp.LDLOC, 4);
    patchBranch(img, m1, brNext1, next1);
    emit(img, m1, CilOp.LDC_I4, 0, 0, 1);
    emit(img, m1, CilOp.ADD);
    emit(img, m1, CilOp.STLOC, 4);
    emit(img, m1, CilOp.BR, s1Loop);

    /* Loop 2: iterate boxedArr using ISINST + UNBOX_ANY + LDFLD */
    uint loop2Start = emit(img, m1, CilOp.LDC_I4, 0, 0, 0);
    patchBranch(img, m1, s1Done, loop2Start);
    emit(img, m1, CilOp.STLOC, 4);

    uint s2Loop = emit(img, m1, CilOp.LDLOC, 4);
    emit(img, m1, CilOp.LDLOC, 3);
    emit(img, m1, CilOp.LDLEN);
    uint s2Done = emit(img, m1, CilOp.BGE, 0);

    emit(img, m1, CilOp.LDLOC, 3);
    emit(img, m1, CilOp.LDLOC, 4);
    emit(img, m1, CilOp.LDELEM, TID_OBJECT);
    emit(img, m1, CilOp.STLOC, 6);

    /* if (curObj is Vec3) -> unbox.any Vec3 and read x + y + z */
    emit(img, m1, CilOp.LDLOC, 6);
    emit(img, m1, CilOp.ISINST, TID_VEC3_STRUCT);
    uint notVec3 = emit(img, m1, CilOp.BRFALSE, 0);

    emit(img, m1, CilOp.LDLOC, 6);
    emit(img, m1, CilOp.UNBOX_ANY, TID_VEC3_STRUCT);
    emit(img, m1, CilOp.STLOC, 0);
    emit(img, m1, CilOp.LDLOC, 0);
    emit(img, m1, CilOp.LDFLD, TID_VEC3_STRUCT, 0);
    emit(img, m1, CilOp.LDLOC, 0);
    emit(img, m1, CilOp.LDFLD, TID_VEC3_STRUCT, 1);
    emit(img, m1, CilOp.ADD);
    emit(img, m1, CilOp.LDLOC, 0);
    emit(img, m1, CilOp.LDFLD, TID_VEC3_STRUCT, 2);
    emit(img, m1, CilOp.ADD);
    emit(img, m1, CilOp.CONV_I8);
    emit(img, m1, CilOp.LDLOC, 5);
    emit(img, m1, CilOp.XOR);
    emit(img, m1, CilOp.STLOC, 5);
    uint brNext2 = emit(img, m1, CilOp.BR, 0);

    /* else unbox.any FixedRect and read x1 + y1 */
    uint rectUnbox = emit(img, m1, CilOp.LDLOC, 6);
    patchBranch(img, m1, notVec3, rectUnbox);
    emit(img, m1, CilOp.UNBOX_ANY, TID_RECT_STRUCT);
    emit(img, m1, CilOp.STLOC, 2);
    emit(img, m1, CilOp.LDLOC, 2);
    emit(img, m1, CilOp.LDFLD, TID_RECT_STRUCT, 2);
    emit(img, m1, CilOp.LDLOC, 2);
    emit(img, m1, CilOp.LDFLD, TID_RECT_STRUCT, 3);
    emit(img, m1, CilOp.MUL);
    emit(img, m1, CilOp.CONV_I8);
    emit(img, m1, CilOp.LDLOC, 5);
    emit(img, m1, CilOp.ADD);
    emit(img, m1, CilOp.STLOC, 5);

    uint next2 = emit(img, m1, CilOp.LDLOC, 4);
    patchBranch(img, m1, brNext2, next2);
    emit(img, m1, CilOp.LDC_I4, 0, 0, 1);
    emit(img, m1, CilOp.ADD);
    emit(img, m1, CilOp.STLOC, 4);
    emit(img, m1, CilOp.BR, s2Loop);

    uint s2End = emit(img, m1, CilOp.LDLOC, 5);
    patchBranch(img, m1, s2Done, s2End);
    emit(img, m1, CilOp.RET);
    endMethod(img, m1);

    /* =========================================================================
     * Suite 2: Generic Value-Type Array Insertion Sort over Pair<i32, i64>
     * Uses Pair<i32, i64>[] array, CONSTRAINED_CALLVIRT IComparable.CompareTo,
     * and bulk-memory struct copies!
     * Args: count, seed
     * Locals:
     *   loc0: Pair[] arr
     *   loc1: i4 i
     *   loc2: i4 j
     *   loc3: Pair keyPair
     *   loc4: Pair curPair
     *   loc5: i8 acc
     * ========================================================================= */
    uint m2 = beginMethod(img, 2, 6, reg.giPair);
    reg.mGenericHeapSuite = m2;

    emit(img, m2, CilOp.LDARG, 0);
    emit(img, m2, CilOp.NEWARR, TID_PAIR_ARRAY);
    emit(img, m2, CilOp.STLOC, 0);

    /* Populate arr[0..count-1] with pseudo-random Pair<i32, i64> structs */
    emit(img, m2, CilOp.LDC_I4, 0, 0, 0);
    emit(img, m2, CilOp.STLOC, 1);
    uint fillLoop = emit(img, m2, CilOp.LDLOC, 1);
    emit(img, m2, CilOp.LDARG, 0);
    uint fillDone = emit(img, m2, CilOp.BGE, 0);

    emit(img, m2, CilOp.LDLOCA, 3);
    emit(img, m2, CilOp.INITOBJ, TID_PAIR_I32_I64, reg.giPair);
    /* key = ((i * 37 + seed * 13) ^ (i * 11)) & 0x3FF */
    emit(img, m2, CilOp.LDLOCA, 3);
    emit(img, m2, CilOp.LDLOC, 1);
    emit(img, m2, CilOp.LDC_I4, 0, 0, 37);
    emit(img, m2, CilOp.MUL);
    emit(img, m2, CilOp.LDARG, 1);
    emit(img, m2, CilOp.ADD);
    emit(img, m2, CilOp.LDC_I4, 0, 0, 0x3FF);
    emit(img, m2, CilOp.AND);
    emit(img, m2, CilOp.CONV_I4);
    emit(img, m2, CilOp.STFLD, TID_PAIR_I32_I64, 0);
    /* val = (long)i * 1009 + 7 */
    emit(img, m2, CilOp.LDLOCA, 3);
    emit(img, m2, CilOp.LDLOC, 1);
    emit(img, m2, CilOp.CONV_I8);
    emit(img, m2, CilOp.LDC_I8, 0, 0, 1009);
    emit(img, m2, CilOp.MUL);
    emit(img, m2, CilOp.LDC_I8, 0, 0, 7);
    emit(img, m2, CilOp.ADD);
    emit(img, m2, CilOp.STFLD, TID_PAIR_I32_I64, 1);

    emit(img, m2, CilOp.LDLOC, 0);
    emit(img, m2, CilOp.LDLOC, 1);
    emit(img, m2, CilOp.LDLOC, 3);
    emit(img, m2, CilOp.STELEM, TID_PAIR_I32_I64);

    emit(img, m2, CilOp.LDLOC, 1);
    emit(img, m2, CilOp.LDC_I4, 0, 0, 1);
    emit(img, m2, CilOp.ADD);
    emit(img, m2, CilOp.STLOC, 1);
    emit(img, m2, CilOp.BR, fillLoop);

    /* Insertion sort using CONSTRAINED_CALLVIRT on generic Pair<i32, i64> */
    uint sortStart = emit(img, m2, CilOp.LDC_I4, 0, 0, 1);
    patchBranch(img, m2, fillDone, sortStart);
    emit(img, m2, CilOp.STLOC, 1);

    uint outerLoop = emit(img, m2, CilOp.LDLOC, 1);
    emit(img, m2, CilOp.LDARG, 0);
    uint outerDone = emit(img, m2, CilOp.BGE, 0);

    /* keyPair = arr[i]; j = i - 1 */
    emit(img, m2, CilOp.LDLOC, 0);
    emit(img, m2, CilOp.LDLOC, 1);
    emit(img, m2, CilOp.LDELEM, TID_PAIR_I32_I64);
    emit(img, m2, CilOp.STLOC, 3);

    emit(img, m2, CilOp.LDLOC, 1);
    emit(img, m2, CilOp.LDC_I4, 0, 0, 1);
    emit(img, m2, CilOp.SUB);
    emit(img, m2, CilOp.STLOC, 2);

    uint innerLoop = emit(img, m2, CilOp.LDLOC, 2);
    emit(img, m2, CilOp.LDC_I4, 0, 0, 0);
    uint innerDone1 = emit(img, m2, CilOp.BLT, 0);

    /* curPair = arr[j] */
    emit(img, m2, CilOp.LDLOC, 0);
    emit(img, m2, CilOp.LDLOC, 2);
    emit(img, m2, CilOp.LDELEM, TID_PAIR_I32_I64);
    emit(img, m2, CilOp.STLOC, 4);

    /* cmp = curPair.CompareTo(keyPair.key, keyPair.val) via constrained.callvirt */
    emit(img, m2, CilOp.LDLOCA, 4);
    emit(img, m2, CilOp.LDLOC, 3);
    emit(img, m2, CilOp.LDFLD, TID_PAIR_I32_I64, 0);
    emit(img, m2, CilOp.CONV_I8);
    emit(img, m2, CilOp.LDLOC, 3);
    emit(img, m2, CilOp.LDFLD, TID_PAIR_I32_I64, 1);
    emit(img, m2, CilOp.CONSTRAINED_CALLVIRT, 0, reg.giPair);
    emit(img, m2, CilOp.LDC_I8, 0, 0, 0);
    uint innerDone2 = emit(img, m2, CilOp.BLE, 0);

    /* arr[j + 1] = curPair; j-- */
    emit(img, m2, CilOp.LDLOC, 0);
    emit(img, m2, CilOp.LDLOC, 2);
    emit(img, m2, CilOp.LDC_I4, 0, 0, 1);
    emit(img, m2, CilOp.ADD);
    emit(img, m2, CilOp.LDLOC, 4);
    emit(img, m2, CilOp.STELEM, TID_PAIR_I32_I64);

    emit(img, m2, CilOp.LDLOC, 2);
    emit(img, m2, CilOp.LDC_I4, 0, 0, 1);
    emit(img, m2, CilOp.SUB);
    emit(img, m2, CilOp.STLOC, 2);
    emit(img, m2, CilOp.BR, innerLoop);

    /* arr[j + 1] = keyPair */
    uint placeKey = emit(img, m2, CilOp.LDLOC, 0);
    patchBranch(img, m2, innerDone1, placeKey);
    patchBranch(img, m2, innerDone2, placeKey);
    emit(img, m2, CilOp.LDLOC, 2);
    emit(img, m2, CilOp.LDC_I4, 0, 0, 1);
    emit(img, m2, CilOp.ADD);
    emit(img, m2, CilOp.LDLOC, 3);
    emit(img, m2, CilOp.STELEM, TID_PAIR_I32_I64);

    emit(img, m2, CilOp.LDLOC, 1);
    emit(img, m2, CilOp.LDC_I4, 0, 0, 1);
    emit(img, m2, CilOp.ADD);
    emit(img, m2, CilOp.STLOC, 1);
    emit(img, m2, CilOp.BR, outerLoop);

    /* Fold sorted Pair[] into weighted checksum */
    uint foldStart = emit(img, m2, CilOp.LDC_I8, 0, 0, 0);
    patchBranch(img, m2, outerDone, foldStart);
    emit(img, m2, CilOp.STLOC, 5);
    emit(img, m2, CilOp.LDC_I4, 0, 0, 0);
    emit(img, m2, CilOp.STLOC, 1);

    uint foldLoop = emit(img, m2, CilOp.LDLOC, 1);
    emit(img, m2, CilOp.LDARG, 0);
    uint foldDone = emit(img, m2, CilOp.BGE, 0);

    emit(img, m2, CilOp.LDLOC, 0);
    emit(img, m2, CilOp.LDLOC, 1);
    emit(img, m2, CilOp.LDELEM, TID_PAIR_I32_I64);
    emit(img, m2, CilOp.STLOC, 4);
    emit(img, m2, CilOp.LDLOC, 4);
    emit(img, m2, CilOp.LDFLD, TID_PAIR_I32_I64, 0);
    emit(img, m2, CilOp.CONV_I8);
    emit(img, m2, CilOp.LDLOC, 1);
    emit(img, m2, CilOp.LDC_I4, 0, 0, 1);
    emit(img, m2, CilOp.ADD);
    emit(img, m2, CilOp.CONV_I8);
    emit(img, m2, CilOp.MUL);
    emit(img, m2, CilOp.LDLOC, 4);
    emit(img, m2, CilOp.LDFLD, TID_PAIR_I32_I64, 1);
    emit(img, m2, CilOp.XOR);
    emit(img, m2, CilOp.LDLOC, 5);
    emit(img, m2, CilOp.ADD);
    emit(img, m2, CilOp.STLOC, 5);

    emit(img, m2, CilOp.LDLOC, 1);
    emit(img, m2, CilOp.LDC_I4, 0, 0, 1);
    emit(img, m2, CilOp.ADD);
    emit(img, m2, CilOp.STLOC, 1);
    emit(img, m2, CilOp.BR, foldLoop);

    uint m2Ret = emit(img, m2, CilOp.LDLOC, 5);
    patchBranch(img, m2, foldDone, m2Ret);
    emit(img, m2, CilOp.RET);
    endMethod(img, m2);

    /* =========================================================================
     * Suite 3: Polymorphic Shape Hierarchy (NEWOBJ, CALLVIRT, CASTCLASS)
     * Args: count, scale
     * Locals: loc0=Shape[], loc1=i, loc2=tmpObj, loc3=acc
     * ========================================================================= */
    uint m3 = beginMethod(img, 2, 4);
    reg.mPolyShapesSuite = m3;

    emit(img, m3, CilOp.LDARG, 0);
    emit(img, m3, CilOp.NEWARR, TID_OBJ_ARRAY);
    emit(img, m3, CilOp.STLOC, 0);
    emit(img, m3, CilOp.LDC_I4, 0, 0, 0);
    emit(img, m3, CilOp.STLOC, 1);
    emit(img, m3, CilOp.LDC_I8, 0, 0, 0);
    emit(img, m3, CilOp.STLOC, 3);

    uint pLoop = emit(img, m3, CilOp.LDLOC, 1);
    emit(img, m3, CilOp.LDARG, 0);
    uint pDone = emit(img, m3, CilOp.BGE, 0);

    /* mod3 = i % 3 */
    emit(img, m3, CilOp.LDLOC, 1);
    emit(img, m3, CilOp.LDC_I8, 0, 0, 3);
    emit(img, m3, CilOp.REM);
    emit(img, m3, CilOp.DUP);
    emit(img, m3, CilOp.LDC_I8, 0, 0, 0);
    uint isCircle = emit(img, m3, CilOp.BEQ, 0);
    emit(img, m3, CilOp.LDC_I8, 0, 0, 1);
    uint isRect = emit(img, m3, CilOp.BEQ, 0);

    /* TriangleShape */
    emit(img, m3, CilOp.NEWOBJ, TID_TRI_SHAPE);
    emit(img, m3, CilOp.STLOC, 2);
    emit(img, m3, CilOp.LDLOC, 2);
    emit(img, m3, CilOp.LDLOC, 1);
    emit(img, m3, CilOp.STFLD, TID_TRI_SHAPE, 0);
    emit(img, m3, CilOp.LDLOC, 2);
    emit(img, m3, CilOp.LDLOC, 1);
    emit(img, m3, CilOp.LDC_I4, 0, 0, 5);
    emit(img, m3, CilOp.ADD);
    emit(img, m3, CilOp.STFLD, TID_TRI_SHAPE, 1);
    emit(img, m3, CilOp.LDLOC, 2);
    emit(img, m3, CilOp.LDLOC, 1);
    emit(img, m3, CilOp.LDC_I4, 0, 0, 9);
    emit(img, m3, CilOp.ADD);
    emit(img, m3, CilOp.STFLD, TID_TRI_SHAPE, 2);
    uint brStore = emit(img, m3, CilOp.BR, 0);

    /* CircleShape */
    uint lblCircle = emit(img, m3, CilOp.POP);
    patchBranch(img, m3, isCircle, lblCircle);
    emit(img, m3, CilOp.NEWOBJ, TID_CIRCLE_SHAPE);
    emit(img, m3, CilOp.STLOC, 2);
    emit(img, m3, CilOp.LDLOC, 2);
    emit(img, m3, CilOp.LDLOC, 1);
    emit(img, m3, CilOp.STFLD, TID_CIRCLE_SHAPE, 0);
    emit(img, m3, CilOp.LDLOC, 2);
    emit(img, m3, CilOp.LDLOC, 1);
    emit(img, m3, CilOp.LDC_I4, 0, 0, 4);
    emit(img, m3, CilOp.ADD);
    emit(img, m3, CilOp.STFLD, TID_CIRCLE_SHAPE, 1);
    uint brStore2 = emit(img, m3, CilOp.BR, 0);

    /* RectShape */
    uint lblRect = emit(img, m3, CilOp.NEWOBJ, TID_RECT_SHAPE);
    patchBranch(img, m3, isRect, lblRect);
    emit(img, m3, CilOp.STLOC, 2);
    emit(img, m3, CilOp.LDLOC, 2);
    emit(img, m3, CilOp.LDLOC, 1);
    emit(img, m3, CilOp.STFLD, TID_RECT_SHAPE, 0);
    emit(img, m3, CilOp.LDLOC, 2);
    emit(img, m3, CilOp.LDLOC, 1);
    emit(img, m3, CilOp.LDC_I4, 0, 0, 6);
    emit(img, m3, CilOp.ADD);
    emit(img, m3, CilOp.STFLD, TID_RECT_SHAPE, 1);
    emit(img, m3, CilOp.LDLOC, 2);
    emit(img, m3, CilOp.LDLOC, 1);
    emit(img, m3, CilOp.LDC_I4, 0, 0, 11);
    emit(img, m3, CilOp.ADD);
    emit(img, m3, CilOp.STFLD, TID_RECT_SHAPE, 2);

    uint lblStore = emit(img, m3, CilOp.LDLOC, 0);
    patchBranch(img, m3, brStore, lblStore);
    patchBranch(img, m3, brStore2, lblStore);
    emit(img, m3, CilOp.LDLOC, 1);
    emit(img, m3, CilOp.LDLOC, 2);
    emit(img, m3, CilOp.CASTCLASS, TID_SHAPE_BASE);
    emit(img, m3, CilOp.STELEM, TID_OBJECT);

    /* Invoke virtual ComputeMetric(shape, scale) via CALLVIRT! */
    emit(img, m3, CilOp.LDLOC, 0);
    emit(img, m3, CilOp.LDLOC, 1);
    emit(img, m3, CilOp.LDELEM, TID_OBJECT);
    emit(img, m3, CilOp.LDARG, 1);
    emit(img, m3, CilOp.CALLVIRT, 0, 2);
    emit(img, m3, CilOp.LDLOC, 3);
    emit(img, m3, CilOp.ADD);
    emit(img, m3, CilOp.STLOC, 3);

    emit(img, m3, CilOp.LDLOC, 1);
    emit(img, m3, CilOp.LDC_I4, 0, 0, 1);
    emit(img, m3, CilOp.ADD);
    emit(img, m3, CilOp.STLOC, 1);
    emit(img, m3, CilOp.BR, pLoop);

    uint pEnd = emit(img, m3, CilOp.LDLOC, 3);
    patchBranch(img, m3, pDone, pEnd);
    emit(img, m3, CilOp.RET);
    endMethod(img, m3);

    /* =========================================================================
     * Suite 4: Nested try / catch / finally Transactional Audit Engine
     * Args: iterations
     * Static[0] = auditTrail, Static[1] = lockDepth
     * Locals: loc0=i, loc1=acc, loc2=excObj, loc3=LedgerEntry
     *
     * For each iteration i:
     *   try { // outer try
     *     try { // inner try
     *       lockDepth++;
     *       if (i % 4 == 1) throw new OverflowException(code=i, payload=i*97);
     *       if (i % 4 == 2) (CircleShape)new RectShape(); // throws InvalidCastException!
     *       acc += i * 31;
     *       leave afterTry;
     *     } finally {
     *       lockDepth--;
     *       auditTrail = auditTrail * 33 + 1;
     *     }
     *   } catch (OverflowException ex) {
     *     acc ^= ex.payload + ex.errorCode;
     *     leave afterTry;
     *   } catch (InvalidCastException ex) {
     *     acc += ex.errorCode * 13 + 77;
     *     leave afterTry;
     *   } finally {
     *     auditTrail = auditTrail * 33 + 2;
     *   }
     * ========================================================================= */
    uint m4 = beginMethod(img, 1, 4);
    reg.mTryFinallySuite = m4;

    /* Reset statics */
    emit(img, m4, CilOp.LDC_I8, 0, 0, 1);
    emit(img, m4, CilOp.STSFLD, 0); /* auditTrail = 1 */
    emit(img, m4, CilOp.LDC_I8, 0, 0, 0);
    emit(img, m4, CilOp.STSFLD, 1); /* lockDepth = 0 */
    emit(img, m4, CilOp.LDC_I4, 0, 0, 0);
    emit(img, m4, CilOp.STLOC, 0);  /* i = 0 */
    emit(img, m4, CilOp.LDC_I8, 0, 0, 0);
    emit(img, m4, CilOp.STLOC, 1);  /* acc = 0 */

    uint tLoop = emit(img, m4, CilOp.LDLOC, 0);
    emit(img, m4, CilOp.LDARG, 0);
    uint tDone = emit(img, m4, CilOp.BGE, 0);

    /* --- Outer & Inner Try Start --- */
    uint innerTryStart = emit(img, m4, CilOp.LDSFLD, 1);
    emit(img, m4, CilOp.LDC_I8, 0, 0, 1);
    emit(img, m4, CilOp.ADD);
    emit(img, m4, CilOp.STSFLD, 1); /* lockDepth++ */

    /* Build a 32-byte LedgerEntry value struct and hash via native vtable */
    emit(img, m4, CilOp.LDLOCA, 3);
    emit(img, m4, CilOp.INITOBJ, TID_LEDGER_ENTRY);
    emit(img, m4, CilOp.LDLOCA, 3);
    emit(img, m4, CilOp.LDLOC, 0);
    emit(img, m4, CilOp.CONV_I8);
    emit(img, m4, CilOp.STFLD, TID_LEDGER_ENTRY, 0);
    emit(img, m4, CilOp.LDLOCA, 3);
    emit(img, m4, CilOp.LDLOC, 1);
    emit(img, m4, CilOp.STFLD, TID_LEDGER_ENTRY, 2);
    emit(img, m4, CilOp.LDLOCA, 3);
    emit(img, m4, CilOp.LDC_I8, 0, 0, 0x55AA);
    emit(img, m4, CilOp.LDLOC, 0);
    emit(img, m4, CilOp.CONV_I8);
    emit(img, m4, CilOp.CALL_NATIVE_VTABLE, 4); /* nativeLedgerChecksum */
    emit(img, m4, CilOp.LDLOC, 1);
    emit(img, m4, CilOp.XOR);
    emit(img, m4, CilOp.STLOC, 1);

    /* Branch on i & 3 */
    emit(img, m4, CilOp.LDLOC, 0);
    emit(img, m4, CilOp.LDC_I4, 0, 0, 3);
    emit(img, m4, CilOp.AND);
    emit(img, m4, CilOp.DUP);
    emit(img, m4, CilOp.LDC_I8, 0, 0, 1);
    uint brThrowOvf = emit(img, m4, CilOp.BEQ, 0);
    emit(img, m4, CilOp.LDC_I8, 0, 0, 2);
    uint brBadCast = emit(img, m4, CilOp.BEQ, 0);

    /* Normal path: acc += i * 31; leave afterTry */
    emit(img, m4, CilOp.LDLOC, 0);
    emit(img, m4, CilOp.LDC_I4, 0, 0, 31);
    emit(img, m4, CilOp.MUL);
    emit(img, m4, CilOp.CONV_I8);
    emit(img, m4, CilOp.LDLOC, 1);
    emit(img, m4, CilOp.ADD);
    emit(img, m4, CilOp.STLOC, 1);
    uint leaveNormal = emit(img, m4, CilOp.LEAVE, 0);

    /* Throw OverflowException */
    uint lblThrowOvf = emit(img, m4, CilOp.POP);
    patchBranch(img, m4, brThrowOvf, lblThrowOvf);
    emit(img, m4, CilOp.NEWOBJ, TID_OVERFLOW_EXC);
    emit(img, m4, CilOp.STLOC, 2);
    emit(img, m4, CilOp.LDLOC, 2);
    emit(img, m4, CilOp.LDLOC, 0);
    emit(img, m4, CilOp.STFLD, TID_OVERFLOW_EXC, 0);
    emit(img, m4, CilOp.LDLOC, 2);
    emit(img, m4, CilOp.LDLOC, 0);
    emit(img, m4, CilOp.CONV_I8);
    emit(img, m4, CilOp.LDC_I8, 0, 0, 97);
    emit(img, m4, CilOp.MUL);
    emit(img, m4, CilOp.STFLD, TID_OVERFLOW_EXC, 1);
    emit(img, m4, CilOp.LDLOC, 2);
    emit(img, m4, CilOp.THROW);

    /* Trigger runtime InvalidCastException via CASTCLASS */
    uint lblBadCast = emit(img, m4, CilOp.NEWOBJ, TID_RECT_SHAPE);
    patchBranch(img, m4, brBadCast, lblBadCast);
    emit(img, m4, CilOp.CASTCLASS, TID_CIRCLE_SHAPE);
    emit(img, m4, CilOp.POP);
    uint leaveCast = emit(img, m4, CilOp.LEAVE, 0);

    /* --- Inner Finally Handler --- */
    uint innerFinStart = emit(img, m4, CilOp.LDSFLD, 1);
    uint innerTryEnd = innerFinStart;
    emit(img, m4, CilOp.LDC_I8, 0, 0, 1);
    emit(img, m4, CilOp.SUB);
    emit(img, m4, CilOp.STSFLD, 1); /* lockDepth-- */
    emit(img, m4, CilOp.LDSFLD, 0);
    emit(img, m4, CilOp.LDC_I8, 0, 0, 33);
    emit(img, m4, CilOp.MUL);
    emit(img, m4, CilOp.LDC_I8, 0, 0, 1);
    emit(img, m4, CilOp.ADD);
    emit(img, m4, CilOp.STSFLD, 0);
    emit(img, m4, CilOp.ENDFINALLY);
    uint innerFinEnd = img.codeLen - img.methods[m4].codeStart;

    /* --- Catch OverflowException Handler --- */
    uint catchOvfStart = emit(img, m4, CilOp.STLOC, 2); /* popped exception object */
    emit(img, m4, CilOp.LDLOC, 2);
    emit(img, m4, CilOp.LDFLD, TID_OVERFLOW_EXC, 1);
    emit(img, m4, CilOp.LDLOC, 2);
    emit(img, m4, CilOp.LDFLD, TID_OVERFLOW_EXC, 0);
    emit(img, m4, CilOp.CONV_I8);
    emit(img, m4, CilOp.ADD);
    emit(img, m4, CilOp.LDLOC, 1);
    emit(img, m4, CilOp.XOR);
    emit(img, m4, CilOp.STLOC, 1);
    uint leaveCatch1 = emit(img, m4, CilOp.LEAVE, 0);
    uint catchOvfEnd = img.codeLen - img.methods[m4].codeStart;

    /* --- Catch InvalidCastException Handler --- */
    uint catchCastStart = emit(img, m4, CilOp.STLOC, 2);
    emit(img, m4, CilOp.LDLOC, 2);
    emit(img, m4, CilOp.LDFLD, TID_INVALID_CAST_EXC, 0);
    emit(img, m4, CilOp.CONV_I8);
    emit(img, m4, CilOp.LDC_I8, 0, 0, 13);
    emit(img, m4, CilOp.MUL);
    emit(img, m4, CilOp.LDC_I8, 0, 0, 77);
    emit(img, m4, CilOp.ADD);
    emit(img, m4, CilOp.LDLOC, 1);
    emit(img, m4, CilOp.ADD);
    emit(img, m4, CilOp.STLOC, 1);
    uint leaveCatch2 = emit(img, m4, CilOp.LEAVE, 0);
    uint catchCastEnd = img.codeLen - img.methods[m4].codeStart;

    /* --- Outer Finally Handler --- */
    uint outerFinStart = emit(img, m4, CilOp.LDSFLD, 0);
    emit(img, m4, CilOp.LDC_I8, 0, 0, 33);
    emit(img, m4, CilOp.MUL);
    emit(img, m4, CilOp.LDC_I8, 0, 0, 2);
    emit(img, m4, CilOp.ADD);
    emit(img, m4, CilOp.STSFLD, 0);
    emit(img, m4, CilOp.ENDFINALLY);
    uint outerFinEnd = img.codeLen - img.methods[m4].codeStart;

    /* After try/catch/finally */
    uint afterTry = emit(img, m4, CilOp.LDLOC, 0);
    patchBranch(img, m4, leaveNormal, afterTry);
    patchBranch(img, m4, leaveCast, afterTry);
    patchBranch(img, m4, leaveCatch1, afterTry);
    patchBranch(img, m4, leaveCatch2, afterTry);

    emit(img, m4, CilOp.LDC_I4, 0, 0, 1);
    emit(img, m4, CilOp.ADD);
    emit(img, m4, CilOp.STLOC, 0);
    emit(img, m4, CilOp.BR, tLoop);

    /* Register exception clauses in exact inner-to-outer order */
    addClause(img, ClauseKind.Finally, innerTryStart, innerTryEnd, innerFinStart, innerFinEnd, 0);
    addClause(img, ClauseKind.Catch,   innerTryStart, innerFinEnd, catchOvfStart, catchOvfEnd, TID_OVERFLOW_EXC);
    addClause(img, ClauseKind.Catch,   innerTryStart, innerFinEnd, catchCastStart, catchCastEnd, TID_INVALID_CAST_EXC);
    addClause(img, ClauseKind.Finally, innerTryStart, catchCastEnd, outerFinStart, outerFinEnd, 0);

    uint tEnd = emit(img, m4, CilOp.LDLOC, 1);
    patchBranch(img, m4, tDone, tEnd);
    emit(img, m4, CilOp.LDSFLD, 0); /* mix auditTrail */
    emit(img, m4, CilOp.XOR);
    emit(img, m4, CilOp.LDSFLD, 1); /* lockDepth must be 0! */
    emit(img, m4, CilOp.ADD);
    emit(img, m4, CilOp.RET);
    endMethod(img, m4);
}
