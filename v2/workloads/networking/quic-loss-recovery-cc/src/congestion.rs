use crate::rtt::RttEstimator;

pub const MAX_DATAGRAM_SIZE: u64 = 1200;
pub const INITIAL_WINDOW: u64 = 10 * MAX_DATAGRAM_SIZE;
pub const MINIMUM_WINDOW: u64 = 2 * MAX_DATAGRAM_SIZE;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CcAlgorithm {
    NewReno,
    Cubic,
}

/// RFC 9002 §7 NewReno + RFC 9438 CUBIC congestion controller with HyStart++ slow-start exit.
pub struct CongestionController {
    pub algo: CcAlgorithm,
    pub cwnd: u64,
    pub ssthresh: u64,
    pub bytes_in_flight: u64,
    pub congestion_recovery_start_us: Option<u64>,
    pub congestion_events: u32,
    pub persistent_congestion_events: u32,
    pub ecn_ce_reactions: u32,

    // CUBIC state (RFC 9438)
    cubic_w_max: f64,
    cubic_k_sec: f64,
    cubic_epoch_start_us: Option<u64>,
    cubic_origin_point: f64,

    // HyStart++ state (RFC 9406)
    hystart_round_min_rtt_us: u64,
    hystart_last_round_min_rtt_us: u64,
    hystart_rtt_samples_in_round: u32,
    hystart_window_end_pn: u64,
}

impl CongestionController {
    pub fn new(algo: CcAlgorithm) -> Self {
        Self {
            algo,
            cwnd: INITIAL_WINDOW,
            ssthresh: u64::MAX,
            bytes_in_flight: 0,
            congestion_recovery_start_us: None,
            congestion_events: 0,
            persistent_congestion_events: 0,
            ecn_ce_reactions: 0,
            cubic_w_max: 0.0,
            cubic_k_sec: 0.0,
            cubic_epoch_start_us: None,
            cubic_origin_point: 0.0,
            hystart_round_min_rtt_us: u64::MAX,
            hystart_last_round_min_rtt_us: u64::MAX,
            hystart_rtt_samples_in_round: 0,
            hystart_window_end_pn: 0,
        }
    }

    #[inline]
    pub fn in_recovery(&self, sent_time_us: u64) -> bool {
        match self.congestion_recovery_start_us {
            Some(start) => sent_time_us <= start,
            None => false,
        }
    }

    #[inline]
    pub fn can_send(&self, pkt_size: u64) -> bool {
        self.bytes_in_flight + pkt_size <= self.cwnd
    }

    pub fn on_packet_sent(&mut self, bytes: u64) {
        self.bytes_in_flight += bytes;
    }

    pub fn on_bytes_removed(&mut self, bytes: u64) {
        self.bytes_in_flight = self.bytes_in_flight.saturating_sub(bytes);
    }

    /// HyStart++ delay-increase check during Slow Start.
    pub fn on_rtt_sample_hystart(&mut self, pn: u64, latest_rtt_us: u64, largest_sent_pn: u64) {
        if self.cwnd >= self.ssthresh {
            return;
        }
        if pn >= self.hystart_window_end_pn {
            self.hystart_last_round_min_rtt_us = self.hystart_round_min_rtt_us;
            self.hystart_round_min_rtt_us = u64::MAX;
            self.hystart_rtt_samples_in_round = 0;
            self.hystart_window_end_pn = largest_sent_pn;
        }
        self.hystart_round_min_rtt_us = self.hystart_round_min_rtt_us.min(latest_rtt_us);
        self.hystart_rtt_samples_in_round += 1;

        if self.hystart_rtt_samples_in_round >= 8
            && self.hystart_last_round_min_rtt_us != u64::MAX
        {
            let threshold = (self.hystart_last_round_min_rtt_us / 8).clamp(4_000, 16_000);
            if self.hystart_round_min_rtt_us
                >= self.hystart_last_round_min_rtt_us.saturating_add(threshold)
            {
                self.ssthresh = self.cwnd;
            }
        }
    }

    pub fn on_packet_acked(
        &mut self,
        now_us: u64,
        sent_time_us: u64,
        acked_bytes: u64,
        rtt: &RttEstimator,
    ) {
        self.bytes_in_flight = self.bytes_in_flight.saturating_sub(acked_bytes);
        if self.in_recovery(sent_time_us) {
            return;
        }
        if self.cwnd < self.ssthresh {
            // Slow Start: exponential growth
            self.cwnd = self.cwnd.saturating_add(acked_bytes);
            return;
        }

        match self.algo {
            CcAlgorithm::NewReno => {
                // RFC 9002 §7.3.3 Additive increase
                let inc = (MAX_DATAGRAM_SIZE * acked_bytes) / self.cwnd.max(1);
                self.cwnd = self.cwnd.saturating_add(inc.max(1));
            }
            CcAlgorithm::Cubic => {
                // RFC 9438 CUBIC window growth W_cubic(t + RTT)
                let epoch = *self.cubic_epoch_start_us.get_or_insert_with(|| {
                    let cwnd_segs = (self.cwnd as f64) / (MAX_DATAGRAM_SIZE as f64);
                    if self.cubic_w_max <= cwnd_segs {
                        self.cubic_origin_point = cwnd_segs;
                        self.cubic_k_sec = 0.0;
                    } else {
                        self.cubic_origin_point = self.cubic_w_max;
                        // K = cbrt((W_max - cwnd) / C), C = 0.4
                        let ratio = (self.cubic_w_max - cwnd_segs) / 0.4;
                        self.cubic_k_sec = fast_cbrt(ratio);
                    }
                    now_us
                });

                let t_sec = ((now_us.saturating_sub(epoch)) as f64) * 1e-6;
                let rtt_sec = (rtt.smoothed_rtt_us.max(1_000) as f64) * 1e-6;
                let dt = (t_sec + rtt_sec) - self.cubic_k_sec;
                let w_cubic_segs = 0.4 * dt * dt * dt + self.cubic_origin_point;
                let target_bytes = (w_cubic_segs * (MAX_DATAGRAM_SIZE as f64))
                    .clamp(MINIMUM_WINDOW as f64, (16 * 1024 * 1024) as f64)
                    as u64;

                if target_bytes > self.cwnd {
                    let delta = ((target_bytes - self.cwnd) * acked_bytes) / self.cwnd.max(1);
                    self.cwnd = self.cwnd.saturating_add(delta.max(1));
                } else {
                    let reno_inc = (MAX_DATAGRAM_SIZE * acked_bytes) / self.cwnd.max(1);
                    self.cwnd = self.cwnd.saturating_add(reno_inc.max(1));
                }
            }
        }
    }

