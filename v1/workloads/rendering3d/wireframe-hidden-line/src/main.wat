(module
  ;; 3 pages = 196608 bytes (0x30000):
  ;;   0x00000..0x0FFFF: depth_buf[128*128]  (f32 z-buffer, initialized to 1.0)
  ;;   0x10000..0x1FFFF: color_buf[128*128]  (u32 RGBA8 framebuffer)
  ;;   0x20000..0x20FFF: model_verts[256]    (4 x f32: x, y, z, pad)
  ;;   0x21000..0x21FFF: screen_verts[256]   (4 x f32: sx, sy, sz, inv_w)
  ;;   0x22000..0x23FFF: tri_indices[512]    (4 x i32: i0, i1, i2, obj_id)
  (memory 3)

  ;; FNV-1a 64-bit hash step
  (func $fnv1a_u64 (param $h i64) (param $v i64) (result i64)
    (i64.mul
      (i64.xor (local.get $h) (local.get $v))
      (i64.const 1099511628211)
    )
  )

  ;; Pure f32 sin(x) using range reduction to [-pi/2, pi/2] + 7th-order polynomial
  (func $sin_f32 (param $x f32) (result f32)
    (local $k f32)
    (local $r f32)
    (local $r2 f32)
    (local $r3 f32)
    (local $r5 f32)
    (local $r7 f32)

    ;; Wrap x into [-pi, pi]: r = x - 2*pi * floor((x + pi) / (2*pi))
    (local.set $k
      (f32.floor
        (f32.mul
          (f32.add (local.get $x) (f32.const 3.14159265))
          (f32.const 0.159154943) ;; 1 / (2*pi)
        )
      )
    )
    (local.set $r (f32.sub (local.get $x) (f32.mul (local.get $k) (f32.const 6.2831853))))

    ;; Fold [-pi, pi] into [-pi/2, pi/2]
    (if (f32.gt (local.get $r) (f32.const 1.57079633))
      (then (local.set $r (f32.sub (f32.const 3.14159265) (local.get $r))))
      (else
        (if (f32.lt (local.get $r) (f32.const -1.57079633))
          (then (local.set $r (f32.sub (f32.const -3.14159265) (local.get $r))))
        )
      )
    )

    ;; r - r^3/6 + r^5/120 - r^7/5040
    (local.set $r2 (f32.mul (local.get $r) (local.get $r)))
    (local.set $r3 (f32.mul (local.get $r2) (local.get $r)))
    (local.set $r5 (f32.mul (local.get $r3) (local.get $r2)))
    (local.set $r7 (f32.mul (local.get $r5) (local.get $r2)))
    (f32.sub
      (f32.add
        (f32.sub (local.get $r) (f32.mul (local.get $r3) (f32.const 0.16666667)))
        (f32.mul (local.get $r5) (f32.const 0.008333334))
      )
      (f32.mul (local.get $r7) (f32.const 0.0001984127))
    )
  )

  (func $cos_f32 (param $x f32) (result f32)
    (call $sin_f32 (f32.add (local.get $x) (f32.const 1.57079633)))
  )

  ;; Store a model-space vertex at index idx
  (func $set_vert (param $idx i32) (param $x f32) (param $y f32) (param $z f32)
    (local $off i32)
    (local.set $off (i32.shl (local.get $idx) (i32.const 4)))
    (f32.store offset=0x20000 (local.get $off) (local.get $x))
    (f32.store offset=0x20004 (local.get $off) (local.get $y))
    (f32.store offset=0x20008 (local.get $off) (local.get $z))
    (f32.store offset=0x2000C (local.get $off) (f32.const 1.0))
  )

  ;; Store a triangle (i0, i1, i2, obj_id) at index tidx
  (func $set_tri (param $tidx i32) (param $i0 i32) (param $i1 i32) (param $i2 i32) (param $obj i32)
    (local $off i32)
    (local.set $off (i32.shl (local.get $tidx) (i32.const 4)))
    (i32.store offset=0x22000 (local.get $off) (local.get $i0))
    (i32.store offset=0x22004 (local.get $off) (local.get $i1))
    (i32.store offset=0x22008 (local.get $off) (local.get $i2))
    (i32.store offset=0x2200C (local.get $off) (local.get $obj))
  )

  ;; Procedurally build multi-object 3D scene:
  ;;   - 16 x 10 Torus (160 verts, 320 tris, obj_id = 0)
  ;;   - Interlocking Occluding Cube (8 verts, 12 tris, obj_id = 1)
  ;; Total: 168 vertices, 332 triangles
  (func $build_scene
    (local $iu i32)
    (local $iv i32)
    (local $iu1 i32)
    (local $iv1 i32)
    (local $u f32)
    (local $v f32)
    (local $cu f32)
    (local $su f32)
    (local $cv f32)
    (local $sv f32)
    (local $rad f32)
    (local $vidx i32)
    (local $tidx i32)
    (local $a i32)
    (local $b i32)
    (local $c i32)
    (local $d i32)

    ;; 1. Torus vertices (16 major x 10 minor = 160 vertices)
    (local.set $iu (i32.const 0))
    (block $u_done
      (loop $u_loop
        (br_if $u_done (i32.ge_u (local.get $iu) (i32.const 16)))
        (local.set $u (f32.mul (f32.convert_i32_u (local.get $iu)) (f32.const 0.39269908)))
        (local.set $cu (call $cos_f32 (local.get $u)))
        (local.set $su (call $sin_f32 (local.get $u)))

        (local.set $iv (i32.const 0))
        (block $v_done
          (loop $v_loop
            (br_if $v_done (i32.ge_u (local.get $iv) (i32.const 10)))
            (local.set $v (f32.mul (f32.convert_i32_u (local.get $iv)) (f32.const 0.62831853)))
            (local.set $cv (call $cos_f32 (local.get $v)))
            (local.set $sv (call $sin_f32 (local.get $v)))

            (local.set $rad (f32.add (f32.const 1.05) (f32.mul (f32.const 0.42) (local.get $cv))))
            (local.set $vidx (i32.add (i32.mul (local.get $iu) (i32.const 10)) (local.get $iv)))
            (call $set_vert
              (local.get $vidx)
              (f32.mul (local.get $rad) (local.get $cu))
              (f32.mul (f32.const 0.42) (local.get $sv))
              (f32.mul (local.get $rad) (local.get $su))
            )

            (local.set $iv (i32.add (local.get $iv) (i32.const 1)))
            (br $v_loop)
          )
        )
        (local.set $iu (i32.add (local.get $iu) (i32.const 1)))
        (br $u_loop)
      )
    )

    ;; Torus triangles (320 triangles, outward-facing winding (a, d, c) and (a, c, b))
    (local.set $tidx (i32.const 0))
    (local.set $iu (i32.const 0))
    (block $tu_done
      (loop $tu_loop
        (br_if $tu_done (i32.ge_u (local.get $iu) (i32.const 16)))
        (local.set $iu1 (i32.and (i32.add (local.get $iu) (i32.const 1)) (i32.const 15)))
        (local.set $iv (i32.const 0))
        (block $tv_done
          (loop $tv_loop
            (br_if $tv_done (i32.ge_u (local.get $iv) (i32.const 10)))
            (local.set $iv1 (i32.rem_u (i32.add (local.get $iv) (i32.const 1)) (i32.const 10)))

            (local.set $a (i32.add (i32.mul (local.get $iu) (i32.const 10)) (local.get $iv)))
            (local.set $b (i32.add (i32.mul (local.get $iu1) (i32.const 10)) (local.get $iv)))
            (local.set $c (i32.add (i32.mul (local.get $iu1) (i32.const 10)) (local.get $iv1)))
            (local.set $d (i32.add (i32.mul (local.get $iu) (i32.const 10)) (local.get $iv1)))

            (call $set_tri (local.get $tidx) (local.get $a) (local.get $d) (local.get $c) (i32.const 0))
            (local.set $tidx (i32.add (local.get $tidx) (i32.const 1)))
            (call $set_tri (local.get $tidx) (local.get $a) (local.get $c) (local.get $b) (i32.const 0))
            (local.set $tidx (i32.add (local.get $tidx) (i32.const 1)))

            (local.set $iv (i32.add (local.get $iv) (i32.const 1)))
            (br $tv_loop)
          )
        )
        (local.set $iu (i32.add (local.get $iu) (i32.const 1)))
        (br $tu_loop)
      )
    )

    ;; 2. Interlocking Cube (vertices 160..167, centered at (0.12, -0.04, 0.22), half-extent 0.62)
    (call $set_vert (i32.const 160) (f32.const -0.50) (f32.const -0.66) (f32.const -0.40)) ;; L B F
    (call $set_vert (i32.const 161) (f32.const  0.74) (f32.const -0.66) (f32.const -0.40)) ;; R B F
    (call $set_vert (i32.const 162) (f32.const  0.74) (f32.const  0.58) (f32.const -0.40)) ;; R T F
    (call $set_vert (i32.const 163) (f32.const -0.50) (f32.const  0.58) (f32.const -0.40)) ;; L T F
    (call $set_vert (i32.const 164) (f32.const -0.50) (f32.const -0.66) (f32.const  0.84)) ;; L B K
    (call $set_vert (i32.const 165) (f32.const  0.74) (f32.const -0.66) (f32.const  0.84)) ;; R B K
    (call $set_vert (i32.const 166) (f32.const  0.74) (f32.const  0.58) (f32.const  0.84)) ;; R T K
    (call $set_vert (i32.const 167) (f32.const -0.50) (f32.const  0.58) (f32.const  0.84)) ;; L T K

    ;; Cube 12 triangles (outward normals)
    (call $set_tri (i32.const 320) (i32.const 160) (i32.const 163) (i32.const 162) (i32.const 1))
    (call $set_tri (i32.const 321) (i32.const 160) (i32.const 162) (i32.const 161) (i32.const 1))
    (call $set_tri (i32.const 322) (i32.const 164) (i32.const 165) (i32.const 166) (i32.const 1))
    (call $set_tri (i32.const 323) (i32.const 164) (i32.const 166) (i32.const 167) (i32.const 1))
    (call $set_tri (i32.const 324) (i32.const 164) (i32.const 167) (i32.const 163) (i32.const 1))
    (call $set_tri (i32.const 325) (i32.const 164) (i32.const 163) (i32.const 160) (i32.const 1))
    (call $set_tri (i32.const 326) (i32.const 161) (i32.const 162) (i32.const 166) (i32.const 1))
    (call $set_tri (i32.const 327) (i32.const 161) (i32.const 166) (i32.const 165) (i32.const 1))
    (call $set_tri (i32.const 328) (i32.const 163) (i32.const 167) (i32.const 166) (i32.const 1))
    (call $set_tri (i32.const 329) (i32.const 163) (i32.const 166) (i32.const 162) (i32.const 1))
    (call $set_tri (i32.const 330) (i32.const 164) (i32.const 160) (i32.const 161) (i32.const 1))
    (call $set_tri (i32.const 331) (i32.const 164) (i32.const 161) (i32.const 165) (i32.const 1))
  )

  ;; Clear 128x128 depth buffer to 1.0 and color buffer to dark blueprint background
  (func $clear_buffers
    (local $off i32)
    (local.set $off (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $off) (i32.const 65536)))
        (f32.store offset=0x00000 (local.get $off) (f32.const 1.0))
        (i32.store offset=0x10000 (local.get $off) (i32.const 0xFF1A1410))
        (local.set $off (i32.add (local.get $off) (i32.const 4)))
        (br $loop)
      )
    )
  )

  ;; Transform all vertices with yaw (Y) and pitch (X) rotation + perspective projection
  (func $transform_vertices (param $nverts i32) (param $yaw f32) (param $pitch f32)
    (local $i i32)
    (local $off i32)
    (local $cy f32) (local $sy f32)
    (local $cp f32) (local $sp f32)
    (local $x f32) (local $y f32) (local $z f32)
    (local $x1 f32) (local $z1 f32)
    (local $y2 f32) (local $z2 f32)
    (local $zcam f32) (local $inv_w f32)

    (local.set $cy (call $cos_f32 (local.get $yaw)))
    (local.set $sy (call $sin_f32 (local.get $yaw)))
    (local.set $cp (call $cos_f32 (local.get $pitch)))
    (local.set $sp (call $sin_f32 (local.get $pitch)))

    (local.set $i (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $nverts)))
        (local.set $off (i32.shl (local.get $i) (i32.const 4)))

        (local.set $x (f32.load offset=0x20000 (local.get $off)))
        (local.set $y (f32.load offset=0x20004 (local.get $off)))
        (local.set $z (f32.load offset=0x20008 (local.get $off)))

        ;; Rotate around Y by yaw
        (local.set $x1 (f32.add (f32.mul (local.get $x) (local.get $cy)) (f32.mul (local.get $z) (local.get $sy))))
        (local.set $z1 (f32.sub (f32.mul (local.get $z) (local.get $cy)) (f32.mul (local.get $x) (local.get $sy))))

        ;; Rotate around X by pitch
        (local.set $y2 (f32.sub (f32.mul (local.get $y) (local.get $cp)) (f32.mul (local.get $z1) (local.get $sp))))
        (local.set $z2 (f32.add (f32.mul (local.get $y) (local.get $sp)) (f32.mul (local.get $z1) (local.get $cp))))

        ;; Camera translation + perspective divide
        (local.set $zcam (f32.add (local.get $z2) (f32.const 3.45)))
        (local.set $inv_w (f32.div (f32.const 1.0) (local.get $zcam)))

        (f32.store offset=0x21000 (local.get $off)
          (f32.add (f32.const 64.0) (f32.mul (f32.mul (local.get $x1) (f32.const 112.0)) (local.get $inv_w)))
        )
        (f32.store offset=0x21004 (local.get $off)
          (f32.sub (f32.const 64.0) (f32.mul (f32.mul (local.get $y2) (f32.const 112.0)) (local.get $inv_w)))
        )
        (f32.store offset=0x21008 (local.get $off)
          (f32.mul (f32.sub (local.get $zcam) (f32.const 0.5)) (f32.const 0.16))
        )
        (f32.store offset=0x2100C (local.get $off) (local.get $inv_w))

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)
      )
    )
  )

  ;; Clamp f32 to [0, 127] and convert to i32 safely
  (func $clamp_coord (param $v f32) (result i32)
    (i32.trunc_f32_s (f32.min (f32.max (local.get $v) (f32.const 0.0)) (f32.const 127.0)))
  )

  ;; Clamp f32 to [0, 255] and convert to i32 safely
  (func $clamp_u8 (param $v f32) (result i32)
    (i32.trunc_f32_s (f32.min (f32.max (local.get $v) (f32.const 0.0)) (f32.const 255.0)))
  )

  ;; Pass 1: Depth-only pre-pass rasterizer (writes closest surface Z per pixel)
  (func $raster_depth_prepass (param $ntris i32)
    (local $t i32) (local $toff i32)
    (local $o0 i32) (local $o1 i32) (local $o2 i32)
    (local $x0 f32) (local $y0 f32) (local $z0 f32)
    (local $x1 f32) (local $y1 f32) (local $z1 f32)
    (local $x2 f32) (local $y2 f32) (local $z2 f32)
    (local $area2 f32) (local $inv_area f32)
    (local $minx i32) (local $maxx i32) (local $miny i32) (local $maxy i32)
    (local $px i32) (local $py i32)
    (local $fx f32) (local $fy f32)
    (local $e0 f32) (local $e1 f32) (local $e2 f32)
    (local $z f32) (local $p_off i32)

    (local.set $t (i32.const 0))
    (block $tri_done
      (loop $tri_loop
        (br_if $tri_done (i32.ge_u (local.get $t) (local.get $ntris)))
        (local.set $toff (i32.shl (local.get $t) (i32.const 4)))

        (local.set $o0 (i32.shl (i32.load offset=0x22000 (local.get $toff)) (i32.const 4)))
        (local.set $o1 (i32.shl (i32.load offset=0x22004 (local.get $toff)) (i32.const 4)))
        (local.set $o2 (i32.shl (i32.load offset=0x22008 (local.get $toff)) (i32.const 4)))

        (local.set $x0 (f32.load offset=0x21000 (local.get $o0)))
        (local.set $y0 (f32.load offset=0x21004 (local.get $o0)))
        (local.set $z0 (f32.load offset=0x21008 (local.get $o0)))
        (local.set $x1 (f32.load offset=0x21000 (local.get $o1)))
        (local.set $y1 (f32.load offset=0x21004 (local.get $o1)))
        (local.set $z1 (f32.load offset=0x21008 (local.get $o1)))
        (local.set $x2 (f32.load offset=0x21000 (local.get $o2)))
        (local.set $y2 (f32.load offset=0x21004 (local.get $o2)))
        (local.set $z2 (f32.load offset=0x21008 (local.get $o2)))

        ;; Signed 2x screen area (back-face cull if <= 1e-4)
        (local.set $area2
          (f32.sub
            (f32.mul (f32.sub (local.get $x1) (local.get $x0)) (f32.sub (local.get $y2) (local.get $y0)))
            (f32.mul (f32.sub (local.get $y1) (local.get $y0)) (f32.sub (local.get $x2) (local.get $x0)))
          )
        )

        (if (f32.gt (local.get $area2) (f32.const 1e-4))
          (then
            (local.set $inv_area (f32.div (f32.const 1.0) (local.get $area2)))

            (local.set $minx (call $clamp_coord (f32.floor (f32.min (local.get $x0) (f32.min (local.get $x1) (local.get $x2))))))
            (local.set $maxx (call $clamp_coord (f32.ceil  (f32.max (local.get $x0) (f32.max (local.get $x1) (local.get $x2))))))
            (local.set $miny (call $clamp_coord (f32.floor (f32.min (local.get $y0) (f32.min (local.get $y1) (local.get $y2))))))
            (local.set $maxy (call $clamp_coord (f32.ceil  (f32.max (local.get $y0) (f32.max (local.get $y1) (local.get $y2))))))

            (local.set $py (local.get $miny))
            (block $y_done
              (loop $y_loop
                (br_if $y_done (i32.gt_s (local.get $py) (local.get $maxy)))
                (local.set $fy (f32.add (f32.convert_i32_s (local.get $py)) (f32.const 0.5)))

                (local.set $px (local.get $minx))
                (block $x_done
                  (loop $x_loop
                    (br_if $x_done (i32.gt_s (local.get $px) (local.get $maxx)))
                    (local.set $fx (f32.add (f32.convert_i32_s (local.get $px)) (f32.const 0.5)))

                    (local.set $e0
                      (f32.sub
                        (f32.mul (f32.sub (local.get $x2) (local.get $x1)) (f32.sub (local.get $fy) (local.get $y1)))
                        (f32.mul (f32.sub (local.get $y2) (local.get $y1)) (f32.sub (local.get $fx) (local.get $x1)))
                      )
                    )
                    (if (f32.ge (local.get $e0) (f32.const 0.0))
                      (then
                        (local.set $e1
                          (f32.sub
                            (f32.mul (f32.sub (local.get $x0) (local.get $x2)) (f32.sub (local.get $fy) (local.get $y2)))
                            (f32.mul (f32.sub (local.get $y0) (local.get $y2)) (f32.sub (local.get $fx) (local.get $x2)))
                          )
                        )
                        (if (f32.ge (local.get $e1) (f32.const 0.0))
                          (then
                            (local.set $e2
                              (f32.sub
                                (f32.mul (f32.sub (local.get $x1) (local.get $x0)) (f32.sub (local.get $fy) (local.get $y0)))
                                (f32.mul (f32.sub (local.get $y1) (local.get $y0)) (f32.sub (local.get $fx) (local.get $x0)))
                              )
                            )
                            (if (f32.ge (local.get $e2) (f32.const 0.0))
                              (then
                                (local.set $z
                                  (f32.mul
                                    (f32.add
                                      (f32.add
                                        (f32.mul (local.get $e0) (local.get $z0))
                                        (f32.mul (local.get $e1) (local.get $z1))
                                      )
                                      (f32.mul (local.get $e2) (local.get $z2))
                                    )
                                    (local.get $inv_area)
                                  )
                                )
                                (local.set $p_off (i32.shl (i32.add (i32.shl (local.get $py) (i32.const 7)) (local.get $px)) (i32.const 2)))
                                (if (i32.and
                                      (f32.gt (local.get $z) (f32.const 0.0))
                                      (f32.lt (local.get $z) (f32.load offset=0x00000 (local.get $p_off)))
                                    )
                                  (then
                                    (f32.store offset=0x00000 (local.get $p_off) (local.get $z))
                                  )
                                )
                              )
                            )
                          )
                        )
                      )
                    )

                    (local.set $px (i32.add (local.get $px) (i32.const 1)))
                    (br $x_loop)
                  )
                )
                (local.set $py (i32.add (local.get $py) (i32.const 1)))
                (br $y_loop)
              )
            )
          )
        )

        (local.set $t (i32.add (local.get $t) (i32.const 1)))
        (br $tri_loop)
      )
    )
  )

  ;; Pass 2: Barycentric fwidth anti-aliased wireframe + hidden-line depth cull pass
  (func $raster_wireframe_pass (param $ntris i32) (result i32)
    (local $t i32) (local $toff i32) (local $obj i32)
    (local $o0 i32) (local $o1 i32) (local $o2 i32)
    (local $x0 f32) (local $y0 f32) (local $z0 f32)
    (local $x1 f32) (local $y1 f32) (local $z1 f32)
    (local $x2 f32) (local $y2 f32) (local $z2 f32)
    (local $area2 f32) (local $inv_area f32)
    ;; Analytical fwidth(b_k) = |db_k/dx| + |db_k/dy| for each barycentric coordinate
    (local $fw0 f32) (local $fw1 f32) (local $fw2 f32)
    (local $minx i32) (local $maxx i32) (local $miny i32) (local $maxy i32)
    (local $px i32) (local $py i32)
    (local $fx f32) (local $fy f32)
    (local $e0 f32) (local $e1 f32) (local $e2 f32)
    (local $b0 f32) (local $b1 f32) (local $b2 f32)
    (local $z f32) (local $p_off i32)
    (local $dmin f32) (local $st f32) (local $wire f32) (local $cue f32)
    (local $rf f32) (local $gf f32) (local $bf f32)
    (local $r i32) (local $g i32) (local $b i32)
    (local $visible_pixels i32)

    (local.set $visible_pixels (i32.const 0))
    (local.set $t (i32.const 0))
    (block $tri_done
      (loop $tri_loop
        (br_if $tri_done (i32.ge_u (local.get $t) (local.get $ntris)))
        (local.set $toff (i32.shl (local.get $t) (i32.const 4)))

        (local.set $o0 (i32.shl (i32.load offset=0x22000 (local.get $toff)) (i32.const 4)))
        (local.set $o1 (i32.shl (i32.load offset=0x22004 (local.get $toff)) (i32.const 4)))
        (local.set $o2 (i32.shl (i32.load offset=0x22008 (local.get $toff)) (i32.const 4)))
        (local.set $obj (i32.load offset=0x2200C (local.get $toff)))

        (local.set $x0 (f32.load offset=0x21000 (local.get $o0)))
        (local.set $y0 (f32.load offset=0x21004 (local.get $o0)))
        (local.set $z0 (f32.load offset=0x21008 (local.get $o0)))
        (local.set $x1 (f32.load offset=0x21000 (local.get $o1)))
        (local.set $y1 (f32.load offset=0x21004 (local.get $o1)))
        (local.set $z1 (f32.load offset=0x21008 (local.get $o1)))
        (local.set $x2 (f32.load offset=0x21000 (local.get $o2)))
        (local.set $y2 (f32.load offset=0x21004 (local.get $o2)))
        (local.set $z2 (f32.load offset=0x21008 (local.get $o2)))

        (local.set $area2
          (f32.sub
            (f32.mul (f32.sub (local.get $x1) (local.get $x0)) (f32.sub (local.get $y2) (local.get $y0)))
            (f32.mul (f32.sub (local.get $y1) (local.get $y0)) (f32.sub (local.get $x2) (local.get $x0)))
          )
        )

        (if (f32.gt (local.get $area2) (f32.const 1e-4))
          (then
            (local.set $inv_area (f32.div (f32.const 1.0) (local.get $area2)))

            ;; Analytical screen-space fwidth(b_k) = (|dy_edge| + |dx_edge|) / area2
            (local.set $fw0
              (f32.max (f32.const 1e-6)
                (f32.mul
                  (f32.add (f32.abs (f32.sub (local.get $y2) (local.get $y1))) (f32.abs (f32.sub (local.get $x2) (local.get $x1))))
                  (local.get $inv_area)
                )
              )
            )
            (local.set $fw1
              (f32.max (f32.const 1e-6)
                (f32.mul
                  (f32.add (f32.abs (f32.sub (local.get $y0) (local.get $y2))) (f32.abs (f32.sub (local.get $x0) (local.get $x2))))
                  (local.get $inv_area)
                )
              )
            )
            (local.set $fw2
              (f32.max (f32.const 1e-6)
                (f32.mul
                  (f32.add (f32.abs (f32.sub (local.get $y1) (local.get $y0))) (f32.abs (f32.sub (local.get $x1) (local.get $x0))))
                  (local.get $inv_area)
                )
              )
            )

            (local.set $minx (call $clamp_coord (f32.floor (f32.min (local.get $x0) (f32.min (local.get $x1) (local.get $x2))))))
            (local.set $maxx (call $clamp_coord (f32.ceil  (f32.max (local.get $x0) (f32.max (local.get $x1) (local.get $x2))))))
            (local.set $miny (call $clamp_coord (f32.floor (f32.min (local.get $y0) (f32.min (local.get $y1) (local.get $y2))))))
            (local.set $maxy (call $clamp_coord (f32.ceil  (f32.max (local.get $y0) (f32.max (local.get $y1) (local.get $y2))))))

            (local.set $py (local.get $miny))
            (block $y_done
              (loop $y_loop
                (br_if $y_done (i32.gt_s (local.get $py) (local.get $maxy)))
                (local.set $fy (f32.add (f32.convert_i32_s (local.get $py)) (f32.const 0.5)))

                (local.set $px (local.get $minx))
                (block $x_done
                  (loop $x_loop
                    (br_if $x_done (i32.gt_s (local.get $px) (local.get $maxx)))
                    (local.set $fx (f32.add (f32.convert_i32_s (local.get $px)) (f32.const 0.5)))

                    (local.set $e0
                      (f32.sub
                        (f32.mul (f32.sub (local.get $x2) (local.get $x1)) (f32.sub (local.get $fy) (local.get $y1)))
                        (f32.mul (f32.sub (local.get $y2) (local.get $y1)) (f32.sub (local.get $fx) (local.get $x1)))
                      )
                    )
                    (if (f32.ge (local.get $e0) (f32.const 0.0))
                      (then
                        (local.set $e1
                          (f32.sub
                            (f32.mul (f32.sub (local.get $x0) (local.get $x2)) (f32.sub (local.get $fy) (local.get $y2)))
                            (f32.mul (f32.sub (local.get $y0) (local.get $y2)) (f32.sub (local.get $fx) (local.get $x2)))
                          )
                        )
                        (if (f32.ge (local.get $e1) (f32.const 0.0))
                          (then
                            (local.set $e2
                              (f32.sub
                                (f32.mul (f32.sub (local.get $x1) (local.get $x0)) (f32.sub (local.get $fy) (local.get $y0)))
                                (f32.mul (f32.sub (local.get $y1) (local.get $y0)) (f32.sub (local.get $fx) (local.get $x0)))
                              )
                            )
                            (if (f32.ge (local.get $e2) (f32.const 0.0))
                              (then
                                (local.set $b0 (f32.mul (local.get $e0) (local.get $inv_area)))
                                (local.set $b1 (f32.mul (local.get $e1) (local.get $inv_area)))
                                (local.set $b2 (f32.mul (local.get $e2) (local.get $inv_area)))

                                (local.set $z
                                  (f32.add
                                    (f32.add
                                      (f32.mul (local.get $b0) (local.get $z0))
                                      (f32.mul (local.get $b1) (local.get $z1))
                                    )
                                    (f32.mul (local.get $b2) (local.get $z2))
                                  )
                                )
                                (local.set $p_off (i32.shl (i32.add (i32.shl (local.get $py) (i32.const 7)) (local.get $px)) (i32.const 2)))

                                ;; Hidden-line visibility test against depth pre-pass (+ small depth bias)
                                (if (f32.le (local.get $z) (f32.add (f32.load offset=0x00000 (local.get $p_off)) (f32.const 0.0025)))
                                  (then
                                    (local.set $visible_pixels (i32.add (local.get $visible_pixels) (i32.const 1)))

                                    ;; Pixel-space edge distance: d_k = b_k / fwidth(b_k)
                                    (local.set $dmin
                                      (f32.min
                                        (f32.div (local.get $b0) (local.get $fw0))
                                        (f32.min
                                          (f32.div (local.get $b1) (local.get $fw1))
                                          (f32.div (local.get $b2) (local.get $fw2))
                                        )
                                      )
                                    )

                                    ;; Cubic Hermite smoothstep(0.0, 1.35, dmin) -> wire = 1 - s
                                    (local.set $st
                                      (f32.min (f32.const 1.0)
                                        (f32.max (f32.const 0.0) (f32.mul (local.get $dmin) (f32.const 0.74074074)))
                                      )
                                    )
                                    (local.set $wire
                                      (f32.sub (f32.const 1.0)
                                        (f32.mul
                                          (f32.mul (local.get $st) (local.get $st))
                                          (f32.sub (f32.const 3.0) (f32.mul (f32.const 2.0) (local.get $st)))
                                        )
                                      )
                                    )

                                    ;; Depth cueing factor in [0.25, 1.0]
                                    (local.set $cue
                                      (f32.min (f32.const 1.0)
                                        (f32.max (f32.const 0.25) (f32.sub (f32.const 1.25) (f32.mul (local.get $z) (f32.const 1.1))))
                                      )
                                    )

                                    ;; Shade torus (cyan-white lines) vs cube (amber-gold lines)
                                    (if (i32.eqz (local.get $obj))
                                      (then
                                        (local.set $rf (f32.mul (f32.add (f32.const 24.0) (f32.mul (local.get $wire) (f32.const 196.0))) (local.get $cue)))
                                        (local.set $gf (f32.mul (f32.add (f32.const 38.0) (f32.mul (local.get $wire) (f32.const 212.0))) (local.get $cue)))
                                        (local.set $bf (f32.mul (f32.add (f32.const 56.0) (f32.mul (local.get $wire) (f32.const 199.0))) (local.get $cue)))
                                      )
                                      (else
                                        (local.set $rf (f32.mul (f32.add (f32.const 44.0) (f32.mul (local.get $wire) (f32.const 211.0))) (local.get $cue)))
                                        (local.set $gf (f32.mul (f32.add (f32.const 32.0) (f32.mul (local.get $wire) (f32.const 176.0))) (local.get $cue)))
                                        (local.set $bf (f32.mul (f32.add (f32.const 22.0) (f32.mul (local.get $wire) (f32.const  92.0))) (local.get $cue)))
                                      )
                                    )

                                    (local.set $r (call $clamp_u8 (local.get $rf)))
                                    (local.set $g (call $clamp_u8 (local.get $gf)))
                                    (local.set $b (call $clamp_u8 (local.get $bf)))

                                    ;; Pack RGBA8: 0xFF000000 | (b << 16) | (g << 8) | r
                                    (i32.store offset=0x10000 (local.get $p_off)
                                      (i32.or
                                        (i32.const 0xFF000000)
                                        (i32.or
                                          (i32.shl (local.get $b) (i32.const 16))
                                          (i32.or (i32.shl (local.get $g) (i32.const 8)) (local.get $r))
                                        )
                                      )
                                    )
                                  )
                                )
                              )
                            )
                          )
                        )
                      )
                    )

                    (local.set $px (i32.add (local.get $px) (i32.const 1)))
                    (br $x_loop)
                  )
                )
                (local.set $py (i32.add (local.get $py) (i32.const 1)))
                (br $y_loop)
              )
            )
          )
        )

        (local.set $t (i32.add (local.get $t) (i32.const 1)))
        (br $tri_loop)
      )
    )
    (local.get $visible_pixels)
  )

  ;; Fold 128x128 RGBA color buffer + depth buffer into FNV-1a 64-bit hash
  (func $hash_framebuffer (param $hash i64) (result i64)
    (local $off i32)
    (local $c i64)
    (local $d i64)
    (local.set $off (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $off) (i32.const 65536)))
        (local.set $c (i64.extend_i32_u (i32.load offset=0x10000 (local.get $off))))
        (local.set $d (i64.extend_i32_u (i32.reinterpret_f32 (f32.add (f32.load offset=0x00000 (local.get $off)) (f32.const 0.0)))))
        (local.set $hash (call $fnv1a_u64 (local.get $hash) (i64.or (i64.shl (local.get $c) (i64.const 32)) (local.get $d))))
        (local.set $off (i32.add (local.get $off) (i32.const 4)))
        (br $loop)
      )
    )
    (local.get $hash)
  )

  ;; Render one camera view: clear -> transform -> depth pre-pass -> hidden-line wireframe pass -> hash
  (func $render_view (param $yaw f32) (param $pitch f32) (param $hash i64) (result i64)
    (local $vis i32)
    (call $clear_buffers)
    (call $transform_vertices (i32.const 168) (local.get $yaw) (local.get $pitch))
    (call $raster_depth_prepass (i32.const 332))
    (local.set $vis (call $raster_wireframe_pass (i32.const 332)))
    (local.set $hash (call $fnv1a_u64 (local.get $hash) (i64.extend_i32_u (local.get $vis))))
    (call $hash_framebuffer (local.get $hash))
  )

  ;; Exported pure idempotent benchmark entrypoint
  (func (export "benchmark") (result i64)
    (local $hash i64)
    ;; FNV-1a 64-bit offset basis 14695981039346656037
    (local.set $hash (i64.const -3750763034362895579))

    (call $build_scene)
    (local.set $hash (call $render_view (f32.const 0.48) (f32.const 0.56) (local.get $hash)))
    (local.set $hash (call $render_view (f32.const 1.42) (f32.const -0.44) (local.get $hash)))
    (local.set $hash (call $render_view (f32.const 2.35) (f32.const 0.78) (local.get $hash)))

    (local.get $hash)
  )
)
