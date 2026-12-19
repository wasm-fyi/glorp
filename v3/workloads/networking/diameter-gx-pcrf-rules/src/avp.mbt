// ============================================================================
// 3GPP Diameter Gx (TS 29.212) AVP & CCR/CCA Message Definitions
// ============================================================================

priv enum CcRequestType {
  InitialRequest
  UpdateRequest
  TerminationRequest
  EventRequest
}

fn cc_type_code(t : CcRequestType) -> Int {
  match t {
    InitialRequest => 1
    UpdateRequest => 2
    TerminationRequest => 3
    EventRequest => 4
  }
}

priv enum RatType {
  Wlan
  Utran
  Eutran
  Nr5g
} derive(Eq)

priv enum EventTrigger {
  QosChange
  RatChange
  UsageReportTrigger
  PlmnChange
  OutOfCredit
} derive(Eq)

priv enum FlowStatus {
  EnabledUplink
  EnabledDownlink
  Enabled
  Removed
}

fn flow_status_code(fs : FlowStatus) -> Int {
  match fs {
    EnabledUplink => 0
    EnabledDownlink => 1
    Enabled => 2
    Removed => 3
  }
}

priv struct QosInfo {
  qci : Int
  mbr_ul : UInt64
  mbr_dl : UInt64
  gbr_ul : UInt64
  gbr_dl : UInt64
  arp_prio : Int
}

priv struct UsageReport {
  monitoring_key : String
  used_total_octets : UInt64
}

priv struct DiameterCcr {
  session_id : String
  cc_type : CcRequestType
  cc_num : Int
  imsi : String
  rat_type : RatType
  roaming : Bool
  plmn_id : Int
  hour_utc : Int
  default_qos : QosInfo
  usage_reports : Array[UsageReport]
  triggers : Array[EventTrigger]
}

priv struct DiameterCca {
  result_code : UInt
  cc_type : CcRequestType
  cc_num : Int
  qos_info : QosInfo
  rules_install : Array[String]
  rules_remove : Array[String]
  granted_monitoring : Array[(String, UInt64)]
  revalidation_time_s : Int
}

fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let mut z = h ^ v
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn hash_str(h0 : UInt64, s : String) -> UInt64 {
  let mut h = mix64(h0, s.length().to_uint64())
  for i = 0; i < s.length(); i = i + 1 {
    h = mix64(h, s[i].to_uint64())
  }
  h
}