    /// RFC 9002 §7.3.2 OnCongestionEvent(sent_time).
    pub fn on_congestion_event(&mut self, now_us: u64, sent_time_us: u64, is_ecn: bool) {
        if self.in_recovery(sent_time_us) {
            return;
        }
        self.congestion_recovery_start_us = Some(now_us);
        self.congestion_events += 1;
        if is_ecn {
            self.ecn_ce_reactions += 1;
        }

        match self.algo {
            CcAlgorithm::NewReno => {
                // beta = 0.5
                self.ssthresh = (self.cwnd / 2).max(MINIMUM_WINDOW);
                self.cwnd = self.ssthresh;
            }
            CcAlgorithm::Cubic => {
                // RFC 9438 beta_cubic = 0.7 with fast convergence
                let cwnd_segs = (self.cwnd as f64) / (MAX_DATAGRAM_SIZE as f64);
                if cwnd_segs < self.cubic_w_max {
                    self.cubic_w_max = cwnd_segs * 0.85;
                } else {
                    self.cubic_w_max = cwnd_segs;
                }
                let reduced = ((self.cwnd as f64) * 0.7) as u64;
                self.ssthresh = reduced.max(MINIMUM_WINDOW);
                self.cwnd = self.ssthresh;
                self.cubic_epoch_start_us = None;
            }
        }
    }

    /// RFC 9002 §7.6 Persistent congestion collapses cwnd to kMinimumWindow.
    pub fn on_persistent_congestion(&mut self) {
        self.persistent_congestion_events += 1;
        self.cwnd = MINIMUM_WINDOW;
        self.congestion_recovery_start_us = None;
        self.cubic_epoch_start_us = None;
        self.cubic_w_max = 0.0;
    }
}

/// Deterministic Newton-Raphson cube root (avoids libm drift and exercises float/int conversions).
#[inline]
fn fast_cbrt(x: f64) -> f64 {
    if x <= 0.0 {
        return 0.0;
    }
    let mut g = if x > 1.0 { x * 0.33 + 1.0 } else { 0.75 };
    for _ in 0..8 {
        g = (2.0 * g + x / (g * g)) / 3.0;
    }
    g
}

/// RFC 9002 §7.7 Leaky-Bucket Packet Pacer.
/// Smoothly spreads bursts at rate `gain * cwnd / smoothed_rtt` with bounded burst allowance.
pub struct Pacer {
    pub tokens_bytes: f64,
    pub last_update_us: u64,
    pub max_burst_bytes: f64,
    pub paced_delays_count: u32,
    pub total_pacing_delay_us: u64,
}

impl Pacer {
    pub fn new(start_us: u64) -> Self {
        let max_burst = (10 * MAX_DATAGRAM_SIZE) as f64;
        Self {
            tokens_bytes: max_burst,
            last_update_us: start_us,
            max_burst_bytes: max_burst,
            paced_delays_count: 0,
            total_pacing_delay_us: 0,
        }
    }

    /// Compute pacing rate in bytes/microsecond using RFC 9002 §7.7 gain (2.0 in slow start, 1.25 in CA).
    #[inline]
    fn rate_bytes_per_us(cc: &CongestionController, rtt: &RttEstimator) -> f64 {
        let gain = if cc.cwnd < cc.ssthresh { 2.0 } else { 1.25 };
        let srtt = (rtt.smoothed_rtt_us.max(1_000)) as f64;
        (gain * (cc.cwnd as f64)) / srtt
    }

    /// Refill tokens up to `now_us` and return earliest send timestamp `>= now_us`.
    pub fn schedule_send(
        &mut self,
        now_us: u64,
        pkt_bytes: u64,
        cc: &CongestionController,
        rtt: &RttEstimator,
    ) -> u64 {
        let rate = Self::rate_bytes_per_us(cc, rtt);
        if now_us > self.last_update_us {
            let dt = (now_us - self.last_update_us) as f64;
            self.tokens_bytes = (self.tokens_bytes + dt * rate).min(self.max_burst_bytes);
            self.last_update_us = now_us;
        }

        let need = pkt_bytes as f64;
        if self.tokens_bytes >= need {
            self.tokens_bytes -= need;
            now_us
        } else {
            let deficit = need - self.tokens_bytes;
            // Saturating float-to-int conversion (Wasm 2.0 nontrapping-fptoint)
            let wait_us = (deficit / rate.max(1e-6)).ceil() as u64;
            self.tokens_bytes = 0.0;
            self.last_update_us = now_us.saturating_add(wait_us);
            self.paced_delays_count += 1;
            self.total_pacing_delay_us = self.total_pacing_delay_us.saturating_add(wait_us);
            self.last_update_us
        }
    }
}
