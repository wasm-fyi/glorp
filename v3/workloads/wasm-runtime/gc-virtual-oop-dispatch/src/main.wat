(module
  ;; ==========================================================================
  ;; Wasm 3.0 Object-Oriented Virtual-Method Dispatcher
  ;; Features: Subtype-indexed GC vtable structs, covariant immutable vtable
  ;;           fields, typed call_ref virtual dispatch, subtype downcasts
  ;;           (ref.cast / br_on_cast), and ref.test interface checks.
  ;; Domain: Polymorphic 2D Geometry, Composite Scene & Decorator Engine
  ;; ==========================================================================
  (rec
    ;; Virtual method signatures
    (type $fn_area (func (param (ref $object)) (result i32)))
    (type $fn_perim (func (param (ref $object)) (result i32)))
    (type $fn_contains (func (param (ref $object)) (param i32) (param i32) (result i32)))
    (type $fn_translate (func (param (ref $object)) (param i32) (param i32)))
    (type $fn_clone (func (param (ref $object)) (result (ref $object))))
    (type $fn_hash (func (param (ref $object)) (result i32)))
    (type $fn_scale (func (param (ref $scalable)) (param i32) (param i32)))
    (type $fn_child_count (func (param (ref $composite)) (result i32)))

    ;; Subtype-indexed vtable hierarchy
    (type $vt_object (sub (struct
      (field $type_id i32)
      (field $m_area (ref $fn_area))
      (field $m_perim (ref $fn_perim))
      (field $m_contains (ref $fn_contains))
      (field $m_translate (ref $fn_translate))
      (field $m_clone (ref $fn_clone))
      (field $m_hash (ref $fn_hash))
    )))

    (type $vt_scalable (sub $vt_object (struct
      (field $type_id i32)
      (field $m_area (ref $fn_area))
      (field $m_perim (ref $fn_perim))
      (field $m_contains (ref $fn_contains))
      (field $m_translate (ref $fn_translate))
      (field $m_clone (ref $fn_clone))
      (field $m_hash (ref $fn_hash))
      (field $m_scale (ref $fn_scale))
    )))

    (type $vt_composite (sub final $vt_scalable (struct
      (field $type_id i32)
      (field $m_area (ref $fn_area))
      (field $m_perim (ref $fn_perim))
      (field $m_contains (ref $fn_contains))
      (field $m_translate (ref $fn_translate))
      (field $m_clone (ref $fn_clone))
      (field $m_hash (ref $fn_hash))
      (field $m_scale (ref $fn_scale))
      (field $m_child_count (ref $fn_child_count))
    )))

    ;; Polymorphic object hierarchy with covariant immutable $vt fields
    (type $object (sub (struct
      (field $vt (ref $vt_object))
      (field $x (mut i32))
      (field $y (mut i32))
    )))

    (type $scalable (sub $object (struct
      (field $vt (ref $vt_scalable))
      (field $x (mut i32))
      (field $y (mut i32))
      (field $scale_pct (mut i32))
    )))

    (type $rect (sub final $scalable (struct
      (field $vt (ref $vt_scalable))
      (field $x (mut i32))
      (field $y (mut i32))
      (field $scale_pct (mut i32))
      (field $w (mut i32))
      (field $h (mut i32))
    )))

    (type $circle (sub final $scalable (struct
      (field $vt (ref $vt_scalable))
      (field $x (mut i32))
      (field $y (mut i32))
      (field $scale_pct (mut i32))
      (field $r (mut i32))
    )))

    (type $triangle (sub final $scalable (struct
      (field $vt (ref $vt_scalable))
      (field $x (mut i32))
      (field $y (mut i32))
      (field $scale_pct (mut i32))
      (field $x1 (mut i32))
      (field $y1 (mut i32))
      (field $x2 (mut i32))
      (field $y2 (mut i32))
    )))

    (type $obj_arr (array (mut (ref null $object))))

    (type $composite (sub final $scalable (struct
      (field $vt (ref $vt_composite))
      (field $x (mut i32))
      (field $y (mut i32))
      (field $scale_pct (mut i32))
      (field $children (ref $obj_arr))
      (field $len i32)
    )))

    ;; Non-scalable $object leaf (fails ref.test (ref $scalable))
    (type $anchor (sub final $object (struct
      (field $vt (ref $vt_object))
      (field $x (mut i32))
      (field $y (mut i32))
      (field $tag i32)
    )))

    ;; Decorator wrapping any $object and clipping area/perimeter/contains
    (type $clipped (sub final $object (struct
      (field $vt (ref $vt_object))
      (field $x (mut i32))
      (field $y (mut i32))
      (field $inner (ref $object))
      (field $clip_w i32)
      (field $clip_h i32)
    )))
  )

  ;; Declare all virtual method implementations for ref.func in vtable globals
  (elem declare func
    $rect_area $rect_perim $rect_contains $rect_translate $rect_clone $rect_hash $rect_scale
    $circle_area $circle_perim $circle_contains $circle_translate $circle_clone $circle_hash $circle_scale
    $tri_area $tri_perim $tri_contains $tri_translate $tri_clone $tri_hash $tri_scale
    $comp_area $comp_perim $comp_contains $comp_translate $comp_clone $comp_hash $comp_scale $comp_child_count
    $anchor_area $anchor_perim $anchor_contains $anchor_translate $anchor_clone $anchor_hash
    $clip_area $clip_perim $clip_contains $clip_translate $clip_clone $clip_hash
  )

  ;; ==========================================================================
  ;; Static Immutable Vtable Singletons (GC Constant Expressions)
  ;; ==========================================================================
  (global $VT_RECT (ref $vt_scalable)
    (struct.new $vt_scalable
      (i32.const 1)
      (ref.func $rect_area)
      (ref.func $rect_perim)
      (ref.func $rect_contains)
      (ref.func $rect_translate)
      (ref.func $rect_clone)
      (ref.func $rect_hash)
      (ref.func $rect_scale)))

  (global $VT_CIRCLE (ref $vt_scalable)
    (struct.new $vt_scalable
      (i32.const 2)
      (ref.func $circle_area)
      (ref.func $circle_perim)
      (ref.func $circle_contains)
      (ref.func $circle_translate)
      (ref.func $circle_clone)
      (ref.func $circle_hash)
      (ref.func $circle_scale)))

  (global $VT_TRIANGLE (ref $vt_scalable)
    (struct.new $vt_scalable
      (i32.const 3)
      (ref.func $tri_area)
      (ref.func $tri_perim)
      (ref.func $tri_contains)
      (ref.func $tri_translate)
      (ref.func $tri_clone)
      (ref.func $tri_hash)
      (ref.func $tri_scale)))

  (global $VT_COMPOSITE (ref $vt_composite)
    (struct.new $vt_composite
      (i32.const 4)
      (ref.func $comp_area)
      (ref.func $comp_perim)
      (ref.func $comp_contains)
      (ref.func $comp_translate)
      (ref.func $comp_clone)
      (ref.func $comp_hash)
      (ref.func $comp_scale)
      (ref.func $comp_child_count)))

  (global $VT_ANCHOR (ref $vt_object)
    (struct.new $vt_object
      (i32.const 5)
      (ref.func $anchor_area)
      (ref.func $anchor_perim)
      (ref.func $anchor_contains)
      (ref.func $anchor_translate)
      (ref.func $anchor_clone)
      (ref.func $anchor_hash)))

  (global $VT_CLIPPED (ref $vt_object)
    (struct.new $vt_object
      (i32.const 6)
      (ref.func $clip_area)
      (ref.func $clip_perim)
      (ref.func $clip_contains)
      (ref.func $clip_translate)
      (ref.func $clip_clone)
      (ref.func $clip_hash)))

  ;; ==========================================================================
  ;; Math & Hash Helpers
  ;; ==========================================================================
  (func $fnv1a (param $h i32) (param $x i32) (result i32)
    (i32.mul (i32.xor (local.get $h) (local.get $x)) (i32.const 16777619))
  )

  (func $xorshift32 (param $x i32) (result i32)
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 13))))
    (local.set $x (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 17))))
    (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 5)))
  )

  (func $abs_i32 (param $x i32) (result i32)
    (select (i32.sub (i32.const 0) (local.get $x)) (local.get $x) (i32.lt_s (local.get $x) (i32.const 0)))
  )

  (func $min_i32 (param $a i32) (param $b i32) (result i32)
    (select (local.get $a) (local.get $b) (i32.le_s (local.get $a) (local.get $b)))
  )

  (func $max_i32 (param $a i32) (param $b i32) (result i32)
    (select (local.get $a) (local.get $b) (i32.ge_s (local.get $a) (local.get $b)))
  )

  ;; Integer square root (Newton-Raphson)
  (func $isqrt (param $n i32) (result i32)
    (local $x i32)
    (local $y i32)
    (if (i32.le_s (local.get $n) (i32.const 0)) (then (return (i32.const 0))))
    (local.set $x (local.get $n))
    (local.set $y (i32.shr_u (i32.add (local.get $x) (i32.const 1)) (i32.const 1)))
    (loop $lp
      (if (i32.lt_u (local.get $y) (local.get $x))
        (then
          (local.set $x (local.get $y))
          (local.set $y (i32.shr_u (i32.add (local.get $x) (i32.div_u (local.get $n) (local.get $x))) (i32.const 1)))
          (br $lp)
        )
      )
    )
    (local.get $x)
  )

  ;; ==========================================================================
  ;; Virtual Method Dispatchers (Vtable Lookup + Typed call_ref)
  ;; ==========================================================================
  (func $vcall_area (param $obj (ref $object)) (result i32)
    (call_ref $fn_area
      (local.get $obj)
      (struct.get $vt_object $m_area (struct.get $object $vt (local.get $obj))))
  )

  (func $vcall_perim (param $obj (ref $object)) (result i32)
    (call_ref $fn_perim
      (local.get $obj)
      (struct.get $vt_object $m_perim (struct.get $object $vt (local.get $obj))))
  )

  (func $vcall_contains (param $obj (ref $object)) (param $px i32) (param $py i32) (result i32)
    (call_ref $fn_contains
      (local.get $obj) (local.get $px) (local.get $py)
      (struct.get $vt_object $m_contains (struct.get $object $vt (local.get $obj))))
  )

  (func $vcall_translate (param $obj (ref $object)) (param $dx i32) (param $dy i32)
    (call_ref $fn_translate
      (local.get $obj) (local.get $dx) (local.get $dy)
      (struct.get $vt_object $m_translate (struct.get $object $vt (local.get $obj))))
  )

  (func $vcall_clone (param $obj (ref $object)) (result (ref $object))
    (call_ref $fn_clone
      (local.get $obj)
      (struct.get $vt_object $m_clone (struct.get $object $vt (local.get $obj))))
  )

  (func $vcall_hash (param $obj (ref $object)) (result i32)
    (call_ref $fn_hash
      (local.get $obj)
      (struct.get $vt_object $m_hash (struct.get $object $vt (local.get $obj))))
  )

  ;; Interface check via ref.test (ref $scalable) + covariant vtable dispatch
  (func $try_scale (param $obj (ref $object)) (param $num i32) (param $den i32) (result i32)
    (local $sc (ref $scalable))
    (local $cl (ref $clipped))
    (if (ref.test (ref $scalable) (local.get $obj))
      (then
        (local.set $sc (ref.cast (ref $scalable) (local.get $obj)))
        ;; Covariant $vt on $scalable already has type (ref $vt_scalable) - no vtable cast needed!
        (call_ref $fn_scale
          (local.get $sc) (local.get $num) (local.get $den)
          (struct.get $vt_scalable $m_scale (struct.get $scalable $vt (local.get $sc))))
        (return (i32.const 1))
      )
    )
    ;; Unwrap decorator if $clipped and attempt scaling its inner object
    (if (ref.test (ref $clipped) (local.get $obj))
      (then
        (local.set $cl (ref.cast (ref $clipped) (local.get $obj)))
        (return (call $try_scale (struct.get $clipped $inner (local.get $cl)) (local.get $num) (local.get $den)))
      )
    )
    (i32.const 0)
  )

  ;; Specialized interface check via br_on_cast to (ref $composite)
  (func $try_composite_count (param $obj (ref $object)) (result i32)
    (local $c (ref $composite))
    (block $not_comp
      (block $is_comp (result (ref $composite))
        (br_on_cast $is_comp (ref $object) (ref $composite) (local.get $obj))
        (drop)
        (br $not_comp)
      )
      (local.set $c)
      (return
        (call_ref $fn_child_count
          (local.get $c)
          (struct.get $vt_composite $m_child_count (struct.get $composite $vt (local.get $c)))))
    )
    (i32.const 1)
  )

  ;; ==========================================================================
  ;; Class 1: Rect (sub final $scalable)
  ;; ==========================================================================
  (func $rect_area (type $fn_area) (param $self (ref $object)) (result i32)
    (local $r (ref $rect))
    (local.set $r (ref.cast (ref $rect) (local.get $self)))
    (i32.mul (struct.get $rect $w (local.get $r)) (struct.get $rect $h (local.get $r)))
  )

  (func $rect_perim (type $fn_perim) (param $self (ref $object)) (result i32)
    (local $r (ref $rect))
    (local.set $r (ref.cast (ref $rect) (local.get $self)))
    (i32.shl (i32.add (struct.get $rect $w (local.get $r)) (struct.get $rect $h (local.get $r))) (i32.const 1))
  )

  (func $rect_contains (type $fn_contains) (param $self (ref $object)) (param $px i32) (param $py i32) (result i32)
    (local $r (ref $rect))
    (local $x i32)
    (local $y i32)
    (local.set $r (ref.cast (ref $rect) (local.get $self)))
    (local.set $x (struct.get $rect $x (local.get $r)))
    (local.set $y (struct.get $rect $y (local.get $r)))
    (i32.and
      (i32.and
        (i32.ge_s (local.get $px) (local.get $x))
        (i32.lt_s (local.get $px) (i32.add (local.get $x) (struct.get $rect $w (local.get $r)))))
      (i32.and
        (i32.ge_s (local.get $py) (local.get $y))
        (i32.lt_s (local.get $py) (i32.add (local.get $y) (struct.get $rect $h (local.get $r))))))
  )

  (func $rect_translate (type $fn_translate) (param $self (ref $object)) (param $dx i32) (param $dy i32)
    (struct.set $object $x (local.get $self) (i32.add (struct.get $object $x (local.get $self)) (local.get $dx)))
    (struct.set $object $y (local.get $self) (i32.add (struct.get $object $y (local.get $self)) (local.get $dy)))
  )

  (func $rect_scale (type $fn_scale) (param $self (ref $scalable)) (param $num i32) (param $den i32)
    (local $r (ref $rect))
    (local.set $r (ref.cast (ref $rect) (local.get $self)))
    (struct.set $rect $w (local.get $r)
      (call $max_i32 (i32.const 4) (i32.div_s (i32.mul (struct.get $rect $w (local.get $r)) (local.get $num)) (local.get $den))))
    (struct.set $rect $h (local.get $r)
      (call $max_i32 (i32.const 4) (i32.div_s (i32.mul (struct.get $rect $h (local.get $r)) (local.get $num)) (local.get $den))))
    (struct.set $rect $scale_pct (local.get $r)
      (i32.div_s (i32.mul (struct.get $rect $scale_pct (local.get $r)) (local.get $num)) (local.get $den)))
  )

  (func $rect_clone (type $fn_clone) (param $self (ref $object)) (result (ref $object))
    (local $r (ref $rect))
    (local.set $r (ref.cast (ref $rect) (local.get $self)))
    (struct.new $rect
      (global.get $VT_RECT)
      (struct.get $rect $x (local.get $r))
      (struct.get $rect $y (local.get $r))
      (struct.get $rect $scale_pct (local.get $r))
      (struct.get $rect $w (local.get $r))
      (struct.get $rect $h (local.get $r)))
  )

  (func $rect_hash (type $fn_hash) (param $self (ref $object)) (result i32)
    (local $r (ref $rect))
    (local $h i32)
    (local.set $r (ref.cast (ref $rect) (local.get $self)))
    (local.set $h (call $fnv1a (i32.const 2166136261) (struct.get $vt_object $type_id (struct.get $rect $vt (local.get $r)))))
    (local.set $h (call $fnv1a (local.get $h) (struct.get $rect $x (local.get $r))))
    (local.set $h (call $fnv1a (local.get $h) (struct.get $rect $y (local.get $r))))
    (local.set $h (call $fnv1a (local.get $h) (struct.get $rect $w (local.get $r))))
    (call $fnv1a (local.get $h) (struct.get $rect $h (local.get $r)))
  )

  ;; ==========================================================================
  ;; Class 2: Circle (sub final $scalable)
  ;; ==========================================================================
  (func $circle_area (type $fn_area) (param $self (ref $object)) (result i32)
    (local $r i32)
    (local.set $r (struct.get $circle $r (ref.cast (ref $circle) (local.get $self))))
    (i32.div_s (i32.mul (i32.const 314) (i32.mul (local.get $r) (local.get $r))) (i32.const 100))
  )

  (func $circle_perim (type $fn_perim) (param $self (ref $object)) (result i32)
    (local $r i32)
    (local.set $r (struct.get $circle $r (ref.cast (ref $circle) (local.get $self))))
    (i32.div_s (i32.mul (i32.const 628) (local.get $r)) (i32.const 100))
  )

  (func $circle_contains (type $fn_contains) (param $self (ref $object)) (param $px i32) (param $py i32) (result i32)
    (local $c (ref $circle))
    (local $dx i32)
    (local $dy i32)
    (local $r i32)
    (local.set $c (ref.cast (ref $circle) (local.get $self)))
    (local.set $dx (i32.sub (local.get $px) (struct.get $circle $x (local.get $c))))
    (local.set $dy (i32.sub (local.get $py) (struct.get $circle $y (local.get $c))))
    (local.set $r (struct.get $circle $r (local.get $c)))
    (i32.le_s
      (i32.add (i32.mul (local.get $dx) (local.get $dx)) (i32.mul (local.get $dy) (local.get $dy)))
      (i32.mul (local.get $r) (local.get $r)))
  )

  (func $circle_translate (type $fn_translate) (param $self (ref $object)) (param $dx i32) (param $dy i32)
    (struct.set $object $x (local.get $self) (i32.add (struct.get $object $x (local.get $self)) (local.get $dx)))
    (struct.set $object $y (local.get $self) (i32.add (struct.get $object $y (local.get $self)) (local.get $dy)))
  )

  (func $circle_scale (type $fn_scale) (param $self (ref $scalable)) (param $num i32) (param $den i32)
    (local $c (ref $circle))
    (local.set $c (ref.cast (ref $circle) (local.get $self)))
    (struct.set $circle $r (local.get $c)
      (call $max_i32 (i32.const 3) (i32.div_s (i32.mul (struct.get $circle $r (local.get $c)) (local.get $num)) (local.get $den))))
    (struct.set $circle $scale_pct (local.get $c)
      (i32.div_s (i32.mul (struct.get $circle $scale_pct (local.get $c)) (local.get $num)) (local.get $den)))
  )

  (func $circle_clone (type $fn_clone) (param $self (ref $object)) (result (ref $object))
    (local $c (ref $circle))
    (local.set $c (ref.cast (ref $circle) (local.get $self)))
    (struct.new $circle
      (global.get $VT_CIRCLE)
      (struct.get $circle $x (local.get $c))
      (struct.get $circle $y (local.get $c))
      (struct.get $circle $scale_pct (local.get $c))
      (struct.get $circle $r (local.get $c)))
  )

  (func $circle_hash (type $fn_hash) (param $self (ref $object)) (result i32)
    (local $c (ref $circle))
    (local $h i32)
    (local.set $c (ref.cast (ref $circle) (local.get $self)))
    (local.set $h (call $fnv1a (i32.const 2166136261) (struct.get $vt_object $type_id (struct.get $circle $vt (local.get $c)))))
    (local.set $h (call $fnv1a (local.get $h) (struct.get $circle $x (local.get $c))))
    (local.set $h (call $fnv1a (local.get $h) (struct.get $circle $y (local.get $c))))
    (call $fnv1a (local.get $h) (struct.get $circle $r (local.get $c)))
  )

  ;; ==========================================================================
  ;; Class 3: Triangle (sub final $scalable)
  ;; ==========================================================================
  (func $tri_area (type $fn_area) (param $self (ref $object)) (result i32)
    (local $t (ref $triangle))
    (local $cross i32)
    (local.set $t (ref.cast (ref $triangle) (local.get $self)))
    (local.set $cross
      (i32.sub
        (i32.mul (struct.get $triangle $x1 (local.get $t)) (struct.get $triangle $y2 (local.get $t)))
        (i32.mul (struct.get $triangle $x2 (local.get $t)) (struct.get $triangle $y1 (local.get $t)))))
    (i32.shr_u (call $abs_i32 (local.get $cross)) (i32.const 1))
  )

  (func $tri_perim (type $fn_perim) (param $self (ref $object)) (result i32)
    (local $t (ref $triangle))
    (local $x1 i32) (local $y1 i32) (local $x2 i32) (local $y2 i32)
    (local $dx i32) (local $dy i32)
    (local.set $t (ref.cast (ref $triangle) (local.get $self)))
    (local.set $x1 (struct.get $triangle $x1 (local.get $t)))
    (local.set $y1 (struct.get $triangle $y1 (local.get $t)))
    (local.set $x2 (struct.get $triangle $x2 (local.get $t)))
    (local.set $y2 (struct.get $triangle $y2 (local.get $t)))
    (local.set $dx (i32.sub (local.get $x2) (local.get $x1)))
    (local.set $dy (i32.sub (local.get $y2) (local.get $y1)))
    (i32.add
      (i32.add
        (call $isqrt (i32.add (i32.mul (local.get $x1) (local.get $x1)) (i32.mul (local.get $y1) (local.get $y1))))
        (call $isqrt (i32.add (i32.mul (local.get $x2) (local.get $x2)) (i32.mul (local.get $y2) (local.get $y2)))))
      (call $isqrt (i32.add (i32.mul (local.get $dx) (local.get $dx)) (i32.mul (local.get $dy) (local.get $dy)))))
  )

  ;; Exact integer barycentric point-in-triangle test
  (func $tri_contains (type $fn_contains) (param $self (ref $object)) (param $px i32) (param $py i32) (result i32)
    (local $t (ref $triangle))
    (local $rx i32) (local $ry i32)
    (local $x1 i32) (local $y1 i32) (local $x2 i32) (local $y2 i32)
    (local $d1 i32) (local $d2 i32) (local $d3 i32)
    (local $has_neg i32) (local $has_pos i32)
    (local.set $t (ref.cast (ref $triangle) (local.get $self)))
    (local.set $rx (i32.sub (local.get $px) (struct.get $triangle $x (local.get $t))))
    (local.set $ry (i32.sub (local.get $py) (struct.get $triangle $y (local.get $t))))
    (local.set $x1 (struct.get $triangle $x1 (local.get $t)))
    (local.set $y1 (struct.get $triangle $y1 (local.get $t)))
    (local.set $x2 (struct.get $triangle $x2 (local.get $t)))
    (local.set $y2 (struct.get $triangle $y2 (local.get $t)))
    ;; Edge 0->1, 1->2, 2->0 cross products
    (local.set $d1 (i32.sub (i32.mul (local.get $rx) (local.get $y1)) (i32.mul (local.get $ry) (local.get $x1))))
    (local.set $d2
      (i32.sub
        (i32.mul (i32.sub (local.get $rx) (local.get $x1)) (i32.sub (local.get $y2) (local.get $y1)))
        (i32.mul (i32.sub (local.get $ry) (local.get $y1)) (i32.sub (local.get $x2) (local.get $x1)))))
    (local.set $d3
      (i32.sub
        (i32.mul (i32.sub (local.get $rx) (local.get $x2)) (i32.sub (i32.const 0) (local.get $y2)))
        (i32.mul (i32.sub (local.get $ry) (local.get $y2)) (i32.sub (i32.const 0) (local.get $x2)))))
    (local.set $has_neg
      (i32.or (i32.lt_s (local.get $d1) (i32.const 0))
        (i32.or (i32.lt_s (local.get $d2) (i32.const 0)) (i32.lt_s (local.get $d3) (i32.const 0)))))
    (local.set $has_pos
      (i32.or (i32.gt_s (local.get $d1) (i32.const 0))
        (i32.or (i32.gt_s (local.get $d2) (i32.const 0)) (i32.gt_s (local.get $d3) (i32.const 0)))))
    (i32.eqz (i32.and (local.get $has_neg) (local.get $has_pos)))
  )

  (func $tri_translate (type $fn_translate) (param $self (ref $object)) (param $dx i32) (param $dy i32)
    (struct.set $object $x (local.get $self) (i32.add (struct.get $object $x (local.get $self)) (local.get $dx)))
    (struct.set $object $y (local.get $self) (i32.add (struct.get $object $y (local.get $self)) (local.get $dy)))
  )

  (func $tri_scale (type $fn_scale) (param $self (ref $scalable)) (param $num i32) (param $den i32)
    (local $t (ref $triangle))
    (local.set $t (ref.cast (ref $triangle) (local.get $self)))
    (struct.set $triangle $x1 (local.get $t)
      (i32.div_s (i32.mul (struct.get $triangle $x1 (local.get $t)) (local.get $num)) (local.get $den)))
    (struct.set $triangle $y1 (local.get $t)
      (i32.div_s (i32.mul (struct.get $triangle $y1 (local.get $t)) (local.get $num)) (local.get $den)))
    (struct.set $triangle $x2 (local.get $t)
      (i32.div_s (i32.mul (struct.get $triangle $x2 (local.get $t)) (local.get $num)) (local.get $den)))
    (struct.set $triangle $y2 (local.get $t)
      (i32.div_s (i32.mul (struct.get $triangle $y2 (local.get $t)) (local.get $num)) (local.get $den)))
    (struct.set $triangle $scale_pct (local.get $t)
      (i32.div_s (i32.mul (struct.get $triangle $scale_pct (local.get $t)) (local.get $num)) (local.get $den)))
  )

  (func $tri_clone (type $fn_clone) (param $self (ref $object)) (result (ref $object))
    (local $t (ref $triangle))
    (local.set $t (ref.cast (ref $triangle) (local.get $self)))
    (struct.new $triangle
      (global.get $VT_TRIANGLE)
      (struct.get $triangle $x (local.get $t))
      (struct.get $triangle $y (local.get $t))
      (struct.get $triangle $scale_pct (local.get $t))
      (struct.get $triangle $x1 (local.get $t))
      (struct.get $triangle $y1 (local.get $t))
      (struct.get $triangle $x2 (local.get $t))
      (struct.get $triangle $y2 (local.get $t)))
  )

  (func $tri_hash (type $fn_hash) (param $self (ref $object)) (result i32)
    (local $t (ref $triangle))
    (local $h i32)
    (local.set $t (ref.cast (ref $triangle) (local.get $self)))
    (local.set $h (call $fnv1a (i32.const 2166136261) (struct.get $vt_object $type_id (struct.get $triangle $vt (local.get $t)))))
    (local.set $h (call $fnv1a (local.get $h) (struct.get $triangle $x (local.get $t))))
    (local.set $h (call $fnv1a (local.get $h) (struct.get $triangle $y (local.get $t))))
    (local.set $h (call $fnv1a (local.get $h) (struct.get $triangle $x1 (local.get $t))))
    (local.set $h (call $fnv1a (local.get $h) (struct.get $triangle $y1 (local.get $t))))
    (local.set $h (call $fnv1a (local.get $h) (struct.get $triangle $x2 (local.get $t))))
    (call $fnv1a (local.get $h) (struct.get $triangle $y2 (local.get $t)))
  )

  ;; ==========================================================================
  ;; Class 4: Composite (sub final $scalable, $vt_composite)
  ;; ==========================================================================
  (func $comp_area (type $fn_area) (param $self (ref $object)) (result i32)
    (local $c (ref $composite))
    (local $arr (ref $obj_arr))
    (local $ch (ref $object))
    (local $i i32) (local $n i32) (local $sum i32)
    (local.set $c (ref.cast (ref $composite) (local.get $self)))
    (local.set $arr (struct.get $composite $children (local.get $c)))
    (local.set $n (struct.get $composite $len (local.get $c)))
    (loop $lp
      (if (i32.lt_u (local.get $i) (local.get $n))
        (then
          (block $skip
            (local.set $ch (br_on_null $skip (array.get $obj_arr (local.get $arr) (local.get $i))))
            (local.set $sum (i32.add (local.get $sum) (call $vcall_area (local.get $ch))))
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $lp)
        )
      )
    )
    (local.get $sum)
  )

  (func $comp_perim (type $fn_perim) (param $self (ref $object)) (result i32)
    (local $c (ref $composite))
    (local $arr (ref $obj_arr))
    (local $ch (ref $object))
    (local $i i32) (local $n i32) (local $sum i32)
    (local.set $c (ref.cast (ref $composite) (local.get $self)))
    (local.set $arr (struct.get $composite $children (local.get $c)))
    (local.set $n (struct.get $composite $len (local.get $c)))
    (loop $lp
      (if (i32.lt_u (local.get $i) (local.get $n))
        (then
          (block $skip
            (local.set $ch (br_on_null $skip (array.get $obj_arr (local.get $arr) (local.get $i))))
            (local.set $sum (i32.add (local.get $sum) (call $vcall_perim (local.get $ch))))
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $lp)
        )
      )
    )
    (local.get $sum)
  )

  (func $comp_contains (type $fn_contains) (param $self (ref $object)) (param $px i32) (param $py i32) (result i32)
    (local $c (ref $composite))
    (local $arr (ref $obj_arr))
    (local $ch (ref $object))
    (local $i i32) (local $n i32)
    (local.set $c (ref.cast (ref $composite) (local.get $self)))
    (local.set $arr (struct.get $composite $children (local.get $c)))
    (local.set $n (struct.get $composite $len (local.get $c)))
    (loop $lp
      (if (i32.lt_u (local.get $i) (local.get $n))
        (then
          (block $skip
            (local.set $ch (br_on_null $skip (array.get $obj_arr (local.get $arr) (local.get $i))))
            (if (call $vcall_contains (local.get $ch) (local.get $px) (local.get $py))
              (then (return (i32.const 1)))
            )
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $lp)
        )
      )
    )
    (i32.const 0)
  )

  (func $comp_translate (type $fn_translate) (param $self (ref $object)) (param $dx i32) (param $dy i32)
    (local $c (ref $composite))
    (local $arr (ref $obj_arr))
    (local $ch (ref $object))
    (local $i i32) (local $n i32)
    (local.set $c (ref.cast (ref $composite) (local.get $self)))
    (struct.set $composite $x (local.get $c) (i32.add (struct.get $composite $x (local.get $c)) (local.get $dx)))
    (struct.set $composite $y (local.get $c) (i32.add (struct.get $composite $y (local.get $c)) (local.get $dy)))
    (local.set $arr (struct.get $composite $children (local.get $c)))
    (local.set $n (struct.get $composite $len (local.get $c)))
    (loop $lp
      (if (i32.lt_u (local.get $i) (local.get $n))
        (then
          (block $skip
            (local.set $ch (br_on_null $skip (array.get $obj_arr (local.get $arr) (local.get $i))))
            (call $vcall_translate (local.get $ch) (local.get $dx) (local.get $dy))
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $lp)
        )
      )
    )
  )

  (func $comp_scale (type $fn_scale) (param $self (ref $scalable)) (param $num i32) (param $den i32)
    (local $c (ref $composite))
    (local $arr (ref $obj_arr))
    (local $ch (ref $object))
    (local $i i32) (local $n i32)
    (local.set $c (ref.cast (ref $composite) (local.get $self)))
    (struct.set $composite $scale_pct (local.get $c)
      (i32.div_s (i32.mul (struct.get $composite $scale_pct (local.get $c)) (local.get $num)) (local.get $den)))
    (local.set $arr (struct.get $composite $children (local.get $c)))
    (local.set $n (struct.get $composite $len (local.get $c)))
    (loop $lp
      (if (i32.lt_u (local.get $i) (local.get $n))
        (then
          (block $skip
            (local.set $ch (br_on_null $skip (array.get $obj_arr (local.get $arr) (local.get $i))))
            (drop (call $try_scale (local.get $ch) (local.get $num) (local.get $den)))
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $lp)
        )
      )
    )
  )

  (func $comp_clone (type $fn_clone) (param $self (ref $object)) (result (ref $object))
    (local $c (ref $composite))
    (local $src (ref $obj_arr))
    (local $dst (ref $obj_arr))
    (local $ch (ref $object))
    (local $i i32) (local $n i32)
    (local.set $c (ref.cast (ref $composite) (local.get $self)))
    (local.set $src (struct.get $composite $children (local.get $c)))
    (local.set $n (struct.get $composite $len (local.get $c)))
    (local.set $dst (array.new_default $obj_arr (local.get $n)))
    (loop $lp
      (if (i32.lt_u (local.get $i) (local.get $n))
        (then
          (block $skip
            (local.set $ch (br_on_null $skip (array.get $obj_arr (local.get $src) (local.get $i))))
            (array.set $obj_arr (local.get $dst) (local.get $i) (call $vcall_clone (local.get $ch)))
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $lp)
        )
      )
    )
    (struct.new $composite
      (global.get $VT_COMPOSITE)
      (struct.get $composite $x (local.get $c))
      (struct.get $composite $y (local.get $c))
      (struct.get $composite $scale_pct (local.get $c))
      (local.get $dst)
      (local.get $n))
  )

  (func $comp_hash (type $fn_hash) (param $self (ref $object)) (result i32)
    (local $c (ref $composite))
    (local $arr (ref $obj_arr))
    (local $ch (ref $object))
    (local $i i32) (local $n i32) (local $h i32)
    (local.set $c (ref.cast (ref $composite) (local.get $self)))
    (local.set $h (call $fnv1a (i32.const 2166136261) (struct.get $vt_composite $type_id (struct.get $composite $vt (local.get $c)))))
    (local.set $h (call $fnv1a (local.get $h) (struct.get $composite $x (local.get $c))))
    (local.set $h (call $fnv1a (local.get $h) (struct.get $composite $y (local.get $c))))
    (local.set $arr (struct.get $composite $children (local.get $c)))
    (local.set $n (struct.get $composite $len (local.get $c)))
    (loop $lp
      (if (i32.lt_u (local.get $i) (local.get $n))
        (then
          (block $skip
            (local.set $ch (br_on_null $skip (array.get $obj_arr (local.get $arr) (local.get $i))))
            (local.set $h (call $fnv1a (local.get $h) (call $vcall_hash (local.get $ch))))
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $lp)
        )
      )
    )
    (local.get $h)
  )

  (func $comp_child_count (type $fn_child_count) (param $self (ref $composite)) (result i32)
    (local $arr (ref $obj_arr))
    (local $ch (ref $object))
    (local $i i32) (local $n i32) (local $cnt i32)
    (local.set $arr (struct.get $composite $children (local.get $self)))
    (local.set $n (struct.get $composite $len (local.get $self)))
    (local.set $cnt (i32.const 1))
    (loop $lp
      (if (i32.lt_u (local.get $i) (local.get $n))
        (then
          (block $skip
            (local.set $ch (br_on_null $skip (array.get $obj_arr (local.get $arr) (local.get $i))))
            (local.set $cnt (i32.add (local.get $cnt) (call $try_composite_count (local.get $ch))))
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $lp)
        )
      )
    )
    (local.get $cnt)
  )

  ;; ==========================================================================
  ;; Class 5: Anchor (sub final $object - non-scalable marker)
  ;; ==========================================================================
  (func $anchor_area (type $fn_area) (param $self (ref $object)) (result i32)
    (i32.const 0)
  )

  (func $anchor_perim (type $fn_perim) (param $self (ref $object)) (result i32)
    (i32.const 0)
  )

  (func $anchor_contains (type $fn_contains) (param $self (ref $object)) (param $px i32) (param $py i32) (result i32)
    (local $dx i32) (local $dy i32)
    (local.set $dx (call $abs_i32 (i32.sub (local.get $px) (struct.get $object $x (local.get $self)))))
    (local.set $dy (call $abs_i32 (i32.sub (local.get $py) (struct.get $object $y (local.get $self)))))
    (i32.le_s (i32.add (local.get $dx) (local.get $dy)) (i32.const 4))
  )

  (func $anchor_translate (type $fn_translate) (param $self (ref $object)) (param $dx i32) (param $dy i32)
    (struct.set $object $x (local.get $self) (i32.add (struct.get $object $x (local.get $self)) (local.get $dx)))
    (struct.set $object $y (local.get $self) (i32.add (struct.get $object $y (local.get $self)) (local.get $dy)))
  )

  (func $anchor_clone (type $fn_clone) (param $self (ref $object)) (result (ref $object))
    (local $a (ref $anchor))
    (local.set $a (ref.cast (ref $anchor) (local.get $self)))
    (struct.new $anchor
      (global.get $VT_ANCHOR)
      (struct.get $anchor $x (local.get $a))
      (struct.get $anchor $y (local.get $a))
      (struct.get $anchor $tag (local.get $a)))
  )

  (func $anchor_hash (type $fn_hash) (param $self (ref $object)) (result i32)
    (local $a (ref $anchor))
    (local $h i32)
    (local.set $a (ref.cast (ref $anchor) (local.get $self)))
    (local.set $h (call $fnv1a (i32.const 2166136261) (struct.get $vt_object $type_id (struct.get $anchor $vt (local.get $a)))))
    (local.set $h (call $fnv1a (local.get $h) (struct.get $anchor $x (local.get $a))))
    (local.set $h (call $fnv1a (local.get $h) (struct.get $anchor $y (local.get $a))))
    (call $fnv1a (local.get $h) (struct.get $anchor $tag (local.get $a)))
  )

  ;; ==========================================================================
  ;; Class 6: Clipped (sub final $object - Decorator delegating via call_ref)
  ;; ==========================================================================
  (func $clip_area (type $fn_area) (param $self (ref $object)) (result i32)
    (local $cl (ref $clipped))
    (local.set $cl (ref.cast (ref $clipped) (local.get $self)))
    (call $min_i32
      (call $vcall_area (struct.get $clipped $inner (local.get $cl)))
      (i32.mul (struct.get $clipped $clip_w (local.get $cl)) (struct.get $clipped $clip_h (local.get $cl))))
  )

  (func $clip_perim (type $fn_perim) (param $self (ref $object)) (result i32)
    (local $cl (ref $clipped))
    (local.set $cl (ref.cast (ref $clipped) (local.get $self)))
    (call $min_i32
      (call $vcall_perim (struct.get $clipped $inner (local.get $cl)))
      (i32.shl (i32.add (struct.get $clipped $clip_w (local.get $cl)) (struct.get $clipped $clip_h (local.get $cl))) (i32.const 1)))
  )

  (func $clip_contains (type $fn_contains) (param $self (ref $object)) (param $px i32) (param $py i32) (result i32)
    (local $cl (ref $clipped))
    (local $x i32) (local $y i32)
    (local.set $cl (ref.cast (ref $clipped) (local.get $self)))
    (local.set $x (struct.get $clipped $x (local.get $cl)))
    (local.set $y (struct.get $clipped $y (local.get $cl)))
    (if (i32.and
          (i32.and
            (i32.ge_s (local.get $px) (local.get $x))
            (i32.lt_s (local.get $px) (i32.add (local.get $x) (struct.get $clipped $clip_w (local.get $cl)))))
          (i32.and
            (i32.ge_s (local.get $py) (local.get $y))
            (i32.lt_s (local.get $py) (i32.add (local.get $y) (struct.get $clipped $clip_h (local.get $cl))))))
      (then
        (return (call $vcall_contains (struct.get $clipped $inner (local.get $cl)) (local.get $px) (local.get $py)))
      )
    )
    (i32.const 0)
  )

  (func $clip_translate (type $fn_translate) (param $self (ref $object)) (param $dx i32) (param $dy i32)
    (local $cl (ref $clipped))
    (local.set $cl (ref.cast (ref $clipped) (local.get $self)))
    (struct.set $clipped $x (local.get $cl) (i32.add (struct.get $clipped $x (local.get $cl)) (local.get $dx)))
    (struct.set $clipped $y (local.get $cl) (i32.add (struct.get $clipped $y (local.get $cl)) (local.get $dy)))
    (call $vcall_translate (struct.get $clipped $inner (local.get $cl)) (local.get $dx) (local.get $dy))
  )

  (func $clip_clone (type $fn_clone) (param $self (ref $object)) (result (ref $object))
    (local $cl (ref $clipped))
    (local.set $cl (ref.cast (ref $clipped) (local.get $self)))
    (struct.new $clipped
      (global.get $VT_CLIPPED)
      (struct.get $clipped $x (local.get $cl))
      (struct.get $clipped $y (local.get $cl))
      (call $vcall_clone (struct.get $clipped $inner (local.get $cl)))
      (struct.get $clipped $clip_w (local.get $cl))
      (struct.get $clipped $clip_h (local.get $cl)))
  )

  (func $clip_hash (type $fn_hash) (param $self (ref $object)) (result i32)
    (local $cl (ref $clipped))
    (local $h i32)
    (local.set $cl (ref.cast (ref $clipped) (local.get $self)))
    (local.set $h (call $fnv1a (i32.const 2166136261) (struct.get $vt_object $type_id (struct.get $clipped $vt (local.get $cl)))))
    (local.set $h (call $fnv1a (local.get $h) (struct.get $clipped $x (local.get $cl))))
    (local.set $h (call $fnv1a (local.get $h) (struct.get $clipped $y (local.get $cl))))
    (local.set $h (call $fnv1a (local.get $h) (struct.get $clipped $clip_w (local.get $cl))))
    (local.set $h (call $fnv1a (local.get $h) (struct.get $clipped $clip_h (local.get $cl))))
    (call $fnv1a (local.get $h) (call $vcall_hash (struct.get $clipped $inner (local.get $cl))))
  )

  ;; ==========================================================================
  ;; Scene Factory Helper (Deterministic Primitive Construction)
  ;; ==========================================================================
  (func $make_leaf_shape (param $seed i32) (param $kind i32) (result (ref $object))
    (local $x i32) (local $y i32)
    (local.set $x (i32.sub (i32.and (local.get $seed) (i32.const 255)) (i32.const 128)))
    (local.set $y (i32.sub (i32.and (i32.shr_u (local.get $seed) (i32.const 8)) (i32.const 255)) (i32.const 128)))
    (if (result (ref $object)) (i32.eq (local.get $kind) (i32.const 0))
      (then
        (struct.new $rect
          (global.get $VT_RECT)
          (local.get $x) (local.get $y) (i32.const 100)
          (i32.add (i32.const 16) (i32.and (i32.shr_u (local.get $seed) (i32.const 16)) (i32.const 63)))
          (i32.add (i32.const 12) (i32.and (i32.shr_u (local.get $seed) (i32.const 22)) (i32.const 63))))
      )
      (else
        (if (result (ref $object)) (i32.eq (local.get $kind) (i32.const 1))
          (then
            (struct.new $circle
              (global.get $VT_CIRCLE)
              (local.get $x) (local.get $y) (i32.const 100)
              (i32.add (i32.const 10) (i32.and (i32.shr_u (local.get $seed) (i32.const 16)) (i32.const 31))))
          )
          (else
            (if (result (ref $object)) (i32.eq (local.get $kind) (i32.const 2))
              (then
                (struct.new $triangle
                  (global.get $VT_TRIANGLE)
                  (local.get $x) (local.get $y) (i32.const 100)
                  (i32.add (i32.const 18) (i32.and (i32.shr_u (local.get $seed) (i32.const 16)) (i32.const 31)))
                  (i32.sub (i32.and (i32.shr_u (local.get $seed) (i32.const 21)) (i32.const 31)) (i32.const 16))
                  (i32.sub (i32.and (i32.shr_u (local.get $seed) (i32.const 24)) (i32.const 31)) (i32.const 10))
                  (i32.add (i32.const 16) (i32.and (i32.shr_u (local.get $seed) (i32.const 27)) (i32.const 31))))
              )
              (else
                (struct.new $anchor
                  (global.get $VT_ANCHOR)
                  (local.get $x) (local.get $y)
                  (local.get $seed))
              )
            )
          )
        )
      )
    )
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure, Deterministic, Zero Imports)
  ;; ==========================================================================
  (func (export "benchmark") (result i32)
    (local $scene (ref $obj_arr))
    (local $sub_arr (ref $obj_arr))
    (local $sub_arr2 (ref $obj_arr))
    (local $obj (ref $object))
    (local $cloned (ref $object))
    (local $rng i32)
    (local $i i32) (local $j i32) (local $pass i32)
    (local $gx i32) (local $gy i32)
    (local $px i32) (local $py i32)
    (local $kind i32)
    (local $orig_h i32)
    (local $h i32)

    ;; Build heterogeneous scene of 120 top-level objects (including nested composites & decorators)
    (local.set $scene (array.new_default $obj_arr (i32.const 120)))
    (local.set $rng (i32.const 0x7f4a7c15))
    (local.set $h (i32.const 2166136261))

    (local.set $i (i32.const 0))
    (loop $build
      (if (i32.lt_u (local.get $i) (i32.const 120))
        (then
          (local.set $rng (call $xorshift32 (local.get $rng)))
          (local.set $kind (i32.rem_u (local.get $i) (i32.const 6)))

          (local.set $obj
            (if (result (ref $object)) (i32.lt_u (local.get $kind) (i32.const 4))
              (then
                (call $make_leaf_shape (local.get $rng) (local.get $kind))
              )
              (else
                (if (result (ref $object)) (i32.eq (local.get $kind) (i32.const 4))
                  (then
                    ;; 2-level nested $composite with heterogeneous children
                    (local.set $sub_arr (array.new_default $obj_arr (i32.const 4)))
                    (local.set $j (i32.const 0))
                    (loop $fill_sub
                      (if (i32.lt_u (local.get $j) (i32.const 3))
                        (then
                          (local.set $rng (call $xorshift32 (local.get $rng)))
                          (array.set $obj_arr (local.get $sub_arr) (local.get $j)
                            (call $make_leaf_shape (local.get $rng) (i32.and (local.get $j) (i32.const 3))))
                          (local.set $j (i32.add (local.get $j) (i32.const 1)))
                          (br $fill_sub)
                        )
                      )
                    )
                    ;; 4th child is a nested inner $composite of 2 shapes
                    (local.set $sub_arr2 (array.new_default $obj_arr (i32.const 2)))
                    (local.set $rng (call $xorshift32 (local.get $rng)))
                    (array.set $obj_arr (local.get $sub_arr2) (i32.const 0)
                      (call $make_leaf_shape (local.get $rng) (i32.const 0)))
                    (local.set $rng (call $xorshift32 (local.get $rng)))
                    (array.set $obj_arr (local.get $sub_arr2) (i32.const 1)
                      (call $make_leaf_shape (local.get $rng) (i32.const 3)))
                    (array.set $obj_arr (local.get $sub_arr) (i32.const 3)
                      (struct.new $composite
                        (global.get $VT_COMPOSITE)
                        (i32.const 0) (i32.const 0) (i32.const 100)
                        (local.get $sub_arr2) (i32.const 2)))
                    (struct.new $composite
                      (global.get $VT_COMPOSITE)
                      (i32.sub (i32.and (local.get $rng) (i32.const 127)) (i32.const 64))
                      (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 7)) (i32.const 127)) (i32.const 64))
                      (i32.const 100)
                      (local.get $sub_arr)
                      (i32.const 4))
                  )
                  (else
                    ;; $clipped decorator wrapping a leaf or previously built composite
                    (local.set $rng (call $xorshift32 (local.get $rng)))
                    (struct.new $clipped
                      (global.get $VT_CLIPPED)
                      (i32.sub (i32.and (local.get $rng) (i32.const 127)) (i32.const 64))
                      (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 7)) (i32.const 127)) (i32.const 64))
                      (call $make_leaf_shape (local.get $rng) (i32.rem_u (local.get $i) (i32.const 3)))
                      (i32.const 48)
                      (i32.const 48))
                  )
                )
              )
            ))
          (array.set $obj_arr (local.get $scene) (local.get $i) (local.get $obj))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $build)
        )
      )
    )

    ;; Execute 12 polymorphic dispatch passes
    (local.set $pass (i32.const 0))
    (loop $passes
      (if (i32.lt_u (local.get $pass) (i32.const 12))
        (then
          ;; Stage 1: Virtual translate, interface-checked scale, area, perim, composite count, hash
          (local.set $i (i32.const 0))
          (loop $stage1
            (if (i32.lt_u (local.get $i) (i32.const 120))
              (then
                (local.set $obj (ref.as_non_null (array.get $obj_arr (local.get $scene) (local.get $i))))
                (call $vcall_translate
                  (local.get $obj)
                  (select (i32.const 3) (i32.const -2) (i32.and (local.get $pass) (i32.const 1)))
                  (select (i32.const -2) (i32.const 3) (i32.and (local.get $i) (i32.const 1))))

                ;; Alternating 5/4 and 4/5 scale via ref.test (ref $scalable) interface check
                (local.set $h
                  (call $fnv1a (local.get $h)
                    (if (result i32) (i32.eqz (i32.and (local.get $pass) (i32.const 1)))
                      (then (call $try_scale (local.get $obj) (i32.const 5) (i32.const 4)))
                      (else (call $try_scale (local.get $obj) (i32.const 4) (i32.const 5)))
                    )))

                (local.set $h (call $fnv1a (local.get $h) (call $vcall_area (local.get $obj))))
                (local.set $h (call $fnv1a (local.get $h) (call $vcall_perim (local.get $obj))))
                (local.set $h (call $fnv1a (local.get $h) (call $try_composite_count (local.get $obj))))
                (local.set $h (call $fnv1a (local.get $h) (call $vcall_hash (local.get $obj))))

                ;; Every 8th object: virtual deep clone + mutate clone + verify original unchanged
                (if (i32.eqz (i32.and (local.get $i) (i32.const 7)))
                  (then
                    (local.set $orig_h (call $vcall_hash (local.get $obj)))
                    (local.set $cloned (call $vcall_clone (local.get $obj)))
                    ;; Clone must be a distinct heap instance (not ref.eq) with identical hash
                    (if (ref.eq (local.get $obj) (local.get $cloned)) (then (unreachable)))
                    (if (i32.ne (local.get $orig_h) (call $vcall_hash (local.get $cloned))) (then (unreachable)))
                    (call $vcall_translate (local.get $cloned) (i32.const 17) (i32.const -13))
                    (drop (call $try_scale (local.get $cloned) (i32.const 3) (i32.const 2)))
                    ;; Mutating deep clone must never mutate original
                    (if (i32.ne (local.get $orig_h) (call $vcall_hash (local.get $obj))) (then (unreachable)))
                    (local.set $h (call $fnv1a (local.get $h) (call $vcall_hash (local.get $cloned))))
                  )
                )

                (local.set $i (i32.add (local.get $i) (i32.const 1)))
                (br $stage1)
              )
            )
          )

          ;; Stage 2: 8x8 spatial hit-test grid across all 120 polymorphic objects (7,680 vcalls/pass)
          (local.set $gy (i32.const 0))
          (loop $grid_y
            (if (i32.lt_u (local.get $gy) (i32.const 8))
              (then
                (local.set $py (i32.sub (i32.mul (local.get $gy) (i32.const 32)) (i32.const 112)))
                (local.set $gx (i32.const 0))
                (loop $grid_x
                  (if (i32.lt_u (local.get $gx) (i32.const 8))
                    (then
                      (local.set $px (i32.sub (i32.mul (local.get $gx) (i32.const 32)) (i32.const 112)))
                      (local.set $i (i32.const 0))
                      (loop $hit_loop
                        (if (i32.lt_u (local.get $i) (i32.const 120))
                          (then
                            (local.set $obj (ref.as_non_null (array.get $obj_arr (local.get $scene) (local.get $i))))
                            (if (call $vcall_contains (local.get $obj) (local.get $px) (local.get $py))
                              (then
                                (local.set $h (call $fnv1a (local.get $h) (i32.add (i32.shl (local.get $i) (i32.const 8)) (i32.xor (local.get $px) (local.get $py)))))
                              )
                            )
                            (local.set $i (i32.add (local.get $i) (i32.const 1)))
                            (br $hit_loop)
                          )
                        )
                      )
                      (local.set $gx (i32.add (local.get $gx) (i32.const 1)))
                      (br $grid_x)
                    )
                  )
                )
                (local.set $gy (i32.add (local.get $gy) (i32.const 1)))
                (br $grid_y)
              )
            )
          )

          (local.set $pass (i32.add (local.get $pass) (i32.const 1)))
          (br $passes)
        )
      )
    )

    (local.get $h)
  )
)
