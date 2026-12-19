///|
pub fn build_llvm_ir_corpus() -> Array[String] {
  let m1 =
    #|source_filename = "list_sum.c"
    #|target datalayout = "e-m:e-p:64:64-i64:64-n32:64-S128"
    #|target triple = "wasm64-unknown-unknown"
    #|
    #|%struct.ListNode = type { i64, ptr, [4 x i32] }
    #|@g_weights = internal constant [4 x i64] [i64 3, i64 5, i64 7, i64 11], align 16
    #|
    #|define dso_local i64 @sum_weighted_list(ptr noundef readonly %head, i64 noundef %limit) #0 {
    #|entry:
    #|  %cmp0 = icmp eq ptr %head, null
    #|  br i1 %cmp0, label %exit, label %loop.header
    #|
    #|loop.header:
    #|  %cur = phi ptr [ %head, %entry ], [ %next, %loop.latch ]
    #|  %acc = phi i64 [ 0, %entry ], [ %acc.next, %loop.latch ]
    #|  %idx = phi i64 [ 0, %entry ], [ %idx.next, %loop.latch ]
    #|  %val.ptr = getelementptr inbounds %struct.ListNode, ptr %cur, i64 0, i32 0
    #|  %val = load i64, ptr %val.ptr, align 8
    #|  %slot.idx = and i64 %idx, 3
    #|  %w.ptr = getelementptr inbounds [4 x i64], ptr @g_weights, i64 0, i64 %slot.idx
    #|  %w = load i64, ptr %w.ptr, align 8
    #|  %prod = mul nsw i64 %val, %w
    #|  %acc.next = add nsw i64 %acc, %prod
    #|  %tag.ptr = getelementptr inbounds %struct.ListNode, ptr %cur, i64 0, i32 2, i64 %slot.idx
    #|  %tag = load i32, ptr %tag.ptr, align 4
    #|  %tag64 = sext i32 %tag to i64
    #|  %bonus = select i1 true, i64 %tag64, i64 0
    #|  %acc.adj = add i64 %acc.next, %bonus
    #|  %next.ptr = getelementptr inbounds %struct.ListNode, ptr %cur, i64 0, i32 1
    #|  %next = load ptr, ptr %next.ptr, align 8
    #|  %idx.next = add nuw nsw i64 %idx, 1
    #|  %more.ptr = icmp ne ptr %next, null
    #|  %under.lim = icmp ult i64 %idx.next, %limit
    #|  %keep.going = and i1 %more.ptr, %under.lim
    #|  br i1 %keep.going, label %loop.latch, label %exit.loop
    #|
    #|loop.latch:
    #|  br label %loop.header
    #|
    #|exit.loop:
    #|  br label %exit
    #|
    #|exit:
    #|  %res = phi i64 [ 0, %entry ], [ %acc.adj, %exit.loop ]
    #|  ret i64 %res
    #|}
    #|
    #|attributes #0 = { nounwind readonly willreturn }
  let m2 =
    #|source_filename = "vec_dot.c"
    #|target triple = "wasm32-unknown-unknown"
    #|
    #|%struct.Matrix = type { i32, i32, ptr }
    #|
    #|declare void @llvm.memset.p0.i64(ptr nocapture writeonly, i8, i64, i1 immarg)
    #|
    #|define <4 x float> @fma_vec4(<4 x float> %a, <4 x float> %b, <4 x float> %c) {
    #|entry:
    #|  %mul = fmul fast <4 x float> %a, %b
    #|  %sum = fadd fast <4 x float> %mul, %c
    #|  %shuf = shufflevector <4 x float> %sum, <4 x float> zeroinitializer, <4 x i32> <i32 3, i32 2, i32 1, i32 0>
    #|  %e0 = extractelement <4 x float> %shuf, i32 0
    #|  %cmp = fcmp ogt float %e0, 0.0
    #|  %clamped = select i1 %cmp, <4 x float> %shuf, <4 x float> %sum
    #|  ret <4 x float> %clamped
    #|}
    #|
    #|define i32 @dispatch_state(i32 %state, ptr %ctx, i32 %n) {
    #|entry:
    #|  %buf = alloca [16 x i32], align 16
    #|  call void @llvm.memset.p0.i64(ptr %buf, i8 0, i64 64, i1 false)
    #|  switch i32 %state, label %default.bb [
    #|    i32 0, label %case.init
    #|    i32 1, label %case.run
    #|    i32 2, label %case.flush
    #|  ]
    #|
    #|case.init:
    #|  %p0 = getelementptr inbounds [16 x i32], ptr %buf, i64 0, i64 0
    #|  store i32 42, ptr %p0, align 4
    #|  br label %join
    #|
    #|case.run:
    #|  %idx64 = zext i32 %n to i64
    #|  %p1 = getelementptr inbounds i32, ptr %ctx, i64 %idx64
    #|  %v1 = load i32, ptr %p1, align 4
    #|  %v2 = shl i32 %v1, 2
    #|  br label %join
    #|
    #|case.flush:
    #|  %v3 = tail call i32 @dispatch_state(i32 0, ptr %ctx, i32 0)
    #|  br label %join
    #|
    #|default.bb:
    #|  br label %join
    #|
    #|join:
    #|  %out = phi i32 [ 42, %case.init ], [ %v2, %case.run ], [ %v3, %case.flush ], [ -1, %default.bb ]
    #|  ret i32 %out
    #|}
  let m3 =
    #|source_filename = "phi_diamond.ll"
    #|target triple = "x86_64-unknown-linux-gnu"
    #|
    #|%pair = type { i32, double }
    #|
    #|define %pair @compute_pair(i32 %x, i1 %flag) {
    #|entry:
    #|  br i1 %flag, label %then.bb, label %else.bb
    #|
    #|then.bb:
    #|  %a1 = add nsw i32 %x, 17
    #|  %f1 = sitofp i32 %a1 to double
    #|  br label %merge.bb
    #|
    #|else.bb:
    #|  %a2 = sub nsw i32 %x, 9
    #|  %f2 = sitofp i32 %a2 to double
    #|  br label %merge.bb
    #|
    #|merge.bb:
    #|  %iv = phi i32 [ %a1, %then.bb ], [ %a2, %else.bb ]
    #|  %fv = phi double [ %f1, %then.bb ], [ %f2, %else.bb ]
    #|  %agg0 = insertvalue %pair undef, i32 %iv, 0
    #|  %agg1 = insertvalue %pair %agg0, double %fv, 1
    #|  %chk = extractvalue %pair %agg1, 0
    #|  %ok = icmp sge i32 %chk, 0
    #|  br i1 %ok, label %done.bb, label %neg.bb
    #|
    #|neg.bb:
    #|  %negated = sub i32 0, %chk
    #|  %agg2 = insertvalue %pair %agg1, i32 %negated, 0
    #|  br label %done.bb
    #|
    #|done.bb:
    #|  %final = phi %pair [ %agg1, %merge.bb ], [ %agg2, %neg.bb ]
    #|  ret %pair %final
    #|}
  [m1, m2, m3]
}
