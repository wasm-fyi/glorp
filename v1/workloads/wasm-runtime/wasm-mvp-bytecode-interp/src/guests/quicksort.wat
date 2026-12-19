(module
  (type $cmp_ty (func (param i32 i32) (result i32)))
  (memory (export "mem") 1 4)
  (table 4 funcref)
  (elem (i32.const 0) $cmp_asc $cmp_desc $cmp_abs_asc $cmp_u32_asc)

  (global $comparisons (mut i32) (i32.const 0))
  (global $swaps (mut i32) (i32.const 0))

  ;; Comparator 0: signed ascending
  (func $cmp_asc (type $cmp_ty) (param $a i32) (param $b i32) (result i32)
    (global.set $comparisons (i32.add (global.get $comparisons) (i32.const 1)))
    (if (i32.lt_s (local.get $a) (local.get $b)) (then (return (i32.const -1))))
    (if (i32.gt_s (local.get $a) (local.get $b)) (then (return (i32.const 1))))
    (i32.const 0)
  )

  ;; Comparator 1: signed descending
  (func $cmp_desc (type $cmp_ty) (param $a i32) (param $b i32) (result i32)
    (global.set $comparisons (i32.add (global.get $comparisons) (i32.const 1)))
    (if (i32.gt_s (local.get $a) (local.get $b)) (then (return (i32.const -1))))
    (if (i32.lt_s (local.get $a) (local.get $b)) (then (return (i32.const 1))))
    (i32.const 0)
  )

  ;; Comparator 2: ascending by unsigned magnitude (abs), tie-break signed
  (func $cmp_abs_asc (type $cmp_ty) (param $a i32) (param $b i32) (result i32)
    (local $ua i32)
    (local $ub i32)
    (global.set $comparisons (i32.add (global.get $comparisons) (i32.const 1)))
    (local.set $ua (select (i32.sub (i32.const 0) (local.get $a)) (local.get $a) (i32.lt_s (local.get $a) (i32.const 0))))
    (local.set $ub (select (i32.sub (i32.const 0) (local.get $b)) (local.get $b) (i32.lt_s (local.get $b) (i32.const 0))))
    (if (i32.lt_u (local.get $ua) (local.get $ub)) (then (return (i32.const -1))))
    (if (i32.gt_u (local.get $ua) (local.get $ub)) (then (return (i32.const 1))))
    (if (i32.lt_s (local.get $a) (local.get $b)) (then (return (i32.const -1))))
    (if (i32.gt_s (local.get $a) (local.get $b)) (then (return (i32.const 1))))
    (i32.const 0)
  )

  ;; Comparator 3: unsigned 32-bit ascending
  (func $cmp_u32_asc (type $cmp_ty) (param $a i32) (param $b i32) (result i32)
    (global.set $comparisons (i32.add (global.get $comparisons) (i32.const 1)))
    (if (i32.lt_u (local.get $a) (local.get $b)) (then (return (i32.const -1))))
    (if (i32.gt_u (local.get $a) (local.get $b)) (then (return (i32.const 1))))
    (i32.const 0)
  )

  (func $swap (param $base i32) (param $i i32) (param $j i32)
    (local $pi i32)
    (local $pj i32)
    (local $tmp i32)
    (local.set $pi (i32.add (local.get $base) (i32.shl (local.get $i) (i32.const 2))))
    (local.set $pj (i32.add (local.get $base) (i32.shl (local.get $j) (i32.const 2))))
    (local.set $tmp (i32.load (local.get $pi)))
    (i32.store (local.get $pi) (i32.load (local.get $pj)))
    (i32.store (local.get $pj) (local.get $tmp))
    (global.set $swaps (i32.add (global.get $swaps) (i32.const 1)))
  )

  ;; Fill array with deterministic xorshift32 signed values
  (func (export "fill_prng") (param $base i32) (param $count i32) (param $seed i32) (result i32)
    (local $i i32)
    (local $x i32)
    (local.set $x (local.get $seed))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $count)))
        (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 13))))
        (local.set $x (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 17))))
        (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 5))))
        (i32.store (i32.add (local.get $base) (i32.shl (local.get $i) (i32.const 2))) (local.get $x))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $x)
  )

  ;; Fill adversarial array: pipe-organ + repeated keys
  (func (export "fill_adversarial") (param $base i32) (param $count i32) (result i32)
    (local $i i32)
    (local $half i32)
    (local $v i32)
    (local.set $half (i32.shr_s (local.get $count) (i32.const 1)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $count)))
        (if (i32.lt_s (local.get $i) (local.get $half))
          (then (local.set $v (i32.and (local.get $i) (i32.const 31))))
          (else (local.set $v (i32.sub (i32.const 0) (i32.and (i32.sub (local.get $count) (local.get $i)) (i32.const 31)))))
        )
        (i32.store (i32.add (local.get $base) (i32.shl (local.get $i) (i32.const 2))) (local.get $v))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $count)
  )

  ;; Insertion sort for small slices [lo..hi] inclusive
  (func $insertion_sort (param $base i32) (param $lo i32) (param $hi i32) (param $cmp i32)
    (local $i i32)
    (local $j i32)
    (local $key i32)
    (local $cur i32)
    (local.set $i (i32.add (local.get $lo) (i32.const 1)))
    (block $outer_done
      (loop $outer
        (br_if $outer_done (i32.gt_s (local.get $i) (local.get $hi)))
        (local.set $key (i32.load (i32.add (local.get $base) (i32.shl (local.get $i) (i32.const 2)))))
        (local.set $j (i32.sub (local.get $i) (i32.const 1)))
        (block $inner_done
          (loop $inner
            (br_if $inner_done (i32.lt_s (local.get $j) (local.get $lo)))
            (local.set $cur (i32.load (i32.add (local.get $base) (i32.shl (local.get $j) (i32.const 2)))))
            (br_if $inner_done (i32.le_s (call_indirect (type $cmp_ty) (local.get $cur) (local.get $key) (local.get $cmp)) (i32.const 0)))
            (i32.store (i32.add (local.get $base) (i32.shl (i32.add (local.get $j) (i32.const 1)) (i32.const 2))) (local.get $cur))
            (global.set $swaps (i32.add (global.get $swaps) (i32.const 1)))
            (local.set $j (i32.sub (local.get $j) (i32.const 1)))
            (br $inner)
          )
        )
        (i32.store (i32.add (local.get $base) (i32.shl (i32.add (local.get $j) (i32.const 1)) (i32.const 2))) (local.get $key))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $outer)
      )
    )
  )

  ;; Recursive Quicksort with median-of-three pivot, Hoare partition, and insertion-sort cutoff
  (func $quicksort (export "quicksort") (param $base i32) (param $lo i32) (param $hi i32) (param $cmp i32)
    (local $mid i32)
    (local $pivot i32)
    (local $i i32)
    (local $j i32)
    (local $va i32)
    (local $vb i32)

    (block $done
      (loop $tail
        (if (i32.le_s (i32.sub (local.get $hi) (local.get $lo)) (i32.const 12))
          (then
            (if (i32.lt_s (local.get $lo) (local.get $hi))
              (then (call $insertion_sort (local.get $base) (local.get $lo) (local.get $hi) (local.get $cmp)))
            )
            (br $done)
          )
        )

        ;; Median-of-three ordering of (lo, mid, hi)
        (local.set $mid (i32.add (local.get $lo) (i32.shr_s (i32.sub (local.get $hi) (local.get $lo)) (i32.const 1))))
        (local.set $va (i32.load (i32.add (local.get $base) (i32.shl (local.get $lo) (i32.const 2)))))
        (local.set $vb (i32.load (i32.add (local.get $base) (i32.shl (local.get $mid) (i32.const 2)))))
        (if (i32.gt_s (call_indirect (type $cmp_ty) (local.get $va) (local.get $vb) (local.get $cmp)) (i32.const 0))
          (then (call $swap (local.get $base) (local.get $lo) (local.get $mid)))
        )
        (local.set $va (i32.load (i32.add (local.get $base) (i32.shl (local.get $lo) (i32.const 2)))))
        (local.set $vb (i32.load (i32.add (local.get $base) (i32.shl (local.get $hi) (i32.const 2)))))
        (if (i32.gt_s (call_indirect (type $cmp_ty) (local.get $va) (local.get $vb) (local.get $cmp)) (i32.const 0))
          (then (call $swap (local.get $base) (local.get $lo) (local.get $hi)))
        )
        (local.set $va (i32.load (i32.add (local.get $base) (i32.shl (local.get $mid) (i32.const 2)))))
        (local.set $vb (i32.load (i32.add (local.get $base) (i32.shl (local.get $hi) (i32.const 2)))))
        (if (i32.gt_s (call_indirect (type $cmp_ty) (local.get $va) (local.get $vb) (local.get $cmp)) (i32.const 0))
          (then (call $swap (local.get $base) (local.get $mid) (local.get $hi)))
        )

        (local.set $pivot (i32.load (i32.add (local.get $base) (i32.shl (local.get $mid) (i32.const 2)))))

        ;; Hoare partition
        (local.set $i (i32.sub (local.get $lo) (i32.const 1)))
        (local.set $j (i32.add (local.get $hi) (i32.const 1)))
        (block $part_done
          (loop $part
            (loop $inc_i
              (local.set $i (i32.add (local.get $i) (i32.const 1)))
              (local.set $va (i32.load (i32.add (local.get $base) (i32.shl (local.get $i) (i32.const 2)))))
              (br_if $inc_i (i32.lt_s (call_indirect (type $cmp_ty) (local.get $va) (local.get $pivot) (local.get $cmp)) (i32.const 0)))
            )
            (loop $dec_j
              (local.set $j (i32.sub (local.get $j) (i32.const 1)))
              (local.set $vb (i32.load (i32.add (local.get $base) (i32.shl (local.get $j) (i32.const 2)))))
              (br_if $dec_j (i32.gt_s (call_indirect (type $cmp_ty) (local.get $vb) (local.get $pivot) (local.get $cmp)) (i32.const 0)))
            )
            (br_if $part_done (i32.ge_s (local.get $i) (local.get $j)))
            (call $swap (local.get $base) (local.get $i) (local.get $j))
            (br $part)
          )
        )

        ;; Recurse on smaller half, iterate on larger half
        (if (i32.lt_s (i32.sub (local.get $j) (local.get $lo)) (i32.sub (local.get $hi) (local.get $j)))
          (then
            (call $quicksort (local.get $base) (local.get $lo) (local.get $j) (local.get $cmp))
            (local.set $lo (i32.add (local.get $j) (i32.const 1)))
          )
          (else
            (call $quicksort (local.get $base) (i32.add (local.get $j) (i32.const 1)) (local.get $hi) (local.get $cmp))
            (local.set $hi (local.get $j))
          )
        )
        (br $tail)
      )
    )
  )

  ;; Verify non-decreasing order under cmp and return FNV-1a 64-bit hash (0 if unsorted)
  (func (export "verify_and_hash") (param $base i32) (param $count i32) (param $cmp i32) (result i64)
    (local $i i32)
    (local $prev i32)
    (local $cur i32)
    (local $h i64)
    (local.set $h (i64.const -3750763034362895579)) ;; 14695981039346656037
    (if (i32.le_s (local.get $count) (i32.const 0)) (then (return (local.get $h))))
    (local.set $prev (i32.load (local.get $base)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (local.get $prev))) (i64.const 1099511628211)))
    (local.set $i (i32.const 1))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $count)))
        (local.set $cur (i32.load (i32.add (local.get $base) (i32.shl (local.get $i) (i32.const 2)))))
        (if (i32.gt_s (call_indirect (type $cmp_ty) (local.get $prev) (local.get $cur) (local.get $cmp)) (i32.const 0))
          (then (return (i64.const 0)))
        )
        (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (local.get $cur))) (i64.const 1099511628211)))
        (local.set $prev (local.get $cur))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )

  ;; Binary search under comparator cmp_idx
  (func (export "binary_search") (param $base i32) (param $count i32) (param $target i32) (param $cmp i32) (result i32)
    (local $lo i32)
    (local $hi i32)
    (local $mid i32)
    (local $c i32)
    (local.set $lo (i32.const 0))
    (local.set $hi (i32.sub (local.get $count) (i32.const 1)))
    (block $done
      (loop $lp
        (br_if $done (i32.gt_s (local.get $lo) (local.get $hi)))
        (local.set $mid (i32.add (local.get $lo) (i32.shr_s (i32.sub (local.get $hi) (local.get $lo)) (i32.const 1))))
        (local.set $c
          (call_indirect (type $cmp_ty)
            (i32.load (i32.add (local.get $base) (i32.shl (local.get $mid) (i32.const 2))))
            (local.get $target)
            (local.get $cmp)
          )
        )
        (if (i32.eqz (local.get $c)) (then (return (local.get $mid))))
        (if (i32.lt_s (local.get $c) (i32.const 0))
          (then (local.set $lo (i32.add (local.get $mid) (i32.const 1))))
          (else (local.set $hi (i32.sub (local.get $mid) (i32.const 1))))
        )
        (br $lp)
      )
    )
    (i32.const -1)
  )

  (func (export "get_stats") (result i64)
    (i64.or
      (i64.shl (i64.extend_i32_u (global.get $comparisons)) (i64.const 32))
      (i64.extend_i32_u (global.get $swaps))
    )
  )
)
