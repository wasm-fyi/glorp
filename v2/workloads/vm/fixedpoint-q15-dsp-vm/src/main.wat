(module
  (memory (export "memory") 1)

  ;; Memory map:
  ;;   0x0000..0x001F : VM registers r0..r7 (8 x i32)
  ;;   0x0020..0x003F : Controller state channels st0..st7 (8 x i32)
  ;;   0x0040         : sat_flag (i32)
  ;;   0x0044         : sat_count (i32)
  ;;   0x0048         : insn_count (i32)
  ;;   0x004C         : pwm_accum (i32)
  ;;   0x0100..0x01FF : Program A bytecode (Anti-windup Q15/Q31 PID Controller)
  ;;   0x0200..0x02FF : Program B bytecode (2nd-order Q15/Q31 Biquad IIR Filter)
  ;;   0x0400..0x043F : ADC f64 input channels ch0..ch7 (8 x f64)
  ;;   0x0500..0x053F : DAC f64 output channels ch0..ch7 (8 x f64)
  ;;   0x0600..0x067F : Coefficient table coef0..coef31 (32 x i32)
  ;;   0x1000..0x1FFF : Telemetry trace buffer (1024 x i32)

  ;; Helper: clear 64-byte VM register/state/status block (idempotency)
  (func $vm_reset_state
    (local $p i32)
    (local.set $p (i32.const 0))
    (loop $clr
      (i64.store (local.get $p) (i64.const 0))
      (local.set $p (i32.add (local.get $p) (i32.const 8)))
      (br_if $clr (i32.lt_u (local.get $p) (i32.const 80)))
    )
    ;; Zero ADC & DAC blocks
    (local.set $p (i32.const 0x0400))
    (loop $clr_io
      (i64.store (local.get $p) (i64.const 0))
      (i64.store (i32.add (local.get $p) (i32.const 0x0100)) (i64.const 0))
      (local.set $p (i32.add (local.get $p) (i32.const 8)))
      (br_if $clr_io (i32.lt_u (local.get $p) (i32.const 0x0440)))
    )
  )

  ;; Helper: saturate i32 to Q15 [-32768, 32767] using sign-extension clamping
  (func $sat_q15 (param $v i32) (result i32)
    (if (i32.gt_s (local.get $v) (i32.const 32767))
      (then
        (i32.store (i32.const 0x40) (i32.const 1))
        (i32.store (i32.const 0x44) (i32.add (i32.load (i32.const 0x44)) (i32.const 1)))
        (return (i32.const 32767))
      )
    )
    (if (i32.lt_s (local.get $v) (i32.const -32768))
      (then
        (i32.store (i32.const 0x40) (i32.const 1))
        (i32.store (i32.const 0x44) (i32.add (i32.load (i32.const 0x44)) (i32.const 1)))
        (return (i32.const -32768))
      )
    )
    (i32.extend16_s (local.get $v))
  )

  ;; Helper: saturate i64 to Q31 [-2147483648, 2147483647]
  (func $sat_q31_from_i64 (param $v i64) (result i32)
    (if (i64.gt_s (local.get $v) (i64.const 2147483647))
      (then
        (i32.store (i32.const 0x40) (i32.const 1))
        (i32.store (i32.const 0x44) (i32.add (i32.load (i32.const 0x44)) (i32.const 1)))
        (return (i32.const 2147483647))
      )
    )
    (if (i64.lt_s (local.get $v) (i64.const -2147483648))
      (then
        (i32.store (i32.const 0x40) (i32.const 1))
        (i32.store (i32.const 0x44) (i32.add (i32.load (i32.const 0x44)) (i32.const 1)))
        (return (i32.const -2147483648))
      )
    )
    (i32.wrap_i64 (local.get $v))
  )

  ;; Helper: emit 32-bit instruction [op:8 | rd:4 | ra:4 | imm16:16]
  (func $emit (param $base i32) (param $idx i32) (param $op i32) (param $rd i32) (param $ra i32) (param $imm i32)
    (i32.store
      (i32.add (local.get $base) (i32.shl (local.get $idx) (i32.const 2)))
      (i32.or
        (i32.or
          (i32.shl (i32.and (local.get $op) (i32.const 0xFF)) (i32.const 24))
          (i32.shl (i32.and (local.get $rd) (i32.const 0x07)) (i32.const 20))
        )
        (i32.or
          (i32.shl (i32.and (local.get $ra) (i32.const 0x07)) (i32.const 16))
          (i32.and (local.get $imm) (i32.const 0xFFFF))
        )
      )
    )
  )

  ;; Load coefficients and assemble Program A (PID) & Program B (Biquad DSP)
  (func $init_programs
    ;; --- Coefficients at 0x0600 ---
    ;; PID gains (Q15 / Q12 scaled):
    ;; coef[0] = Kp (Q15: 0.72 -> 23593)
    ;; coef[1] = Ki (Q15: 0.14 -> 4588)
    ;; coef[2] = Kd (Q15: 0.28 -> 9175)
    ;; coef[3] = Deriv filter alpha (Q15: 0.35 -> 11469)
    ;; coef[4] = 1 - alpha (Q15: 0.65 -> 21299)
    ;; coef[5] = Feedforward gain (Q15: 0.18 -> 5898)
    ;; coef[6] = Anti-windup back-calc decay (Q15: 0.90 -> 29491)
    (i32.store (i32.const 0x0600) (i32.const 23593))
    (i32.store (i32.const 0x0604) (i32.const 4588))
    (i32.store (i32.const 0x0608) (i32.const 9175))
    (i32.store (i32.const 0x060C) (i32.const 11469))
    (i32.store (i32.const 0x0610) (i32.const 21299))
    (i32.store (i32.const 0x0614) (i32.const 5898))
    (i32.store (i32.const 0x0618) (i32.const 29491))

    ;; Biquad IIR Low-Pass coefficients (Q15, normalized Butterworth fc=0.12*fs):
    ;; coef[8]  = b0 =  2209  (+0.067455)
    ;; coef[9]  = b1 =  4419  (+0.134911)
    ;; coef[10] = b2 =  2209  (+0.067455)
    ;; coef[11] = -a1 = 37453 -> stored as Q14 (+1.14298 -> 18727 in Q14, or split as Q15 +16384*1.143 -> use two Q15 halves: +18726 each!)
    ;; Wait: represent -a1 = +1.14298 cleanly as two Q15 terms: coef[11]=18726 (+0.57149), coef[12]=18727 (+0.57149)
    ;; coef[13] = -a2 = -13527 (-0.412802 in Q15)
    (i32.store (i32.const 0x0620) (i32.const 2209))
    (i32.store (i32.const 0x0624) (i32.const 4419))
    (i32.store (i32.const 0x0628) (i32.const 2209))
    (i32.store (i32.const 0x062C) (i32.const 18726))
    (i32.store (i32.const 0x0630) (i32.const 18727))
    (i32.store (i32.const 0x0634) (i32.const -13527))

    ;; ================================================================
    ;; Program A (0x0100): Anti-Windup Q15/Q31 PID Control Tick
    ;; Inputs:  ADC ch0 = setpoint, ADC ch1 = plant output, ADC ch2 = feedforward
    ;; State:   st0 = integrator (Q31), st1 = prev_error (Q15), st2 = deriv_filt (Q15)
    ;; Outputs: DAC ch0 = clamped actuator command (Q15 -> f64)
    ;;          DAC ch1 = error telemetry (Q15 -> f64)
    ;; ================================================================
    ;; 0: CLR_SAT
    (call $emit (i32.const 0x0100) (i32.const 0)  (i32.const 0x13) (i32.const 0) (i32.const 0) (i32.const 0))
    ;; 1: ADC_Q15 r0 <- ch0 (setpoint)
    (call $emit (i32.const 0x0100) (i32.const 1)  (i32.const 0x01) (i32.const 0) (i32.const 0) (i32.const 0))
    ;; 2: ADC_Q15 r1 <- ch1 (measurement, may clip -> triggers saturating-float-to-int!)
    (call $emit (i32.const 0x0100) (i32.const 2)  (i32.const 0x01) (i32.const 1) (i32.const 1) (i32.const 0))
    ;; 3: Q15_SUB_SAT r2 = r0 - r1 (error)
    (call $emit (i32.const 0x0100) (i32.const 3)  (i32.const 0x0A) (i32.const 2) (i32.const 0) (i32.shl (i32.const 1) (i32.const 12)))
    ;; 4: DAC_Q15 ch1 <- r2 (error telemetry + PWM checksum mix)
    (call $emit (i32.const 0x0100) (i32.const 4)  (i32.const 0x03) (i32.const 1) (i32.const 2) (i32.const 0))
    ;; 5: LD_COEF r3 <- coef[0] (Kp)
    (call $emit (i32.const 0x0100) (i32.const 5)  (i32.const 0x06) (i32.const 3) (i32.const 0) (i32.const 0))
    ;; 6: Q15_MUL_RND r4 = r2 * r3 (P term)
    (call $emit (i32.const 0x0100) (i32.const 6)  (i32.const 0x0B) (i32.const 4) (i32.const 2) (i32.shl (i32.const 3) (i32.const 12)))
    ;; 7: LD_ST r5 <- st0 (Q31 integrator)
    (call $emit (i32.const 0x0100) (i32.const 7)  (i32.const 0x07) (i32.const 5) (i32.const 0) (i32.const 0))
    ;; 8: LD_COEF r3 <- coef[1] (Ki)
    (call $emit (i32.const 0x0100) (i32.const 8)  (i32.const 0x06) (i32.const 3) (i32.const 0) (i32.const 1))
    ;; 9: Q31_MAC r5 += r2 * r3 (Q15*Q15 -> Q30/Q31 integrator update, mode=0)
    (call $emit (i32.const 0x0100) (i32.const 9)  (i32.const 0x0C) (i32.const 5) (i32.const 2) (i32.shl (i32.const 3) (i32.const 12)))
    ;; 10: Q31_TO_Q15 r6 = r5 >> 15 (I term Q15)
    (call $emit (i32.const 0x0100) (i32.const 10) (i32.const 0x0E) (i32.const 6) (i32.const 5) (i32.const 15))
    ;; 11: CLAMP_Q15 r6 = clamp(r6, +-20000) (anti-windup I limit)
    (call $emit (i32.const 0x0100) (i32.const 11) (i32.const 0x0F) (i32.const 6) (i32.const 6) (i32.const 20000))
    ;; 12: LD_ST r7 <- st1 (prev_error)
    (call $emit (i32.const 0x0100) (i32.const 12) (i32.const 0x07) (i32.const 7) (i32.const 0) (i32.const 1))
    ;; 13: ST_ST st1 <- r2 (save current error)
    (call $emit (i32.const 0x0100) (i32.const 13) (i32.const 0x08) (i32.const 0) (i32.const 2) (i32.const 1))
    ;; 14: Q15_SUB_SAT r7 = r2 - r7 (raw derivative d_err)
    (call $emit (i32.const 0x0100) (i32.const 14) (i32.const 0x0A) (i32.const 7) (i32.const 2) (i32.shl (i32.const 7) (i32.const 12)))
    ;; 15: LD_COEF r3 <- coef[3] (alpha)
    (call $emit (i32.const 0x0100) (i32.const 15) (i32.const 0x06) (i32.const 3) (i32.const 0) (i32.const 3))
    ;; 16: Q15_MUL_RND r7 = r7 * r3
    (call $emit (i32.const 0x0100) (i32.const 16) (i32.const 0x0B) (i32.const 7) (i32.const 7) (i32.shl (i32.const 3) (i32.const 12)))
    ;; 17: LD_ST r0 <- st2 (prev deriv_filt)
    (call $emit (i32.const 0x0100) (i32.const 17) (i32.const 0x07) (i32.const 0) (i32.const 0) (i32.const 2))
    ;; 18: LD_COEF r3 <- coef[4] (1 - alpha)
    (call $emit (i32.const 0x0100) (i32.const 18) (i32.const 0x06) (i32.const 3) (i32.const 0) (i32.const 4))
    ;; 19: Q15_MUL_RND r0 = r0 * r3
    (call $emit (i32.const 0x0100) (i32.const 19) (i32.const 0x0B) (i32.const 0) (i32.const 0) (i32.shl (i32.const 3) (i32.const 12)))
    ;; 20: Q15_ADD_SAT r7 = r7 + r0 (filtered derivative)
    (call $emit (i32.const 0x0100) (i32.const 20) (i32.const 0x09) (i32.const 7) (i32.const 7) (i32.shl (i32.const 0) (i32.const 12)))
    ;; 21: ST_ST st2 <- r7 (save deriv_filt)
    (call $emit (i32.const 0x0100) (i32.const 21) (i32.const 0x08) (i32.const 0) (i32.const 7) (i32.const 2))
    ;; 22: LD_COEF r3 <- coef[2] (Kd)
    (call $emit (i32.const 0x0100) (i32.const 22) (i32.const 0x06) (i32.const 3) (i32.const 0) (i32.const 2))
    ;; 23: Q15_MUL_RND r7 = r7 * r3 (D term)
    (call $emit (i32.const 0x0100) (i32.const 23) (i32.const 0x0B) (i32.const 7) (i32.const 7) (i32.shl (i32.const 3) (i32.const 12)))
    ;; 24: ADC_Q15 r0 <- ch2 (feedforward)
    (call $emit (i32.const 0x0100) (i32.const 24) (i32.const 0x01) (i32.const 0) (i32.const 2) (i32.const 0))
    ;; 25: LD_COEF r3 <- coef[5] (Kff)
    (call $emit (i32.const 0x0100) (i32.const 25) (i32.const 0x06) (i32.const 3) (i32.const 0) (i32.const 5))
    ;; 26: Q15_MUL_RND r0 = r0 * r3 (FF term)
    (call $emit (i32.const 0x0100) (i32.const 26) (i32.const 0x0B) (i32.const 0) (i32.const 0) (i32.shl (i32.const 3) (i32.const 12)))
    ;; 27: CLR_SAT (track output saturation specifically for anti-windup!)
    (call $emit (i32.const 0x0100) (i32.const 27) (i32.const 0x13) (i32.const 0) (i32.const 0) (i32.const 0))
    ;; 28: Q15_ADD_SAT r4 = r4 + r6 (P + I)
    (call $emit (i32.const 0x0100) (i32.const 28) (i32.const 0x09) (i32.const 4) (i32.const 4) (i32.shl (i32.const 6) (i32.const 12)))
    ;; 29: Q15_ADD_SAT r4 = r4 + r7 (P + I + D)
    (call $emit (i32.const 0x0100) (i32.const 29) (i32.const 0x09) (i32.const 4) (i32.const 4) (i32.shl (i32.const 7) (i32.const 12)))
    ;; 30: Q15_ADD_SAT r4 = r4 + r0 (P + I + D + FF)
    (call $emit (i32.const 0x0100) (i32.const 30) (i32.const 0x09) (i32.const 4) (i32.const 4) (i32.shl (i32.const 0) (i32.const 12)))
    ;; 31: CLAMP_Q15 r4 = clamp(r4, +-28000) (actuator saturation limit)
    (call $emit (i32.const 0x0100) (i32.const 31) (i32.const 0x0F) (i32.const 4) (i32.const 4) (i32.const 28000))
    ;; 32: BR_SAT -> 35 (if actuator saturated, apply anti-windup decay to integrator instead of saving raw r5!)
    (call $emit (i32.const 0x0100) (i32.const 32) (i32.const 0x12) (i32.const 0) (i32.const 0) (i32.const 35))
    ;; 33: ST_ST st0 <- r5 (normal path: commit updated Q31 integrator)
    (call $emit (i32.const 0x0100) (i32.const 33) (i32.const 0x08) (i32.const 0) (i32.const 5) (i32.const 0))
    ;; 34: DAC_Q15 ch0 <- r4 & HALT at 39
    (call $emit (i32.const 0x0100) (i32.const 34) (i32.const 0x03) (i32.const 0) (i32.const 4) (i32.const 0))
    (call $emit (i32.const 0x0100) (i32.const 39) (i32.const 0xFF) (i32.const 0) (i32.const 0) (i32.const 0))
    ;; Wait: if normal path falls through 34 -> 35, put HALT at 35 and anti-windup at 36!
    ;; Let's overwrite 32, 35..39 cleanly:
    ;; 32: BR_SAT -> 36
    (call $emit (i32.const 0x0100) (i32.const 32) (i32.const 0x12) (i32.const 0) (i32.const 0) (i32.const 36))
    ;; 35: HALT (end normal path)
    (call $emit (i32.const 0x0100) (i32.const 35) (i32.const 0xFF) (i32.const 0) (i32.const 0) (i32.const 0))
    ;; 36: Anti-windup path: LD_COEF r3 <- coef[6] (0.90 decay)
    (call $emit (i32.const 0x0100) (i32.const 36) (i32.const 0x06) (i32.const 3) (i32.const 0) (i32.const 6))
    ;; 37: Q15_MUL_RND r6 = r6 * r3 (decay I Q15)
    (call $emit (i32.const 0x0100) (i32.const 37) (i32.const 0x0B) (i32.const 6) (i32.const 6) (i32.shl (i32.const 3) (i32.const 12)))
    ;; 38: LDI_S16 r5 = 0; Q31_MAC r5 += r6 * 32767 (scale decayed I back to Q31) -> simpler: SHL_Q31 via LDI_S16 r3=32767
    (call $emit (i32.const 0x0100) (i32.const 38) (i32.const 0x04) (i32.const 5) (i32.const 0) (i32.const 0))
    (call $emit (i32.const 0x0100) (i32.const 39) (i32.const 0x04) (i32.const 3) (i32.const 0) (i32.const 32767))
    (call $emit (i32.const 0x0100) (i32.const 40) (i32.const 0x0C) (i32.const 5) (i32.const 6) (i32.shl (i32.const 3) (i32.const 12)))
    ;; 41: ST_ST st0 <- r5 (store anti-windup decayed integrator)
    (call $emit (i32.const 0x0100) (i32.const 41) (i32.const 0x08) (i32.const 0) (i32.const 5) (i32.const 0))
    ;; 42: DAC_Q15 ch0 <- r4
    (call $emit (i32.const 0x0100) (i32.const 42) (i32.const 0x03) (i32.const 0) (i32.const 4) (i32.const 0))
    ;; 43: HALT
    (call $emit (i32.const 0x0100) (i32.const 43) (i32.const 0xFF) (i32.const 0) (i32.const 0) (i32.const 0))

    ;; ================================================================
    ;; Program B (0x0200): 2nd-Order Q15/Q31 Biquad IIR Low-Pass Filter
    ;; Direct Form I with 64-bit widening Q31 MAC accumulator:
    ;;   y[n] = b0*x[n] + b1*x[n-1] + b2*x[n-2] + (-a1_hi)*y[n-1] + (-a1_lo)*y[n-1] + (-a2)*y[n-2]
    ;; Inputs:  ADC ch3 = raw noisy signal (f64, includes clipping spikes)
    ;; State:   st4 = x[n-1], st5 = x[n-2], st6 = y[n-1], st7 = y[n-2]
    ;; Outputs: DAC ch2 = filtered Q15 signal, DAC ch3 = absolute envelope (CLAMP_S8)
    ;; ================================================================
    ;; 0: CLR_SAT
    (call $emit (i32.const 0x0200) (i32.const 0)  (i32.const 0x13) (i32.const 0) (i32.const 0) (i32.const 0))
    ;; 1: ADC_Q15 r0 <- ch3 (x[n])
    (call $emit (i32.const 0x0200) (i32.const 1)  (i32.const 0x01) (i32.const 0) (i32.const 3) (i32.const 0))
    ;; 2: LDI_S16 r5 = 0 (clear Q31 MAC accumulator)
    (call $emit (i32.const 0x0200) (i32.const 2)  (i32.const 0x04) (i32.const 5) (i32.const 0) (i32.const 0))
    ;; 3: LD_COEF r1 <- coef[8] (b0); Q31_MAC r5 += r0 * r1
    (call $emit (i32.const 0x0200) (i32.const 3)  (i32.const 0x06) (i32.const 1) (i32.const 0) (i32.const 8))
    (call $emit (i32.const 0x0200) (i32.const 4)  (i32.const 0x0C) (i32.const 5) (i32.const 0) (i32.shl (i32.const 1) (i32.const 12)))
    ;; 5: LD_ST r2 <- st4 (x[n-1]); LD_COEF r1 <- coef[9] (b1); Q31_MAC r5 += r2 * r1
    (call $emit (i32.const 0x0200) (i32.const 5)  (i32.const 0x07) (i32.const 2) (i32.const 0) (i32.const 4))
    (call $emit (i32.const 0x0200) (i32.const 6)  (i32.const 0x06) (i32.const 1) (i32.const 0) (i32.const 9))
    (call $emit (i32.const 0x0200) (i32.const 7)  (i32.const 0x0C) (i32.const 5) (i32.const 2) (i32.shl (i32.const 1) (i32.const 12)))
    ;; 8: LD_ST r3 <- st5 (x[n-2]); LD_COEF r1 <- coef[10] (b2); Q31_MAC r5 += r3 * r1
    (call $emit (i32.const 0x0200) (i32.const 8)  (i32.const 0x07) (i32.const 3) (i32.const 0) (i32.const 5))
    (call $emit (i32.const 0x0200) (i32.const 9)  (i32.const 0x06) (i32.const 1) (i32.const 0) (i32.const 10))
    (call $emit (i32.const 0x0200) (i32.const 10) (i32.const 0x0C) (i32.const 5) (i32.const 3) (i32.shl (i32.const 1) (i32.const 12)))
    ;; 11: LD_ST r4 <- st6 (y[n-1]); LD_COEF r1 <- coef[11] (-a1_hi); Q31_MAC r5 += r4 * r1
    (call $emit (i32.const 0x0200) (i32.const 11) (i32.const 0x07) (i32.const 4) (i32.const 0) (i32.const 6))
    (call $emit (i32.const 0x0200) (i32.const 12) (i32.const 0x06) (i32.const 1) (i32.const 0) (i32.const 11))
    (call $emit (i32.const 0x0200) (i32.const 13) (i32.const 0x0C) (i32.const 5) (i32.const 4) (i32.shl (i32.const 1) (i32.const 12)))
    ;; 14: LD_COEF r1 <- coef[12] (-a1_lo); Q31_MAC r5 += r4 * r1
    (call $emit (i32.const 0x0200) (i32.const 14) (i32.const 0x06) (i32.const 1) (i32.const 0) (i32.const 12))
    (call $emit (i32.const 0x0200) (i32.const 15) (i32.const 0x0C) (i32.const 5) (i32.const 4) (i32.shl (i32.const 1) (i32.const 12)))
    ;; 16: LD_ST r6 <- st7 (y[n-2]); LD_COEF r1 <- coef[13] (-a2); Q31_MAC r5 += r6 * r1
    (call $emit (i32.const 0x0200) (i32.const 16) (i32.const 0x07) (i32.const 6) (i32.const 0) (i32.const 7))
    (call $emit (i32.const 0x0200) (i32.const 17) (i32.const 0x06) (i32.const 1) (i32.const 0) (i32.const 13))
    (call $emit (i32.const 0x0200) (i32.const 18) (i32.const 0x0C) (i32.const 5) (i32.const 6) (i32.shl (i32.const 1) (i32.const 12)))
    ;; 19: Q31_TO_Q15 r7 = r5 >> 15 (y[n] Q15 with rounding & saturation)
    (call $emit (i32.const 0x0200) (i32.const 19) (i32.const 0x0E) (i32.const 7) (i32.const 5) (i32.const 15))
    ;; 20..23: Update delay lines: st5 <- r2 (x[n-1]), st4 <- r0 (x[n]), st7 <- r4 (y[n-1]), st6 <- r7 (y[n])
    (call $emit (i32.const 0x0200) (i32.const 20) (i32.const 0x08) (i32.const 0) (i32.const 2) (i32.const 5))
    (call $emit (i32.const 0x0200) (i32.const 21) (i32.const 0x08) (i32.const 0) (i32.const 0) (i32.const 4))
    (call $emit (i32.const 0x0200) (i32.const 22) (i32.const 0x08) (i32.const 0) (i32.const 4) (i32.const 7))
    (call $emit (i32.const 0x0200) (i32.const 23) (i32.const 0x08) (i32.const 0) (i32.const 7) (i32.const 6))
    ;; 24: DAC_Q15 ch2 <- r7 (filtered output)
    (call $emit (i32.const 0x0200) (i32.const 24) (i32.const 0x03) (i32.const 2) (i32.const 7) (i32.const 0))
    ;; 25: ABS_Q15 r1 = |r7|
    (call $emit (i32.const 0x0200) (i32.const 25) (i32.const 0x11) (i32.const 1) (i32.const 7) (i32.const 0))
    ;; 26: Q31_TO_Q15 r1 = r1 >> 8 (scale to 8-bit envelope meter)
    (call $emit (i32.const 0x0200) (i32.const 26) (i32.const 0x0E) (i32.const 1) (i32.const 1) (i32.const 8))
    ;; 27: CLAMP_S8 r1 = clamp_s8(r1, 100) (exercises i32.extend8_s!)
    (call $emit (i32.const 0x0200) (i32.const 27) (i32.const 0x10) (i32.const 1) (i32.const 1) (i32.const 100))
    ;; 28: SHL_SAT_Q15 r1 = r1 << 8
    (call $emit (i32.const 0x0200) (i32.const 28) (i32.const 0x14) (i32.const 1) (i32.const 1) (i32.const 8))
    ;; 29: DAC_Q15 ch3 <- r1 (envelope output)
    (call $emit (i32.const 0x0200) (i32.const 29) (i32.const 0x03) (i32.const 3) (i32.const 1) (i32.const 0))
    ;; 30: ADC_Q31 r6 <- ch3 (also test Q31 saturating ADC conversion directly)
    (call $emit (i32.const 0x0200) (i32.const 30) (i32.const 0x02) (i32.const 6) (i32.const 3) (i32.const 0))
    ;; 31: LDI_S8 r2 = -42 (exercise i32.extend8_s immediate load)
    (call $emit (i32.const 0x0200) (i32.const 31) (i32.const 0x05) (i32.const 2) (i32.const 0) (i32.const 0xD6))
    ;; 32: Q31_ADD_SAT r6 = r6 + r2
    (call $emit (i32.const 0x0200) (i32.const 32) (i32.const 0x0D) (i32.const 6) (i32.const 6) (i32.shl (i32.const 2) (i32.const 12)))
    ;; 33: HALT
    (call $emit (i32.const 0x0200) (i32.const 33) (i32.const 0xFF) (i32.const 0) (i32.const 0) (i32.const 0))
  )

  ;; Execute Q15/Q31 DSP bytecode program starting at $prog_base
  (func $vm_exec (param $prog_base i32) (param $max_steps i32)
    (local $pc i32)
    (local $steps i32)
    (local $inst i32)
    (local $op i32)
    (local $rd i32)
    (local $ra i32)
    (local $rb i32)
    (local $imm i32)
    (local $va i32)
    (local $vb i32)
    (local $res i32)
    (local $lim i32)
    (local $fval f64)
    (local $acc64 i64)

    (local.set $pc (i32.const 0))
    (local.set $steps (i32.const 0))

    (block $halt
      (loop $step
        (br_if $halt (i32.ge_u (local.get $steps) (local.get $max_steps)))
        (local.set $inst
          (i32.load (i32.add (local.get $prog_base) (i32.shl (local.get $pc) (i32.const 2))))
        )
        (local.set $pc (i32.add (local.get $pc) (i32.const 1)))
        (local.set $steps (i32.add (local.get $steps) (i32.const 1)))
        (i32.store (i32.const 0x48) (i32.add (i32.load (i32.const 0x48)) (i32.const 1)))

        (local.set $op (i32.and (i32.shr_u (local.get $inst) (i32.const 24)) (i32.const 0xFF)))
        (local.set $rd (i32.and (i32.shr_u (local.get $inst) (i32.const 20)) (i32.const 0x07)))
        (local.set $ra (i32.and (i32.shr_u (local.get $inst) (i32.const 16)) (i32.const 0x07)))
        (local.set $imm (i32.and (local.get $inst) (i32.const 0xFFFF)))
        (local.set $rb (i32.and (i32.shr_u (local.get $imm) (i32.const 12)) (i32.const 0x07)))

        ;; 0xFF: HALT
        (br_if $halt (i32.eq (local.get $op) (i32.const 0xFF)))

        ;; 0x01: ADC_Q15 (f64 -> saturating i32 -> Q15 clamp + extend16_s)
        (if (i32.eq (local.get $op) (i32.const 0x01))
          (then
            (local.set $fval
              (f64.load (i32.add (i32.const 0x0400) (i32.shl (local.get $ra) (i32.const 3))))
            )
            (local.set $res
              (call $sat_q15
                (i32.trunc_sat_f64_s (f64.mul (local.get $fval) (f64.const 32768.0)))
              )
            )
            (i32.store (i32.shl (local.get $rd) (i32.const 2)) (local.get $res))
            (br $step)
          )
        )

        ;; 0x02: ADC_Q31 (f64 -> saturating Q31 via i32.trunc_sat_f64_s)
        (if (i32.eq (local.get $op) (i32.const 0x02))
          (then
            (local.set $fval
              (f64.load (i32.add (i32.const 0x0400) (i32.shl (local.get $ra) (i32.const 3))))
            )
            (local.set $res
              (i32.trunc_sat_f64_s (f64.mul (local.get $fval) (f64.const 2147483648.0)))
            )
            (if (i32.or (i32.eq (local.get $res) (i32.const 2147483647))
                        (i32.eq (local.get $res) (i32.const -2147483648)))
              (then
                (i32.store (i32.const 0x40) (i32.const 1))
                (i32.store (i32.const 0x44) (i32.add (i32.load (i32.const 0x44)) (i32.const 1)))
              )
            )
            (i32.store (i32.shl (local.get $rd) (i32.const 2)) (local.get $res))
            (br $step)
          )
        )

        ;; 0x03: DAC_Q15 (Q15 -> f64 DAC + unsigned 12-bit PWM via i32.trunc_sat_f64_u)
        (if (i32.eq (local.get $op) (i32.const 0x03))
          (then
            (local.set $va
              (i32.extend16_s (i32.load (i32.shl (local.get $ra) (i32.const 2))))
            )
            (local.set $fval
              (f64.div (f64.convert_i32_s (local.get $va)) (f64.const 32768.0))
            )
            (f64.store (i32.add (i32.const 0x0500) (i32.shl (local.get $rd) (i32.const 3))) (local.get $fval))
            ;; Quantize normalized [-1, 1] -> [0, 4095] PWM duty via saturating unsigned trunc
            (local.set $res
              (i32.trunc_sat_f64_u
                (f64.mul (f64.add (local.get $fval) (f64.const 1.0)) (f64.const 2047.5))
              )
            )
            (if (i32.gt_u (local.get $res) (i32.const 4095))
              (then (local.set $res (i32.const 4095)))
            )
            (i32.store (i32.const 0x4C)
              (i32.add
                (i32.mul (i32.load (i32.const 0x4C)) (i32.const 16777619))
                (local.get $res)
              )
            )
            (br $step)
          )
        )

        ;; 0x04: LDI_S16
        (if (i32.eq (local.get $op) (i32.const 0x04))
          (then
            (i32.store (i32.shl (local.get $rd) (i32.const 2)) (i32.extend16_s (local.get $imm)))
            (br $step)
          )
        )

        ;; 0x05: LDI_S8
        (if (i32.eq (local.get $op) (i32.const 0x05))
          (then
            (i32.store (i32.shl (local.get $rd) (i32.const 2)) (i32.extend8_s (local.get $imm)))
            (br $step)
          )
        )

        ;; 0x06: LD_COEF
        (if (i32.eq (local.get $op) (i32.const 0x06))
          (then
            (i32.store (i32.shl (local.get $rd) (i32.const 2))
              (i32.load (i32.add (i32.const 0x0600) (i32.shl (i32.and (local.get $imm) (i32.const 31)) (i32.const 2))))
            )
            (br $step)
          )
        )

        ;; 0x07: LD_ST
        (if (i32.eq (local.get $op) (i32.const 0x07))
          (then
            (i32.store (i32.shl (local.get $rd) (i32.const 2))
              (i32.load (i32.add (i32.const 0x0020) (i32.shl (i32.and (local.get $imm) (i32.const 7)) (i32.const 2))))
            )
            (br $step)
          )
        )

        ;; 0x08: ST_ST
        (if (i32.eq (local.get $op) (i32.const 0x08))
          (then
            (i32.store
              (i32.add (i32.const 0x0020) (i32.shl (i32.and (local.get $imm) (i32.const 7)) (i32.const 2)))
              (i32.load (i32.shl (local.get $ra) (i32.const 2)))
            )
            (br $step)
          )
        )

        ;; 0x09: Q15_ADD_SAT
        (if (i32.eq (local.get $op) (i32.const 0x09))
          (then
            (local.set $va (i32.extend16_s (i32.load (i32.shl (local.get $ra) (i32.const 2)))))
            (local.set $vb (i32.extend16_s (i32.load (i32.shl (local.get $rb) (i32.const 2)))))
            (i32.store (i32.shl (local.get $rd) (i32.const 2)) (call $sat_q15 (i32.add (local.get $va) (local.get $vb))))
            (br $step)
          )
        )

        ;; 0x0A: Q15_SUB_SAT
        (if (i32.eq (local.get $op) (i32.const 0x0A))
          (then
            (local.set $va (i32.extend16_s (i32.load (i32.shl (local.get $ra) (i32.const 2)))))
            (local.set $vb (i32.extend16_s (i32.load (i32.shl (local.get $rb) (i32.const 2)))))
            (i32.store (i32.shl (local.get $rd) (i32.const 2)) (call $sat_q15 (i32.sub (local.get $va) (local.get $vb))))
            (br $step)
          )
        )

        ;; 0x0B: Q15_MUL_RND
        (if (i32.eq (local.get $op) (i32.const 0x0B))
          (then
            (local.set $va (i32.extend16_s (i32.load (i32.shl (local.get $ra) (i32.const 2)))))
            (local.set $vb (i32.extend16_s (i32.load (i32.shl (local.get $rb) (i32.const 2)))))
            (local.set $res
              (i32.shr_s
                (i32.add (i32.mul (local.get $va) (local.get $vb)) (i32.const 16384))
                (i32.const 15)
              )
            )
            (i32.store (i32.shl (local.get $rd) (i32.const 2)) (call $sat_q15 (local.get $res)))
            (br $step)
          )
        )

        ;; 0x0C: Q31_MAC (widening 64-bit multiply-accumulate using i64.extend32_s)
        (if (i32.eq (local.get $op) (i32.const 0x0C))
          (then
            (local.set $acc64
              (i64.extend32_s (i64.extend_i32_u (i32.load (i32.shl (local.get $rd) (i32.const 2)))))
            )
            (local.set $va (i32.extend16_s (i32.load (i32.shl (local.get $ra) (i32.const 2)))))
            (local.set $vb (i32.extend16_s (i32.load (i32.shl (local.get $rb) (i32.const 2)))))
            (local.set $acc64
              (i64.add
                (local.get $acc64)
                (i64.mul
                  (i64.extend32_s (i64.extend_i32_u (local.get $va)))
                  (i64.extend32_s (i64.extend_i32_u (local.get $vb)))
                )
              )
            )
            (i32.store (i32.shl (local.get $rd) (i32.const 2)) (call $sat_q31_from_i64 (local.get $acc64)))
            (br $step)
          )
        )

        ;; 0x0D: Q31_ADD_SAT
        (if (i32.eq (local.get $op) (i32.const 0x0D))
          (then
            (local.set $acc64
              (i64.add
                (i64.extend32_s (i64.extend_i32_u (i32.load (i32.shl (local.get $ra) (i32.const 2)))))
                (i64.extend32_s (i64.extend_i32_u (i32.load (i32.shl (local.get $rb) (i32.const 2)))))
              )
            )
            (i32.store (i32.shl (local.get $rd) (i32.const 2)) (call $sat_q31_from_i64 (local.get $acc64)))
            (br $step)
          )
        )

        ;; 0x0E: Q31_TO_Q15 (arithmetic right shift with rounding + Q15 saturation)
        (if (i32.eq (local.get $op) (i32.const 0x0E))
          (then
            (local.set $va (i32.load (i32.shl (local.get $ra) (i32.const 2))))
            (local.set $lim (i32.and (local.get $imm) (i32.const 31)))
            (if (i32.gt_u (local.get $lim) (i32.const 0))
              (then
                (local.set $acc64
                  (i64.shr_s
                    (i64.add
                      (i64.extend32_s (i64.extend_i32_u (local.get $va)))
                      (i64.shl (i64.const 1) (i64.extend_i32_u (i32.sub (local.get $lim) (i32.const 1))))
                    )
                    (i64.extend_i32_u (local.get $lim))
                  )
                )
                (local.set $res (call $sat_q15 (i32.wrap_i64 (local.get $acc64))))
              )
              (else
                (local.set $res (call $sat_q15 (local.get $va)))
              )
            )
            (i32.store (i32.shl (local.get $rd) (i32.const 2)) (local.get $res))
            (br $step)
          )
        )

        ;; 0x0F: CLAMP_Q15
        (if (i32.eq (local.get $op) (i32.const 0x0F))
          (then
            (local.set $va (i32.extend16_s (i32.load (i32.shl (local.get $ra) (i32.const 2)))))
            (local.set $lim (i32.extend16_s (local.get $imm)))
            (if (i32.gt_s (local.get $va) (local.get $lim))
              (then
                (local.set $va (local.get $lim))
                (i32.store (i32.const 0x40) (i32.const 1))
                (i32.store (i32.const 0x44) (i32.add (i32.load (i32.const 0x44)) (i32.const 1)))
              )
              (else
                (if (i32.lt_s (local.get $va) (i32.sub (i32.const 0) (local.get $lim)))
                  (then
                    (local.set $va (i32.sub (i32.const 0) (local.get $lim)))
                    (i32.store (i32.const 0x40) (i32.const 1))
                    (i32.store (i32.const 0x44) (i32.add (i32.load (i32.const 0x44)) (i32.const 1)))
                  )
                )
              )
            )
            (i32.store (i32.shl (local.get $rd) (i32.const 2)) (i32.extend16_s (local.get $va)))
            (br $step)
          )
        )

        ;; 0x10: CLAMP_S8
        (if (i32.eq (local.get $op) (i32.const 0x10))
          (then
            (local.set $va (i32.load (i32.shl (local.get $ra) (i32.const 2))))
            (local.set $lim (i32.extend8_s (local.get $imm)))
            (if (i32.gt_s (local.get $va) (local.get $lim))
              (then
                (local.set $va (local.get $lim))
                (i32.store (i32.const 0x40) (i32.const 1))
              )
              (else
                (if (i32.lt_s (local.get $va) (i32.sub (i32.const 0) (local.get $lim)))
                  (then
                    (local.set $va (i32.sub (i32.const 0) (local.get $lim)))
                    (i32.store (i32.const 0x40) (i32.const 1))
                  )
                )
              )
            )
            (i32.store (i32.shl (local.get $rd) (i32.const 2)) (i32.extend8_s (local.get $va)))
            (br $step)
          )
        )

        ;; 0x11: ABS_Q15
        (if (i32.eq (local.get $op) (i32.const 0x11))
          (then
            (local.set $va (i32.extend16_s (i32.load (i32.shl (local.get $ra) (i32.const 2)))))
            (if (i32.eq (local.get $va) (i32.const -32768))
              (then
                (local.set $va (i32.const 32767))
                (i32.store (i32.const 0x40) (i32.const 1))
              )
              (else
                (if (i32.lt_s (local.get $va) (i32.const 0))
                  (then (local.set $va (i32.sub (i32.const 0) (local.get $va))))
                )
              )
            )
            (i32.store (i32.shl (local.get $rd) (i32.const 2)) (local.get $va))
            (br $step)
          )
        )

        ;; 0x12: BR_SAT
        (if (i32.eq (local.get $op) (i32.const 0x12))
          (then
            (if (i32.ne (i32.load (i32.const 0x40)) (i32.const 0))
              (then (local.set $pc (i32.and (local.get $imm) (i32.const 63))))
            )
            (br $step)
          )
        )

        ;; 0x13: CLR_SAT
        (if (i32.eq (local.get $op) (i32.const 0x13))
          (then
            (i32.store (i32.const 0x40) (i32.const 0))
            (br $step)
          )
        )

        ;; 0x14: SHL_SAT_Q15
        (if (i32.eq (local.get $op) (i32.const 0x14))
          (then
            (local.set $va (i32.load (i32.shl (local.get $ra) (i32.const 2))))
            (local.set $res (i32.shl (local.get $va) (i32.and (local.get $imm) (i32.const 15))))
            (i32.store (i32.shl (local.get $rd) (i32.const 2)) (call $sat_q15 (local.get $res)))
            (br $step)
          )
        )

        (br $step)
      )
    )
  )

  ;; Deterministic PRNG (xorshift32) for sensor noise & impulse generation
  (func $xorshift32 (param $s i32) (result i32)
    (local.set $s (i32.xor (local.get $s) (i32.shl (local.get $s) (i32.const 13))))
    (local.set $s (i32.xor (local.get $s) (i32.shr_u (local.get $s) (i32.const 17))))
    (local.set $s (i32.xor (local.get $s) (i32.shl (local.get $s) (i32.const 5))))
    (local.get $s)
  )

  ;; FNV-1a 64-bit mix helper
  (func $fnv_mix (param $h i64) (param $v i64) (result i64)
    (i64.mul
      (i64.xor (local.get $h) (local.get $v))
      (i64.const 1099511628211)
    )
  )

  ;; Main exported benchmark: runs 4 control-loop epochs (2048 ticks total)
  ;; of closed-loop PID motor control + 2nd-order Biquad DSP filtering
  (func (export "benchmark") (result i64)
    (local $epoch i32)
    (local $tick i32)
    (local $rng i32)
    (local $pos f64)
    (local $vel f64)
    (local $setpoint f64)
    (local $disturb f64)
    (local $meas f64)
    (local $u f64)
    (local $raw_sig f64)
    (local $filt_sig f64)
    (local $env_sig f64)
    (local $hash i64)
    (local $trace_idx i32)
    (local $q_out i32)

    (call $init_programs)
    (local.set $hash (i64.const -3750763034362895579)) ;; 14695981039346656037
    (local.set $rng (i32.const 0x6D2B79F5))
    (local.set $trace_idx (i32.const 0))

    (local.set $epoch (i32.const 0))
    (loop $epoch_loop
      (call $vm_reset_state)
      (local.set $pos (f64.const 0.0))
      (local.set $vel (f64.const 0.0))

      (local.set $tick (i32.const 0))
      (loop $tick_loop
        ;; Advance deterministic PRNG
        (local.set $rng (call $xorshift32 (local.get $rng)))

        ;; Multi-step setpoint profile with intentional over-range bursts to trigger saturating ADC ops
        (if (i32.lt_u (local.get $tick) (i32.const 128))
          (then (local.set $setpoint (f64.const 0.65)))
          (else
            (if (i32.lt_u (local.get $tick) (i32.const 256))
              (then (local.set $setpoint (f64.const -0.82)))
              (else
                (if (i32.lt_u (local.get $tick) (i32.const 384))
                  (then (local.set $setpoint (f64.const 1.18))) ;; over-range setpoint -> trunc_sat_f64_s!
                  (else (local.set $setpoint (f64.const 0.25)))
                )
              )
            )
          )
        )

        ;; Deterministic sensor noise + periodic load spikes
        (local.set $disturb
          (f64.mul
            (f64.convert_i32_s (i32.extend8_s (local.get $rng)))
            (f64.const 0.00078125)
          )
        )
        (if (i32.eq (i32.and (local.get $tick) (i32.const 63)) (i32.const 31))
          (then
            ;; Sensor glitch spike exceeding +/-1.0 to verify saturating float-to-int clamping
            (local.set $meas
              (f64.add (local.get $pos)
                (select (f64.const 1.45) (f64.const -1.55) (i32.and (local.get $tick) (i32.const 64)))
              )
            )
          )
          (else
            (local.set $meas (f64.add (local.get $pos) (local.get $disturb)))
          )
        )

        ;; Write ADC channels for Program A (PID)
        (f64.store (i32.const 0x0400) (local.get $setpoint))
        (f64.store (i32.const 0x0408) (local.get $meas))
        (f64.store (i32.const 0x0410) (f64.mul (local.get $setpoint) (f64.const 0.5)))

        ;; Execute Program A: Anti-windup Q15/Q31 PID controller
        (call $vm_exec (i32.const 0x0100) (i32.const 64))

        ;; Read DAC ch0 (actuator command) and advance 2nd-order damped plant model
        (local.set $u (f64.load (i32.const 0x0500)))
        ;; vel' = 0.88 * vel + 0.22 * u - 0.06 * pos - epoch_load
        (local.set $vel
          (f64.sub
            (f64.add
              (f64.mul (local.get $vel) (f64.const 0.88))
              (f64.mul (local.get $u) (f64.const 0.22))
            )
            (f64.add
              (f64.mul (local.get $pos) (f64.const 0.06))
              (f64.mul (f64.convert_i32_s (local.get $epoch)) (f64.const 0.015))
            )
          )
        )
        ;; pos' = pos + 0.5 * vel'
        (local.set $pos (f64.add (local.get $pos) (f64.mul (local.get $vel) (f64.const 0.5))))

        ;; Feed composite actuator + high-frequency ripple signal into Program B (Biquad Filter)
        (local.set $raw_sig
          (f64.add
            (local.get $u)
            (f64.mul
              (select (f64.const 0.35) (f64.const -0.35) (i32.and (local.get $tick) (i32.const 1)))
              (f64.add (f64.const 1.0) (f64.mul (local.get $disturb) (f64.const 4.0)))
            )
          )
        )
        (f64.store (i32.const 0x0418) (local.get $raw_sig))

        ;; Execute Program B: 2nd-order Q15/Q31 Biquad IIR filter + envelope detector
        (call $vm_exec (i32.const 0x0200) (i32.const 64))

        ;; Read DAC outputs & quantize via saturating float-to-int into trace buffer & checksum
        (local.set $filt_sig (f64.load (i32.const 0x0510)))
        (local.set $env_sig (f64.load (i32.const 0x0518)))

        (local.set $q_out
          (i32.xor
            (i32.trunc_sat_f64_s (f64.mul (local.get $filt_sig) (f64.const 32768.0)))
            (i32.shl (i32.trunc_sat_f64_u (f64.mul (f64.add (local.get $env_sig) (f64.const 1.0)) (f64.const 1024.0))) (i32.const 16))
          )
        )
        (i32.store
          (i32.add (i32.const 0x1000) (i32.shl (i32.and (local.get $trace_idx) (i32.const 1023)) (i32.const 2)))
          (local.get $q_out)
        )
        (local.set $trace_idx (i32.add (local.get $trace_idx) (i32.const 1)))

        (local.set $hash (call $fnv_mix (local.get $hash) (i64.extend_i32_u (local.get $q_out))))
        (local.set $hash (call $fnv_mix (local.get $hash) (i64.trunc_sat_f64_s (f64.mul (local.get $pos) (f64.const 1048576.0)))))

        (local.set $tick (i32.add (local.get $tick) (i32.const 1)))
        (br_if $tick_loop (i32.lt_u (local.get $tick) (i32.const 512)))
      )

      ;; Mix VM telemetry counters at end of each epoch
      (local.set $hash (call $fnv_mix (local.get $hash) (i64.extend_i32_u (i32.load (i32.const 0x44)))))
      (local.set $hash (call $fnv_mix (local.get $hash) (i64.extend_i32_u (i32.load (i32.const 0x48)))))
      (local.set $hash (call $fnv_mix (local.get $hash) (i64.extend_i32_u (i32.load (i32.const 0x4C)))))

      (local.set $epoch (i32.add (local.get $epoch) (i32.const 1)))
      (br_if $epoch_loop (i32.lt_u (local.get $epoch) (i32.const 4)))
    )

    ;; Fold trace ring buffer into final checksum
    (local.set $tick (i32.const 0))
    (loop $fold
      (local.set $hash
        (call $fnv_mix
          (local.get $hash)
          (i64.extend_i32_u (i32.load (i32.add (i32.const 0x1000) (i32.shl (local.get $tick) (i32.const 2)))))
        )
      )
      (local.set $tick (i32.add (local.get $tick) (i32.const 1)))
      (br_if $fold (i32.lt_u (local.get $tick) (i32.const 1024)))
    )

    (local.get $hash)
  )
)
