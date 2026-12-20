// ============================================================================
// WasmGC PCC-Rule AST Evaluator, Subscriber Quota Map & PCRF Engine
// ============================================================================

priv enum RuleExpr {
  And(RuleExpr, RuleExpr)
  Or(RuleExpr, RuleExpr)
  Not(RuleExpr)
  RatIs(RatType)
  QciAtMost(Int)
  IsRoaming(Bool)
  PlanTierMin(Int)
  QuotaRemainingGt(String, UInt64)
  HourBetween(Int, Int)
  PlmnMatches(Int)
  HasTrigger(EventTrigger)
}

priv struct SubscriberRecord {
  plan_tier : Int // 0=Basic, 1=Gold, 2=Enterprise
  quotas : @hashmap.HashMap[String, UInt64]
  fup_threshold : UInt64
}

priv struct ActiveSession {
  imsi : String
  installed_rules : @hashmap.HashMap[String, Bool]
  mut current_qos : QosInfo
  mut throttled : Bool
  mut last_cc_num : Int
}

priv struct PccRuleDef {
  name : String
  precedence : Int
  rating_group : Int
  monitoring_key : String
  flow_status : FlowStatus
  base_qos : QosInfo
  predicate : RuleExpr
  qos_adjust : (QosInfo, SubscriberRecord, Bool) -> QosInfo
}

fn eval_rule_expr(
  expr : RuleExpr,
  ccr : DiameterCcr,
  sub : SubscriberRecord
) -> Bool {
  match expr {
    And(a, b) => eval_rule_expr(a, ccr, sub) && eval_rule_expr(b, ccr, sub)
    Or(a, b) => eval_rule_expr(a, ccr, sub) || eval_rule_expr(b, ccr, sub)
    Not(x) => !eval_rule_expr(x, ccr, sub)
    RatIs(r) => ccr.rat_type == r
    QciAtMost(max_qci) => ccr.default_qos.qci <= max_qci
    IsRoaming(want) => ccr.roaming == want
    PlanTierMin(min_tier) => sub.plan_tier >= min_tier
    QuotaRemainingGt(mk, thresh) => {
      match sub.quotas.get(mk) {
        Some(rem) => rem > thresh
        None => false
      }
    }
    HourBetween(lo, hi) => ccr.hour_utc >= lo && ccr.hour_utc <= hi
    PlmnMatches(p) => ccr.plmn_id == p
    HasTrigger(tr) => {
      let mut found = false
      for i = 0; i < ccr.triggers.length(); i = i + 1 {
        if ccr.triggers[i] == tr {
          found = true
          break
        }
      }
      found
    }
  }
}

priv struct PcrfEngine {
  subscribers : @hashmap.HashMap[String, SubscriberRecord]
  sessions : @hashmap.HashMap[String, ActiveSession]
  rules : Array[PccRuleDef]
  grant_chunk_bytes : UInt64
  mut total_ccrs : Int
  mut total_rule_installs : Int
  mut total_rule_removes : Int
  mut fup_throttle_events : Int
  mut quota_exhaustions : Int
}

fn PcrfEngine::new(rules : Array[PccRuleDef]) -> PcrfEngine {
  {
    subscribers: HashMap([], capacity=64),
    sessions: HashMap([], capacity=64),
    rules,
    grant_chunk_bytes: 50_000_000UL, // 50 MB monitoring grant slice
    total_ccrs: 0,
    total_rule_installs: 0,
    total_rule_removes: 0,
    fup_throttle_events: 0,
    quota_exhaustions: 0,
  }
}

