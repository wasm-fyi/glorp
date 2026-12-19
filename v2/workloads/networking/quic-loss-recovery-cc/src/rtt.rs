/// RFC 9002 Section 5 constants (in microseconds).
pub const K_INITIAL_RTT_US: u64 = 333_000;
pub const K_GRANULARITY_US: u64 = 1_000;
pub const K_MAX_ACK_DELAY_US: u64 = 25_000;
pub const K_PERSISTENT_CONGESTION_THRESHOLD: u64 = 3;

/// RFC 9002 Section 5 RTT estimator (min_rtt, smoothed_rtt EWMA, rttvar, PTO).
#[derive(Debug, Clone)]
pub struct RttEstimator {
    pub min_rtt_us: u64,
    pub smoothed_rtt_us: u64,
    pub rttvar_us: u64,
    pub latest_rtt_us: u64,
    pub first_rtt_sample_us: Option<u64>,
    pub max_ack_delay_us: u64,
    pub sample_count: u32,
}

impl RttEstimator {
    pub fn new(max_ack_delay_us: u64) -> Self {
        Self {
            min_rtt_us: u64::MAX,
            smoothed_rtt_us: K_INITIAL_RTT_US,
            rttvar_us: K_INITIAL_RTT_US / 2,
            latest_rtt_us: 0,
            first_rtt_sample_us: None,
            max_ack_delay_us,
            sample_count: 0,
        }
    }

    /// RFC 9002 §5.3 UpdateRtt(latest_rtt, ack_delay).
    pub fn update_rtt(
        &mut self,
        now_us: u64,
        latest_rtt_us: u64,
        mut ack_delay_us: u64,
        handshake_confirmed: bool,
    ) {
        self.latest_rtt_us = latest_rtt_us;
        self.sample_count += 1;

        if self.first_rtt_sample_us.is_none() {
            self.min_rtt_us = latest_rtt_us;
            self.smoothed_rtt_us = latest_rtt_us;
            self.rttvar_us = latest_rtt_us / 2;
            self.first_rtt_sample_us = Some(now_us);
            return;
        }

        if latest_rtt_us < self.min_rtt_us {
            self.min_rtt_us = latest_rtt_us;
        }

        if handshake_confirmed {
            ack_delay_us = ack_delay_us.min(self.max_ack_delay_us);
        }

        let mut adjusted_rtt = latest_rtt_us;
        if latest_rtt_us >= self.min_rtt_us.saturating_add(ack_delay_us) {
            adjusted_rtt = latest_rtt_us - ack_delay_us;
        }

        let rttvar_sample = self.smoothed_rtt_us.abs_diff(adjusted_rtt);
        // rttvar = 3/4 * rttvar + 1/4 * |smoothed_rtt - adjusted_rtt|
        self.rttvar_us = (3 * self.rttvar_us + rttvar_sample) / 4;
        // smoothed_rtt = 7/8 * smoothed_rtt + 1/8 * adjusted_rtt
        self.smoothed_rtt_us = (7 * self.smoothed_rtt_us + adjusted_rtt) / 8;
    }

    /// RFC 9002 §6.2.1 Probe Timeout (PTO) base duration (before exponential backoff).
    #[inline]
    pub fn pto_base_us(&self, include_max_ack_delay: bool) -> u64 {
        let var_term = (4 * self.rttvar_us).max(K_GRANULARITY_US);
        let delay_term = if include_max_ack_delay {
            self.max_ack_delay_us
        } else {
            0
        };
        self.smoothed_rtt_us + var_term + delay_term
    }

    /// RFC 9002 §6.2.1 PTO with exponential backoff `2^pto_count` (clamped to prevent shift overflow).
    #[inline]
    pub fn pto_with_backoff_us(&self, include_max_ack_delay: bool, pto_count: u32) -> u64 {
        let shift = pto_count.min(10);
        self.pto_base_us(include_max_ack_delay) << shift
    }

    /// RFC 9002 §7.6 Persistent congestion duration = (srtt + max(4*rttvar, gran) + max_ack_delay) * 3.
    #[inline]
    pub fn persistent_congestion_duration_us(&self) -> u64 {
        self.pto_base_us(true) * K_PERSISTENT_CONGESTION_THRESHOLD
    }

    /// RFC 9002 §6.1.2 Time threshold = max(9/8 * max(latest_rtt, smoothed_rtt), kGranularity).
    #[inline]
    pub fn loss_delay_us(&self) -> u64 {
        let base = self.latest_rtt_us.max(self.smoothed_rtt_us);
        ((base * 9) / 8).max(K_GRANULARITY_US)
    }
}
