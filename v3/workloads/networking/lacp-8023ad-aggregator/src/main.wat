(module
  ;; ==========================================================================
  ;; lacp-8023ad-aggregator: IEEE 802.3ad / 802.1AX Link Aggregation Control
  ;; Protocol (LACP) RX / Selection / MUX / Periodic-TX FSM & L2/L3/L4 Hasher
  ;;
  ;; Wasm 3.0 features actively exercised:
  ;;   - tail-call      : return_call chains across RX -> MUX -> Periodic FSMs
  ;;   - sign-ext       : i32.extend8_s / i32.extend16_s for signed link-metric
  ;;                      priority bias & partner timer drift deltas
  ;;   - branch-hinting : @metadata.code.branch_hint on LACPDU fast-path checks,
  ;;                      active-port distribution, and cold churn/error paths
  ;;
  ;; Linear Memory Layout (2 pages = 128 KiB):
  ;;   0x0000..0x07FF : 16 Port State Structs (128 B each)
  ;;   0x0800..0x09FF : 4 Aggregator Structs  (128 B each)
  ;;   0x1000..0x17FF : 16 LACPDU 128-byte wire frame buffers
  ;;   0x2000..0x9FFF : 1024 synthesized L2/L3/L4 packet descriptors (32 B each)
  ;; ==========================================================================

  (memory (export "memory") 2)

  ;; Local Actor System identity constants
  (global $ACTOR_SYS_PRIO i32 (i32.const 0x8000))
  (global $ACTOR_SYS_MAC  i64 (i64.const 0x000002474c500101))

  ;; Base addresses
  (global $PORTS_BASE   i32 (i32.const 0x0000))
  (global $AGGS_BASE    i32 (i32.const 0x0800))
  (global $LACPDU_BASE  i32 (i32.const 0x1000))
  (global $FRAMES_BASE  i32 (i32.const 0x2000))

  ;; LACP State bit masks (IEEE 802.1AX Section 6.4.2.3)
  ;;   bit 0 (0x01) : LACP_Activity (1=Active)
  ;;   bit 1 (0x02) : LACP_Timeout  (1=Short/1s, 0=Long/30s)
  ;;   bit 2 (0x04) : Aggregation   (1=Aggregatable)
  ;;   bit 3 (0x08) : Synchronization (1=IN_SYNC)
  ;;   bit 4 (0x10) : Collecting
  ;;   bit 5 (0x20) : Distributing
  ;;   bit 6 (0x40) : Defaulted
  ;;   bit 7 (0x80) : Expired

  ;; Global simulation telemetry (reset on every benchmark() call)
  (global $sim_clock       (mut i32) (i32.const 0))
  (global $total_lacpdu_rx (mut i32) (i32.const 0))
  (global $total_lacpdu_tx (mut i32) (i32.const 0))
  (global $bad_lacpdu_drop (mut i32) (i32.const 0))
  (global $fsm_transitions (mut i32) (i32.const 0))
  (global $tx_hash_digest  (mut i64) (i64.const 0xcbf29ce484222325))

  ;; ==========================================================================
  ;; Low-level big-endian & hashing utilities
  ;; ==========================================================================
  (func $fnv_mix (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 0x100000001b3))
  )

  (func $store_be16 (param $addr i32) (param $v i32)
    (i32.store8 (local.get $addr) (i32.shr_u (local.get $v) (i32.const 8)))
    (i32.store8 (i32.add (local.get $addr) (i32.const 1)) (local.get $v))
  )

  (func $load_be16 (param $addr i32) (result i32)
    (i32.or
      (i32.shl (i32.load8_u (local.get $addr)) (i32.const 8))
      (i32.load8_u (i32.add (local.get $addr) (i32.const 1))))
  )

  (func $store_mac6 (param $addr i32) (param $mac i64)
    (i32.store8 (i32.add (local.get $addr) (i32.const 0)) (i32.wrap_i64 (i64.shr_u (local.get $mac) (i64.const 40))))
    (i32.store8 (i32.add (local.get $addr) (i32.const 1)) (i32.wrap_i64 (i64.shr_u (local.get $mac) (i64.const 32))))
    (i32.store8 (i32.add (local.get $addr) (i32.const 2)) (i32.wrap_i64 (i64.shr_u (local.get $mac) (i64.const 24))))
    (i32.store8 (i32.add (local.get $addr) (i32.const 3)) (i32.wrap_i64 (i64.shr_u (local.get $mac) (i64.const 16))))
    (i32.store8 (i32.add (local.get $addr) (i32.const 4)) (i32.wrap_i64 (i64.shr_u (local.get $mac) (i64.const 8))))
    (i32.store8 (i32.add (local.get $addr) (i32.const 5)) (i32.wrap_i64 (local.get $mac)))
  )

  (func $load_mac6 (param $addr i32) (result i64)
    (i64.or
      (i64.or
        (i64.shl (i64.extend_i32_u (i32.load8_u (i32.add (local.get $addr) (i32.const 0)))) (i64.const 40))
        (i64.shl (i64.extend_i32_u (i32.load8_u (i32.add (local.get $addr) (i32.const 1)))) (i64.const 32)))
      (i64.or
        (i64.or
          (i64.shl (i64.extend_i32_u (i32.load8_u (i32.add (local.get $addr) (i32.const 2)))) (i64.const 24))
          (i64.shl (i64.extend_i32_u (i32.load8_u (i32.add (local.get $addr) (i32.const 3)))) (i64.const 16)))
        (i64.or
          (i64.shl (i64.extend_i32_u (i32.load8_u (i32.add (local.get $addr) (i32.const 4)))) (i64.const 8))
          (i64.extend_i32_u (i32.load8_u (i32.add (local.get $addr) (i32.const 5)))))))
  )

  (func $port_ptr (param $pid i32) (result i32)
    (i32.add (global.get $PORTS_BASE) (i32.shl (local.get $pid) (i32.const 7)))
  )

  (func $agg_ptr (param $aid i32) (result i32)
    (i32.add (global.get $AGGS_BASE) (i32.shl (local.get $aid) (i32.const 7)))
  )

  (func $lacpdu_ptr (param $slot i32) (result i32)
    (i32.add (global.get $LACPDU_BASE) (i32.shl (local.get $slot) (i32.const 7)))
  )

  ;; ==========================================================================
  ;; IEEE 802.3ad LACPDU 128-byte Wire Encoder (Actor -> Partner or Peer -> Actor)
  ;; ==========================================================================
  (func $encode_lacpdu
    (param $buf i32)
    (param $a_sys_prio i32) (param $a_sys_mac i64) (param $a_key i32)
    (param $a_port_prio i32) (param $a_port_num i32) (param $a_state i32)
    (param $p_sys_prio i32) (param $p_sys_mac i64) (param $p_key i32)
    (param $p_port_prio i32) (param $p_port_num i32) (param $p_state i32)
    (local $i i32)
    ;; Zero 128-byte buffer
    (local.set $i (i32.const 0))
    (block $zdone
      (loop $zlp
        (br_if $zdone (i32.ge_u (local.get $i) (i32.const 128)))
        (i64.store (i32.add (local.get $buf) (local.get $i)) (i64.const 0))
        (local.set $i (i32.add (local.get $i) (i32.const 8)))
        (br $zlp)
      )
    )
    ;; Ethernet header: Slow Protocols Multicast MAC 01:80:C2:00:00:02
    (call $store_mac6 (local.get $buf) (i64.const 0x00000180c2000002))
    ;; Src MAC = actor system MAC xor port_num
    (call $store_mac6 (i32.add (local.get $buf) (i32.const 6))
      (i64.xor (local.get $a_sys_mac) (i64.extend_i32_u (local.get $a_port_num))))
    ;; EtherType 0x8809 (Slow Protocols)
    (call $store_be16 (i32.add (local.get $buf) (i32.const 12)) (i32.const 0x8809))
    ;; Subtype = 0x01 (LACP), Version = 0x01
    (i32.store8 (i32.add (local.get $buf) (i32.const 14)) (i32.const 0x01))
    (i32.store8 (i32.add (local.get $buf) (i32.const 15)) (i32.const 0x01))

    ;; Actor Information TLV @ +16 (Type=0x01, Len=20)
    (i32.store8 (i32.add (local.get $buf) (i32.const 16)) (i32.const 0x01))
    (i32.store8 (i32.add (local.get $buf) (i32.const 17)) (i32.const 20))
    (call $store_be16 (i32.add (local.get $buf) (i32.const 18)) (local.get $a_sys_prio))
    (call $store_mac6 (i32.add (local.get $buf) (i32.const 20)) (local.get $a_sys_mac))
    (call $store_be16 (i32.add (local.get $buf) (i32.const 26)) (local.get $a_key))
    (call $store_be16 (i32.add (local.get $buf) (i32.const 28)) (local.get $a_port_prio))
    (call $store_be16 (i32.add (local.get $buf) (i32.const 30)) (local.get $a_port_num))
    (i32.store8 (i32.add (local.get $buf) (i32.const 32)) (local.get $a_state))

    ;; Partner Information TLV @ +36 (Type=0x02, Len=20)
    (i32.store8 (i32.add (local.get $buf) (i32.const 36)) (i32.const 0x02))
    (i32.store8 (i32.add (local.get $buf) (i32.const 37)) (i32.const 20))
    (call $store_be16 (i32.add (local.get $buf) (i32.const 38)) (local.get $p_sys_prio))
    (call $store_mac6 (i32.add (local.get $buf) (i32.const 40)) (local.get $p_sys_mac))
    (call $store_be16 (i32.add (local.get $buf) (i32.const 46)) (local.get $p_key))
    (call $store_be16 (i32.add (local.get $buf) (i32.const 48)) (local.get $p_port_prio))
    (call $store_be16 (i32.add (local.get $buf) (i32.const 50)) (local.get $p_port_num))
    (i32.store8 (i32.add (local.get $buf) (i32.const 52)) (local.get $p_state))

    ;; Collector Information TLV @ +56 (Type=0x03, Len=16, MaxDelay=0x0010)
    (i32.store8 (i32.add (local.get $buf) (i32.const 56)) (i32.const 0x03))
    (i32.store8 (i32.add (local.get $buf) (i32.const 57)) (i32.const 16))
    (call $store_be16 (i32.add (local.get $buf) (i32.const 58)) (i32.const 0x0010))
    ;; Terminator TLV @ +72 (Type=0x00, Len=0x00) already zeroed
  )

  ;; Transmit Actor LACPDU from port struct into slot buffer and digest it
  (func $tx_actor_lacpdu (param $pid i32)
    (local $p i32)
    (local $buf i32)
    (local.set $p (call $port_ptr (local.get $pid)))
    (local.set $buf (call $lacpdu_ptr (local.get $pid)))
    (call $encode_lacpdu
      (local.get $buf)
      (global.get $ACTOR_SYS_PRIO)
      (global.get $ACTOR_SYS_MAC)
      (i32.load (i32.add (local.get $p) (i32.const 36)))
      (i32.load (i32.add (local.get $p) (i32.const 32)))
      (i32.load (i32.add (local.get $p) (i32.const 28)))
      (i32.load (i32.add (local.get $p) (i32.const 40)))
      (i32.load (i32.add (local.get $p) (i32.const 44)))
      (i64.load (i32.add (local.get $p) (i32.const 48)))
      (i32.load (i32.add (local.get $p) (i32.const 56)))
      (i32.load (i32.add (local.get $p) (i32.const 60)))
      (i32.load (i32.add (local.get $p) (i32.const 64)))
      (i32.load (i32.add (local.get $p) (i32.const 68))))
    (i32.store (i32.add (local.get $p) (i32.const 84)) (i32.const 0)) ;; clear NTT
    (i32.store (i32.add (local.get $p) (i32.const 104))
      (i32.add (i32.load (i32.add (local.get $p) (i32.const 104))) (i32.const 1)))
    (global.set $total_lacpdu_tx (i32.add (global.get $total_lacpdu_tx) (i32.const 1)))
    ;; Mix Actor/Partner TLV words into global digest
    (global.set $tx_hash_digest
      (call $fnv_mix
        (global.get $tx_hash_digest)
        (i64.xor (i64.load (i32.add (local.get $buf) (i32.const 16)))
                 (i64.load (i32.add (local.get $buf) (i32.const 36))))))
  )

  ;; ==========================================================================
  ;; Aggregator active port list refresh
  ;; ==========================================================================
  (func $rebuild_agg_active_list (param $aid i32)
    (local $a i32)
    (local $pid i32)
    (local $p i32)
    (local $cnt i32)
    (local $all_ready i32)
    (local $attached i32)
    (local.set $a (call $agg_ptr (local.get $aid)))
    (local.set $cnt (i32.const 0))
    (local.set $all_ready (i32.const 1))
    (local.set $attached (i32.const 0))
    (local.set $pid (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $pid) (i32.const 16)))
        (local.set $p (call $port_ptr (local.get $pid)))
        (i32.eq (i32.load (i32.add (local.get $p) (i32.const 24))) (local.get $aid))
        (@metadata.code.branch_hint "\00")
        (if
          (then
            ;; Check if selected & ready_n
            (if (i32.eq (i32.load (i32.add (local.get $p) (i32.const 20))) (i32.const 1))
              (then
                (local.set $attached (i32.add (local.get $attached) (i32.const 1)))
                (if (i32.eqz (i32.load (i32.add (local.get $p) (i32.const 88))))
                  (then (local.set $all_ready (i32.const 0)))
                )
              )
            )
            ;; Active distributing port if mux_state == 3 (COLLECTING_DISTRIBUTING)
            (i32.eq (i32.load (i32.add (local.get $p) (i32.const 12))) (i32.const 3))
            (@metadata.code.branch_hint "\01")
            (if
              (then
                (i32.store
                  (i32.add (local.get $a) (i32.add (i32.const 64) (i32.shl (local.get $cnt) (i32.const 2))))
                  (local.get $pid))
                (local.set $cnt (i32.add (local.get $cnt) (i32.const 1)))
              )
            )
          )
        )
        (local.set $pid (i32.add (local.get $pid) (i32.const 1)))
        (br $lp)
      )
    )
    (i32.store (i32.add (local.get $a) (i32.const 32)) (local.get $cnt))
    (i32.store (i32.add (local.get $a) (i32.const 36))
      (i32.and (local.get $all_ready) (i32.gt_u (local.get $attached) (i32.const 0))))
  )

  ;; ==========================================================================
  ;; IEEE 802.3ad Selection Logic (assigns SELECTED / STANDBY / UNSELECTED)
  ;; Uses sign-ext (i32.extend8_s) for signed link-quality priority bias.
  ;; ==========================================================================
  (func $run_selection_logic (param $aid i32)
    (local $a i32)
    (local $akey i32)
    (local $max_act i32)
    (local $chosen i32)
    (local $pass i32)
    (local $best_pid i32)
    (local $best_score i32)
    (local $pid i32)
    (local $p i32)
    (local $score i32)
    (local $bias i32)
    (local $p_mac i64)
    (local $a_mac i64)
    (local $p_key i32)
    (local $a_pkey i32)

    (local.set $a (call $agg_ptr (local.get $aid)))
    (local.set $akey (i32.load (i32.add (local.get $a) (i32.const 4))))
    (local.set $max_act (i32.load (i32.add (local.get $a) (i32.const 28))))
    (local.set $a_mac (i64.load (i32.add (local.get $a) (i32.const 16))))
    (local.set $a_pkey (i32.load (i32.add (local.get $a) (i32.const 24))))

    ;; First mark all ports belonging to this aggregator's actor_key as UNSELECTED
    (local.set $pid (i32.const 0))
    (block $clr_done
      (loop $clr_lp
        (br_if $clr_done (i32.ge_u (local.get $pid) (i32.const 16)))
        (local.set $p (call $port_ptr (local.get $pid)))
        (if (i32.eq (i32.load (i32.add (local.get $p) (i32.const 36))) (local.get $akey))
          (then
            (i32.store (i32.add (local.get $p) (i32.const 20)) (i32.const 0))
            (i32.store (i32.add (local.get $p) (i32.const 24)) (i32.const -1))
          )
        )
        (local.set $pid (i32.add (local.get $pid) (i32.const 1)))
        (br $clr_lp)
      )
    )

    ;; Adopt partner identity from first CURRENT enabled port if aggregator has none
    (if (i64.eqz (local.get $a_mac))
      (then
        (local.set $pid (i32.const 0))
        (block $ad_done
          (loop $ad_lp
            (br_if $ad_done (i32.ge_u (local.get $pid) (i32.const 16)))
            (local.set $p (call $port_ptr (local.get $pid)))
            (if (i32.and
                  (i32.eq (i32.load (i32.add (local.get $p) (i32.const 36))) (local.get $akey))
                  (i32.and
                    (i32.load (i32.add (local.get $p) (i32.const 0)))
                    (i32.eq (i32.load (i32.add (local.get $p) (i32.const 8))) (i32.const 5))))
              (then
                (local.set $a_mac (i64.load (i32.add (local.get $p) (i32.const 48))))
                (local.set $a_pkey (i32.load (i32.add (local.get $p) (i32.const 56))))
                (i32.store (i32.add (local.get $a) (i32.const 8))
                  (i32.load (i32.add (local.get $p) (i32.const 44))))
                (i64.store (i32.add (local.get $a) (i32.const 16)) (local.get $a_mac))
                (i32.store (i32.add (local.get $a) (i32.const 24)) (local.get $a_pkey))
                (br $ad_done)
              )
            )
            (local.set $pid (i32.add (local.get $pid) (i32.const 1)))
            (br $ad_lp)
          )
        )
      )
    )

    ;; Greedily pick up to max_act lowest-score ports as SELECTED, rest compatible as STANDBY
    (local.set $chosen (i32.const 0))
    (local.set $pass (i32.const 0))
    (block $sel_done
      (loop $sel_lp
        (br_if $sel_done (i32.ge_u (local.get $pass) (i32.const 16)))
        (local.set $best_pid (i32.const -1))
        (local.set $best_score (i32.const 0x7fffffff))
        (local.set $pid (i32.const 0))
        (block $scan_done
          (loop $scan_lp
            (br_if $scan_done (i32.ge_u (local.get $pid) (i32.const 16)))
            (local.set $p (call $port_ptr (local.get $pid)))
            ;; Must match actor_key, be enabled, CURRENT (5) or EXPIRED (2), and still UNSELECTED (0)
            (if (i32.and
                  (i32.eq (i32.load (i32.add (local.get $p) (i32.const 36))) (local.get $akey))
                  (i32.and
                    (i32.load (i32.add (local.get $p) (i32.const 0)))
                    (i32.eqz (i32.load (i32.add (local.get $p) (i32.const 20))))))
              (then
                (if (i32.eq (i32.load (i32.add (local.get $p) (i32.const 8))) (i32.const 5))
                  (then
                    (local.set $p_mac (i64.load (i32.add (local.get $p) (i32.const 48))))
                    (local.set $p_key (i32.load (i32.add (local.get $p) (i32.const 56))))
                    ;; Partner System MAC and Partner Key must match aggregator's LAG
                    (i32.and
                      (i64.eq (local.get $p_mac) (local.get $a_mac))
                      (i32.eq (local.get $p_key) (local.get $a_pkey)))
                    (@metadata.code.branch_hint "\01")
                    (if
                      (then
                        ;; Sign-extend signed 8-bit link metric bias (Wasm sign-ext!)
                        (local.set $bias
                          (i32.extend8_s (i32.load (i32.add (local.get $p) (i32.const 120)))))
                        (local.set $score
                          (i32.add
                            (i32.shl (i32.add (i32.load (i32.add (local.get $p) (i32.const 32))) (local.get $bias)) (i32.const 8))
                            (i32.load (i32.add (local.get $p) (i32.const 28)))))
                        (if (i32.lt_s (local.get $score) (local.get $best_score))
                          (then
                            (local.set $best_score (local.get $score))
                            (local.set $best_pid (local.get $pid))
                          )
                        )
                      )
                      (else
                        ;; Partner LAG mismatch -> record churn
                        (i32.store (i32.add (local.get $p) (i32.const 96))
                          (i32.add (i32.load (i32.add (local.get $p) (i32.const 96))) (i32.const 1)))
                      )
                    )
                  )
                )
              )
            )
            (local.set $pid (i32.add (local.get $pid) (i32.const 1)))
            (br $scan_lp)
          )
        )
        (br_if $sel_done (i32.lt_s (local.get $best_pid) (i32.const 0)))
        (local.set $p (call $port_ptr (local.get $best_pid)))
        (i32.store (i32.add (local.get $p) (i32.const 24)) (local.get $aid))
        (i32.lt_u (local.get $chosen) (local.get $max_act))
        (@metadata.code.branch_hint "\01")
        (if
          (then
            ;; SELECTED = 1
            (i32.store (i32.add (local.get $p) (i32.const 20)) (i32.const 1))
            (local.set $chosen (i32.add (local.get $chosen) (i32.const 1)))
          )
          (else
            ;; STANDBY = 2
            (i32.store (i32.add (local.get $p) (i32.const 20)) (i32.const 2))
          )
        )
        (local.set $pass (i32.add (local.get $pass) (i32.const 1)))
        (br $sel_lp)
      )
    )
    (call $rebuild_agg_active_list (local.get $aid))
  )

  ;; ==========================================================================
  ;; Tail-Called Periodic TX Machine (Step 3 of RX -> MUX -> Periodic chain)
  ;; Uses sign-ext (i32.extend16_s) for partner clock drift adjustment.
  ;; ==========================================================================
  (func $periodic_fsm_step (param $pid i32) (param $ticks i32) (result i32)
    (local $p i32)
    (local $a_state i32)
    (local $p_state i32)
    (local $ptimer i32)
    (local $period i32)
    (local $drift i32)
    (local.set $p (call $port_ptr (local.get $pid)))

    ;; Disabled port -> NO_PERIODIC (0)
    (i32.eqz (i32.load (i32.add (local.get $p) (i32.const 0))))
    (@metadata.code.branch_hint "\00")
    (if
      (then
        (i32.store (i32.add (local.get $p) (i32.const 16)) (i32.const 0))
        (return (i32.const 0))
      )
    )

    (local.set $a_state (i32.load (i32.add (local.get $p) (i32.const 40))))
    (local.set $p_state (i32.load (i32.add (local.get $p) (i32.const 68))))

    ;; Fast (1s = 2 ticks) if Partner LACP_Timeout bit (0x02) set, else Slow (30s = 60 ticks)
    (if (i32.and (local.get $p_state) (i32.const 0x02))
      (then
        (i32.store (i32.add (local.get $p) (i32.const 16)) (i32.const 1))
        (local.set $period (i32.const 2))
      )
      (else
        (i32.store (i32.add (local.get $p) (i32.const 16)) (i32.const 2))
        (local.set $period (i32.const 60))
      )
    )

    ;; Apply signed 16-bit partner timer drift adjustment (Wasm sign-ext!)
    (local.set $drift (i32.extend16_s (i32.load (i32.add (local.get $p) (i32.const 124)))))
    (local.set $ptimer
      (i32.sub (i32.load (i32.add (local.get $p) (i32.const 80)))
               (i32.add (local.get $ticks) (i32.shr_s (local.get $drift) (i32.const 4)))))

    ;; Trigger PERIODIC_TX (3) if periodic timer expired or NTT is asserted
    (i32.or (i32.le_s (local.get $ptimer) (i32.const 0))
            (i32.ne (i32.load (i32.add (local.get $p) (i32.const 84))) (i32.const 0)))
    (@metadata.code.branch_hint "\01")
    (if
      (then
        (i32.store (i32.add (local.get $p) (i32.const 16)) (i32.const 3))
        (i32.store (i32.add (local.get $p) (i32.const 80)) (local.get $period))
        (call $tx_actor_lacpdu (local.get $pid))
        (return (i32.const 1))
      )
      (else
        (i32.store (i32.add (local.get $p) (i32.const 80)) (local.get $ptimer))
      )
    )
    (i32.const 0)
  )

  ;; ==========================================================================
  ;; Tail-Called MUX State Machine (IEEE 802.1AX Figure 6-15)
  ;; States: 0=DETACHED, 1=WAITING, 2=ATTACHED, 3=COLLECTING_DISTRIBUTING
  ;; Each state handler tail-calls $periodic_fsm_step via return_call!
  ;; ==========================================================================
  (func $mux_st_detached (param $pid i32) (param $ticks i32) (result i32)
    (local $p i32)
    (local $a_state i32)
    (local.set $p (call $port_ptr (local.get $pid)))
    ;; Clear SYNC(0x08), COLLECTING(0x10), DISTRIBUTING(0x20)
    (local.set $a_state
      (i32.and (i32.load (i32.add (local.get $p) (i32.const 40))) (i32.const 0xc7)))
    (i32.store (i32.add (local.get $p) (i32.const 40)) (local.get $a_state))
    (i32.store (i32.add (local.get $p) (i32.const 88)) (i32.const 0)) ;; ready_n = 0

    ;; Transition DETACHED -> WAITING if SELECTED(1) or STANDBY(2)
    (i32.gt_u (i32.load (i32.add (local.get $p) (i32.const 20))) (i32.const 0))
    (@metadata.code.branch_hint "\01")
    (if
      (then
        (i32.store (i32.add (local.get $p) (i32.const 12)) (i32.const 1)) ;; WAITING
        (i32.store (i32.add (local.get $p) (i32.const 76)) (i32.const 2)) ;; wait_while_timer = 2 ticks
        (i32.store (i32.add (local.get $p) (i32.const 84)) (i32.const 1)) ;; NTT = 1
        (global.set $fsm_transitions (i32.add (global.get $fsm_transitions) (i32.const 1)))
      )
    )
    (return_call $periodic_fsm_step (local.get $pid) (local.get $ticks))
  )

  (func $mux_st_waiting (param $pid i32) (param $ticks i32) (result i32)
    (local $p i32)
    (local $sel i32)
    (local $wt i32)
    (local $aid i32)
    (local.set $p (call $port_ptr (local.get $pid)))
    (local.set $sel (i32.load (i32.add (local.get $p) (i32.const 20))))

    ;; If UNSELECTED -> back to DETACHED
    (i32.eqz (local.get $sel))
    (@metadata.code.branch_hint "\00")
    (if
      (then
        (i32.store (i32.add (local.get $p) (i32.const 12)) (i32.const 0))
        (i32.store (i32.add (local.get $p) (i32.const 88)) (i32.const 0))
        (global.set $fsm_transitions (i32.add (global.get $fsm_transitions) (i32.const 1)))
        (return_call $mux_st_detached (local.get $pid) (local.get $ticks))
      )
    )

    ;; Decrement wait_while_timer
    (local.set $wt (i32.sub (i32.load (i32.add (local.get $p) (i32.const 76))) (local.get $ticks)))
    (if (i32.le_s (local.get $wt) (i32.const 0))
      (then
        (i32.store (i32.add (local.get $p) (i32.const 76)) (i32.const 0))
        (i32.store (i32.add (local.get $p) (i32.const 88)) (i32.const 1)) ;; ready_n = 1
      )
      (else
        (i32.store (i32.add (local.get $p) (i32.const 76)) (local.get $wt))
      )
    )

    ;; If SELECTED(1) and ready_n == 1 -> ATTACHED(2)
    (if (i32.and (i32.eq (local.get $sel) (i32.const 1))
                 (i32.ne (i32.load (i32.add (local.get $p) (i32.const 88))) (i32.const 0)))
      (then
        (local.set $aid (i32.load (i32.add (local.get $p) (i32.const 24))))
        (if (i32.ge_s (local.get $aid) (i32.const 0))
          (then (call $rebuild_agg_active_list (local.get $aid)))
        )
        (i32.store (i32.add (local.get $p) (i32.const 12)) (i32.const 2)) ;; ATTACHED
        ;; Assert Actor.Sync (0x08) and NTT
        (i32.store (i32.add (local.get $p) (i32.const 40))
          (i32.or (i32.load (i32.add (local.get $p) (i32.const 40))) (i32.const 0x08)))
        (i32.store (i32.add (local.get $p) (i32.const 84)) (i32.const 1))
        (global.set $fsm_transitions (i32.add (global.get $fsm_transitions) (i32.const 1)))
      )
    )
    (return_call $periodic_fsm_step (local.get $pid) (local.get $ticks))
  )

  (func $mux_st_attached (param $pid i32) (param $ticks i32) (result i32)
    (local $p i32)
    (local $sel i32)
    (local $p_state i32)
    (local $aid i32)
    (local.set $p (call $port_ptr (local.get $pid)))
    (local.set $sel (i32.load (i32.add (local.get $p) (i32.const 20))))

    ;; If UNSELECTED or STANDBY -> DETACHED
    (i32.ne (local.get $sel) (i32.const 1))
    (@metadata.code.branch_hint "\00")
    (if
      (then
        (i32.store (i32.add (local.get $p) (i32.const 12)) (i32.const 0))
        (i32.store (i32.add (local.get $p) (i32.const 84)) (i32.const 1))
        (global.set $fsm_transitions (i32.add (global.get $fsm_transitions) (i32.const 1)))
        (return_call $mux_st_detached (local.get $pid) (local.get $ticks))
      )
    )

    ;; If Partner.Sync (0x08) is set -> COLLECTING_DISTRIBUTING (3)
    (local.set $p_state (i32.load (i32.add (local.get $p) (i32.const 68))))
    (i32.ne (i32.and (local.get $p_state) (i32.const 0x08)) (i32.const 0))
    (@metadata.code.branch_hint "\01")
    (if
      (then
        (i32.store (i32.add (local.get $p) (i32.const 12)) (i32.const 3))
        ;; Set Actor.Sync(0x08) | Actor.Collecting(0x10) | Actor.Distributing(0x20)
        (i32.store (i32.add (local.get $p) (i32.const 40))
          (i32.or (i32.load (i32.add (local.get $p) (i32.const 40))) (i32.const 0x38)))
        (i32.store (i32.add (local.get $p) (i32.const 84)) (i32.const 1))
        (local.set $aid (i32.load (i32.add (local.get $p) (i32.const 24))))
        (if (i32.ge_s (local.get $aid) (i32.const 0))
          (then (call $rebuild_agg_active_list (local.get $aid)))
        )
        (global.set $fsm_transitions (i32.add (global.get $fsm_transitions) (i32.const 1)))
      )
    )
    (return_call $periodic_fsm_step (local.get $pid) (local.get $ticks))
  )

  (func $mux_st_collecting_distributing (param $pid i32) (param $ticks i32) (result i32)
    (local $p i32)
    (local $sel i32)
    (local $p_state i32)
    (local $aid i32)
    (local.set $p (call $port_ptr (local.get $pid)))
    (local.set $sel (i32.load (i32.add (local.get $p) (i32.const 20))))
    (local.set $p_state (i32.load (i32.add (local.get $p) (i32.const 68))))

    ;; Steady-state fast path: SELECTED==1 and Partner.Sync==1
    (i32.and (i32.eq (local.get $sel) (i32.const 1))
             (i32.ne (i32.and (local.get $p_state) (i32.const 0x08)) (i32.const 0)))
    (@metadata.code.branch_hint "\01")
    (if
      (then
        (return_call $periodic_fsm_step (local.get $pid) (local.get $ticks))
      )
      (else
        ;; Lost sync or deselected -> fall back to ATTACHED (clears Collecting/Distributing)
        (i32.store (i32.add (local.get $p) (i32.const 12)) (i32.const 2))
        (i32.store (i32.add (local.get $p) (i32.const 40))
          (i32.and (i32.load (i32.add (local.get $p) (i32.const 40))) (i32.const 0xcf)))
        (i32.store (i32.add (local.get $p) (i32.const 84)) (i32.const 1))
        (local.set $aid (i32.load (i32.add (local.get $p) (i32.const 24))))
        (if (i32.ge_s (local.get $aid) (i32.const 0))
          (then
            (call $rebuild_agg_active_list (local.get $aid))
            (i32.store (i32.add (call $agg_ptr (local.get $aid)) (i32.const 52))
              (i32.add (i32.load (i32.add (call $agg_ptr (local.get $aid)) (i32.const 52))) (i32.const 1)))
          )
        )
        (global.set $fsm_transitions (i32.add (global.get $fsm_transitions) (i32.const 1)))
        (return_call $mux_st_attached (local.get $pid) (local.get $ticks))
      )
    )
    (unreachable)
  )

  (func $mux_fsm_step (param $pid i32) (param $ticks i32) (result i32)
    (local $st i32)
    (local.set $st (i32.load (i32.add (call $port_ptr (local.get $pid)) (i32.const 12))))
    ;; Fast path: already COLLECTING_DISTRIBUTING (3)
    (i32.eq (local.get $st) (i32.const 3))
    (@metadata.code.branch_hint "\01")
    (if
      (then (return_call $mux_st_collecting_distributing (local.get $pid) (local.get $ticks)))
    )
    (if (i32.eq (local.get $st) (i32.const 2))
      (then (return_call $mux_st_attached (local.get $pid) (local.get $ticks)))
    )
    (if (i32.eq (local.get $st) (i32.const 1))
      (then (return_call $mux_st_waiting (local.get $pid) (local.get $ticks)))
    )
    (return_call $mux_st_detached (local.get $pid) (local.get $ticks))
  )

  ;; ==========================================================================
  ;; Tail-Called RX Machine (IEEE 802.1AX Figure 6-10)
  ;; Events: 0=TICK, 1=LACPDU_RX, 2=LINK_DOWN, 3=LINK_UP
  ;; ==========================================================================
  (func $rx_st_port_disabled (param $pid i32) (param $ticks i32) (result i32)
    (local $p i32)
    (local.set $p (call $port_ptr (local.get $pid)))
    (i32.store (i32.add (local.get $p) (i32.const 8)) (i32.const 1))   ;; PORT_DISABLED
    (i32.store (i32.add (local.get $p) (i32.const 20)) (i32.const 0))  ;; UNSELECTED
    (i32.store (i32.add (local.get $p) (i32.const 68)) (i32.const 0))  ;; clear partner state
    (i32.store (i32.add (local.get $p) (i32.const 40))
      (i32.and (i32.load (i32.add (local.get $p) (i32.const 40))) (i32.const 0x07)))
    (global.set $fsm_transitions (i32.add (global.get $fsm_transitions) (i32.const 1)))
    (return_call $mux_fsm_step (local.get $pid) (local.get $ticks))
  )

  (func $rx_st_expired (param $pid i32) (param $ticks i32) (result i32)
    (local $p i32)
    (local.set $p (call $port_ptr (local.get $pid)))
    (i32.store (i32.add (local.get $p) (i32.const 8)) (i32.const 2)) ;; EXPIRED
    ;; Clear Partner.Sync(0x08), set Partner.ShortTimeout(0x02)
    (i32.store (i32.add (local.get $p) (i32.const 68))
      (i32.or (i32.and (i32.load (i32.add (local.get $p) (i32.const 68))) (i32.const 0xf7))
              (i32.const 0x02)))
    ;; Set Actor.Expired(0x80)
    (i32.store (i32.add (local.get $p) (i32.const 40))
      (i32.or (i32.load (i32.add (local.get $p) (i32.const 40))) (i32.const 0x80)))
    (i32.store (i32.add (local.get $p) (i32.const 72)) (i32.const 3)) ;; short_timeout = 3 ticks
    (i32.store (i32.add (local.get $p) (i32.const 84)) (i32.const 1)) ;; NTT
    (global.set $fsm_transitions (i32.add (global.get $fsm_transitions) (i32.const 1)))
    (return_call $mux_fsm_step (local.get $pid) (local.get $ticks))
  )

  (func $rx_st_defaulted (param $pid i32) (param $ticks i32) (result i32)
    (local $p i32)
    (local.set $p (call $port_ptr (local.get $pid)))
    (i32.store (i32.add (local.get $p) (i32.const 8)) (i32.const 4))  ;; DEFAULTED
    (i32.store (i32.add (local.get $p) (i32.const 20)) (i32.const 0)) ;; UNSELECTED
    (i32.store (i32.add (local.get $p) (i32.const 68)) (i32.const 0x04))
    ;; Set Actor.Defaulted(0x40), clear Actor.Expired(0x80)
    (i32.store (i32.add (local.get $p) (i32.const 40))
      (i32.or (i32.and (i32.load (i32.add (local.get $p) (i32.const 40))) (i32.const 0x7f))
              (i32.const 0x40)))
    (global.set $fsm_transitions (i32.add (global.get $fsm_transitions) (i32.const 1)))
    (return_call $mux_fsm_step (local.get $pid) (local.get $ticks))
  )

  (func $rx_st_current (param $pid i32) (param $buf i32) (param $ticks i32) (result i32)
    (local $p i32)
    (local $p_sys_prio i32)
    (local $p_sys_mac i64)
    (local $p_key i32)
    (local $p_port_prio i32)
    (local $p_port_num i32)
    (local $p_state i32)
    (local $rx_partner_mac i64)
    (local $rx_partner_key i32)
    (local $rx_partner_port i32)
    (local $in_sync i32)
    (local $timeout_ticks i32)

    (local.set $p (call $port_ptr (local.get $pid)))

    ;; Validate IEEE 802.3ad LACPDU header with branch-hinted fast path:
    ;;   EtherType == 0x8809, Subtype == 0x01, Version == 0x01,
    ;;   Actor TLV == (0x01, 20), Partner TLV == (0x02, 20)
    (i32.and
      (i32.and
        (i32.eq (call $load_be16 (i32.add (local.get $buf) (i32.const 12))) (i32.const 0x8809))
        (i32.eq (i32.load8_u (i32.add (local.get $buf) (i32.const 14))) (i32.const 0x01)))
      (i32.and
        (i32.and
          (i32.eq (i32.load8_u (i32.add (local.get $buf) (i32.const 15))) (i32.const 0x01))
          (i32.eq (i32.load8_u (i32.add (local.get $buf) (i32.const 16))) (i32.const 0x01)))
        (i32.and
          (i32.eq (i32.load8_u (i32.add (local.get $buf) (i32.const 17))) (i32.const 20))
          (i32.eq (i32.load8_u (i32.add (local.get $buf) (i32.const 36))) (i32.const 0x02)))))
    (@metadata.code.branch_hint "\01")
    (if
      (then
        ;; Fast path: extract Peer's Actor TLV (+18..+32) as OUR Partner Operational state
        (local.set $p_sys_prio (call $load_be16 (i32.add (local.get $buf) (i32.const 18))))
        (local.set $p_sys_mac  (call $load_mac6  (i32.add (local.get $buf) (i32.const 20))))
        (local.set $p_key      (call $load_be16 (i32.add (local.get $buf) (i32.const 26))))
        (local.set $p_port_prio (call $load_be16 (i32.add (local.get $buf) (i32.const 28))))
        (local.set $p_port_num (call $load_be16 (i32.add (local.get $buf) (i32.const 30))))
        (local.set $p_state    (i32.load8_u (i32.add (local.get $buf) (i32.const 32))))

        ;; Extract Peer's Partner TLV (+40..+50) to verify it reflects OUR Actor identity (recordPDU)
        (local.set $rx_partner_mac  (call $load_mac6  (i32.add (local.get $buf) (i32.const 40))))
        (local.set $rx_partner_key  (call $load_be16 (i32.add (local.get $buf) (i32.const 46))))
        (local.set $rx_partner_port (call $load_be16 (i32.add (local.get $buf) (i32.const 50))))

        ;; Store Partner operational info
        (i32.store (i32.add (local.get $p) (i32.const 44)) (local.get $p_sys_prio))
        (i64.store (i32.add (local.get $p) (i32.const 48)) (local.get $p_sys_mac))
        (i32.store (i32.add (local.get $p) (i32.const 56)) (local.get $p_key))
        (i32.store (i32.add (local.get $p) (i32.const 60)) (local.get $p_port_prio))
        (i32.store (i32.add (local.get $p) (i32.const 64)) (local.get $p_port_num))

        ;; Partner.Sync = true iff peer sees our System MAC, Key, Port, and Aggregation bit
        (local.set $in_sync
          (i32.and
            (i32.and
              (i64.eq (local.get $rx_partner_mac) (global.get $ACTOR_SYS_MAC))
              (i32.eq (local.get $rx_partner_key) (i32.load (i32.add (local.get $p) (i32.const 36)))))
            (i32.and
              (i32.eq (local.get $rx_partner_port) (i32.load (i32.add (local.get $p) (i32.const 28))))
              (i32.ne (i32.and (local.get $p_state) (i32.const 0x04)) (i32.const 0)))))

        (if (local.get $in_sync)
          (then (local.set $p_state (i32.or (local.get $p_state) (i32.const 0x08))))
          (else (local.set $p_state (i32.and (local.get $p_state) (i32.const 0xf7))))
        )
        (i32.store (i32.add (local.get $p) (i32.const 68)) (local.get $p_state))

        ;; Clear Actor.Expired(0x80) and Actor.Defaulted(0x40)
        (i32.store (i32.add (local.get $p) (i32.const 40))
          (i32.and (i32.load (i32.add (local.get $p) (i32.const 40))) (i32.const 0x3f)))

        ;; Set current_while_timer: Short=6 ticks (3s), Long=180 ticks (90s)
        (local.set $timeout_ticks
          (select (i32.const 6) (i32.const 180)
            (i32.ne (i32.and (i32.load (i32.add (local.get $p) (i32.const 40))) (i32.const 0x02)) (i32.const 0))))
        (i32.store (i32.add (local.get $p) (i32.const 72)) (local.get $timeout_ticks))
        (i32.store (i32.add (local.get $p) (i32.const 8)) (i32.const 5)) ;; CURRENT
        (i32.store (i32.add (local.get $p) (i32.const 100))
          (i32.add (i32.load (i32.add (local.get $p) (i32.const 100))) (i32.const 1)))
        (global.set $total_lacpdu_rx (i32.add (global.get $total_lacpdu_rx) (i32.const 1)))

        ;; If peer didn't reflect our state yet, assert NTT immediately
        (if (i32.eqz (local.get $in_sync))
          (then (i32.store (i32.add (local.get $p) (i32.const 84)) (i32.const 1)))
        )
        (return_call $mux_fsm_step (local.get $pid) (local.get $ticks))
      )
      (else
        ;; Cold path: malformed LACPDU rejected
        (global.set $bad_lacpdu_drop (i32.add (global.get $bad_lacpdu_drop) (i32.const 1)))
        (return (i32.const -1))
      )
    )
    (unreachable)
  )

  ;; Top-level RX FSM dispatcher (tail-calls into specific RX state handler)
  (func $rx_fsm_step (param $pid i32) (param $event i32) (param $buf i32) (param $ticks i32) (result i32)
    (local $p i32)
    (local $rx_st i32)
    (local $cwt i32)
    (local.set $p (call $port_ptr (local.get $pid)))

    ;; Event 2 = LINK_DOWN
    (i32.eq (local.get $event) (i32.const 2))
    (@metadata.code.branch_hint "\00")
    (if
      (then
        (i32.store (i32.add (local.get $p) (i32.const 0)) (i32.const 0))
        (return_call $rx_st_port_disabled (local.get $pid) (local.get $ticks))
      )
    )

    ;; Event 3 = LINK_UP
    (i32.eq (local.get $event) (i32.const 3))
    (@metadata.code.branch_hint "\00")
    (if
      (then
        (i32.store (i32.add (local.get $p) (i32.const 0)) (i32.const 1))
        (return_call $rx_st_expired (local.get $pid) (local.get $ticks))
      )
    )

    ;; If port disabled, stay disabled
    (i32.eqz (i32.load (i32.add (local.get $p) (i32.const 0))))
    (@metadata.code.branch_hint "\00")
    (if
      (then (return_call $mux_fsm_step (local.get $pid) (local.get $ticks)))
    )

    ;; Event 1 = LACPDU_RX (hot path)
    (i32.eq (local.get $event) (i32.const 1))
    (@metadata.code.branch_hint "\01")
    (if
      (then (return_call $rx_st_current (local.get $pid) (local.get $buf) (local.get $ticks)))
    )

    ;; Event 0 = TICK: decrement current_while_timer
    (local.set $rx_st (i32.load (i32.add (local.get $p) (i32.const 8))))
    (local.set $cwt (i32.sub (i32.load (i32.add (local.get $p) (i32.const 72))) (local.get $ticks)))
    (i32.store (i32.add (local.get $p) (i32.const 72)) (local.get $cwt))

    (if (i32.le_s (local.get $cwt) (i32.const 0))
      (then
        (if (i32.eq (local.get $rx_st) (i32.const 5)) ;; CURRENT -> EXPIRED
          (then (return_call $rx_st_expired (local.get $pid) (local.get $ticks)))
        )
        (if (i32.eq (local.get $rx_st) (i32.const 2)) ;; EXPIRED -> DEFAULTED
          (then (return_call $rx_st_defaulted (local.get $pid) (local.get $ticks)))
        )
      )
    )
    (return_call $mux_fsm_step (local.get $pid) (local.get $ticks))
  )

  ;; ==========================================================================
  ;; IEEE 802.3ad L2 / L3 / L4 Transmit Hash Selector
  ;; Frame descriptor (32 bytes):
  ;;   +0  (i64): dst_mac (48-bit)
  ;;   +8  (i64): src_mac (48-bit)
  ;;   +16 (i32): vlan_id (12-bit) | (frame_len << 16)
  ;;   +20 (i32): src_ipv4
  ;;   +24 (i32): dst_ipv4
  ;;   +28 (i32): (src_port << 16) | dst_port
  ;; ==========================================================================
  (func $select_and_distribute_frame (param $aid i32) (param $fdesc i32) (result i32)
    (local $a i32)
    (local $act_cnt i32)
    (local $mode i32)
    (local $h i32)
    (local $dmac i64)
    (local $smac i64)
    (local $vlen i32)
    (local $sip i32)
    (local $dip i32)
    (local $ports i32)
    (local $slot i32)
    (local $pid i32)
    (local $p i32)
    (local $flen i32)

    (local.set $a (call $agg_ptr (local.get $aid)))
    (local.set $act_cnt (i32.load (i32.add (local.get $a) (i32.const 32))))

    ;; Fast path: aggregator has active distributing member ports
    (i32.gt_u (local.get $act_cnt) (i32.const 0))
    (@metadata.code.branch_hint "\01")
    (if
      (then
        (local.set $mode (i32.load (i32.add (local.get $a) (i32.const 40))))
        (local.set $dmac (i64.load (i32.add (local.get $fdesc) (i32.const 0))))
        (local.set $smac (i64.load (i32.add (local.get $fdesc) (i32.const 8))))
        (local.set $vlen (i32.load (i32.add (local.get $fdesc) (i32.const 16))))
        (local.set $flen (i32.shr_u (local.get $vlen) (i32.const 16)))

        ;; L2 base hash: XOR folded Src/Dst MAC + VLAN ID
        (local.set $h
          (i32.xor
            (i32.xor
              (i32.wrap_i64 (i64.xor (local.get $dmac) (i64.shr_u (local.get $dmac) (i64.const 24))))
              (i32.wrap_i64 (i64.xor (local.get $smac) (i64.shr_u (local.get $smac) (i64.const 24)))))
            (i32.and (local.get $vlen) (i32.const 0x0fff))))

        ;; Mode >= 1: fold L3 IPv4 Src & Dst
        (if (i32.ge_u (local.get $mode) (i32.const 1))
          (then
            (local.set $sip (i32.load (i32.add (local.get $fdesc) (i32.const 20))))
            (local.set $dip (i32.load (i32.add (local.get $fdesc) (i32.const 24))))
            (local.set $h
              (i32.xor (local.get $h)
                (i32.xor (local.get $sip) (i32.rotl (local.get $dip) (i32.const 13)))))
          )
        )

        ;; Mode >= 2: fold L4 TCP/UDP ports
        (if (i32.ge_u (local.get $mode) (i32.const 2))
          (then
            (local.set $ports (i32.load (i32.add (local.get $fdesc) (i32.const 28))))
            (local.set $h
              (i32.xor (local.get $h)
                (i32.xor (i32.shr_u (local.get $ports) (i32.const 16))
                         (i32.and (local.get $ports) (i32.const 0xffff)))))
          )
        )

        ;; Avalanche mix (Murmur3 finalizer)
        (local.set $h (i32.mul (i32.xor (local.get $h) (i32.shr_u (local.get $h) (i32.const 16))) (i32.const 0x85ebca6b)))
        (local.set $h (i32.mul (i32.xor (local.get $h) (i32.shr_u (local.get $h) (i32.const 13))) (i32.const 0xc2b2ae35)))
        (local.set $h (i32.xor (local.get $h) (i32.shr_u (local.get $h) (i32.const 16))))

        (local.set $slot (i32.rem_u (local.get $h) (local.get $act_cnt)))
        (local.set $pid
          (i32.load (i32.add (local.get $a) (i32.add (i32.const 64) (i32.shl (local.get $slot) (i32.const 2))))))
        (local.set $p (call $port_ptr (local.get $pid)))

        ;; Update per-port TX frame & byte counters and aggregator TX counter
        (i32.store (i32.add (local.get $p) (i32.const 108))
          (i32.add (i32.load (i32.add (local.get $p) (i32.const 108))) (i32.const 1)))
        (i64.store (i32.add (local.get $p) (i32.const 112))
          (i64.add (i64.load (i32.add (local.get $p) (i32.const 112))) (i64.extend_i32_u (local.get $flen))))
        (i32.store (i32.add (local.get $a) (i32.const 48))
          (i32.add (i32.load (i32.add (local.get $a) (i32.const 48))) (i32.const 1)))

        (global.set $tx_hash_digest
          (call $fnv_mix (global.get $tx_hash_digest)
            (i64.or (i64.shl (i64.extend_i32_u (local.get $pid)) (i64.const 32))
                    (i64.extend_i32_u (local.get $h)))))
        (return (local.get $pid))
      )
      (else
        ;; Cold path: no distributing ports in LAG -> drop
        (i32.store (i32.add (local.get $a) (i32.const 44))
          (i32.add (i32.load (i32.add (local.get $a) (i32.const 44))) (i32.const 1)))
        (return (i32.const -1))
      )
    )
    (unreachable)
  )

  ;; ==========================================================================
  ;; Deterministic Corpus & Topology Initialization (100% Idempotent)
  ;; ==========================================================================
  (func $init_topology
    (local $i i32)
    (local $p i32)
    (local $a i32)
    (local $aid i32)
    (local $seed i64)
    (local $f i32)

    ;; Reset globals
    (global.set $sim_clock (i32.const 0))
    (global.set $total_lacpdu_rx (i32.const 0))
    (global.set $total_lacpdu_tx (i32.const 0))
    (global.set $bad_lacpdu_drop (i32.const 0))
    (global.set $fsm_transitions (i32.const 0))
    (global.set $tx_hash_digest (i64.const 0xcbf29ce484222325))

    ;; Zero port + aggregator regions (0x0000..0x0FFF)
    (local.set $i (i32.const 0))
    (block $z1_done
      (loop $z1_lp
        (br_if $z1_done (i32.ge_u (local.get $i) (i32.const 4096)))
        (i64.store (local.get $i) (i64.const 0))
        (local.set $i (i32.add (local.get $i) (i32.const 8)))
        (br $z1_lp)
      )
    )

    ;; Initialize 4 Aggregators (keys 100, 200, 300, 400; max_active_ports = 3 each)
    (local.set $aid (i32.const 0))
    (block $ag_done
      (loop $ag_lp
        (br_if $ag_done (i32.ge_u (local.get $aid) (i32.const 4)))
        (local.set $a (call $agg_ptr (local.get $aid)))
        (i32.store (i32.add (local.get $a) (i32.const 0)) (local.get $aid))
        (i32.store (i32.add (local.get $a) (i32.const 4)) (i32.mul (i32.add (local.get $aid) (i32.const 1)) (i32.const 100)))
        (i32.store (i32.add (local.get $a) (i32.const 28)) (i32.const 3)) ;; 3 active + 1 hot standby per LAG
        (i32.store (i32.add (local.get $a) (i32.const 40)) (local.get $aid)) ;; hash_mode 0..3
        (local.set $aid (i32.add (local.get $aid) (i32.const 1)))
        (br $ag_lp)
      )
    )

    ;; Initialize 16 Ports (4 ports per LAG)
    (local.set $i (i32.const 0))
    (block $pt_done
      (loop $pt_lp
        (br_if $pt_done (i32.ge_u (local.get $i) (i32.const 16)))
        (local.set $p (call $port_ptr (local.get $i)))
        (local.set $aid (i32.shr_u (local.get $i) (i32.const 2)))
        (i32.store (i32.add (local.get $p) (i32.const 0)) (i32.const 1)) ;; port_enabled = 1
        (i32.store (i32.add (local.get $p) (i32.const 4)) (i32.const 1)) ;; lacp_enabled = 1
        (i32.store (i32.add (local.get $p) (i32.const 8)) (i32.const 2)) ;; EXPIRED initially
        (i32.store (i32.add (local.get $p) (i32.const 12)) (i32.const 0)) ;; DETACHED
        (i32.store (i32.add (local.get $p) (i32.const 24)) (i32.const -1))
        (i32.store (i32.add (local.get $p) (i32.const 28)) (i32.add (local.get $i) (i32.const 1))) ;; port_num 1..16
        ;; Port priority: base 0x8000 + (i&3)*16 so 4th port in each LAG is standby
        (i32.store (i32.add (local.get $p) (i32.const 32))
          (i32.add (i32.const 0x8000) (i32.shl (i32.and (local.get $i) (i32.const 3)) (i32.const 4))))
        ;; Actor oper key = (aid+1)*100
        (i32.store (i32.add (local.get $p) (i32.const 36))
          (i32.mul (i32.add (local.get $aid) (i32.const 1)) (i32.const 100)))
        ;; Actor state: Active(0x01) | ShortTimeout(0x02 if aid even) | Aggregation(0x04)
        (i32.store (i32.add (local.get $p) (i32.const 40))
          (i32.or (i32.const 0x05) (select (i32.const 0x02) (i32.const 0x00) (i32.eqz (i32.and (local.get $aid) (i32.const 1))))))
        (i32.store (i32.add (local.get $p) (i32.const 72)) (i32.const 6))
        (i32.store (i32.add (local.get $p) (i32.const 80)) (i32.const 1))
        (i32.store (i32.add (local.get $p) (i32.const 92)) (i32.const 25)) ;; 25 Gbps
        ;; Signed 8-bit link metric bias (stored in low byte, negative for high-quality ports)
        (i32.store (i32.add (local.get $p) (i32.const 120))
          (i32.and (i32.sub (i32.mul (i32.and (local.get $i) (i32.const 3)) (i32.const 3)) (i32.const 4)) (i32.const 0xff)))
        ;; Signed 16-bit partner timer drift (-16..+16)
        (i32.store (i32.add (local.get $p) (i32.const 124))
          (i32.and (i32.sub (i32.mul (local.get $i) (i32.const 3)) (i32.const 24)) (i32.const 0xffff)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $pt_lp)
      )
    )

    ;; Synthesize 1,024 deterministic L2/L3/L4 frame descriptors at 0x2000
    (local.set $seed (i64.const 0x8023ad2026121801))
    (local.set $i (i32.const 0))
    (block $fr_done
      (loop $fr_lp
        (br_if $fr_done (i32.ge_u (local.get $i) (i32.const 1024)))
        (local.set $f (i32.add (global.get $FRAMES_BASE) (i32.shl (local.get $i) (i32.const 5))))
        ;; SplitMix64 step
        (local.set $seed (i64.add (local.get $seed) (i64.const 0x9e3779b97f4a7c15)))
        (i64.store (i32.add (local.get $f) (i32.const 0))
          (i64.and (i64.mul (i64.xor (local.get $seed) (i64.shr_u (local.get $seed) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)) (i64.const 0x0000ffffffffffff)))
        (local.set $seed (i64.add (local.get $seed) (i64.const 0x9e3779b97f4a7c15)))
        (i64.store (i32.add (local.get $f) (i32.const 8))
          (i64.and (i64.mul (i64.xor (local.get $seed) (i64.shr_u (local.get $seed) (i64.const 27))) (i64.const 0x94d049bb133111eb)) (i64.const 0x0000ffffffffffff)))
        ;; VLAN (100..227) + frame length (64..1500)
        (i32.store (i32.add (local.get $f) (i32.const 16))
          (i32.or
            (i32.add (i32.const 100) (i32.and (local.get $i) (i32.const 127)))
            (i32.shl (i32.add (i32.const 64) (i32.rem_u (i32.mul (local.get $i) (i32.const 73)) (i32.const 1436))) (i32.const 16))))
        ;; Src IPv4 (10.x.y.z), Dst IPv4 (172.16.x.y)
        (i32.store (i32.add (local.get $f) (i32.const 20))
          (i32.or (i32.const 0x0a000000) (i32.and (i32.wrap_i64 (local.get $seed)) (i32.const 0x00ffffff))))
        (i32.store (i32.add (local.get $f) (i32.const 24))
          (i32.or (i32.const 0xac100000) (i32.and (i32.wrap_i64 (i64.shr_u (local.get $seed) (i64.const 32))) (i32.const 0x0000ffff))))
        ;; L4 src_port | dst_port
        (i32.store (i32.add (local.get $f) (i32.const 28))
          (i32.or
            (i32.shl (i32.add (i32.const 1024) (i32.rem_u (i32.mul (local.get $i) (i32.const 197)) (i32.const 60000))) (i32.const 16))
            (select (i32.const 443) (i32.const 8080) (i32.and (local.get $i) (i32.const 1)))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $fr_lp)
      )
    )
  )

  ;; Helper: feed a valid peer switch LACPDU into port `pid`
  (func $deliver_peer_lacpdu (param $pid i32) (param $override_key i32) (param $peer_sync i32)
    (local $aid i32)
    (local $buf i32)
    (local $p i32)
    (local $peer_mac i64)
    (local $peer_key i32)
    (local $peer_state i32)
    (local.set $aid (i32.shr_u (local.get $pid) (i32.const 2)))
    (local.set $buf (call $lacpdu_ptr (local.get $pid)))
    (local.set $p (call $port_ptr (local.get $pid)))
    (local.set $peer_mac (i64.add (i64.const 0x0000504545520000) (i64.extend_i32_u (i32.add (local.get $aid) (i32.const 1)))))
    (local.set $peer_key
      (select (local.get $override_key)
              (i32.add (i32.const 500) (i32.mul (local.get $aid) (i32.const 50)))
              (i32.ne (local.get $override_key) (i32.const 0))))
    ;; Peer Actor state: Active(0x01) | ShortTimeout(0x02) | Agg(0x04) | optional Sync(0x08)+Coll(0x10)+Dist(0x20)
    (local.set $peer_state
      (i32.or (i32.const 0x07) (select (i32.const 0x38) (i32.const 0x00) (local.get $peer_sync))))
    (call $encode_lacpdu
      (local.get $buf)
      (i32.const 0x4000)
      (local.get $peer_mac)
      (local.get $peer_key)
      (i32.const 0x8000)
      (i32.add (local.get $pid) (i32.const 101))
      (local.get $peer_state)
      ;; Peer's Partner TLV reflects our Actor identity
      (global.get $ACTOR_SYS_PRIO)
      (global.get $ACTOR_SYS_MAC)
      (i32.load (i32.add (local.get $p) (i32.const 36)))
      (i32.load (i32.add (local.get $p) (i32.const 32)))
      (i32.load (i32.add (local.get $p) (i32.const 28)))
      (i32.load (i32.add (local.get $p) (i32.const 40))))
    (drop (call $rx_fsm_step (local.get $pid) (i32.const 1) (local.get $buf) (i32.const 1)))
  )

  ;; Run Selection Logic across all 4 LAGs
  (func $select_all_lags
    (call $run_selection_logic (i32.const 0))
    (call $run_selection_logic (i32.const 1))
    (call $run_selection_logic (i32.const 2))
    (call $run_selection_logic (i32.const 3))
  )

  ;; Advance all 16 ports by `ticks`
  (func $tick_all_ports (param $ticks i32)
    (local $pid i32)
    (global.set $sim_clock (i32.add (global.get $sim_clock) (local.get $ticks)))
    (local.set $pid (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $pid) (i32.const 16)))
        (drop (call $rx_fsm_step (local.get $pid) (i32.const 0) (i32.const 0) (local.get $ticks)))
        (local.set $pid (i32.add (local.get $pid) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Distribute all 1,024 synthesized frames across the 4 LAGs
  (func $distribute_burst (param $rounds i32)
    (local $r i32)
    (local $i i32)
    (local $aid i32)
    (local.set $r (i32.const 0))
    (block $rdone
      (loop $rlp
        (br_if $rdone (i32.ge_u (local.get $r) (local.get $rounds)))
        (local.set $i (i32.const 0))
        (block $fdone
          (loop $flp
            (br_if $fdone (i32.ge_u (local.get $i) (i32.const 1024)))
            (local.set $aid (i32.and (i32.add (local.get $i) (local.get $r)) (i32.const 3)))
            (drop (call $select_and_distribute_frame
                    (local.get $aid)
                    (i32.add (global.get $FRAMES_BASE) (i32.shl (local.get $i) (i32.const 5)))))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $flp)
          )
        )
        (local.set $r (i32.add (local.get $r) (i32.const 1)))
        (br $rlp)
      )
    )
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure, Idempotent, Zero Imports)
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $round i32)
    (local $pid i32)
    (local $aid i32)
    (local $p i32)
    (local $a i32)
    (local $buf i32)
    (local $h i64)

    (call $init_topology)

    ;; Execute 6 full LACP lifecycle rounds (bring-up, traffic, fault/failover, traffic, recovery)
    (local.set $round (i32.const 0))
    (block $rounds_done
      (loop $rounds_lp
        (br_if $rounds_done (i32.ge_u (local.get $round) (i32.const 6)))

        ;; Phase 1: Deliver initial peer LACPDUs on all 16 ports (bring-up)
        (local.set $pid (i32.const 0))
        (block $p1_done
          (loop $p1_lp
            (br_if $p1_done (i32.ge_u (local.get $pid) (i32.const 16)))
            (call $deliver_peer_lacpdu (local.get $pid) (i32.const 0) (i32.const 0))
            (local.set $pid (i32.add (local.get $pid) (i32.const 1)))
            (br $p1_lp)
          )
        )
        (call $select_all_lags)
        (call $tick_all_ports (i32.const 2))

        ;; Second handshake wave with Partner.Sync = 1 -> moves SELECTED ports to COLLECTING_DISTRIBUTING
        (local.set $pid (i32.const 0))
        (block $p2_done
          (loop $p2_lp
            (br_if $p2_done (i32.ge_u (local.get $pid) (i32.const 16)))
            (call $deliver_peer_lacpdu (local.get $pid) (i32.const 0) (i32.const 1))
            (local.set $pid (i32.add (local.get $pid) (i32.const 1)))
            (br $p2_lp)
          )
        )
        (call $select_all_lags)
        (call $tick_all_ports (i32.const 2))

        ;; Phase 2: Steady-state traffic distribution across all 4 LAGs (2,048 frames)
        (call $distribute_burst (i32.const 2))

        ;; Phase 3: Link flap on port (round & 3) and port (4 + (round & 3)),
        ;; plus partner key churn on port 9, plus timeout expiry on port 13!
        (drop (call $rx_fsm_step (i32.and (local.get $round) (i32.const 3)) (i32.const 2) (i32.const 0) (i32.const 1)))
        (drop (call $rx_fsm_step (i32.add (i32.const 4) (i32.and (local.get $round) (i32.const 3))) (i32.const 2) (i32.const 0) (i32.const 1)))
        ;; Partner key mismatch on port 9 (churn)
        (call $deliver_peer_lacpdu (i32.const 9) (i32.const 9999) (i32.const 1))
        ;; Expire port 13 by advancing timer
        (drop (call $rx_fsm_step (i32.const 13) (i32.const 0) (i32.const 0) (i32.const 10)))
        (drop (call $rx_fsm_step (i32.const 13) (i32.const 0) (i32.const 0) (i32.const 5)))
        ;; Re-run Selection Logic -> Standby ports promote to SELECTED -> ATTACHED -> COLLECTING_DISTRIBUTING!
        (call $select_all_lags)
        (call $tick_all_ports (i32.const 3))
        (call $tick_all_ports (i32.const 2))

        ;; Phase 4: Corrupted LACPDU adversarial probe (bad subtype 0x99 -> rejected on cold path)
        (local.set $buf (call $lacpdu_ptr (i32.const 0)))
        (i32.store8 (i32.add (local.get $buf) (i32.const 14)) (i32.const 0x99))
        (drop (call $rx_fsm_step (i32.const 2) (i32.const 1) (local.get $buf) (i32.const 1)))

        ;; Phase 5: Distribute 2,048 frames over the failed-over topology
        (call $distribute_burst (i32.const 2))

        ;; Phase 6: Link recovery on flapped ports
        (drop (call $rx_fsm_step (i32.and (local.get $round) (i32.const 3)) (i32.const 3) (i32.const 0) (i32.const 1)))
        (drop (call $rx_fsm_step (i32.add (i32.const 4) (i32.and (local.get $round) (i32.const 3))) (i32.const 3) (i32.const 0) (i32.const 1)))

        (local.set $round (i32.add (local.get $round) (i32.const 1)))
        (br $rounds_lp)
      )
    )

    ;; Final deterministic FNV-1a 64-bit checksum over entire LACP state
    (local.set $h (global.get $tx_hash_digest))
    (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (global.get $total_lacpdu_rx))))
    (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (global.get $total_lacpdu_tx))))
    (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (global.get $bad_lacpdu_drop))))
    (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (global.get $fsm_transitions))))

    ;; Hash all 16 Port Structs
    (local.set $pid (i32.const 0))
    (block $hp_done
      (loop $hp_lp
        (br_if $hp_done (i32.ge_u (local.get $pid) (i32.const 16)))
        (local.set $p (call $port_ptr (local.get $pid)))
        (local.set $h (call $fnv_mix (local.get $h) (i64.load (i32.add (local.get $p) (i32.const 8)))))
        (local.set $h (call $fnv_mix (local.get $h) (i64.load (i32.add (local.get $p) (i32.const 40)))))
        (local.set $h (call $fnv_mix (local.get $h) (i64.load (i32.add (local.get $p) (i32.const 64)))))
        (local.set $h (call $fnv_mix (local.get $h) (i64.load (i32.add (local.get $p) (i32.const 96)))))
        (local.set $h (call $fnv_mix (local.get $h) (i64.load (i32.add (local.get $p) (i32.const 104)))))
        (local.set $h (call $fnv_mix (local.get $h) (i64.load (i32.add (local.get $p) (i32.const 112)))))
        (local.set $pid (i32.add (local.get $pid) (i32.const 1)))
        (br $hp_lp)
      )
    )

    ;; Hash all 4 Aggregator Structs
    (local.set $aid (i32.const 0))
    (block $ha_done
      (loop $ha_lp
        (br_if $ha_done (i32.ge_u (local.get $aid) (i32.const 4)))
        (local.set $a (call $agg_ptr (local.get $aid)))
        (local.set $h (call $fnv_mix (local.get $h) (i64.load (i32.add (local.get $a) (i32.const 32)))))
        (local.set $h (call $fnv_mix (local.get $h) (i64.load (i32.add (local.get $a) (i32.const 48)))))
        (local.set $aid (i32.add (local.get $aid) (i32.const 1)))
        (br $ha_lp)
      )
    )
    (local.get $h)
  )
)
