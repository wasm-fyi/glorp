(module
  (import "env" "memory" (memory $mem 1))

  ;; Extended-const global combining canvas strip geometry constants
  (global $strip_salt i32
    (i32.add
      (i32.mul (i32.const 256) (i32.const 64))
      (i32.const 0x517cc1b7)))

  (func (export "vello_extconst_salt") (result i32)
    (global.get $strip_salt))

  ;; Branch-hinted coarse wide-tile occlusion classifier:
  ;; returns 2 if opaque full-wide-tile fill at root layer (triggers occlusion cull), else 1.
  (func (export "vello_classify_wide_cmd")
    (param $is_opaque i32)
    (param $x0 i32)
    (param $x1 i32)
    (param $wide_w i32)
    (param $layer_depth i32)
    (result i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (local.get $is_opaque))
      (then (return (i32.const 1))))
    (@metadata.code.branch_hint "\01")
    (if (i32.eqz (local.get $layer_depth))
      (then
        (@metadata.code.branch_hint "\00")
        (if (i32.and (i32.eqz (local.get $x0)) (i32.eq (local.get $x1) (local.get $wide_w)))
          (then (return (i32.const 2))))))
    (i32.const 1))

  ;; Branch-hinted strip alpha visibility classifier:
  ;; scans 4-byte alpha columns: returns 0 (all zero -> cull), 2 (all 255 -> promote to solid fill), 1 (partial AA)
  (func (export "vello_strip_visible_mask")
    (param $ptr i32)
    (param $cols i32)
    (result i32)
    (local $i i32)
    (local $or_acc i32)
    (local $and_acc i32)
    (local $v i32)
    (local.set $or_acc (i32.const 0))
    (local.set $and_acc (i32.const -1))
    (local.set $i (i32.const 0))
    (block $done
      (loop $scan
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_u (local.get $i) (local.get $cols)))
        (local.set $v (i32.load (i32.add (local.get $ptr) (i32.shl (local.get $i) (i32.const 2)))))
        (local.set $or_acc (i32.or (local.get $or_acc) (local.get $v)))
        (local.set $and_acc (i32.and (local.get $and_acc) (local.get $v)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $scan)))
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (local.get $or_acc))
      (then (return (i32.const 0))))
    (@metadata.code.branch_hint "\00")
    (if (i32.eq (local.get $and_acc) (i32.const -1))
      (then (return (i32.const 2))))
    (i32.const 1))
)
