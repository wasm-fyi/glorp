(module
  ;; Secondary linear memory (memory 1) dedicated to SCUMM room objects, actors & verb tables
  (memory $room_mem 1)

  ;; Layout in $room_mem:
  ;;   0x0000..0x03FF: Global game variables (256 x i32)
  ;;   0x0400..0x07FF: Room object states & flags (256 x i32)
  ;;   0x0800..0x0BFF: Actor table (16 actors x 16 i32: x, y, target_x, target_y, room, costume, walk_steps)

  (func (export "room_mem_reset")
    (memory.fill $room_mem (i32.const 0) (i32.const 0) (i32.const 4096))
  )

  (func (export "room_var_get") (param $idx i32) (result i32)
    (i32.load $room_mem (i32.shl (i32.and (local.get $idx) (i32.const 255)) (i32.const 2)))
  )

  (func (export "room_var_set") (param $idx i32) (param $val i32)
    (i32.store $room_mem (i32.shl (i32.and (local.get $idx) (i32.const 255)) (i32.const 2)) (local.get $val))
  )

  (func (export "room_obj_get") (param $obj i32) (result i32)
    (i32.load $room_mem (i32.add (i32.const 1024) (i32.shl (i32.and (local.get $obj) (i32.const 255)) (i32.const 2))))
  )

  (func (export "room_obj_set") (param $obj i32) (param $state i32)
    (i32.store $room_mem (i32.add (i32.const 1024) (i32.shl (i32.and (local.get $obj) (i32.const 255)) (i32.const 2))) (local.get $state))
  )

  (func (export "room_actor_move") (param $actor i32) (param $tx i32) (param $ty i32) (result i32)
    (local $base i32)
    (local $cx i32)
    (local $cy i32)
    (local $steps i32)
    (local.set $base (i32.add (i32.const 2048) (i32.shl (i32.and (local.get $actor) (i32.const 15)) (i32.const 6))))
    (local.set $cx (i32.load $room_mem (local.get $base)))
    (local.set $cy (i32.load $room_mem (i32.add (local.get $base) (i32.const 4))))
    (local.set $steps (i32.load $room_mem (i32.add (local.get $base) (i32.const 24))))
    ;; Step actor toward (tx, ty)
    (if (i32.lt_s (local.get $cx) (local.get $tx)) (then (local.set $cx (i32.add (local.get $cx) (i32.const 4)))))
    (if (i32.gt_s (local.get $cx) (local.get $tx)) (then (local.set $cx (i32.sub (local.get $cx) (i32.const 4)))))
    (if (i32.lt_s (local.get $cy) (local.get $ty)) (then (local.set $cy (i32.add (local.get $cy) (i32.const 2)))))
    (if (i32.gt_s (local.get $cy) (local.get $ty)) (then (local.set $cy (i32.sub (local.get $cy) (i32.const 2)))))
    (local.set $steps (i32.add (local.get $steps) (i32.const 1)))
    (i32.store $room_mem (local.get $base) (local.get $cx))
    (i32.store $room_mem (i32.add (local.get $base) (i32.const 4)) (local.get $cy))
    (i32.store $room_mem (i32.add (local.get $base) (i32.const 8)) (local.get $tx))
    (i32.store $room_mem (i32.add (local.get $base) (i32.const 12)) (local.get $ty))
    (i32.store $room_mem (i32.add (local.get $base) (i32.const 24)) (local.get $steps))
    (i32.add (i32.mul (local.get $cx) (i32.const 1000)) (local.get $cy))
  )

  (func (export "room_checksum") (result i32)
    (local $i i32)
    (local $h i32)
    (local.set $h (i32.const 2166136261))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 3072)))
        (local.set $h
          (i32.mul
            (i32.xor (local.get $h) (i32.load $room_mem (local.get $i)))
            (i32.const 16777619)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 4)))
        (br $lp)
      )
    )
    (local.get $h)
  )
)