fn PcrfEngine::process_ccr(self : PcrfEngine, ccr : DiameterCcr) -> DiameterCca {
  self.total_ccrs = self.total_ccrs + 1

  let sub = match self.subscribers.get(ccr.imsi) {
    Some(s) => s
    None => {
      // Unknown subscriber -> DIAMETER_USER_UNKNOWN (5030)
      return {
        result_code: 5030U,
        cc_type: ccr.cc_type,
        cc_num: ccr.cc_num,
        qos_info: ccr.default_qos,
        rules_install: [],
        rules_remove: [],
        granted_monitoring: [],
        revalidation_time_s: 0,
      }
    }
  }

  match ccr.cc_type {
    TerminationRequest => {
      let rules_remove : Array[String] = []
      match self.sessions.get(ccr.session_id) {
        Some(sess) => {
          // Apply final usage reports
          for ui = 0; ui < ccr.usage_reports.length(); ui = ui + 1 {
            let ur = ccr.usage_reports[ui]
            match sub.quotas.get(ur.monitoring_key) {
              Some(rem) => {
                let next_rem = if rem > ur.used_total_octets {
                  rem - ur.used_total_octets
                } else {
                  0UL
                }
                sub.quotas.set(ur.monitoring_key, next_rem)
              }
              None => ()
            }
          }
          for ri = 0; ri < self.rules.length(); ri = ri + 1 {
            let rname = self.rules[ri].name
            if sess.installed_rules.contains(rname) {
              rules_remove.push(rname)
              self.total_rule_removes = self.total_rule_removes + 1
            }
          }
          let _ = self.sessions.remove(ccr.session_id)
        }
        None => ()
      }
      {
        result_code: 2001U,
        cc_type: ccr.cc_type,
        cc_num: ccr.cc_num,
        qos_info: ccr.default_qos,
        rules_install: [],
        rules_remove,
        granted_monitoring: [],
        revalidation_time_s: 0,
      }
    }
    EventRequest => {
      let granted : Array[(String, UInt64)] = []
      match sub.quotas.get("mk_data") {
        Some(rem) => {
          let g = if rem > self.grant_chunk_bytes { self.grant_chunk_bytes } else { rem }
          granted.push(("mk_data", g))
        }
        None => ()
      }
      {
        result_code: 2001U,
        cc_type: ccr.cc_type,
        cc_num: ccr.cc_num,
        qos_info: ccr.default_qos,
        rules_install: [],
        rules_remove: [],
        granted_monitoring: granted,
        revalidation_time_s: 300,
      }
    }
    InitialRequest | UpdateRequest => {
      let sess = match self.sessions.get(ccr.session_id) {
        Some(existing) => existing
        None => {
          let ns : ActiveSession = {
            imsi: ccr.imsi,
            installed_rules: HashMap([], capacity=16),
            current_qos: ccr.default_qos,
            throttled: false,
            last_cc_num: -1,
          }
          self.sessions.set(ccr.session_id, ns)
          ns
        }
      }
      sess.last_cc_num = ccr.cc_num

      // 1. Deduct reported octets from subscriber's quota map
      for ui = 0; ui < ccr.usage_reports.length(); ui = ui + 1 {
        let ur = ccr.usage_reports[ui]
        match sub.quotas.get(ur.monitoring_key) {
          Some(rem) => {
            let next_rem = if rem > ur.used_total_octets {
              rem - ur.used_total_octets
            } else {
              self.quota_exhaustions = self.quota_exhaustions + 1
              0UL
            }
            sub.quotas.set(ur.monitoring_key, next_rem)
          }
          None => ()
        }
      }

      // Check FUP threshold on primary data monitoring key
      let data_rem = match sub.quotas.get("mk_data") {
        Some(v) => v
        None => 0UL
      }
      if !sess.throttled && data_rem <= sub.fup_threshold {
        sess.throttled = true
        self.fup_throttle_events = self.fup_throttle_events + 1
      } else if sess.throttled && data_rem > sub.fup_threshold {
        sess.throttled = false
      }

      // 2. Evaluate all PCC-Rule ASTs in precedence order & compute rule diffs
      let rules_install : Array[String] = []
      let rules_remove : Array[String] = []
      let active_mks : @hashmap.HashMap[String, Bool] = HashMap([], capacity=8)
      let mut best_qos = ccr.default_qos
      let mut best_prec = 999999

      for ri = 0; ri < self.rules.length(); ri = ri + 1 {
        let rule = self.rules[ri]
        let matched = eval_rule_expr(rule.predicate, ccr, sub)
        let was_installed = sess.installed_rules.contains(rule.name)

        if matched {
          active_mks.set(rule.monitoring_key, true)
          let adj = (rule.qos_adjust)(rule.base_qos, sub, sess.throttled)
          if rule.precedence < best_prec {
            best_prec = rule.precedence
            best_qos = adj
          }
          if !was_installed {
            sess.installed_rules.set(rule.name, true)
            rules_install.push(rule.name)
            self.total_rule_installs = self.total_rule_installs + 1
          }
        } else if was_installed {
          let _ = sess.installed_rules.remove(rule.name)
          rules_remove.push(rule.name)
          self.total_rule_removes = self.total_rule_removes + 1
        }
      }
      sess.current_qos = best_qos

      // 3. Issue Usage-Monitoring-Information granted service units for active keys
      let granted : Array[(String, UInt64)] = []
      let mk_keys = ["mk_data", "mk_video", "mk_voice", "mk_roam"]
      for ki = 0; ki < mk_keys.length(); ki = ki + 1 {
        let mk = mk_keys[ki]
        if active_mks.contains(mk) {
          match sub.quotas.get(mk) {
            Some(rem) => {
              if rem > 0UL {
                let g = if rem > self.grant_chunk_bytes {
                  self.grant_chunk_bytes
                } else {
                  rem
                }
                granted.push((mk, g))
              }
            }
            None => ()
          }
        }
      }

      let rc = if data_rem == 0UL && !active_mks.contains("mk_voice") {
        4012U // DIAMETER_CREDIT_LIMIT_REACHED
      } else {
        2001U // DIAMETER_SUCCESS
      }

      {
        result_code: rc,
        cc_type: ccr.cc_type,
        cc_num: ccr.cc_num,
        qos_info: best_qos,
        rules_install,
        rules_remove,
        granted_monitoring: granted,
        revalidation_time_s: if sess.throttled { 60 } else { 900 },
      }
    }
  }
}
