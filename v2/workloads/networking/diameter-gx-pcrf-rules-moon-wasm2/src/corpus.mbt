// ============================================================================
// 3GPP PCC Rule Policy Catalog & Deterministic Diameter Gx CCR Session Trace
// ============================================================================

fn adjust_standard_qos(
  base : QosInfo,
  sub : SubscriberRecord,
  throttled : Bool
) -> QosInfo {
  if throttled {
    {
      qci: 9,
      mbr_ul: 256_000UL,
      mbr_dl: 512_000UL,
      gbr_ul: 0UL,
      gbr_dl: 0UL,
      arp_prio: 12,
    }
  } else {
    let mult = (sub.plan_tier + 1).to_uint64()
    {
      qci: base.qci,
      mbr_ul: base.mbr_ul * mult,
      mbr_dl: base.mbr_dl * mult,
      gbr_ul: base.gbr_ul,
      gbr_dl: base.gbr_dl,
      arp_prio: base.arp_prio,
    }
  }
}

fn adjust_gbr_voice_qos(
  base : QosInfo,
  _sub : SubscriberRecord,
  _throttled : Bool
) -> QosInfo {
  base // VoLTE QCI-1 GBR bearer is exempt from FUP throttling
}

fn build_pcc_rules() -> Array[PccRuleDef] {
  [
    {
      name: "pcc-volte-ims-qci1",
      precedence: 10,
      rating_group: 100,
      monitoring_key: "mk_voice",
      flow_status: Enabled,
      base_qos: {
        qci: 1,
        mbr_ul: 256_000UL,
        mbr_dl: 256_000UL,
        gbr_ul: 128_000UL,
        gbr_dl: 128_000UL,
        arp_prio: 1,
      },
      predicate: And(
        Or(RatIs(Eutran), RatIs(Nr5g)),
        And(QciAtMost(5), QuotaRemainingGt("mk_voice", 0UL)),
      ),
      qos_adjust: adjust_gbr_voice_qos,
    },
    {
      name: "pcc-5g-lowlatency-gaming",
      precedence: 20,
      rating_group: 200,
      monitoring_key: "mk_data",
      flow_status: Enabled,
      base_qos: {
        qci: 3,
        mbr_ul: 25_000_000UL,
        mbr_dl: 100_000_000UL,
        gbr_ul: 5_000_000UL,
        gbr_dl: 10_000_000UL,
        arp_prio: 3,
      },
      predicate: And(
        RatIs(Nr5g),
        And(PlanTierMin(1), And(IsRoaming(false), QuotaRemainingGt("mk_data", 20_000_000UL))),
      ),
      qos_adjust: adjust_standard_qos,
    },
    {
      name: "pcc-hd-video-zero-rating",
      precedence: 30,
      rating_group: 300,
      monitoring_key: "mk_video",
      flow_status: EnabledDownlink,
      base_qos: {
        qci: 6,
        mbr_ul: 5_000_000UL,
        mbr_dl: 40_000_000UL,
        gbr_ul: 0UL,
        gbr_dl: 0UL,
        arp_prio: 5,
      },
      predicate: And(
        PlanTierMin(1),
        And(QuotaRemainingGt("mk_video", 0UL), Not(IsRoaming(true))),
      ),
      qos_adjust: adjust_standard_qos,
    },
    {
      name: "pcc-roaming-capped",
      precedence: 40,
      rating_group: 400,
      monitoring_key: "mk_roam",
      flow_status: Enabled,
      base_qos: {
        qci: 8,
        mbr_ul: 2_000_000UL,
        mbr_dl: 10_000_000UL,
        gbr_ul: 0UL,
        gbr_dl: 0UL,
        arp_prio: 8,
      },
      predicate: And(
        IsRoaming(true),
        And(QuotaRemainingGt("mk_roam", 0UL), Not(PlmnMatches(99999))),
      ),
      qos_adjust: adjust_standard_qos,
    },
    {
      name: "pcc-night-offpeak-boost",
      precedence: 50,
      rating_group: 500,
      monitoring_key: "mk_data",
      flow_status: Enabled,
      base_qos: {
        qci: 7,
        mbr_ul: 15_000_000UL,
        mbr_dl: 80_000_000UL,
        gbr_ul: 0UL,
        gbr_dl: 0UL,
        arp_prio: 6,
      },
      predicate: And(
        HourBetween(0, 6),
        And(Not(HasTrigger(OutOfCredit)), QuotaRemainingGt("mk_data", 0UL)),
      ),
      qos_adjust: adjust_standard_qos,
    },
    {
      name: "pcc-default-best-effort",
      precedence: 100,
      rating_group: 900,
      monitoring_key: "mk_data",
      flow_status: Enabled,
      base_qos: {
        qci: 9,
        mbr_ul: 10_000_000UL,
        mbr_dl: 50_000_000UL,
        gbr_ul: 0UL,
        gbr_dl: 0UL,
        arp_prio: 9,
      },
      predicate: QuotaRemainingGt("mk_data", 0UL),
      qos_adjust: adjust_standard_qos,
    },
  ]
}

