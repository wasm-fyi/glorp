(module
  ;; ==========================================================================
  ;; p4-header-parser-graph: Programmable P4-16 Packet Parser State Graph,
  ;; RFC 1071/1624 Checksum Verifier/Deparser, and Match-Action Ingress Engine
  ;;
  ;; Wasm 3.0 features actively exercised:
  ;;   - tail-call                 : zero-stack-growth return_call_ref across all
  ;;                                 15 P4 parser extract states (incl. recursive
  ;;                                 QinQ VLAN, MPLS stack, IPv6 ext, VXLAN/Geneve/GRE)
  ;;   - typed-function-references : (type $parse_state), typed table of
  ;;                                 (ref $parse_state), return_call_ref $parse_state
  ;;   - branch-hinting            : @metadata.code.branch_hint on bounds checks,
  ;;                                 checksum fast-paths, IPv4 options, tunnel limits
  ;;   - extended-const            : arithmetic global initializers & data offsets
  ;;
  ;; Linear Memory Layout (4 pages = 256 KiB):
  ;;   0x0000..0x00FF : Programmable EtherType / IP-Proto -> Parser State LUTs
  ;;   0x0200..0x03FF : 16-entry IPv4 LPM Routing Table (16 B/entry)
  ;;   0x0400..0x05FF : Per-state transition & action telemetry counters
  ;;   0x1000..0x10FF : Active Parsed Header Vector (PHV, 256 B)
  ;;   0x2000..0x21FF : Active Wire Packet Buffer (512 B)
  ;;   0x4000..0x3FFFF: Pre-synthesized 768-packet corpus (256 B stride + 4B len)
  ;; ==========================================================================

  ;; Typed P4 parser state handler signature:
  ;; (pkt_base, cursor_off, pkt_end, phv_ptr, tunnel_depth) -> status (0=accept, >0=reject)
  (type $parse_state (func (param i32 i32 i32 i32 i32) (result i32)))

  (memory (export "memory") 4)

  ;; Extended-const layout globals (Wasm 3.0 extended-const!)
  (global $LPM_TABLE_BASE  i32 (i32.add (i32.const 0x0100) (i32.const 0x0100)))
  (global $STATS_BASE      i32 (i32.mul (i32.const 64) (i32.const 16)))
  (global $PHV_BASE        i32 (i32.mul (i32.const 16) (i32.const 256)))
  (global $PKT_BUF_BASE    i32 (i32.add (i32.mul (i32.const 16) (i32.const 256)) (i32.const 0x1000)))
  (global $CORPUS_BASE     i32 (i32.mul (i32.const 64) (i32.const 256)))
  (global $CORPUS_COUNT    i32 (i32.sub (i32.mul (i32.const 16) (i32.const 49)) (i32.const 16))) ;; 768 packets

  ;; Pre-populated 16-entry IPv4 LPM Routing Table at $LPM_TABLE_BASE (0x0200)
  ;; Entry format (16 bytes LE): prefix_be(u32), mask_be(u32), prefix_len(u32), (ecmp_port | (dscp<<8) | (action<<16))
  (data (i32.add (i32.const 0x0100) (i32.const 0x0100))
    ;; 10.1.0.0/16 -> port 1, dscp 46, FWD_ECMP(1)
    "\00\00\01\0a" "\00\00\ff\ff" "\10\00\00\00" "\01\2e\01\00"
    ;; 10.2.0.0/16 -> port 2, dscp 34, FWD_ECMP(1)
    "\00\00\02\0a" "\00\00\ff\ff" "\10\00\00\00" "\02\22\01\00"
    ;; 10.0.0.0/8  -> port 3, dscp 18, FWD_ECMP(1)
    "\00\00\00\0a" "\00\00\00\ff" "\08\00\00\00" "\03\12\01\00"
    ;; 172.16.1.0/24 -> port 4, dscp 26, VXLAN_DECAP_FWD(2)
    "\00\01\10\ac" "\00\ff\ff\ff" "\18\00\00\00" "\04\1a\02\00"
    ;; 172.16.0.0/12 -> port 5, dscp 10, FWD_ECMP(1)
    "\00\00\10\ac" "\00\00\f0\ff" "\0c\00\00\00" "\05\0a\01\00"
    ;; 192.168.10.0/24 -> port 6, dscp 40, MPLS_SWAP_FWD(3)
    "\00\0a\a8\c0" "\00\ff\ff\ff" "\18\00\00\00" "\06\28\03\00"
    ;; 192.168.0.0/16 -> port 7, dscp 0, FWD_ECMP(1)
    "\00\00\a8\c0" "\00\00\ff\ff" "\10\00\00\00" "\07\00\01\00"
    ;; 0.0.0.0/0 default route -> port 0, dscp 0, FWD_ECMP(1)
    "\00\00\00\00" "\00\00\00\00" "\00\00\00\00" "\00\00\01\00"
  )

  ;; Typed P4 Parser State Graph Table (Wasm 3.0 typed-function-references!)
  (table $parser_graph 16 (ref $parse_state) (ref.func $st_reject))
  (elem (i32.const 0) (ref $parse_state)
    (ref.func $st_start)       ;; 0: START
    (ref.func $st_ethernet)    ;; 1: ETHERNET
    (ref.func $st_vlan)        ;; 2: VLAN (802.1Q / 802.1ad QinQ)
    (ref.func $st_mpls)        ;; 3: MPLS label stack
    (ref.func $st_arp)         ;; 4: ARP
    (ref.func $st_ipv4)        ;; 5: IPv4 (+ options + RFC 1071 checksum)
    (ref.func $st_ipv6)        ;; 6: IPv6
    (ref.func $st_ipv6_ext)    ;; 7: IPv6 Extension Headers
    (ref.func $st_tcp)         ;; 8: TCP (+ options + pseudo-header checksum)
    (ref.func $st_udp)         ;; 9: UDP (+ tunnel port dispatch)
    (ref.func $st_vxlan)       ;; 10: VXLAN (encap -> inner Ethernet)
    (ref.func $st_geneve)      ;; 11: GENEVE (variable options -> inner L2/L3)
    (ref.func $st_gre)         ;; 12: GRE (C/K/S flags -> inner L2/L3/MPLS)
    (ref.func $st_icmp)        ;; 13: ICMPv4 / ICMPv6
    (ref.func $st_accept)      ;; 14: ACCEPT
    (ref.func $st_reject)      ;; 15: REJECT
  )

  ;; Global digest & counters (reset every benchmark() call)
  (global $pipeline_digest (mut i64) (i64.const 0xcbf29ce484222325))
  (global $accepted_pkts   (mut i32) (i32.const 0))
  (global $rejected_pkts   (mut i32) (i32.const 0))
  (global $cksum_rewrites  (mut i32) (i32.const 0))
  (global $acl_drops       (mut i32) (i32.const 0))
  (global $acl_mirrors     (mut i32) (i32.const 0))

  ;; ==========================================================================
  ;; Big-endian byte readers / writers & FNV-1a mix
  ;; ==========================================================================
  (func $fnv_mix (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 0x100000001b3))
  )

  (func $be16 (param $p i32) (result i32)
    (i32.or (i32.shl (i32.load8_u (local.get $p)) (i32.const 8))
            (i32.load8_u (i32.add (local.get $p) (i32.const 1))))
  )

  (func $be32 (param $p i32) (result i32)
    (i32.or
      (i32.or (i32.shl (i32.load8_u (local.get $p)) (i32.const 24))
              (i32.shl (i32.load8_u (i32.add (local.get $p) (i32.const 1))) (i32.const 16)))
      (i32.or (i32.shl (i32.load8_u (i32.add (local.get $p) (i32.const 2))) (i32.const 8))
              (i32.load8_u (i32.add (local.get $p) (i32.const 3)))))
  )

  (func $be48 (param $p i32) (result i64)
    (i64.or
      (i64.shl (i64.extend_i32_u (call $be16 (local.get $p))) (i64.const 32))
      (i64.extend_i32_u (call $be32 (i32.add (local.get $p) (i32.const 2)))))
  )

  (func $be64 (param $p i32) (result i64)
    (i64.or
      (i64.shl (i64.extend_i32_u (call $be32 (local.get $p))) (i64.const 32))
      (i64.extend_i32_u (call $be32 (i32.add (local.get $p) (i32.const 4)))))
  )

  (func $put_be16 (param $p i32) (param $v i32)
    (i32.store8 (local.get $p) (i32.shr_u (local.get $v) (i32.const 8)))
    (i32.store8 (i32.add (local.get $p) (i32.const 1)) (local.get $v))
  )

  (func $put_be32 (param $p i32) (param $v i32)
    (i32.store8 (local.get $p) (i32.shr_u (local.get $v) (i32.const 24)))
    (i32.store8 (i32.add (local.get $p) (i32.const 1)) (i32.shr_u (local.get $v) (i32.const 16)))
    (i32.store8 (i32.add (local.get $p) (i32.const 2)) (i32.shr_u (local.get $v) (i32.const 8)))
    (i32.store8 (i32.add (local.get $p) (i32.const 3)) (local.get $v))
  )

  (func $bump_state_cnt (param $sid i32)
    (local $addr i32)
    (local.set $addr (i32.add (global.get $STATS_BASE) (i32.shl (local.get $sid) (i32.const 2))))
    (i32.store (local.get $addr) (i32.add (i32.load (local.get $addr)) (i32.const 1)))
  )

  ;; ==========================================================================
  ;; RFC 1071 One's-Complement Internet Checksum (IPv4 header & TCP/IPv4/IPv6)
  ;; ==========================================================================
  (func $ones_comp_fold (param $sum i32) (result i32)
    (local.set $sum (i32.add (i32.and (local.get $sum) (i32.const 0xffff)) (i32.shr_u (local.get $sum) (i32.const 16))))
    (local.set $sum (i32.add (i32.and (local.get $sum) (i32.const 0xffff)) (i32.shr_u (local.get $sum) (i32.const 16))))
    (i32.and (i32.xor (local.get $sum) (i32.const 0xffff)) (i32.const 0xffff))
  )

  (func $inet_cksum_sum (param $ptr i32) (param $len i32) (param $init i32) (result i32)
    (local $sum i32)
    (local $i i32)
    (local.set $sum (local.get $init))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (i32.add (local.get $i) (i32.const 1)) (local.get $len)))
        (local.set $sum (i32.add (local.get $sum) (call $be16 (i32.add (local.get $ptr) (local.get $i)))))
        (local.set $i (i32.add (local.get $i) (i32.const 2)))
        (br $lp)
      )
    )
    ;; Trailing odd byte if len is odd
    (i32.lt_u (local.get $i) (local.get $len))
    (@metadata.code.branch_hint "\00")
    (if
      (then
        (local.set $sum
          (i32.add (local.get $sum) (i32.shl (i32.load8_u (i32.add (local.get $ptr) (local.get $i))) (i32.const 8))))
      )
    )
    (local.get $sum)
  )

  ;; RFC 1624 Incremental Checksum Update: HC' = ~(~HC + ~m + m')
  (func $rfc1624_update (param $old_cksum i32) (param $old16 i32) (param $new16 i32) (result i32)
    (local $s i32)
    (local.set $s
      (i32.add
        (i32.add
          (i32.and (i32.xor (local.get $old_cksum) (i32.const 0xffff)) (i32.const 0xffff))
          (i32.and (i32.xor (local.get $old16) (i32.const 0xffff)) (i32.const 0xffff)))
        (i32.and (local.get $new16) (i32.const 0xffff))))
    (call $ones_comp_fold (local.get $s))
  )

  ;; Helper: record error status into PHV and tail-call $st_reject via return_call_ref
  (func $reject_with (param $pkt i32) (param $off i32) (param $end i32) (param $phv i32) (param $depth i32) (param $code i32) (result i32)
    (i32.store (i32.add (local.get $phv) (i32.const 4)) (local.get $code))
    (return_call_ref $parse_state
      (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth)
      (ref.func $st_reject))
  )

  ;; Helper: EtherType -> next typed parser state function reference
  (func $resolve_ethertype_state (param $etype i32) (result (ref $parse_state))
    ;; Hot path: IPv4 (0x0800)
    (i32.eq (local.get $etype) (i32.const 0x0800))
    (@metadata.code.branch_hint "\01")
    (if (then (return (table.get $parser_graph (i32.const 5)))))
    ;; IPv6 (0x86DD)
    (if (i32.eq (local.get $etype) (i32.const 0x86dd))
      (then (return (table.get $parser_graph (i32.const 6)))))
    ;; 802.1Q VLAN (0x8100) or 802.1ad QinQ (0x88A8)
    (if (i32.or (i32.eq (local.get $etype) (i32.const 0x8100))
                (i32.eq (local.get $etype) (i32.const 0x88a8)))
      (then (return (table.get $parser_graph (i32.const 2)))))
    ;; MPLS Unicast/Multicast (0x8847 / 0x8848)
    (if (i32.or (i32.eq (local.get $etype) (i32.const 0x8847))
                (i32.eq (local.get $etype) (i32.const 0x8848)))
      (then (return (table.get $parser_graph (i32.const 3)))))
    ;; ARP (0x0806)
    (if (i32.eq (local.get $etype) (i32.const 0x0806))
      (then (return (table.get $parser_graph (i32.const 4)))))
    ;; Transparent Ethernet Bridging inside GRE (0x6558)
    (if (i32.eq (local.get $etype) (i32.const 0x6558))
      (then (return (table.get $parser_graph (i32.const 1)))))
    (table.get $parser_graph (i32.const 14)) ;; ACCEPT unknown payload
  )

  ;; Helper: IP protocol / IPv6 Next Header -> next typed parser state funcref
  (func $resolve_ip_proto_state (param $proto i32) (param $is_v6 i32) (result (ref $parse_state))
    ;; Hot path: TCP (6)
    (i32.eq (local.get $proto) (i32.const 6))
    (@metadata.code.branch_hint "\01")
    (if (then (return (table.get $parser_graph (i32.const 8)))))
    ;; UDP (17)
    (if (i32.eq (local.get $proto) (i32.const 17))
      (then (return (table.get $parser_graph (i32.const 9)))))
    ;; GRE (47)
    (if (i32.eq (local.get $proto) (i32.const 47))
      (then (return (table.get $parser_graph (i32.const 12)))))
    ;; ICMP (1) / ICMPv6 (58)
    (if (i32.or (i32.eq (local.get $proto) (i32.const 1))
                (i32.eq (local.get $proto) (i32.const 58)))
      (then (return (table.get $parser_graph (i32.const 13)))))
    ;; IP-in-IP (4) -> recursive IPv4
    (if (i32.eq (local.get $proto) (i32.const 4))
      (then (return (table.get $parser_graph (i32.const 5)))))
    ;; 6in4 (41) -> recursive IPv6
    (if (i32.eq (local.get $proto) (i32.const 41))
      (then (return (table.get $parser_graph (i32.const 6)))))
    ;; IPv6 extension headers: Hop-by-Hop(0), Routing(43), Fragment(44), DestOpts(60)
    (if (local.get $is_v6)
      (then
        (if (i32.or (i32.or (i32.eq (local.get $proto) (i32.const 0))
                            (i32.eq (local.get $proto) (i32.const 43)))
                    (i32.or (i32.eq (local.get $proto) (i32.const 44))
                            (i32.eq (local.get $proto) (i32.const 60))))
          (then (return (table.get $parser_graph (i32.const 7)))))
      )
    )
    (table.get $parser_graph (i32.const 14)) ;; ACCEPT
  )

  ;; ==========================================================================
  ;; P4 PARSER STATE 0: START
  ;; ==========================================================================
  (func $st_start (type $parse_state) (param $pkt i32) (param $off i32) (param $end i32) (param $phv i32) (param $depth i32) (result i32)
    (local $i i32)
    ;; Zero 256-byte PHV metadata
    (local.set $i (i32.const 0))
    (block $zdone
      (loop $zlp
        (br_if $zdone (i32.ge_u (local.get $i) (i32.const 256)))
        (i64.store (i32.add (local.get $phv) (local.get $i)) (i64.const 0))
        (local.set $i (i32.add (local.get $i) (i32.const 8)))
        (br $zlp)
      )
    )
    (call $bump_state_cnt (i32.const 0))
    (return_call_ref $parse_state
      (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (i32.const 0)
      (ref.func $st_ethernet))
  )

  ;; ==========================================================================
  ;; P4 PARSER STATE 1: ETHERNET (14 bytes)
  ;; ==========================================================================
  (func $st_ethernet (type $parse_state) (param $pkt i32) (param $off i32) (param $end i32) (param $phv i32) (param $depth i32) (result i32)
    (local $cur i32)
    (local $etype i32)
    (local $bit i32)
    (call $bump_state_cnt (i32.const 1))
    (i32.store (i32.add (local.get $phv) (i32.const 180))
      (i32.add (i32.load (i32.add (local.get $phv) (i32.const 180))) (i32.const 1)))

    ;; Tunnel recursion depth guard (cold path)
    (i32.gt_u (local.get $depth) (i32.const 3))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 4))))

    ;; Bounds check: need 14 bytes (hot path valid)
    (i32.gt_u (i32.add (local.get $off) (i32.const 14)) (local.get $end))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 1))))

    (local.set $cur (i32.add (local.get $pkt) (local.get $off)))
    (local.set $etype (call $be16 (i32.add (local.get $cur) (i32.const 12))))

    (if (i32.eqz (local.get $depth))
      (then
        (i64.store (i32.add (local.get $phv) (i32.const 8)) (call $be48 (local.get $cur)))
        (i64.store (i32.add (local.get $phv) (i32.const 16)) (call $be48 (i32.add (local.get $cur) (i32.const 6))))
        (i32.store (i32.add (local.get $phv) (i32.const 24)) (local.get $etype))
        (local.set $bit (i32.const 1)) ;; bit 0: outer Eth
      )
      (else
        (local.set $bit (i32.shl (i32.const 1) (i32.const 13))) ;; bit 13: inner Eth
      )
    )
    (i32.store (local.get $phv) (i32.or (i32.load (local.get $phv)) (local.get $bit)))

    (return_call_ref $parse_state
      (local.get $pkt) (i32.add (local.get $off) (i32.const 14)) (local.get $end) (local.get $phv) (local.get $depth)
      (call $resolve_ethertype_state (local.get $etype)))
  )

  ;; ==========================================================================
  ;; P4 PARSER STATE 2: 802.1Q / 802.1ad QinQ VLAN Tag (4 bytes, recursive)
  ;; ==========================================================================
  (func $st_vlan (type $parse_state) (param $pkt i32) (param $off i32) (param $end i32) (param $phv i32) (param $depth i32) (result i32)
    (local $cur i32)
    (local $tci i32)
    (local $vid i32)
    (local $etype i32)
    (local $vdepth i32)
    (call $bump_state_cnt (i32.const 2))
    (i32.store (i32.add (local.get $phv) (i32.const 180))
      (i32.add (i32.load (i32.add (local.get $phv) (i32.const 180))) (i32.const 1)))

    (i32.gt_u (i32.add (local.get $off) (i32.const 4)) (local.get $end))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 1))))

    (local.set $vdepth (i32.load (i32.add (local.get $phv) (i32.const 28))))
    (i32.ge_u (local.get $vdepth) (i32.const 4))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 4))))

    (local.set $cur (i32.add (local.get $pkt) (local.get $off)))
    (local.set $tci (call $be16 (local.get $cur)))
    (local.set $vid (i32.and (local.get $tci) (i32.const 0x0fff)))
    (local.set $etype (call $be16 (i32.add (local.get $cur) (i32.const 2))))

    (if (i32.eqz (local.get $vdepth))
      (then
        (i32.store (i32.add (local.get $phv) (i32.const 32)) (local.get $vid))
        (i32.store (local.get $phv) (i32.or (i32.load (local.get $phv)) (i32.const 2)))
      )
      (else
        (i32.store (i32.add (local.get $phv) (i32.const 36)) (local.get $vid))
        (i32.store (local.get $phv) (i32.or (i32.load (local.get $phv)) (i32.const 4)))
      )
    )
    (i32.store (i32.add (local.get $phv) (i32.const 28)) (i32.add (local.get $vdepth) (i32.const 1)))

    (return_call_ref $parse_state
      (local.get $pkt) (i32.add (local.get $off) (i32.const 4)) (local.get $end) (local.get $phv) (local.get $depth)
      (call $resolve_ethertype_state (local.get $etype)))
  )

  ;; ==========================================================================
  ;; P4 PARSER STATE 3: MPLS Label Stack Entry (4 bytes, tail-recursive on BoS==0)
  ;; ==========================================================================
  (func $st_mpls (type $parse_state) (param $pkt i32) (param $off i32) (param $end i32) (param $phv i32) (param $depth i32) (result i32)
    (local $cur i32)
    (local $lse i32)
    (local $label i32)
    (local $bos i32)
    (local $mdepth i32)
    (local $next_off i32)
    (local $ip_ver i32)
    (call $bump_state_cnt (i32.const 3))
    (i32.store (i32.add (local.get $phv) (i32.const 180))
      (i32.add (i32.load (i32.add (local.get $phv) (i32.const 180))) (i32.const 1)))

    (i32.gt_u (i32.add (local.get $off) (i32.const 4)) (local.get $end))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 1))))

    (local.set $mdepth (i32.load (i32.add (local.get $phv) (i32.const 40))))
    (i32.ge_u (local.get $mdepth) (i32.const 8))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 4))))

    (local.set $cur (i32.add (local.get $pkt) (local.get $off)))
    (local.set $lse (call $be32 (local.get $cur)))
    (local.set $label (i32.shr_u (local.get $lse) (i32.const 12)))
    (local.set $bos (i32.and (i32.shr_u (local.get $lse) (i32.const 8)) (i32.const 1)))

    (if (i32.eqz (local.get $mdepth))
      (then (i32.store (i32.add (local.get $phv) (i32.const 44)) (local.get $label)))
    )
    (i32.store (i32.add (local.get $phv) (i32.const 48)) (local.get $label))
    (i32.store (i32.add (local.get $phv) (i32.const 40)) (i32.add (local.get $mdepth) (i32.const 1)))
    (i32.store (local.get $phv) (i32.or (i32.load (local.get $phv)) (i32.const 8)))
    (local.set $next_off (i32.add (local.get $off) (i32.const 4)))

    ;; If BoS == 0 -> loop back into $st_mpls via return_call_ref!
    (if (i32.eqz (local.get $bos))
      (then
        (return_call_ref $parse_state
          (local.get $pkt) (local.get $next_off) (local.get $end) (local.get $phv) (local.get $depth)
          (ref.func $st_mpls))
      )
    )

    ;; Bottom of stack: lookahead IP version nibble
    (i32.ge_u (local.get $next_off) (local.get $end))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call_ref $parse_state (local.get $pkt) (local.get $next_off) (local.get $end) (local.get $phv) (local.get $depth) (ref.func $st_accept))))

    (local.set $ip_ver (i32.shr_u (i32.load8_u (i32.add (local.get $pkt) (local.get $next_off))) (i32.const 4)))
    (if (i32.eq (local.get $ip_ver) (i32.const 4))
      (then (return_call_ref $parse_state (local.get $pkt) (local.get $next_off) (local.get $end) (local.get $phv) (local.get $depth) (ref.func $st_ipv4)))
    )
    (if (i32.eq (local.get $ip_ver) (i32.const 6))
      (then (return_call_ref $parse_state (local.get $pkt) (local.get $next_off) (local.get $end) (local.get $phv) (local.get $depth) (ref.func $st_ipv6)))
    )
    (return_call_ref $parse_state (local.get $pkt) (local.get $next_off) (local.get $end) (local.get $phv) (local.get $depth) (ref.func $st_accept))
  )

  ;; ==========================================================================
  ;; P4 PARSER STATE 4: ARP (28 bytes)
  ;; ==========================================================================
  (func $st_arp (type $parse_state) (param $pkt i32) (param $off i32) (param $end i32) (param $phv i32) (param $depth i32) (result i32)
    (local $cur i32)
    (call $bump_state_cnt (i32.const 4))
    (i32.store (i32.add (local.get $phv) (i32.const 180))
      (i32.add (i32.load (i32.add (local.get $phv) (i32.const 180))) (i32.const 1)))
    (i32.gt_u (i32.add (local.get $off) (i32.const 28)) (local.get $end))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 1))))
    (local.set $cur (i32.add (local.get $pkt) (local.get $off)))
    (i32.store (i32.add (local.get $phv) (i32.const 52)) (call $be32 (i32.add (local.get $cur) (i32.const 14))))
    (i32.store (i32.add (local.get $phv) (i32.const 56)) (call $be32 (i32.add (local.get $cur) (i32.const 24))))
    (i32.store (local.get $phv) (i32.or (i32.load (local.get $phv)) (i32.const 16)))
    (return_call_ref $parse_state
      (local.get $pkt) (i32.add (local.get $off) (i32.const 28)) (local.get $end) (local.get $phv) (local.get $depth)
      (ref.func $st_accept))
  )

  ;; ==========================================================================
  ;; P4 PARSER STATE 5: IPv4 (20..60 bytes + RFC 1071 Header Checksum Verify)
  ;; ==========================================================================
  (func $st_ipv4 (type $parse_state) (param $pkt i32) (param $off i32) (param $end i32) (param $phv i32) (param $depth i32) (result i32)
    (local $cur i32)
    (local $ver_ihl i32)
    (local $ihl_bytes i32)
    (local $proto i32)
    (local $ttl i32)
    (local $dscp i32)
    (local $ck i32)
    (local $next_depth i32)
    (call $bump_state_cnt (i32.const 5))
    (i32.store (i32.add (local.get $phv) (i32.const 180))
      (i32.add (i32.load (i32.add (local.get $phv) (i32.const 180))) (i32.const 1)))

    (i32.gt_u (i32.add (local.get $off) (i32.const 20)) (local.get $end))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 1))))

    (local.set $cur (i32.add (local.get $pkt) (local.get $off)))
    (local.set $ver_ihl (i32.load8_u (local.get $cur)))

    ;; Validate version == 4
    (i32.ne (i32.shr_u (local.get $ver_ihl) (i32.const 4)) (i32.const 4))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 5))))

    (local.set $ihl_bytes (i32.shl (i32.and (local.get $ver_ihl) (i32.const 0x0f)) (i32.const 2)))
    (i32.or (i32.lt_u (local.get $ihl_bytes) (i32.const 20))
            (i32.gt_u (i32.add (local.get $off) (local.get $ihl_bytes)) (local.get $end)))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 6))))

    ;; Verify RFC 1071 IPv4 Header Checksum (should fold to 0)
    (local.set $ck (call $ones_comp_fold (call $inet_cksum_sum (local.get $cur) (local.get $ihl_bytes) (i32.const 0))))
    (i32.eqz (local.get $ck))
    (@metadata.code.branch_hint "\01")
    (if
      (then
        (i32.store (i32.add (local.get $phv) (i32.const 68)) (i32.const 1))
      )
      (else
        (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 2))
      )
    )

    (local.set $dscp (i32.shr_u (i32.load8_u (i32.add (local.get $cur) (i32.const 1))) (i32.const 2)))
    (local.set $ttl  (i32.load8_u (i32.add (local.get $cur) (i32.const 8))))
    (local.set $proto (i32.load8_u (i32.add (local.get $cur) (i32.const 9))))

    (if (i32.eqz (local.get $depth))
      (then
        (i32.store (i32.add (local.get $phv) (i32.const 52)) (call $be32 (i32.add (local.get $cur) (i32.const 12))))
        (i32.store (i32.add (local.get $phv) (i32.const 56)) (call $be32 (i32.add (local.get $cur) (i32.const 16))))
        (i32.store (i32.add (local.get $phv) (i32.const 60))
          (i32.or (local.get $proto) (i32.or (i32.shl (local.get $ttl) (i32.const 8)) (i32.shl (local.get $dscp) (i32.const 16)))))
        (i32.store (i32.add (local.get $phv) (i32.const 64)) (local.get $off))
        (i32.store (local.get $phv) (i32.or (i32.load (local.get $phv)) (i32.const 32)))
      )
      (else
        (i32.store (i32.add (local.get $phv) (i32.const 152)) (call $be32 (i32.add (local.get $cur) (i32.const 12))))
        (i32.store (i32.add (local.get $phv) (i32.const 156)) (call $be32 (i32.add (local.get $cur) (i32.const 16))))
        (i32.store (local.get $phv) (i32.or (i32.load (local.get $phv)) (i32.shl (i32.const 1) (i32.const 14))))
      )
    )

    ;; If IP-in-IP (4) or 6in4 (41), bump tunnel depth and mark tunnel_type=4
    (local.set $next_depth (local.get $depth))
    (if (i32.or (i32.eq (local.get $proto) (i32.const 4)) (i32.eq (local.get $proto) (i32.const 41)))
      (then
        (i32.store (i32.add (local.get $phv) (i32.const 144)) (i32.const 4))
        (local.set $next_depth (i32.add (local.get $depth) (i32.const 1)))
      )
    )

    (return_call_ref $parse_state
      (local.get $pkt) (i32.add (local.get $off) (local.get $ihl_bytes)) (local.get $end) (local.get $phv) (local.get $next_depth)
      (call $resolve_ip_proto_state (local.get $proto) (i32.const 0)))
  )

  ;; ==========================================================================
  ;; P4 PARSER STATE 6: IPv6 (40 bytes)
  ;; ==========================================================================
  (func $st_ipv6 (type $parse_state) (param $pkt i32) (param $off i32) (param $end i32) (param $phv i32) (param $depth i32) (result i32)
    (local $cur i32)
    (local $nh i32)
    (call $bump_state_cnt (i32.const 6))
    (i32.store (i32.add (local.get $phv) (i32.const 180))
      (i32.add (i32.load (i32.add (local.get $phv) (i32.const 180))) (i32.const 1)))

    (i32.gt_u (i32.add (local.get $off) (i32.const 40)) (local.get $end))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 1))))

    (local.set $cur (i32.add (local.get $pkt) (local.get $off)))
    (i32.ne (i32.shr_u (i32.load8_u (local.get $cur)) (i32.const 4)) (i32.const 6))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 5))))

    (local.set $nh (i32.load8_u (i32.add (local.get $cur) (i32.const 6))))
    (i64.store (i32.add (local.get $phv) (i32.const 72)) (call $be64 (i32.add (local.get $cur) (i32.const 8))))
    (i64.store (i32.add (local.get $phv) (i32.const 80)) (call $be64 (i32.add (local.get $cur) (i32.const 16))))
    (i64.store (i32.add (local.get $phv) (i32.const 88)) (call $be64 (i32.add (local.get $cur) (i32.const 24))))
    (i64.store (i32.add (local.get $phv) (i32.const 96)) (call $be64 (i32.add (local.get $cur) (i32.const 32))))
    (i32.store (i32.add (local.get $phv) (i32.const 108)) (local.get $nh))

    (if (i32.eqz (local.get $depth))
      (then (i32.store (local.get $phv) (i32.or (i32.load (local.get $phv)) (i32.const 64))))
      (else (i32.store (local.get $phv) (i32.or (i32.load (local.get $phv)) (i32.shl (i32.const 1) (i32.const 15)))))
    )

    (return_call_ref $parse_state
      (local.get $pkt) (i32.add (local.get $off) (i32.const 40)) (local.get $end) (local.get $phv) (local.get $depth)
      (call $resolve_ip_proto_state (local.get $nh) (i32.const 1)))
  )

  ;; ==========================================================================
  ;; P4 PARSER STATE 7: IPv6 Extension Header Chain (Hop-by-Hop / Routing / DestOpts)
  ;; ==========================================================================
  (func $st_ipv6_ext (type $parse_state) (param $pkt i32) (param $off i32) (param $end i32) (param $phv i32) (param $depth i32) (result i32)
    (local $cur i32)
    (local $nh i32)
    (local $ext_len i32)
    (local $cnt i32)
    (call $bump_state_cnt (i32.const 7))
    (i32.store (i32.add (local.get $phv) (i32.const 180))
      (i32.add (i32.load (i32.add (local.get $phv) (i32.const 180))) (i32.const 1)))

    (i32.gt_u (i32.add (local.get $off) (i32.const 8)) (local.get $end))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 1))))

    (local.set $cnt (i32.load (i32.add (local.get $phv) (i32.const 104))))
    (i32.ge_u (local.get $cnt) (i32.const 6))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 4))))

    (local.set $cur (i32.add (local.get $pkt) (local.get $off)))
    (local.set $nh (i32.load8_u (local.get $cur)))
    (local.set $ext_len (i32.shl (i32.add (i32.load8_u (i32.add (local.get $cur) (i32.const 1))) (i32.const 1)) (i32.const 3)))

    (i32.gt_u (i32.add (local.get $off) (local.get $ext_len)) (local.get $end))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 1))))

    (i32.store (i32.add (local.get $phv) (i32.const 104)) (i32.add (local.get $cnt) (i32.const 1)))
    (i32.store (i32.add (local.get $phv) (i32.const 108)) (local.get $nh))

    (return_call_ref $parse_state
      (local.get $pkt) (i32.add (local.get $off) (local.get $ext_len)) (local.get $end) (local.get $phv) (local.get $depth)
      (call $resolve_ip_proto_state (local.get $nh) (i32.const 1)))
  )

  ;; ==========================================================================
  ;; P4 PARSER STATE 8: TCP (20..60 bytes + Options TLV Walker + Pseudo-Header Checksum)
  ;; ==========================================================================
  (func $st_tcp (type $parse_state) (param $pkt i32) (param $off i32) (param $end i32) (param $phv i32) (param $depth i32) (result i32)
    (local $cur i32)
    (local $data_off i32)
    (local $opt_p i32)
    (local $opt_end i32)
    (local $kind i32)
    (local $olen i32)
    (local $tcp_len i32)
    (local $psum i32)
    (local $s_ip i32)
    (local $d_ip i32)
    (local $ck i32)
    (local $v6_flag i32)
    (local $sp i32)
    (local $dp i32)
    (call $bump_state_cnt (i32.const 8))
    (i32.store (i32.add (local.get $phv) (i32.const 180))
      (i32.add (i32.load (i32.add (local.get $phv) (i32.const 180))) (i32.const 1)))

    (i32.gt_u (i32.add (local.get $off) (i32.const 20)) (local.get $end))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 1))))

    (local.set $cur (i32.add (local.get $pkt) (local.get $off)))
    (local.set $data_off (i32.shl (i32.shr_u (i32.load8_u (i32.add (local.get $cur) (i32.const 12))) (i32.const 4)) (i32.const 2)))
    (i32.or (i32.lt_u (local.get $data_off) (i32.const 20))
            (i32.gt_u (i32.add (local.get $off) (local.get $data_off)) (local.get $end)))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 6))))

    (local.set $sp (call $be16 (local.get $cur)))
    (local.set $dp (call $be16 (i32.add (local.get $cur) (i32.const 2))))
    (i32.store (i32.add (local.get $phv) (i32.const 112)) (local.get $sp))
    (i32.store (i32.add (local.get $phv) (i32.const 116)) (local.get $dp))
    (i32.store (i32.add (local.get $phv) (i32.const 120)) (call $be32 (i32.add (local.get $cur) (i32.const 4))))
    (i32.store (i32.add (local.get $phv) (i32.const 124)) (call $be32 (i32.add (local.get $cur) (i32.const 8))))
    (i32.store (i32.add (local.get $phv) (i32.const 128)) (i32.load8_u (i32.add (local.get $cur) (i32.const 13))))

    (if (i32.eqz (local.get $depth))
      (then (i32.store (local.get $phv) (i32.or (i32.load (local.get $phv)) (i32.const 128))))
      (else
        (i32.store (i32.add (local.get $phv) (i32.const 160)) (i32.or (i32.shl (local.get $sp) (i32.const 16)) (local.get $dp)))
        (i32.store (local.get $phv) (i32.or (i32.load (local.get $phv)) (i32.shl (i32.const 1) (i32.const 16))))
      )
    )

    ;; Walk TCP options (MSS kind=2, WScale kind=3, NOP=1, EOL=0)
    (if (i32.gt_u (local.get $data_off) (i32.const 20))
      (then
        (local.set $opt_p (i32.add (local.get $cur) (i32.const 20)))
        (local.set $opt_end (i32.add (local.get $cur) (local.get $data_off)))
        (block $opt_done
          (loop $opt_lp
            (br_if $opt_done (i32.ge_u (local.get $opt_p) (local.get $opt_end)))
            (local.set $kind (i32.load8_u (local.get $opt_p)))
            (br_if $opt_done (i32.eqz (local.get $kind))) ;; EOL
            (if (i32.eq (local.get $kind) (i32.const 1))
              (then
                (local.set $opt_p (i32.add (local.get $opt_p) (i32.const 1)))
                (br $opt_lp)
              )
            )
            (br_if $opt_done (i32.ge_u (i32.add (local.get $opt_p) (i32.const 1)) (local.get $opt_end)))
            (local.set $olen (i32.load8_u (i32.add (local.get $opt_p) (i32.const 1))))
            (br_if $opt_done (i32.or (i32.lt_u (local.get $olen) (i32.const 2))
                                     (i32.gt_u (i32.add (local.get $opt_p) (local.get $olen)) (local.get $opt_end))))
            (if (i32.and (i32.eq (local.get $kind) (i32.const 2)) (i32.eq (local.get $olen) (i32.const 4)))
              (then (i32.store (i32.add (local.get $phv) (i32.const 132)) (call $be16 (i32.add (local.get $opt_p) (i32.const 2)))))
            )
            (if (i32.and (i32.eq (local.get $kind) (i32.const 3)) (i32.eq (local.get $olen) (i32.const 3)))
              (then (i32.store (i32.add (local.get $phv) (i32.const 136)) (i32.load8_u (i32.add (local.get $opt_p) (i32.const 2)))))
            )
            (local.set $opt_p (i32.add (local.get $opt_p) (local.get $olen)))
            (br $opt_lp)
          )
        )
      )
    )

    ;; Verify TCP checksum with IPv4 or IPv6 pseudo-header
    (local.set $tcp_len (i32.sub (local.get $end) (local.get $off)))
    (local.set $v6_flag
      (select
        (i32.and (i32.load (local.get $phv)) (i32.const 64))
        (i32.and (i32.load (local.get $phv)) (i32.shl (i32.const 1) (i32.const 15)))
        (i32.eqz (local.get $depth))))
    (if (local.get $v6_flag)
      (then
        ;; IPv6 pseudo-header sum (src+dst 32 bytes stored as 4 x i64 in PHV +72..+103 + proto 6 + tcp_len)
        (local.set $psum (i32.add (i32.const 6) (local.get $tcp_len)))
        (local.set $psum (i32.add (local.get $psum) (call $sum_u64_be16 (i64.load (i32.add (local.get $phv) (i32.const 72))))))
        (local.set $psum (i32.add (local.get $psum) (call $sum_u64_be16 (i64.load (i32.add (local.get $phv) (i32.const 80))))))
        (local.set $psum (i32.add (local.get $psum) (call $sum_u64_be16 (i64.load (i32.add (local.get $phv) (i32.const 88))))))
        (local.set $psum (i32.add (local.get $psum) (call $sum_u64_be16 (i64.load (i32.add (local.get $phv) (i32.const 96))))))
      )
      (else
        (local.set $s_ip
          (select (i32.load (i32.add (local.get $phv) (i32.const 52)))
                  (i32.load (i32.add (local.get $phv) (i32.const 152)))
                  (i32.eqz (local.get $depth))))
        (local.set $d_ip
          (select (i32.load (i32.add (local.get $phv) (i32.const 56)))
                  (i32.load (i32.add (local.get $phv) (i32.const 156)))
                  (i32.eqz (local.get $depth))))
        (local.set $psum
          (i32.add
            (i32.add (i32.shr_u (local.get $s_ip) (i32.const 16)) (i32.and (local.get $s_ip) (i32.const 0xffff)))
            (i32.add (i32.shr_u (local.get $d_ip) (i32.const 16)) (i32.and (local.get $d_ip) (i32.const 0xffff)))))
        (local.set $psum (i32.add (local.get $psum) (i32.add (i32.const 6) (local.get $tcp_len))))
      )
    )
    (local.set $ck (call $ones_comp_fold (call $inet_cksum_sum (local.get $cur) (local.get $tcp_len) (local.get $psum))))
    (i32.eqz (local.get $ck))
    (@metadata.code.branch_hint "\01")
    (if
      (then (i32.store (i32.add (local.get $phv) (i32.const 140)) (i32.const 1)))
      (else (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 3)))
    )

    (return_call_ref $parse_state
      (local.get $pkt) (i32.add (local.get $off) (local.get $data_off)) (local.get $end) (local.get $phv) (local.get $depth)
      (ref.func $st_accept))
  )

  (func $sum_u64_be16 (param $v i64) (result i32)
    (i32.add
      (i32.add (i32.and (i32.wrap_i64 (i64.shr_u (local.get $v) (i64.const 48))) (i32.const 0xffff))
               (i32.and (i32.wrap_i64 (i64.shr_u (local.get $v) (i64.const 32))) (i32.const 0xffff)))
      (i32.add (i32.and (i32.wrap_i64 (i64.shr_u (local.get $v) (i64.const 16))) (i32.const 0xffff))
               (i32.and (i32.wrap_i64 (local.get $v)) (i32.const 0xffff))))
  )

  ;; ==========================================================================
  ;; P4 PARSER STATE 9: UDP (8 bytes -> VXLAN:4789, GENEVE:6081, or ACCEPT)
  ;; ==========================================================================
  (func $st_udp (type $parse_state) (param $pkt i32) (param $off i32) (param $end i32) (param $phv i32) (param $depth i32) (result i32)
    (local $cur i32)
    (local $sp i32)
    (local $dp i32)
    (call $bump_state_cnt (i32.const 9))
    (i32.store (i32.add (local.get $phv) (i32.const 180))
      (i32.add (i32.load (i32.add (local.get $phv) (i32.const 180))) (i32.const 1)))

    (i32.gt_u (i32.add (local.get $off) (i32.const 8)) (local.get $end))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 1))))

    (local.set $cur (i32.add (local.get $pkt) (local.get $off)))
    (local.set $sp (call $be16 (local.get $cur)))
    (local.set $dp (call $be16 (i32.add (local.get $cur) (i32.const 2))))
    (i32.store (i32.add (local.get $phv) (i32.const 112)) (local.get $sp))
    (i32.store (i32.add (local.get $phv) (i32.const 116)) (local.get $dp))
    (i32.store (local.get $phv) (i32.or (i32.load (local.get $phv)) (i32.const 256)))

    ;; VXLAN dst port 4789
    (if (i32.eq (local.get $dp) (i32.const 4789))
      (then
        (return_call_ref $parse_state
          (local.get $pkt) (i32.add (local.get $off) (i32.const 8)) (local.get $end) (local.get $phv) (local.get $depth)
          (ref.func $st_vxlan))
      )
    )
    ;; GENEVE dst port 6081
    (if (i32.eq (local.get $dp) (i32.const 6081))
      (then
        (return_call_ref $parse_state
          (local.get $pkt) (i32.add (local.get $off) (i32.const 8)) (local.get $end) (local.get $phv) (local.get $depth)
          (ref.func $st_geneve))
      )
    )
    (return_call_ref $parse_state
      (local.get $pkt) (i32.add (local.get $off) (i32.const 8)) (local.get $end) (local.get $phv) (local.get $depth)
      (ref.func $st_accept))
  )

  ;; ==========================================================================
  ;; P4 PARSER STATE 10: VXLAN (8 bytes -> Recursive Inner Ethernet!)
  ;; ==========================================================================
  (func $st_vxlan (type $parse_state) (param $pkt i32) (param $off i32) (param $end i32) (param $phv i32) (param $depth i32) (result i32)
    (local $cur i32)
    (local $vni i32)
    (call $bump_state_cnt (i32.const 10))
    (i32.store (i32.add (local.get $phv) (i32.const 180))
      (i32.add (i32.load (i32.add (local.get $phv) (i32.const 180))) (i32.const 1)))

    (i32.gt_u (i32.add (local.get $off) (i32.const 8)) (local.get $end))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 1))))

    (local.set $cur (i32.add (local.get $pkt) (local.get $off)))
    (local.set $vni (i32.shr_u (call $be32 (i32.add (local.get $cur) (i32.const 4))) (i32.const 8)))
    (i32.store (i32.add (local.get $phv) (i32.const 144)) (i32.const 1)) ;; VXLAN
    (i32.store (i32.add (local.get $phv) (i32.const 148)) (local.get $vni))
    (i32.store (local.get $phv) (i32.or (i32.load (local.get $phv)) (i32.const 1024)))

    ;; Tail-call back into $st_ethernet for inner L2 frame!
    (return_call_ref $parse_state
      (local.get $pkt) (i32.add (local.get $off) (i32.const 8)) (local.get $end) (local.get $phv) (i32.add (local.get $depth) (i32.const 1))
      (ref.func $st_ethernet))
  )

  ;; ==========================================================================
  ;; P4 PARSER STATE 11: GENEVE (8 + opt_len*4 bytes -> Inner Eth/IPv4/IPv6)
  ;; ==========================================================================
  (func $st_geneve (type $parse_state) (param $pkt i32) (param $off i32) (param $end i32) (param $phv i32) (param $depth i32) (result i32)
    (local $cur i32)
    (local $opt_bytes i32)
    (local $proto i32)
    (local $vni i32)
    (local $hdr_len i32)
    (call $bump_state_cnt (i32.const 11))
    (i32.store (i32.add (local.get $phv) (i32.const 180))
      (i32.add (i32.load (i32.add (local.get $phv) (i32.const 180))) (i32.const 1)))

    (i32.gt_u (i32.add (local.get $off) (i32.const 8)) (local.get $end))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 1))))

    (local.set $cur (i32.add (local.get $pkt) (local.get $off)))
    (local.set $opt_bytes (i32.shl (i32.and (i32.load8_u (local.get $cur)) (i32.const 0x3f)) (i32.const 2)))
    (local.set $hdr_len (i32.add (i32.const 8) (local.get $opt_bytes)))
    (i32.gt_u (i32.add (local.get $off) (local.get $hdr_len)) (local.get $end))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 1))))

    (local.set $proto (call $be16 (i32.add (local.get $cur) (i32.const 2))))
    (local.set $vni (i32.shr_u (call $be32 (i32.add (local.get $cur) (i32.const 4))) (i32.const 8)))
    (i32.store (i32.add (local.get $phv) (i32.const 144)) (i32.const 2)) ;; GENEVE
    (i32.store (i32.add (local.get $phv) (i32.const 148)) (local.get $vni))
    (i32.store (local.get $phv) (i32.or (i32.load (local.get $phv)) (i32.const 2048)))

    (return_call_ref $parse_state
      (local.get $pkt) (i32.add (local.get $off) (local.get $hdr_len)) (local.get $end) (local.get $phv) (i32.add (local.get $depth) (i32.const 1))
      (call $resolve_ethertype_state (local.get $proto)))
  )

  ;; ==========================================================================
  ;; P4 PARSER STATE 12: GRE (RFC 2784/2890: C/K/S optional fields -> Inner Proto)
  ;; ==========================================================================
  (func $st_gre (type $parse_state) (param $pkt i32) (param $off i32) (param $end i32) (param $phv i32) (param $depth i32) (result i32)
    (local $cur i32)
    (local $flags i32)
    (local $proto i32)
    (local $hdr_len i32)
    (local $key_off i32)
    (call $bump_state_cnt (i32.const 12))
    (i32.store (i32.add (local.get $phv) (i32.const 180))
      (i32.add (i32.load (i32.add (local.get $phv) (i32.const 180))) (i32.const 1)))

    (i32.gt_u (i32.add (local.get $off) (i32.const 4)) (local.get $end))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 1))))

    (local.set $cur (i32.add (local.get $pkt) (local.get $off)))
    (local.set $flags (call $be16 (local.get $cur)))
    (local.set $proto (call $be16 (i32.add (local.get $cur) (i32.const 2))))
    (local.set $hdr_len (i32.const 4))
    (if (i32.and (local.get $flags) (i32.const 0x8000)) ;; C bit (checksum + reserved)
      (then (local.set $hdr_len (i32.add (local.get $hdr_len) (i32.const 4))))
    )
    (local.set $key_off (local.get $hdr_len))
    (if (i32.and (local.get $flags) (i32.const 0x2000)) ;; K bit (32-bit Key)
      (then (local.set $hdr_len (i32.add (local.get $hdr_len) (i32.const 4))))
    )
    (if (i32.and (local.get $flags) (i32.const 0x1000)) ;; S bit (32-bit Seq)
      (then (local.set $hdr_len (i32.add (local.get $hdr_len) (i32.const 4))))
    )

    (i32.gt_u (i32.add (local.get $off) (local.get $hdr_len)) (local.get $end))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 1))))

    (i32.store (i32.add (local.get $phv) (i32.const 144)) (i32.const 3)) ;; GRE
    (if (i32.and (local.get $flags) (i32.const 0x2000))
      (then (i32.store (i32.add (local.get $phv) (i32.const 148)) (call $be32 (i32.add (local.get $cur) (local.get $key_off)))))
    )
    (i32.store (local.get $phv) (i32.or (i32.load (local.get $phv)) (i32.const 4096)))

    (return_call_ref $parse_state
      (local.get $pkt) (i32.add (local.get $off) (local.get $hdr_len)) (local.get $end) (local.get $phv) (i32.add (local.get $depth) (i32.const 1))
      (call $resolve_ethertype_state (local.get $proto)))
  )

  ;; ==========================================================================
  ;; P4 PARSER STATE 13: ICMP / ICMPv6 (8 bytes)
  ;; ==========================================================================
  (func $st_icmp (type $parse_state) (param $pkt i32) (param $off i32) (param $end i32) (param $phv i32) (param $depth i32) (result i32)
    (local $cur i32)
    (call $bump_state_cnt (i32.const 13))
    (i32.store (i32.add (local.get $phv) (i32.const 180))
      (i32.add (i32.load (i32.add (local.get $phv) (i32.const 180))) (i32.const 1)))
    (i32.gt_u (i32.add (local.get $off) (i32.const 8)) (local.get $end))
    (@metadata.code.branch_hint "\00")
    (if (then (return_call $reject_with (local.get $pkt) (local.get $off) (local.get $end) (local.get $phv) (local.get $depth) (i32.const 1))))
    (local.set $cur (i32.add (local.get $pkt) (local.get $off)))
    (i32.store (i32.add (local.get $phv) (i32.const 112)) (call $be16 (local.get $cur))) ;; type+code
    (i32.store (i32.add (local.get $phv) (i32.const 116)) (call $be16 (i32.add (local.get $cur) (i32.const 4)))) ;; id
    (i32.store (local.get $phv) (i32.or (i32.load (local.get $phv)) (i32.const 512)))
    (return_call_ref $parse_state
      (local.get $pkt) (i32.add (local.get $off) (i32.const 8)) (local.get $end) (local.get $phv) (local.get $depth)
      (ref.func $st_accept))
  )

  ;; ==========================================================================
  ;; P4 PARSER TERMINAL STATES: ACCEPT (14) & REJECT (15)
  ;; ==========================================================================
  (func $st_accept (type $parse_state) (param $pkt i32) (param $off i32) (param $end i32) (param $phv i32) (param $depth i32) (result i32)
    (call $bump_state_cnt (i32.const 14))
    (i32.store (i32.add (local.get $phv) (i32.const 164)) (local.get $off))
    (i32.store (i32.add (local.get $phv) (i32.const 168)) (i32.sub (local.get $end) (local.get $off)))
    (i32.store (i32.add (local.get $phv) (i32.const 4)) (i32.const 0))
    (global.set $accepted_pkts (i32.add (global.get $accepted_pkts) (i32.const 1)))
    (i32.const 0)
  )

  (func $st_reject (type $parse_state) (param $pkt i32) (param $off i32) (param $end i32) (param $phv i32) (param $depth i32) (result i32)
    (call $bump_state_cnt (i32.const 15))
    (i32.store (i32.add (local.get $phv) (i32.const 164)) (local.get $off))
    (global.set $rejected_pkts (i32.add (global.get $rejected_pkts) (i32.const 1)))
    (i32.load (i32.add (local.get $phv) (i32.const 4)))
  )

  ;; ==========================================================================
  ;; P4 Ingress Match-Action Pipeline + RFC 1624 Deparser Checksum Rewrite
  ;; ==========================================================================
  (func $p4_match_action_and_deparse (param $pkt i32) (param $phv i32)
    (local $bmp i32)
    (local $dst_ip i32)
    (local $i i32)
    (local $ent i32)
    (local $best_plen i32)
    (local $best_meta i32)
    (local $plen i32)
    (local $port i32)
    (local $new_dscp i32)
    (local $action i32)
    (local $ip_off i32)
    (local $ip_ptr i32)
    (local $old_w0 i32)
    (local $new_w0 i32)
    (local $old_w4 i32)
    (local $new_w4 i32)
    (local $ttl i32)
    (local $ck i32)
    (local $tflags i32)
    (local $dp i32)

    (local.set $bmp (i32.load (local.get $phv)))
    (local.set $best_plen (i32.const -1))
    (local.set $best_meta (i32.const 0x00010000))

    ;; 1. IPv4 LPM Routing Table Lookup (8 entries at $LPM_TABLE_BASE)
    (if (i32.and (local.get $bmp) (i32.const 32))
      (then
        (local.set $dst_ip (i32.load (i32.add (local.get $phv) (i32.const 56))))
        (local.set $i (i32.const 0))
        (block $lpm_done
          (loop $lpm_lp
            (br_if $lpm_done (i32.ge_u (local.get $i) (i32.const 8)))
            (local.set $ent (i32.add (global.get $LPM_TABLE_BASE) (i32.shl (local.get $i) (i32.const 4))))
            (if (i32.eq (i32.and (local.get $dst_ip) (i32.load (i32.add (local.get $ent) (i32.const 4))))
                        (i32.load (local.get $ent)))
              (then
                (local.set $plen (i32.load (i32.add (local.get $ent) (i32.const 8))))
                (if (i32.gt_s (local.get $plen) (local.get $best_plen))
                  (then
                    (local.set $best_plen (local.get $plen))
                    (local.set $best_meta (i32.load (i32.add (local.get $ent) (i32.const 12))))
                  )
                )
              )
            )
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $lpm_lp)
          )
        )
      )
    )

    (local.set $port (i32.and (local.get $best_meta) (i32.const 0xff)))
    (local.set $new_dscp (i32.and (i32.shr_u (local.get $best_meta) (i32.const 8)) (i32.const 0x3f)))
    (local.set $action (i32.shr_u (local.get $best_meta) (i32.const 16)))

    ;; 2. L4 ACL inspection (TCP SYN+FIN drop, HTTPS 443 telemetry mirror)
    (if (i32.and (local.get $bmp) (i32.const 128))
      (then
        (local.set $tflags (i32.load (i32.add (local.get $phv) (i32.const 128))))
        (local.set $dp (i32.load (i32.add (local.get $phv) (i32.const 116))))
        ;; Drop illegal SYN+FIN (0x03)
        (i32.eq (i32.and (local.get $tflags) (i32.const 0x03)) (i32.const 0x03))
        (@metadata.code.branch_hint "\00")
        (if
          (then
            (local.set $action (i32.const 0))
            (global.set $acl_drops (i32.add (global.get $acl_drops) (i32.const 1)))
          )
          (else
            (if (i32.eq (local.get $dp) (i32.const 443))
              (then
                (local.set $action (i32.const 4))
                (global.set $acl_mirrors (i32.add (global.get $acl_mirrors) (i32.const 1)))
              )
            )
          )
        )
      )
    )

    ;; 3. Deparser: decrement IPv4 TTL, rewrite DSCP, apply RFC 1624 incremental checksum update
    (if (i32.and (i32.ne (local.get $action) (i32.const 0))
                 (i32.ne (i32.and (local.get $bmp) (i32.const 32)) (i32.const 0)))
      (then
        (local.set $ip_off (i32.load (i32.add (local.get $phv) (i32.const 64))))
        (local.set $ip_ptr (i32.add (local.get $pkt) (local.get $ip_off)))
        (local.set $ttl (i32.load8_u (i32.add (local.get $ip_ptr) (i32.const 8))))
        (i32.gt_u (local.get $ttl) (i32.const 1))
        (@metadata.code.branch_hint "\01")
        (if
          (then
            (local.set $ck (call $be16 (i32.add (local.get $ip_ptr) (i32.const 10))))
            ;; Rewrite DSCP in word 0 (bytes 0..1)
            (local.set $old_w0 (call $be16 (local.get $ip_ptr)))
            (local.set $new_w0
              (i32.or (i32.and (local.get $old_w0) (i32.const 0xff03))
                      (i32.shl (local.get $new_dscp) (i32.const 2))))
            (local.set $ck (call $rfc1624_update (local.get $ck) (local.get $old_w0) (local.get $new_w0)))
            (call $put_be16 (local.get $ip_ptr) (local.get $new_w0))
            ;; Decrement TTL in word 4 (bytes 8..9)
            (local.set $old_w4 (call $be16 (i32.add (local.get $ip_ptr) (i32.const 8))))
            (local.set $new_w4 (i32.sub (local.get $old_w4) (i32.const 0x0100)))
            (local.set $ck (call $rfc1624_update (local.get $ck) (local.get $old_w4) (local.get $new_w4)))
            (call $put_be16 (i32.add (local.get $ip_ptr) (i32.const 8)) (local.get $new_w4))
            (call $put_be16 (i32.add (local.get $ip_ptr) (i32.const 10)) (local.get $ck))
            (global.set $cksum_rewrites (i32.add (global.get $cksum_rewrites) (i32.const 1)))
          )
          (else
            ;; TTL expired -> drop
            (local.set $action (i32.const 0))
          )
        )
      )
    )

    (i32.store (i32.add (local.get $phv) (i32.const 172)) (local.get $action))
    (i32.store (i32.add (local.get $phv) (i32.const 176)) (local.get $port))
  )

  ;; ==========================================================================
  ;; Realistic Multi-Encapsulation Wire Packet Corpus Synthesizer (768 packets)
  ;; Generates real Ethernet/QinQ/MPLS/IPv4(+opts)/IPv6(+ext)/VXLAN/Geneve/GRE/TCP/ARP
  ;; with valid RFC 1071 IPv4 and TCP pseudo-header checksums!
  ;; ==========================================================================
  (func $write_eth (param $p i32) (param $id i32) (param $etype i32) (result i32)
    ;; Dst MAC 00:1b:21:xx:yy:zz
    (i32.store8 (i32.add (local.get $p) (i32.const 0)) (i32.const 0x00))
    (i32.store8 (i32.add (local.get $p) (i32.const 1)) (i32.const 0x1b))
    (i32.store8 (i32.add (local.get $p) (i32.const 2)) (i32.const 0x21))
    (i32.store8 (i32.add (local.get $p) (i32.const 3)) (i32.and (local.get $id) (i32.const 0xff)))
    (i32.store8 (i32.add (local.get $p) (i32.const 4)) (i32.and (i32.shr_u (local.get $id) (i32.const 4)) (i32.const 0xff)))
    (i32.store8 (i32.add (local.get $p) (i32.const 5)) (i32.const 0xaa))
    ;; Src MAC 02:47:4c:xx:yy:zz
    (i32.store8 (i32.add (local.get $p) (i32.const 6)) (i32.const 0x02))
    (i32.store8 (i32.add (local.get $p) (i32.const 7)) (i32.const 0x47))
    (i32.store8 (i32.add (local.get $p) (i32.const 8)) (i32.const 0x4c))
    (i32.store8 (i32.add (local.get $p) (i32.const 9)) (i32.const 0x50))
    (i32.store8 (i32.add (local.get $p) (i32.const 10)) (i32.and (local.get $id) (i32.const 0xff)))
    (i32.store8 (i32.add (local.get $p) (i32.const 11)) (i32.const 0x55))
    (call $put_be16 (i32.add (local.get $p) (i32.const 12)) (local.get $etype))
    (i32.const 14)
  )

  (func $write_vlan (param $p i32) (param $vid i32) (param $etype i32) (result i32)
    (call $put_be16 (local.get $p) (i32.or (i32.const 0x6000) (i32.and (local.get $vid) (i32.const 0x0fff))))
    (call $put_be16 (i32.add (local.get $p) (i32.const 2)) (local.get $etype))
    (i32.const 4)
  )

  (func $write_mpls (param $p i32) (param $label i32) (param $bos i32) (param $ttl i32) (result i32)
    (call $put_be32 (local.get $p)
      (i32.or (i32.shl (local.get $label) (i32.const 12))
              (i32.or (i32.shl (local.get $bos) (i32.const 8)) (local.get $ttl))))
    (i32.const 4)
  )

  (func $write_ipv4 (param $p i32) (param $ihl_words i32) (param $tot_len i32) (param $proto i32) (param $src i32) (param $dst i32) (param $corrupt_ck i32) (result i32)
    (local $hlen i32)
    (local $ck i32)
    (local $i i32)
    (local.set $hlen (i32.shl (local.get $ihl_words) (i32.const 2)))
    (i32.store8 (local.get $p) (i32.or (i32.const 0x40) (local.get $ihl_words)))
    (i32.store8 (i32.add (local.get $p) (i32.const 1)) (i32.const 0x28)) ;; DSCP=10
    (call $put_be16 (i32.add (local.get $p) (i32.const 2)) (local.get $tot_len))
    (call $put_be16 (i32.add (local.get $p) (i32.const 4)) (i32.const 0x1234))
    (call $put_be16 (i32.add (local.get $p) (i32.const 6)) (i32.const 0x4000)) ;; DF
    (i32.store8 (i32.add (local.get $p) (i32.const 8)) (i32.const 64)) ;; TTL=64
    (i32.store8 (i32.add (local.get $p) (i32.const 9)) (local.get $proto))
    (call $put_be16 (i32.add (local.get $p) (i32.const 10)) (i32.const 0))
    (call $put_be32 (i32.add (local.get $p) (i32.const 12)) (local.get $src))
    (call $put_be32 (i32.add (local.get $p) (i32.const 16)) (local.get $dst))
    ;; Fill optional IPv4 options bytes with NOPs (0x01)
    (local.set $i (i32.const 20))
    (block $odone
      (loop $olp
        (br_if $odone (i32.ge_u (local.get $i) (local.get $hlen)))
        (i32.store8 (i32.add (local.get $p) (local.get $i)) (i32.const 0x01))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $olp)
      )
    )
    (local.set $ck (call $ones_comp_fold (call $inet_cksum_sum (local.get $p) (local.get $hlen) (i32.const 0))))
    (if (local.get $corrupt_ck)
      (then (local.set $ck (i32.xor (local.get $ck) (i32.const 0x00ff))))
    )
    (call $put_be16 (i32.add (local.get $p) (i32.const 10)) (local.get $ck))
    (local.get $hlen)
  )

  (func $write_ipv6 (param $p i32) (param $plen i32) (param $nh i32) (param $id i32) (result i32)
    (call $put_be32 (local.get $p) (i32.or (i32.const 0x60000000) (i32.and (local.get $id) (i32.const 0xfffff))))
    (call $put_be16 (i32.add (local.get $p) (i32.const 4)) (local.get $plen))
    (i32.store8 (i32.add (local.get $p) (i32.const 6)) (local.get $nh))
    (i32.store8 (i32.add (local.get $p) (i32.const 7)) (i32.const 64))
    ;; Src 2001:db8:1::id
    (call $put_be32 (i32.add (local.get $p) (i32.const 8))  (i32.const 0x20010db8))
    (call $put_be32 (i32.add (local.get $p) (i32.const 12)) (i32.const 0x00010000))
    (call $put_be32 (i32.add (local.get $p) (i32.const 16)) (i32.const 0x00000000))
    (call $put_be32 (i32.add (local.get $p) (i32.const 20)) (i32.add (i32.const 0x100) (local.get $id)))
    ;; Dst 2001:db8:2::id
    (call $put_be32 (i32.add (local.get $p) (i32.const 24)) (i32.const 0x20010db8))
    (call $put_be32 (i32.add (local.get $p) (i32.const 28)) (i32.const 0x00020000))
    (call $put_be32 (i32.add (local.get $p) (i32.const 32)) (i32.const 0x00000000))
    (call $put_be32 (i32.add (local.get $p) (i32.const 36)) (i32.add (i32.const 0x200) (local.get $id)))
    (i32.const 40)
  )

  ;; Write TCP header + MSS(4) + WScale(3) + NOP(1) = 28 bytes + 16 bytes payload, with exact checksum
  (func $write_tcp_v4 (param $p i32) (param $sp i32) (param $dp i32) (param $flags i32) (param $src_ip i32) (param $dst_ip i32) (param $id i32) (param $bad_ck i32) (result i32)
    (local $tot i32)
    (local $psum i32)
    (local $ck i32)
    (local $i i32)
    (local.set $tot (i32.const 44)) ;; 28B header + 16B payload
    (call $put_be16 (local.get $p) (local.get $sp))
    (call $put_be16 (i32.add (local.get $p) (i32.const 2)) (local.get $dp))
    (call $put_be32 (i32.add (local.get $p) (i32.const 4)) (i32.add (i32.const 0x100000) (i32.mul (local.get $id) (i32.const 1460))))
    (call $put_be32 (i32.add (local.get $p) (i32.const 8)) (i32.add (i32.const 0x200000) (local.get $id)))
    (i32.store8 (i32.add (local.get $p) (i32.const 12)) (i32.const 0x70)) ;; data_off = 7 words = 28 bytes
    (i32.store8 (i32.add (local.get $p) (i32.const 13)) (local.get $flags))
    (call $put_be16 (i32.add (local.get $p) (i32.const 14)) (i32.const 65535))
    (call $put_be16 (i32.add (local.get $p) (i32.const 16)) (i32.const 0)) ;; cksum slot
    (call $put_be16 (i32.add (local.get $p) (i32.const 18)) (i32.const 0))
    ;; Options (8 bytes): MSS=1460 (02 04 05 b4), WScale=7 (03 03 07), NOP (01)
    (i32.store8 (i32.add (local.get $p) (i32.const 20)) (i32.const 2))
    (i32.store8 (i32.add (local.get $p) (i32.const 21)) (i32.const 4))
    (call $put_be16 (i32.add (local.get $p) (i32.const 22)) (i32.const 1460))
    (i32.store8 (i32.add (local.get $p) (i32.const 24)) (i32.const 3))
    (i32.store8 (i32.add (local.get $p) (i32.const 25)) (i32.const 3))
    (i32.store8 (i32.add (local.get $p) (i32.const 26)) (i32.const 7))
    (i32.store8 (i32.add (local.get $p) (i32.const 27)) (i32.const 1))
    ;; 16-byte deterministic payload
    (local.set $i (i32.const 0))
    (block $pdone
      (loop $plp
        (br_if $pdone (i32.ge_u (local.get $i) (i32.const 16)))
        (i32.store8 (i32.add (local.get $p) (i32.add (i32.const 28) (local.get $i)))
          (i32.xor (i32.add (local.get $id) (local.get $i)) (i32.const 0x5a)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $plp)
      )
    )
    ;; Compute IPv4 TCP pseudo-header checksum
    (local.set $psum
      (i32.add
        (i32.add (i32.shr_u (local.get $src_ip) (i32.const 16)) (i32.and (local.get $src_ip) (i32.const 0xffff)))
        (i32.add (i32.shr_u (local.get $dst_ip) (i32.const 16)) (i32.and (local.get $dst_ip) (i32.const 0xffff)))))
    (local.set $psum (i32.add (local.get $psum) (i32.add (i32.const 6) (local.get $tot))))
    (local.set $ck (call $ones_comp_fold (call $inet_cksum_sum (local.get $p) (local.get $tot) (local.get $psum))))
    (if (local.get $bad_ck) (then (local.set $ck (i32.xor (local.get $ck) (i32.const 0xaaaa)))))
    (call $put_be16 (i32.add (local.get $p) (i32.const 16)) (local.get $ck))
    (local.get $tot)
  )

  (func $write_tcp_v6 (param $p i32) (param $v6_ptr i32) (param $sp i32) (param $dp i32) (param $flags i32) (param $id i32) (result i32)
    (local $tot i32)
    (local $psum i32)
    (local $ck i32)
    (local $i i32)
    (local.set $tot (i32.const 36)) ;; 20B TCP + 16B payload
    (call $put_be16 (local.get $p) (local.get $sp))
    (call $put_be16 (i32.add (local.get $p) (i32.const 2)) (local.get $dp))
    (call $put_be32 (i32.add (local.get $p) (i32.const 4)) (i32.add (i32.const 0x300000) (local.get $id)))
    (call $put_be32 (i32.add (local.get $p) (i32.const 8)) (i32.add (i32.const 0x400000) (local.get $id)))
    (i32.store8 (i32.add (local.get $p) (i32.const 12)) (i32.const 0x50)) ;; 20B header
    (i32.store8 (i32.add (local.get $p) (i32.const 13)) (local.get $flags))
    (call $put_be16 (i32.add (local.get $p) (i32.const 14)) (i32.const 32768))
    (call $put_be16 (i32.add (local.get $p) (i32.const 16)) (i32.const 0))
    (call $put_be16 (i32.add (local.get $p) (i32.const 18)) (i32.const 0))
    (local.set $i (i32.const 0))
    (block $pdone
      (loop $plp
        (br_if $pdone (i32.ge_u (local.get $i) (i32.const 16)))
        (i32.store8 (i32.add (local.get $p) (i32.add (i32.const 20) (local.get $i)))
          (i32.xor (i32.add (local.get $id) (local.get $i)) (i32.const 0xa5)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $plp)
      )
    )
    ;; IPv6 pseudo-header sum (src+dst 32 bytes at v6_ptr + 8)
    (local.set $psum (call $inet_cksum_sum (i32.add (local.get $v6_ptr) (i32.const 8)) (i32.const 32) (i32.add (i32.const 6) (local.get $tot))))
    (local.set $ck (call $ones_comp_fold (call $inet_cksum_sum (local.get $p) (local.get $tot) (local.get $psum))))
    (call $put_be16 (i32.add (local.get $p) (i32.const 16)) (local.get $ck))
    (local.get $tot)
  )

  (func $write_udp (param $p i32) (param $sp i32) (param $dp i32) (param $ulen i32) (result i32)
    (call $put_be16 (local.get $p) (local.get $sp))
    (call $put_be16 (i32.add (local.get $p) (i32.const 2)) (local.get $dp))
    (call $put_be16 (i32.add (local.get $p) (i32.const 4)) (local.get $ulen))
    (call $put_be16 (i32.add (local.get $p) (i32.const 6)) (i32.const 0))
    (i32.const 8)
  )

  ;; Synthesize packet `idx` into `dst` (stride 256B: +0=len(i32), +4..=wire bytes)
  (func $synth_packet (param $idx i32) (param $dst i32)
    (local $fam i32)
    (local $p i32)
    (local $off i32)
    (local $sip i32)
    (local $dip i32)
    (local $v6p i32)
    (local $tflags i32)
    (local $dp i32)
    (local.set $fam (i32.and (local.get $idx) (i32.const 7)))
    (local.set $p (i32.add (local.get $dst) (i32.const 4)))
    (local.set $off (i32.const 0))
    (local.set $sip (i32.or (i32.const 0x0a010000) (i32.and (local.get $idx) (i32.const 0xffff))))
    ;; Rotate dst IP across LPM table prefixes
    (local.set $dip
      (select (i32.or (i32.const 0xac100100) (i32.and (local.get $idx) (i32.const 0xff)))
        (select (i32.or (i32.const 0xc0a80a00) (i32.and (local.get $idx) (i32.const 0xff)))
                (i32.or (i32.const 0x0a020000) (i32.and (local.get $idx) (i32.const 0xffff)))
                (i32.and (local.get $idx) (i32.const 8)))
        (i32.and (local.get $idx) (i32.const 16))))
    (local.set $tflags (select (i32.const 0x03) (i32.const 0x18) (i32.eq (i32.rem_u (local.get $idx) (i32.const 29)) (i32.const 0))))
    (local.set $dp (select (i32.const 443) (i32.const 8080) (i32.eqz (i32.and (local.get $idx) (i32.const 1)))))

    ;; Family 0: Eth -> IPv4 (with 8B options, IHL=7) -> TCP (with MSS+WS options)
    (if (i32.eq (local.get $fam) (i32.const 0))
      (then
        (local.set $off (i32.add (local.get $off) (call $write_eth (i32.add (local.get $p) (local.get $off)) (local.get $idx) (i32.const 0x0800))))
        (local.set $off (i32.add (local.get $off) (call $write_ipv4 (i32.add (local.get $p) (local.get $off)) (i32.const 7) (i32.const 72) (i32.const 6) (local.get $sip) (local.get $dip) (i32.const 0))))
        (local.set $off (i32.add (local.get $off) (call $write_tcp_v4 (i32.add (local.get $p) (local.get $off)) (i32.const 51000) (local.get $dp) (local.get $tflags) (local.get $sip) (local.get $dip) (local.get $idx) (i32.const 0))))
        (i32.store (local.get $dst) (local.get $off))
        (return)
      )
    )

    ;; Family 1: Eth -> QinQ (0x88A8 + 0x8100) -> IPv4 -> UDP:4789 -> VXLAN -> Inner Eth -> Inner IPv4 -> Inner TCP
    (if (i32.eq (local.get $fam) (i32.const 1))
      (then
        (local.set $off (i32.add (local.get $off) (call $write_eth (i32.add (local.get $p) (local.get $off)) (local.get $idx) (i32.const 0x88a8))))
        (local.set $off (i32.add (local.get $off) (call $write_vlan (i32.add (local.get $p) (local.get $off)) (i32.const 200) (i32.const 0x8100))))
        (local.set $off (i32.add (local.get $off) (call $write_vlan (i32.add (local.get $p) (local.get $off)) (i32.add (i32.const 300) (i32.and (local.get $idx) (i32.const 63))) (i32.const 0x0800))))
        (local.set $off (i32.add (local.get $off) (call $write_ipv4 (i32.add (local.get $p) (local.get $off)) (i32.const 5) (i32.const 114) (i32.const 17) (local.get $sip) (local.get $dip) (i32.const 0))))
        (local.set $off (i32.add (local.get $off) (call $write_udp (i32.add (local.get $p) (local.get $off)) (i32.const 49152) (i32.const 4789) (i32.const 94))))
        ;; VXLAN header (8B): flags=0x08, VNI = 0x10000 + idx
        (call $put_be32 (i32.add (local.get $p) (local.get $off)) (i32.const 0x08000000))
        (call $put_be32 (i32.add (local.get $p) (i32.add (local.get $off) (i32.const 4))) (i32.shl (i32.add (i32.const 0x10000) (local.get $idx)) (i32.const 8)))
        (local.set $off (i32.add (local.get $off) (i32.const 8)))
        ;; Inner Eth -> Inner IPv4 -> Inner TCP
        (local.set $off (i32.add (local.get $off) (call $write_eth (i32.add (local.get $p) (local.get $off)) (i32.add (local.get $idx) (i32.const 77)) (i32.const 0x0800))))
        (local.set $off (i32.add (local.get $off) (call $write_ipv4 (i32.add (local.get $p) (local.get $off)) (i32.const 5) (i32.const 64) (i32.const 6) (i32.const 0x0a090001) (i32.const 0x0a090002) (i32.const 0))))
        (local.set $off (i32.add (local.get $off) (call $write_tcp_v4 (i32.add (local.get $p) (local.get $off)) (i32.const 44000) (i32.const 443) (i32.const 0x10) (i32.const 0x0a090001) (i32.const 0x0a090002) (local.get $idx) (i32.const 0))))
        (i32.store (local.get $dst) (local.get $off))
        (return)
      )
    )

    ;; Family 2: Eth -> 3-label MPLS stack -> IPv4 -> GRE(K|S, TEB 0x6558) -> Inner Eth -> VLAN -> Inner IPv4 -> ICMP
    (if (i32.eq (local.get $fam) (i32.const 2))
      (then
        (local.set $off (i32.add (local.get $off) (call $write_eth (i32.add (local.get $p) (local.get $off)) (local.get $idx) (i32.const 0x8847))))
        (local.set $off (i32.add (local.get $off) (call $write_mpls (i32.add (local.get $p) (local.get $off)) (i32.const 1001) (i32.const 0) (i32.const 64))))
        (local.set $off (i32.add (local.get $off) (call $write_mpls (i32.add (local.get $p) (local.get $off)) (i32.const 2002) (i32.const 0) (i32.const 63))))
        (local.set $off (i32.add (local.get $off) (call $write_mpls (i32.add (local.get $p) (local.get $off)) (i32.add (i32.const 3000) (local.get $idx)) (i32.const 1) (i32.const 62))))
        (local.set $off (i32.add (local.get $off) (call $write_ipv4 (i32.add (local.get $p) (local.get $off)) (i32.const 5) (i32.const 78) (i32.const 47) (local.get $sip) (local.get $dip) (i32.const 0))))
        ;; GRE header (12B): flags=0x3000 (K|S), proto=0x6558 (TEB), Key, Seq
        (call $put_be16 (i32.add (local.get $p) (local.get $off)) (i32.const 0x3000))
        (call $put_be16 (i32.add (local.get $p) (i32.add (local.get $off) (i32.const 2))) (i32.const 0x6558))
        (call $put_be32 (i32.add (local.get $p) (i32.add (local.get $off) (i32.const 4))) (i32.add (i32.const 0x55aa0000) (local.get $idx)))
        (call $put_be32 (i32.add (local.get $p) (i32.add (local.get $off) (i32.const 8))) (local.get $idx))
        (local.set $off (i32.add (local.get $off) (i32.const 12)))
        ;; Inner Eth -> VLAN -> Inner IPv4 -> ICMP
        (local.set $off (i32.add (local.get $off) (call $write_eth (i32.add (local.get $p) (local.get $off)) (local.get $idx) (i32.const 0x8100))))
        (local.set $off (i32.add (local.get $off) (call $write_vlan (i32.add (local.get $p) (local.get $off)) (i32.const 404) (i32.const 0x0800))))
        (local.set $off (i32.add (local.get $off) (call $write_ipv4 (i32.add (local.get $p) (local.get $off)) (i32.const 5) (i32.const 28) (i32.const 1) (i32.const 0x0a0a0001) (i32.const 0x0a0a0002) (i32.const 0))))
        ;; ICMP Echo Request (8B)
        (call $put_be32 (i32.add (local.get $p) (local.get $off)) (i32.const 0x0800f7ff))
        (call $put_be32 (i32.add (local.get $p) (i32.add (local.get $off) (i32.const 4))) (i32.or (i32.const 0x00010000) (local.get $idx)))
        (local.set $off (i32.add (local.get $off) (i32.const 8)))
        (i32.store (local.get $dst) (local.get $off))
        (return)
      )
    )

    ;; Family 3: Eth -> IPv6 -> HopByHop(8B) -> Routing(8B) -> TCP (with IPv6 pseudo-header cksum)
    (if (i32.eq (local.get $fam) (i32.const 3))
      (then
        (local.set $off (i32.add (local.get $off) (call $write_eth (i32.add (local.get $p) (local.get $off)) (local.get $idx) (i32.const 0x86dd))))
        (local.set $v6p (i32.add (local.get $p) (local.get $off)))
        (local.set $off (i32.add (local.get $off) (call $write_ipv6 (local.get $v6p) (i32.const 52) (i32.const 0) (local.get $idx))))
        ;; Hop-by-Hop Ext (8B): nh=43 (Routing), len=0 (8B)
        (i32.store8 (i32.add (local.get $p) (local.get $off)) (i32.const 43))
        (i32.store8 (i32.add (local.get $p) (i32.add (local.get $off) (i32.const 1))) (i32.const 0))
        (local.set $off (i32.add (local.get $off) (i32.const 8)))
        ;; Routing Ext (8B): nh=6 (TCP), len=0 (8B)
        (i32.store8 (i32.add (local.get $p) (local.get $off)) (i32.const 6))
        (i32.store8 (i32.add (local.get $p) (i32.add (local.get $off) (i32.const 1))) (i32.const 0))
        (local.set $off (i32.add (local.get $off) (i32.const 8)))
        (local.set $off (i32.add (local.get $off) (call $write_tcp_v6 (i32.add (local.get $p) (local.get $off)) (local.get $v6p) (i32.const 52000) (local.get $dp) (i32.const 0x18) (local.get $idx))))
        (i32.store (local.get $dst) (local.get $off))
        (return)
      )
    )

    ;; Family 4: Eth -> VLAN -> IPv6 -> UDP:6081 -> GENEVE (+8B TLV opts) -> Inner Eth -> Inner IPv6 -> Inner TCP
    (if (i32.eq (local.get $fam) (i32.const 4))
      (then
        (local.set $off (i32.add (local.get $off) (call $write_eth (i32.add (local.get $p) (local.get $off)) (local.get $idx) (i32.const 0x8100))))
        (local.set $off (i32.add (local.get $off) (call $write_vlan (i32.add (local.get $p) (local.get $off)) (i32.const 512) (i32.const 0x86dd))))
        (local.set $off (i32.add (local.get $off) (call $write_ipv6 (i32.add (local.get $p) (local.get $off)) (i32.const 114) (i32.const 17) (local.get $idx))))
        (local.set $off (i32.add (local.get $off) (call $write_udp (i32.add (local.get $p) (local.get $off)) (i32.const 55000) (i32.const 6081) (i32.const 114))))
        ;; GENEVE (16B: opt_len=2 words=8B, proto=0x6558 TEB, VNI=0x20000+idx)
        (i32.store8 (i32.add (local.get $p) (local.get $off)) (i32.const 0x02))
        (i32.store8 (i32.add (local.get $p) (i32.add (local.get $off) (i32.const 1))) (i32.const 0x00))
        (call $put_be16 (i32.add (local.get $p) (i32.add (local.get $off) (i32.const 2))) (i32.const 0x6558))
        (call $put_be32 (i32.add (local.get $p) (i32.add (local.get $off) (i32.const 4))) (i32.shl (i32.add (i32.const 0x20000) (local.get $idx)) (i32.const 8)))
        (call $put_be32 (i32.add (local.get $p) (i32.add (local.get $off) (i32.const 8))) (i32.const 0x01020304))
        (call $put_be32 (i32.add (local.get $p) (i32.add (local.get $off) (i32.const 12))) (i32.const 0x05060708))
        (local.set $off (i32.add (local.get $off) (i32.const 16)))
        ;; Inner Eth -> Inner IPv6 -> Inner TCP
        (local.set $off (i32.add (local.get $off) (call $write_eth (i32.add (local.get $p) (local.get $off)) (local.get $idx) (i32.const 0x86dd))))
        (local.set $v6p (i32.add (local.get $p) (local.get $off)))
        (local.set $off (i32.add (local.get $off) (call $write_ipv6 (local.get $v6p) (i32.const 36) (i32.const 6) (i32.add (local.get $idx) (i32.const 99)))))
        (local.set $off (i32.add (local.get $off) (call $write_tcp_v6 (i32.add (local.get $p) (local.get $off)) (local.get $v6p) (i32.const 40000) (i32.const 443) (i32.const 0x10) (local.get $idx))))
        (i32.store (local.get $dst) (local.get $off))
        (return)
      )
    )

    ;; Family 5: Eth -> IPv4 -> IP-in-IP(proto=4) -> Inner IPv4 -> UDP (DNS:53)
    (if (i32.eq (local.get $fam) (i32.const 5))
      (then
        (local.set $off (i32.add (local.get $off) (call $write_eth (i32.add (local.get $p) (local.get $off)) (local.get $idx) (i32.const 0x0800))))
        (local.set $off (i32.add (local.get $off) (call $write_ipv4 (i32.add (local.get $p) (local.get $off)) (i32.const 5) (i32.const 64) (i32.const 4) (local.get $sip) (local.get $dip) (i32.const 0))))
        (local.set $off (i32.add (local.get $off) (call $write_ipv4 (i32.add (local.get $p) (local.get $off)) (i32.const 5) (i32.const 44) (i32.const 17) (i32.const 0x0a640001) (i32.const 0x0a640002) (i32.const 0))))
        (local.set $off (i32.add (local.get $off) (call $write_udp (i32.add (local.get $p) (local.get $off)) (i32.const 53530) (i32.const 53) (i32.const 24))))
        (call $put_be32 (i32.add (local.get $p) (local.get $off)) (i32.const 0x12340100))
        (local.set $off (i32.add (local.get $off) (i32.const 16)))
        (i32.store (local.get $dst) (local.get $off))
        (return)
      )
    )

    ;; Family 6: Eth -> ARP
    (if (i32.eq (local.get $fam) (i32.const 6))
      (then
        (local.set $off (i32.add (local.get $off) (call $write_eth (i32.add (local.get $p) (local.get $off)) (local.get $idx) (i32.const 0x0806))))
        (call $put_be16 (i32.add (local.get $p) (local.get $off)) (i32.const 1))      ;; Ethernet
        (call $put_be16 (i32.add (local.get $p) (i32.add (local.get $off) (i32.const 2))) (i32.const 0x0800))
        (call $put_be16 (i32.add (local.get $p) (i32.add (local.get $off) (i32.const 4))) (i32.const 0x0604))
        (call $put_be16 (i32.add (local.get $p) (i32.add (local.get $off) (i32.const 6))) (i32.const 1)) ;; Request
        (call $put_be32 (i32.add (local.get $p) (i32.add (local.get $off) (i32.const 14))) (local.get $sip))
        (call $put_be32 (i32.add (local.get $p) (i32.add (local.get $off) (i32.const 24))) (local.get $dip))
        (local.set $off (i32.add (local.get $off) (i32.const 28)))
        (i32.store (local.get $dst) (local.get $off))
        (return)
      )
    )

    ;; Family 7: Adversarial malformed packets (bad IPv4 cksum, bad TCP cksum, or truncated VLAN)
    (if (i32.eqz (i32.and (local.get $idx) (i32.const 8)))
      (then
        ;; Bad IPv4 checksum
        (local.set $off (i32.add (local.get $off) (call $write_eth (i32.add (local.get $p) (local.get $off)) (local.get $idx) (i32.const 0x0800))))
        (local.set $off (i32.add (local.get $off) (call $write_ipv4 (i32.add (local.get $p) (local.get $off)) (i32.const 5) (i32.const 64) (i32.const 6) (local.get $sip) (local.get $dip) (i32.const 1))))
        (local.set $off (i32.add (local.get $off) (call $write_tcp_v4 (i32.add (local.get $p) (local.get $off)) (i32.const 12345) (i32.const 80) (i32.const 0x02) (local.get $sip) (local.get $dip) (local.get $idx) (i32.const 0))))
        (i32.store (local.get $dst) (local.get $off))
      )
      (else
        (if (i32.eqz (i32.and (local.get $idx) (i32.const 16)))
          (then
            ;; Bad TCP checksum
            (local.set $off (i32.add (local.get $off) (call $write_eth (i32.add (local.get $p) (local.get $off)) (local.get $idx) (i32.const 0x0800))))
            (local.set $off (i32.add (local.get $off) (call $write_ipv4 (i32.add (local.get $p) (local.get $off)) (i32.const 5) (i32.const 64) (i32.const 6) (local.get $sip) (local.get $dip) (i32.const 0))))
            (local.set $off (i32.add (local.get $off) (call $write_tcp_v4 (i32.add (local.get $p) (local.get $off)) (i32.const 12345) (i32.const 80) (i32.const 0x02) (local.get $sip) (local.get $dip) (local.get $idx) (i32.const 1))))
            (i32.store (local.get $dst) (local.get $off))
          )
          (else
            ;; Truncated VLAN header (16 bytes total)
            (local.set $off (i32.add (local.get $off) (call $write_eth (i32.add (local.get $p) (local.get $off)) (local.get $idx) (i32.const 0x8100))))
            (i32.store (local.get $dst) (i32.const 16))
          )
        )
      )
    )
  )

  ;; Digest PHV metadata + rewritten IPv4 header checksum into pipeline_digest
  (func $digest_phv (param $phv i32) (param $status i32)
    (local $h i64)
    (local $i i32)
    (local.set $h (call $fnv_mix (global.get $pipeline_digest) (i64.extend_i32_u (local.get $status))))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 184)))
        (local.set $h (call $fnv_mix (local.get $h) (i64.load (i32.add (local.get $phv) (local.get $i)))))
        (local.set $i (i32.add (local.get $i) (i32.const 8)))
        (br $lp)
      )
    )
    (global.set $pipeline_digest (local.get $h))
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure, Idempotent, Zero Imports)
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $i i32)
    (local $pass i32)
    (local $slot i32)
    (local $pkt_len i32)
    (local $pkt_ptr i32)
    (local $status i32)
    (local $h i64)
    (local $k i32)

    ;; Reset globals & state counters
    (global.set $pipeline_digest (i64.const 0xcbf29ce484222325))
    (global.set $accepted_pkts (i32.const 0))
    (global.set $rejected_pkts (i32.const 0))
    (global.set $cksum_rewrites (i32.const 0))
    (global.set $acl_drops (i32.const 0))
    (global.set $acl_mirrors (i32.const 0))

    (local.set $i (i32.const 0))
    (block $zs_done
      (loop $zs_lp
        (br_if $zs_done (i32.ge_u (local.get $i) (i32.const 64)))
        (i32.store (i32.add (global.get $STATS_BASE) (local.get $i)) (i32.const 0))
        (local.set $i (i32.add (local.get $i) (i32.const 4)))
        (br $zs_lp)
      )
    )

    ;; Synthesize 768 realistic wire-format packets into corpus region
    (local.set $i (i32.const 0))
    (block $syn_done
      (loop $syn_lp
        (br_if $syn_done (i32.ge_u (local.get $i) (global.get $CORPUS_COUNT)))
        (call $synth_packet
          (local.get $i)
          (i32.add (global.get $CORPUS_BASE) (i32.shl (local.get $i) (i32.const 8))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $syn_lp)
      )
    )

    ;; Run 4 full passes over the 768-packet corpus (3,072 full P4 parse+MA+deparse pipelines!)
    ;; Copy each packet to $PKT_BUF_BASE so deparser TTL/DSCP/checksum rewrites don't mutate corpus
    (local.set $pass (i32.const 0))
    (block $pass_done
      (loop $pass_lp
        (br_if $pass_done (i32.ge_u (local.get $pass) (i32.const 4)))
        (local.set $i (i32.const 0))
        (block $pkt_done
          (loop $pkt_lp
            (br_if $pkt_done (i32.ge_u (local.get $i) (global.get $CORPUS_COUNT)))
            (local.set $slot (i32.add (global.get $CORPUS_BASE) (i32.shl (local.get $i) (i32.const 8))))
            (local.set $pkt_len (i32.load (local.get $slot)))
            (local.set $pkt_ptr (global.get $PKT_BUF_BASE))

            ;; Copy packet bytes into scratch buffer (8 bytes at a time)
            (local.set $k (i32.const 0))
            (block $cp_done
              (loop $cp_lp
                (br_if $cp_done (i32.ge_u (local.get $k) (local.get $pkt_len)))
                (i64.store (i32.add (local.get $pkt_ptr) (local.get $k))
                           (i64.load (i32.add (local.get $slot) (i32.add (i32.const 4) (local.get $k)))))
                (local.set $k (i32.add (local.get $k) (i32.const 8)))
                (br $cp_lp)
              )
            )

            ;; Invoke P4 Parser State Graph via typed table funcref!
            (local.set $status
              (call_ref $parse_state
                (local.get $pkt_ptr) (i32.const 0) (local.get $pkt_len) (global.get $PHV_BASE) (i32.const 0)
                (table.get $parser_graph (i32.const 0))))

            ;; If accepted (status == 0), run Match-Action + RFC 1624 Deparser Rewrite,
            ;; then re-verify the rewritten IPv4 header checksum!
            (i32.eqz (local.get $status))
            (@metadata.code.branch_hint "\01")
            (if
              (then
                (call $p4_match_action_and_deparse (local.get $pkt_ptr) (global.get $PHV_BASE))
                ;; Verify rewritten IPv4 header checksum is still 0 (proof of RFC 1624 correctness)
                (if (i32.and (i32.load (global.get $PHV_BASE)) (i32.const 32))
                  (then
                    (local.set $k (i32.load (i32.add (global.get $PHV_BASE) (i32.const 64))))
                    (if (i32.ne
                          (call $ones_comp_fold
                            (call $inet_cksum_sum
                              (i32.add (local.get $pkt_ptr) (local.get $k))
                              (i32.shl (i32.and (i32.load8_u (i32.add (local.get $pkt_ptr) (local.get $k))) (i32.const 0x0f)) (i32.const 2))
                              (i32.const 0)))
                          (i32.const 0))
                      (then (return (i64.const 0xDEAD162400000001)))
                    )
                  )
                )
              )
            )

            (call $digest_phv (global.get $PHV_BASE) (local.get $status))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $pkt_lp)
          )
        )
        (local.set $pass (i32.add (local.get $pass) (i32.const 1)))
        (br $pass_lp)
      )
    )

    ;; Fold final telemetry counters & per-state hit counts into checksum
    (local.set $h (global.get $pipeline_digest))
    (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (global.get $accepted_pkts))))
    (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (global.get $rejected_pkts))))
    (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (global.get $cksum_rewrites))))
    (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (global.get $acl_drops))))
    (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (global.get $acl_mirrors))))
    (local.set $i (i32.const 0))
    (block $hs_done
      (loop $hs_lp
        (br_if $hs_done (i32.ge_u (local.get $i) (i32.const 64)))
        (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (i32.load (i32.add (global.get $STATS_BASE) (local.get $i))))))
        (local.set $i (i32.add (local.get $i) (i32.const 4)))
        (br $hs_lp)
      )
    )
    (local.get $h)
  )
)
