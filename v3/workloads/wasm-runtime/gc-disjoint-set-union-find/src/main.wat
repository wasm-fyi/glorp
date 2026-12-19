(module
  ;; ==========================================================================
  ;; gc-disjoint-set-union-find (Wasm 3.0)
  ;;
  ;; Kruskal Minimum & Maximum Spanning Forest + Dynamic Connectivity engine
  ;; using self-referential cyclic WasmGC `$node` structs, Tarjan-van Leeuwen
  ;; path-halving compression via `ref.eq` and `struct.set`, and typed function
  ;; references (`call_ref`) for pluggable union policies and edge comparators.
  ;; Zero linear memory — 100% WasmGC heap.
  ;; ==========================================================================

  (rec
    ;; Cyclic Disjoint-Set Union node: root invariant is ref.eq(n, n.parent)
    (type $node (struct
      (field $id     i32)
      (field $parent (mut (ref null $node)))
      (field $rank   (mut i32))
      (field $size   (mut i32))
      (field $xor_w  (mut i32))
    ))

    ;; Weighted undirected graph edge
    (type $edge (struct
      (field $u i32)
      (field $v i32)
      (field $w i32)
    ))

    ;; GC arrays of node / edge references
    (type $node_arr (array (mut (ref null $node))))
    (type $edge_arr (array (mut (ref null $edge))))

    ;; Typed function references for union strategy and edge ordering
    (type $union_fn (func (param (ref $node)) (param (ref $node)) (param i32) (result i32)))
    (type $cmp_fn   (func (param (ref $edge)) (param (ref $edge)) (result i32)))
  )

  ;; Declare functions referenced by ref.func
  (elem declare func $union_by_rank $union_by_size $cmp_edge_asc $cmp_edge_desc)

  ;; ==========================================================================
  ;; 64-bit FNV-1a Fold Helper
  ;; ==========================================================================
  (func $fnv64 (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 0x100000001b3))
  )

  ;; ==========================================================================
  ;; Cyclic Node Allocation & Path-Halving Find
  ;; ==========================================================================
  (func $make_nodes (param $n i32) (result (ref $node_arr))
    (local $arr (ref $node_arr))
    (local $nd  (ref $node))
    (local $i i32)
    (local.set $arr (array.new_default $node_arr (local.get $n)))
    (local.set $i (i32.const 0))
    (loop $init
      ;; Allocate node and close self-referential cycle: nd.parent = nd
      (local.set $nd
        (struct.new $node
          (local.get $i)
          (ref.null $node)
          (i32.const 0)
          (i32.const 1)
          (i32.mul (i32.add (local.get $i) (i32.const 1)) (i32.const 0x9e3779b9))))
      (struct.set $node $parent (local.get $nd) (local.get $nd))
      (array.set $node_arr (local.get $arr) (local.get $i) (local.get $nd))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $init (i32.lt_u (local.get $i) (local.get $n)))
    )
    (local.get $arr)
  )

  ;; Path-halving find:
  ;;   while !ref.eq(x, x.parent):
  ;;     p  = x.parent
  ;;     gp = p.parent
  ;;     x.parent = gp
  ;;     x = gp
  (func $find (param $x (ref $node)) (result (ref $node))
    (local $p  (ref $node))
    (local $gp (ref $node))
    (block $done
      (loop $halve
        (local.set $p (ref.as_non_null (struct.get $node $parent (local.get $x))))
        (br_if $done (ref.eq (local.get $x) (local.get $p)))
        (local.set $gp (ref.as_non_null (struct.get $node $parent (local.get $p))))
        (struct.set $node $parent (local.get $x) (local.get $gp))
        (local.set $x (local.get $gp))
        (br $halve)
      )
    )
    (local.get $x)
  )

  ;; ==========================================================================
  ;; Typed Union Strategies (dispatched via call_ref $union_fn)
  ;; ==========================================================================
  (func $union_by_rank (type $union_fn)
    (param $a (ref $node)) (param $b (ref $node)) (param $w i32) (result i32)
    (local $ra (ref $node))
    (local $rb (ref $node))
    (local $rka i32)
    (local $rkb i32)
    (local $tmp (ref $node))

    (local.set $ra (call $find (local.get $a)))
    (local.set $rb (call $find (local.get $b)))
    (if (ref.eq (local.get $ra) (local.get $rb))
      (then (return (i32.const 0))))

    (local.set $rka (struct.get $node $rank (local.get $ra)))
    (local.set $rkb (struct.get $node $rank (local.get $rb)))

    ;; Ensure ra has >= rank of rb
    (if (i32.lt_s (local.get $rka) (local.get $rkb))
      (then
        (local.set $tmp (local.get $ra))
        (local.set $ra (local.get $rb))
        (local.set $rb (local.get $tmp))))

    ;; Attach rb under ra
    (struct.set $node $parent (local.get $rb) (local.get $ra))
    (struct.set $node $size (local.get $ra)
      (i32.add
        (struct.get $node $size (local.get $ra))
        (struct.get $node $size (local.get $rb))))
    (struct.set $node $xor_w (local.get $ra)
      (i32.xor
        (i32.xor (struct.get $node $xor_w (local.get $ra)) (struct.get $node $xor_w (local.get $rb)))
        (local.get $w)))

    (if (i32.eq (local.get $rka) (local.get $rkb))
      (then
        (struct.set $node $rank (local.get $ra)
          (i32.add (struct.get $node $rank (local.get $ra)) (i32.const 1)))))

    (i32.const 1)
  )

  (func $union_by_size (type $union_fn)
    (param $a (ref $node)) (param $b (ref $node)) (param $w i32) (result i32)
    (local $ra (ref $node))
    (local $rb (ref $node))
    (local $sa i32)
    (local $sb i32)
    (local $tmp (ref $node))

    (local.set $ra (call $find (local.get $a)))
    (local.set $rb (call $find (local.get $b)))
    (if (ref.eq (local.get $ra) (local.get $rb))
      (then (return (i32.const 0))))

    (local.set $sa (struct.get $node $size (local.get $ra)))
    (local.set $sb (struct.get $node $size (local.get $rb)))

    (if (i32.lt_s (local.get $sa) (local.get $sb))
      (then
        (local.set $tmp (local.get $ra))
        (local.set $ra (local.get $rb))
        (local.set $rb (local.get $tmp))))

    (struct.set $node $parent (local.get $rb) (local.get $ra))
    (struct.set $node $size (local.get $ra) (i32.add (local.get $sa) (local.get $sb)))
    (struct.set $node $xor_w (local.get $ra)
      (i32.xor
        (i32.add (struct.get $node $xor_w (local.get $ra)) (struct.get $node $xor_w (local.get $rb)))
        (local.get $w)))

    (i32.const 1)
  )

  ;; ==========================================================================
  ;; Edge Comparators & In-Place GC Array Heapsort (via call_ref $cmp_fn)
  ;; Returns 1 if a > b in desired sort order (max-heap property)
  ;; ==========================================================================
  (func $cmp_edge_asc (type $cmp_fn) (param $a (ref $edge)) (param $b (ref $edge)) (result i32)
    (local $wa i32) (local $wb i32)
    (local.set $wa (struct.get $edge $w (local.get $a)))
    (local.set $wb (struct.get $edge $w (local.get $b)))
    (if (result i32) (i32.ne (local.get $wa) (local.get $wb))
      (then (i32.gt_s (local.get $wa) (local.get $wb)))
      (else (i32.gt_s (struct.get $edge $u (local.get $a)) (struct.get $edge $u (local.get $b)))))
  )

  (func $cmp_edge_desc (type $cmp_fn) (param $a (ref $edge)) (param $b (ref $edge)) (result i32)
    (local $wa i32) (local $wb i32)
    (local.set $wa (struct.get $edge $w (local.get $a)))
    (local.set $wb (struct.get $edge $w (local.get $b)))
    (if (result i32) (i32.ne (local.get $wa) (local.get $wb))
      (then (i32.lt_s (local.get $wa) (local.get $wb)))
      (else (i32.lt_s (struct.get $edge $u (local.get $a)) (struct.get $edge $u (local.get $b)))))
  )

  (func $sift_down
    (param $arr (ref $edge_arr))
    (param $start i32)
    (param $end i32)
    (param $cmp (ref $cmp_fn))
    (local $root i32)
    (local $child i32)
    (local $swap i32)
    (local $e_swap (ref $edge))
    (local $e_child (ref $edge))
    (local $e_root (ref $edge))

    (local.set $root (local.get $start))
    (block $done
      (loop $loop
        (local.set $child (i32.add (i32.shl (local.get $root) (i32.const 1)) (i32.const 1)))
        (br_if $done (i32.gt_s (local.get $child) (local.get $end)))
        (local.set $swap (local.get $root))

        (local.set $e_swap (ref.as_non_null (array.get $edge_arr (local.get $arr) (local.get $swap))))
        (local.set $e_child (ref.as_non_null (array.get $edge_arr (local.get $arr) (local.get $child))))
        (if (call_ref $cmp_fn (local.get $e_child) (local.get $e_swap) (local.get $cmp))
          (then
            (local.set $swap (local.get $child))
            (local.set $e_swap (local.get $e_child))))

        (if (i32.le_s (i32.add (local.get $child) (i32.const 1)) (local.get $end))
          (then
            (local.set $e_child
              (ref.as_non_null (array.get $edge_arr (local.get $arr) (i32.add (local.get $child) (i32.const 1)))))
            (if (call_ref $cmp_fn (local.get $e_child) (local.get $e_swap) (local.get $cmp))
              (then
                (local.set $swap (i32.add (local.get $child) (i32.const 1)))))))

        (br_if $done (i32.eq (local.get $swap) (local.get $root)))

        (local.set $e_root (ref.as_non_null (array.get $edge_arr (local.get $arr) (local.get $root))))
        (array.set $edge_arr (local.get $arr) (local.get $root)
          (array.get $edge_arr (local.get $arr) (local.get $swap)))
        (array.set $edge_arr (local.get $arr) (local.get $swap) (local.get $e_root))
        (local.set $root (local.get $swap))
        (br $loop)
      )
    )
  )

  (func $heapsort_edges (param $arr (ref $edge_arr)) (param $cmp (ref $cmp_fn))
    (local $n i32)
    (local $start i32)
    (local $end i32)
    (local $tmp (ref null $edge))

    (local.set $n (array.len (local.get $arr)))
    (if (i32.lt_u (local.get $n) (i32.const 2)) (then (return)))

    ;; Heapify
    (local.set $start (i32.shr_s (i32.sub (local.get $n) (i32.const 2)) (i32.const 1)))
    (loop $heapify
      (call $sift_down (local.get $arr) (local.get $start) (i32.sub (local.get $n) (i32.const 1)) (local.get $cmp))
      (local.set $start (i32.sub (local.get $start) (i32.const 1)))
      (br_if $heapify (i32.ge_s (local.get $start) (i32.const 0)))
    )

    ;; Extract max repeatedly
    (local.set $end (i32.sub (local.get $n) (i32.const 1)))
    (loop $extract
      (local.set $tmp (array.get $edge_arr (local.get $arr) (local.get $end)))
      (array.set $edge_arr (local.get $arr) (local.get $end)
        (array.get $edge_arr (local.get $arr) (i32.const 0)))
      (array.set $edge_arr (local.get $arr) (i32.const 0) (local.get $tmp))
      (local.set $end (i32.sub (local.get $end) (i32.const 1)))
      (call $sift_down (local.get $arr) (i32.const 0) (local.get $end) (local.get $cmp))
      (br_if $extract (i32.gt_s (local.get $end) (i32.const 0)))
    )
  )

  ;; ==========================================================================
  ;; Deterministic Clustered Weighted Graph Generator
  ;; N = 2048 vertices, M = 8192 edges (local cluster + cross-cluster bridges)
  ;; ==========================================================================
  (func $generate_graph (param $n i32) (param $m i32) (param $seed i32) (result (ref $edge_arr))
    (local $edges (ref $edge_arr))
    (local $i i32)
    (local $rng i32)
    (local $u i32)
    (local $v i32)
    (local $w i32)
    (local $cluster i32)

    (local.set $edges (array.new_default $edge_arr (local.get $m)))
    (local.set $rng (local.get $seed))
    (local.set $i (i32.const 0))

    (loop $gen
      (local.set $rng (i32.add (i32.mul (local.get $rng) (i32.const 1664525)) (i32.const 1013904223)))
      (if (i32.lt_u (local.get $i) (i32.const 4096))
        (then
          ;; Intra-cluster edges (32 clusters of 64 nodes) -> deep union trees
          (local.set $cluster (i32.and (i32.shr_u (local.get $rng) (i32.const 20)) (i32.const 31)))
          (local.set $u
            (i32.or (i32.shl (local.get $cluster) (i32.const 6))
              (i32.and (i32.shr_u (local.get $rng) (i32.const 8)) (i32.const 63))))
          (local.set $rng (i32.add (i32.mul (local.get $rng) (i32.const 1664525)) (i32.const 1013904223)))
          (local.set $v
            (i32.or (i32.shl (local.get $cluster) (i32.const 6))
              (i32.and (i32.shr_u (local.get $rng) (i32.const 8)) (i32.const 63))))
          (local.set $w (i32.add (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 1023)) (i32.const 1)))
        )
        (else
          ;; Cross-cluster & long-range bridge edges
          (local.set $u (i32.and (i32.shr_u (local.get $rng) (i32.const 10)) (i32.sub (local.get $n) (i32.const 1))))
          (local.set $rng (i32.add (i32.mul (local.get $rng) (i32.const 1664525)) (i32.const 1013904223)))
          (local.set $v (i32.and (i32.shr_u (local.get $rng) (i32.const 10)) (i32.sub (local.get $n) (i32.const 1))))
          (local.set $w (i32.add (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 4095)) (i32.const 128)))
        )
      )
      (array.set $edge_arr (local.get $edges) (local.get $i)
        (struct.new $edge (local.get $u) (local.get $v) (local.get $w)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $gen (i32.lt_u (local.get $i) (local.get $m)))
    )
    (local.get $edges)
  )

  ;; ==========================================================================
  ;; Run One Kruskal Spanning Forest + Connectivity Query Phase
  ;; ==========================================================================
  (func $run_kruskal_phase
    (param $n i32)
    (param $edges (ref $edge_arr))
    (param $cmp (ref $cmp_fn))
    (param $union_policy (ref $union_fn))
    (param $query_seed i32)
    (param $acc i64)
    (result i64)
    (local $nodes (ref $node_arr))
    (local $i i32)
    (local $m i32)
    (local $e (ref $edge))
    (local $na (ref $node))
    (local $nb (ref $node))
    (local $ra (ref $node))
    (local $rb (ref $node))
    (local $accepted i32)
    (local $total_w i64)
    (local $rng i32)
    (local $u i32)
    (local $v i32)
    (local $same_cnt i32)

    ;; Sort edges with typed comparator
    (call $heapsort_edges (local.get $edges) (local.get $cmp))

    ;; Allocate fresh cyclic DSU nodes
    (local.set $nodes (call $make_nodes (local.get $n)))

    ;; Kruskal scan
    (local.set $m (array.len (local.get $edges)))
    (local.set $accepted (i32.const 0))
    (local.set $total_w (i64.const 0))
    (local.set $i (i32.const 0))
    (loop $kruskal
      (local.set $e (ref.as_non_null (array.get $edge_arr (local.get $edges) (local.get $i))))
      (local.set $na (ref.as_non_null (array.get $node_arr (local.get $nodes) (struct.get $edge $u (local.get $e)))))
      (local.set $nb (ref.as_non_null (array.get $node_arr (local.get $nodes) (struct.get $edge $v (local.get $e)))))

      (if (call_ref $union_fn (local.get $na) (local.get $nb) (struct.get $edge $w (local.get $e)) (local.get $union_policy))
        (then
          (local.set $accepted (i32.add (local.get $accepted) (i32.const 1)))
          (local.set $total_w (i64.add (local.get $total_w) (i64.extend_i32_u (struct.get $edge $w (local.get $e)))))
          (local.set $acc (call $fnv64 (local.get $acc) (i64.extend_i32_u (struct.get $edge $w (local.get $e)))))))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $kruskal (i32.lt_u (local.get $i) (local.get $m)))
    )

    ;; 4096 dynamic connectivity queries triggering path-halving + ref.eq checks
    (local.set $rng (local.get $query_seed))
    (local.set $same_cnt (i32.const 0))
    (local.set $i (i32.const 0))
    (loop $queries
      (local.set $rng (i32.add (i32.mul (local.get $rng) (i32.const 1664525)) (i32.const 1013904223)))
      (local.set $u (i32.and (i32.shr_u (local.get $rng) (i32.const 12)) (i32.sub (local.get $n) (i32.const 1))))
      (local.set $rng (i32.add (i32.mul (local.get $rng) (i32.const 1664525)) (i32.const 1013904223)))
      (local.set $v (i32.and (i32.shr_u (local.get $rng) (i32.const 12)) (i32.sub (local.get $n) (i32.const 1))))

      (local.set $ra (call $find (ref.as_non_null (array.get $node_arr (local.get $nodes) (local.get $u)))))
      (local.set $rb (call $find (ref.as_non_null (array.get $node_arr (local.get $nodes) (local.get $v)))))

      (if (ref.eq (local.get $ra) (local.get $rb))
        (then
          (local.set $same_cnt (i32.add (local.get $same_cnt) (i32.const 1)))))

      (local.set $acc
        (call $fnv64
          (local.get $acc)
          (i64.or
            (i64.shl (i64.extend_i32_u (struct.get $node $id (local.get $ra))) (i64.const 32))
            (i64.extend_i32_u (struct.get $node $xor_w (local.get $rb))))))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $queries (i32.lt_u (local.get $i) (i32.const 4096)))
    )

    ;; Final sweep over all nodes verifying cyclic roots & folding ranks/sizes
    (local.set $i (i32.const 0))
    (loop $audit
      (local.set $na (ref.as_non_null (array.get $node_arr (local.get $nodes) (local.get $i))))
      (local.set $ra (call $find (local.get $na)))
      (local.set $acc
        (call $fnv64
          (local.get $acc)
          (i64.add
            (i64.shl (i64.extend_i32_u (struct.get $node $size (local.get $ra))) (i64.const 16))
            (i64.extend_i32_u
              (i32.add
                (struct.get $node $id (local.get $ra))
                (i32.shl (struct.get $node $rank (local.get $ra)) (i32.const 12)))))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $audit (i32.lt_u (local.get $i) (local.get $n)))
    )

    (local.set $acc (call $fnv64 (local.get $acc) (local.get $total_w)))
    (local.set $acc (call $fnv64 (local.get $acc) (i64.extend_i32_u (local.get $accepted))))
    (call $fnv64 (local.get $acc) (i64.extend_i32_u (local.get $same_cnt)))
  )

  ;; ==========================================================================
  ;; Exported Pure & Idempotent Entrypoint
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $edges (ref $edge_arr))
    (local $acc i64)

    (local.set $acc (i64.const 0xcbf29ce484222325))
    (local.set $edges (call $generate_graph (i32.const 2048) (i32.const 8192) (i32.const 0x13579bdf)))

    ;; Phase 1: Minimum Spanning Forest with union-by-rank
    (local.set $acc
      (call $run_kruskal_phase
        (i32.const 2048)
        (local.get $edges)
        (ref.func $cmp_edge_asc)
        (ref.func $union_by_rank)
        (i32.const 0x2468ace0)
        (local.get $acc)))

    ;; Phase 2: Maximum Spanning Forest with union-by-size
    (local.set $acc
      (call $run_kruskal_phase
        (i32.const 2048)
        (local.get $edges)
        (ref.func $cmp_edge_desc)
        (ref.func $union_by_size)
        (i32.const 0xdeadbeef)
        (local.get $acc)))

    (local.get $acc)
  )
)