fn splitmix64(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9e3779b97f4a7c15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn run_pcrf_workload() -> UInt64 {
  let rules = build_pcc_rules()
  let engine = PcrfEngine::new(rules)

  let imsis : Array[String] = []
  for i = 0; i < 32; i = i + 1 {
    let imsi = "00101000000" + (1000 + i).to_string()
    imsis.push(imsi)
    let quotas : @hashmap.HashMap[String, UInt64] = HashMap([], capacity=8)
    let tier = i % 3
    quotas.set("mk_data", (120_000_000UL + (tier.to_uint64() * 80_000_000UL)))
    quotas.set("mk_video", 60_000_000UL * (tier + 1).to_uint64())
    quotas.set("mk_voice", 20_000_000UL)
    quotas.set("mk_roam", 40_000_000UL)
    engine.subscribers.set(imsi, {
      plan_tier: tier,
      quotas,
      fup_threshold: 45_000_000UL,
    })
  }

  let ccr_queue : @deque.Deque[DiameterCcr] = Deque([], capacity=256)
  let rng : Ref[UInt64] = { val: 0x3699_6400_2026_0001UL }

  // Generate realistic Gx session lifecycle traces for all 32 subscribers
  for i = 0; i < imsis.length(); i = i + 1 {
    let sid = "gx-sess-" + i.to_string()
    let imsi = imsis[i]
    let base_rat = if i % 4 == 0 { Nr5g } else if i % 4 == 1 { Eutran } else if i % 4 == 2 { Wlan } else { Utran }
    let def_qos : QosInfo = {
      qci: if i % 3 == 0 { 5 } else { 9 },
      mbr_ul: 10_000_000UL,
      mbr_dl: 50_000_000UL,
      gbr_ul: 0UL,
      gbr_dl: 0UL,
      arp_prio: 8,
    }

    // CCR-I
    ccr_queue.push_back({
      session_id: sid,
      cc_type: InitialRequest,
      cc_num: 0,
      imsi,
      rat_type: base_rat,
      roaming: i % 7 == 0,
      plmn_id: 310410,
      hour_utc: (i * 3) % 24,
      default_qos: def_qos,
      usage_reports: [],
      triggers: [],
    })

    // 10 CCR-U updates per subscriber with RAT changes, roaming transitions, & usage reports
    for u = 1; u <= 10; u = u + 1 {
      let r = splitmix64(rng)
      let rat = if u == 4 { Nr5g } else if u == 7 { Eutran } else { base_rat }
      let roaming = (i % 7 == 0) || (u >= 6 && u <= 8 && i % 5 == 0)
      let used_data = 12_000_000UL + (r % 15_000_000UL)
      let reports : Array[UsageReport] = [
        { monitoring_key: "mk_data", used_total_octets: used_data },
        { monitoring_key: "mk_video", used_total_octets: 8_000_000UL },
      ]
      if roaming {
        reports.push({ monitoring_key: "mk_roam", used_total_octets: 7_500_000UL })
      }
      let trigs : Array[EventTrigger] = [UsageReportTrigger]
      if u == 4 || u == 7 {
        trigs.push(RatChange)
      }
      if u == 9 {
        trigs.push(QosChange)
      }
      ccr_queue.push_back({
        session_id: sid,
        cc_type: UpdateRequest,
        cc_num: u,
        imsi,
        rat_type: rat,
        roaming,
        plmn_id: if roaming { 20801 } else { 310410 },
        hour_utc: ((i * 3) + u * 2) % 24,
        default_qos: def_qos,
        usage_reports: reports,
        triggers: trigs,
      })
    }

    // EventRequest probe
    ccr_queue.push_back({
      session_id: sid,
      cc_type: EventRequest,
      cc_num: 11,
      imsi,
      rat_type: base_rat,
      roaming: false,
      plmn_id: 310410,
      hour_utc: 12,
      default_qos: def_qos,
      usage_reports: [],
      triggers: [],
    })

    // CCR-T termination
    ccr_queue.push_back({
      session_id: sid,
      cc_type: TerminationRequest,
      cc_num: 12,
      imsi,
      rat_type: base_rat,
      roaming: false,
      plmn_id: 310410,
      hour_utc: 14,
      default_qos: def_qos,
      usage_reports: [{ monitoring_key: "mk_voice", used_total_octets: 500_000UL }],
      triggers: [],
    })
  }

  let mut h = 0xCBF29CE484222325UL
  while !ccr_queue.is_empty() {
    match ccr_queue.pop_front() {
      Some(ccr) => {
        let cca = engine.process_ccr(ccr)
        h = mix64(h, cca.result_code.to_uint64())
        h = mix64(h, cc_type_code(cca.cc_type).to_uint64())
        h = mix64(h, cca.cc_num.to_uint64())
        h = mix64(h, cca.qos_info.qci.to_uint64())
        h = mix64(h, cca.qos_info.mbr_dl)
        h = mix64(h, cca.qos_info.gbr_dl)
        h = mix64(h, cca.revalidation_time_s.to_uint64())
        for i = 0; i < cca.rules_install.length(); i = i + 1 {
          h = hash_str(h, cca.rules_install[i])
        }
        for i = 0; i < cca.rules_remove.length(); i = i + 1 {
          h = hash_str(h, cca.rules_remove[i])
        }
        for i = 0; i < cca.granted_monitoring.length(); i = i + 1 {
          h = hash_str(h, cca.granted_monitoring[i].0)
          h = mix64(h, cca.granted_monitoring[i].1)
        }
      }
      None => break
    }
  }

  // Also hash rule catalog metadata & engine counters
  for ri = 0; ri < rules.length(); ri = ri + 1 {
    h = mix64(h, rules[ri].rating_group.to_uint64())
    h = mix64(h, flow_status_code(rules[ri].flow_status).to_uint64())
  }
  h = mix64(h, engine.total_ccrs.to_uint64())
  h = mix64(h, engine.total_rule_installs.to_uint64())
  h = mix64(h, engine.total_rule_removes.to_uint64())
  h = mix64(h, engine.fup_throttle_events.to_uint64())
  h = mix64(h, engine.quota_exhaustions.to_uint64())
  h = mix64(h, engine.sessions.length().to_uint64())
  h
}
