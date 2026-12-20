import values
import shapes
import ic
import bytecode
import vm
import workloads

var
  gImage: BytecodeImage
  gFuncs: WorkloadFuncs
  gHeap: ObjectHeap
  gFeedback: FeedbackVector
  gVm: IgnitionVM

proc benchmark*(): uint64 {.exportc: "benchmark".} =
  gImage.imageReset()
  gImage.buildAllIgnitionPrograms(gFuncs)

  var hash = 14695981039346656037'u64

  for epoch in 0'i64 ..< 3'i64:
    gHeap.heapReset()
    gFeedback.feedbackReset()
    gVm.vmReset()

    # Suite 1: Monomorphic Particle Physics
    let r1 = gVm.vmInvoke(addr gImage, gHeap, gFeedback, gFuncs.fPhysicsMono, [valSmi(48), valSmi(epoch * 23 + 7)])
    hash = fnvMix(hash, cast[uint64](r1.payload))

    # Suite 2: Polymorphic 4-Shape Scene Graph (SIMD128 4-way PIC!)
    let r2 = gVm.vmInvoke(addr gImage, gHeap, gFeedback, gFuncs.fPolyShapes, [valSmi(64), valSmi(8)])
    hash = fnvMix(hash, cast[uint64](r2.payload))

    # Suite 3: Megamorphic 6-Shape Events, Prototype Inheritance & Delete-to-Dict
    let r3 = gVm.vmInvoke(addr gImage, gHeap, gFeedback, gFuncs.fMegaProtoDict, [valSmi(36)])
    hash = fnvMix(hash, cast[uint64](r3.payload))

    # Suite 4: Recursive Ignition AST Expression Evaluator
    let r4 = gVm.vmInvoke(addr gImage, gHeap, gFeedback, gFuncs.fAstSuite, [valSmi(epoch * 5 + 3)])
    hash = fnvMix(hash, cast[uint64](r4.payload))

    # Mix IC, hidden-class, and VM telemetry into verification checksum
    hash = fnvMix(hash, gFeedback.monoHits)
    hash = fnvMix(hash, gFeedback.polyHits)
    hash = fnvMix(hash, gFeedback.megaHits)
    hash = fnvMix(hash, gFeedback.icMisses)
    hash = fnvMix(hash, gHeap.mapTransitions)
    hash = fnvMix(hash, gHeap.dictTransitions)
    hash = fnvMix(hash, gHeap.protoWalks)
    hash = fnvMix(hash, gVm.insnExecuted)
    hash = fnvMix(hash, gVm.callsExecuted)

  return hash
