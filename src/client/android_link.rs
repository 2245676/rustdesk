// Only bound the wait *after* a relay is ready. ICE still has its original
// timeout when it is the only working path.
pub fn preference_ms(setup_ms: u64) -> u64 {
    (600 + 4 * setup_ms.min(500)).clamp(900, 2500)
}

#[derive(Default)]
pub struct FrameBudget {
    previous: Option<u32>,
    pressure: u8,
    capped: bool,
    congestion: u8,
    pub applied: Option<StreamProfile>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct StreamProfile {
    pub fps: usize,
    pub quality: i32,
}

impl FrameBudget {
    pub fn sample(&mut self, delay: u32) {
        if delay == 0 {
            return;
        }
        let previous = self.previous.replace(delay).unwrap_or(delay);
        let change = previous.abs_diff(delay);
        // A sharp fall back to normal is recovery, not a second congestion spike.
        if delay < 110 {
            let recovery = if change < 65 { 2 } else { 0 };
            self.congestion = self.congestion.saturating_sub(recovery);
        } else if delay >= 320 || change >= 140 {
            self.congestion = (self.congestion + 3).min(12);
        } else if delay >= 160 || change >= 65 {
            if self.congestion < 7 {
                self.congestion = (self.congestion + if change >= 100 { 2 } else { 1 }).min(7);
            } else if self.congestion > 7 {
                self.congestion -= 1;
            }
        } else {
            self.congestion = self.congestion.saturating_sub(1);
        }
        if delay >= 450 || (delay >= 200 && change >= 100) {
            self.pressure = (self.pressure + 2).min(6);
        } else {
            self.pressure = self.pressure.saturating_sub(1);
        }
        if self.pressure >= 6 {
            self.capped = true;
        } else if self.pressure == 0 {
            self.capped = false;
        }
    }

    pub fn limit(&self, fps: usize) -> usize {
        if self.capped {
            fps.min(20)
        } else {
            fps
        }
    }

    pub fn refresh_threshold(&self, decode_fps: usize, capacity: usize) -> usize {
        let original = decode_fps.min(capacity / 2);
        match self.applied {
            Some(profile) => original.min((profile.fps / 2).max(6)),
            None => original,
        }
    }

    pub fn profile(&self) -> StreamProfile {
        let last = self.applied.map(|p| p.fps);
        if self.congestion >= 9 || (last == Some(15) && self.congestion >= 8) {
            StreamProfile { fps: 15, quality: 12 }
        } else if self.congestion >= 4 || (last == Some(24) && self.congestion >= 2) {
            StreamProfile { fps: 24, quality: 19 }
        } else {
            StreamProfile { fps: 30, quality: 28 }
        }
    }
}

// Keep the host's normal codec negotiation when the route or hardware is unknown.
pub fn prefer_hevc(direct: Option<bool>, avc: bool, hevc: bool) -> Option<bool> {
    match (avc, hevc) {
        (true, true) => direct.map(|direct| !direct),
        (true, false) => Some(false),
        (false, true) => Some(true),
        _ => None,
    }
}

// Never wait to fill a batch, or consume past the first non-move event.
pub fn latest_move<T>(
    mut current: T,
    mut next: impl FnMut() -> Option<T>,
    plain_move: impl Fn(&T) -> bool,
) -> (T, Option<T>) {
    for _ in 1..8 {
        let Some(event) = next() else { break };
        if !plain_move(&event) {
            return (current, Some(event));
        }
        current = event;
    }
    (current, None)
}

#[cfg(target_os = "android")]
static ROUTE: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);

#[cfg(target_os = "android")]
#[no_mangle]
pub extern "system" fn Java_ffi_FFI_defaultNetworkChanged(
    _env: jni::JNIEnv,
    _instance: jni::objects::JObject,
) {
    ROUTE.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
}

#[cfg(target_os = "android")]
pub fn route_generation() -> usize {
    ROUTE.load(std::sync::atomic::Ordering::Relaxed)
}

pub struct Handover {
    generation: usize,
    changed_at: Option<std::time::Instant>,
}

impl Handover {
    pub fn new(generation: usize) -> Self {
        Self { generation, changed_at: None }
    }

    // Check at the one-second status tick. An authenticated stream that
    // continues receiving data needs no reconnect after a network change.
    pub fn stalled(&mut self, generation: usize, progressed: bool, now: std::time::Instant) -> bool {
        if generation != self.generation {
            self.generation = generation;
            self.changed_at = Some(now);
            return false;
        }
        if progressed {
            self.received();
        }
        self.changed_at.is_some_and(|since| now.duration_since(since).as_secs() >= 3)
    }

    pub fn received(&mut self) {
        self.changed_at = None;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn move_burst_ends_at_click() {
        let mut events = [2, 3, 0, 4].into_iter();
        assert_eq!(latest_move(1, || events.next(), |e| *e > 0), (3, Some(0)));
        assert_eq!(events.next(), Some(4));
    }

    #[test]
    fn handover_requires_silence_and_a_new_route() {
        let mut route = Handover::new(1);
        let t = std::time::Instant::now();
        let after = |s| t + std::time::Duration::from_secs(s);
        assert!(!route.stalled(1, false, t));
        assert!(!route.stalled(2, false, t));
        assert!(!route.stalled(2, true, after(1)));
        assert!(!route.stalled(2, false, after(5)));
        assert!(!route.stalled(3, false, after(6)));
        assert!(!route.stalled(3, false, after(8)));
        assert!(route.stalled(3, false, after(9)));
    }

    #[test]
    fn codec_respects_capabilities_and_queue_limit_is_opt_in() {
        assert_eq!(prefer_hevc(Some(true), true, true), Some(false));
        assert_eq!(prefer_hevc(Some(false), true, true), Some(true));
        assert_eq!(prefer_hevc(Some(false), true, false), Some(false));
        assert_eq!(prefer_hevc(Some(true), false, false), None);
        let mut budget = FrameBudget::default();
        assert_eq!(budget.refresh_threshold(60, 120), 60);
        budget.applied = Some(budget.profile());
        assert_eq!(budget.refresh_threshold(60, 120), 15);
    }

    #[test]
    fn single_spike_does_not_lower_the_stream_after_recovery() {
        let mut budget = FrameBudget::default();
        for ms in [50, 520, 55, 57, 49] {
            budget.sample(ms);
            let profile = budget.profile();
            assert_eq!(profile.fps, 30);
            budget.applied = Some(profile);
        }
        for ms in [60, 185, 55, 190] {
            budget.sample(ms);
        }
        assert_eq!(budget.profile().fps, 24);
    }

    #[test]
    fn transient_spike_then_congestion_and_recovery() {
        let mut budget = FrameBudget::default();
        for (ms, fps, quality) in [(60, 30, 28), (500, 30, 28), (500, 24, 19), (500, 15, 12)] {
            budget.sample(ms);
            let profile = budget.profile();
            assert_eq!((profile.fps, profile.quality), (fps, quality));
            budget.applied = Some(profile);
        }
        for _ in 0..14 {
            budget.sample(55);
            budget.applied = Some(budget.profile());
        }
        assert_eq!(budget.profile().fps, 30);
    }

    #[test]
    fn ready_relay_waits_longer_on_slow_links() {
        assert_eq!(preference_ms(20), 900);
        assert_eq!(preference_ms(200), 1400);
        assert_eq!(preference_ms(2000), 2500);
    }

    #[test]
    fn spikes_are_tolerated_and_sustained_pressure_recovers() {
        let mut budget = FrameBudget::default();
        budget.sample(600);
        assert_eq!(budget.limit(30), 30);
        budget.sample(500);
        budget.sample(540);
        assert_eq!(budget.limit(30), 20);
        assert_eq!(budget.limit(12), 12);
        for _ in 0..5 {
            budget.sample(80);
        }
        assert_eq!(budget.limit(30), 20);
        budget.sample(80);
        assert_eq!(budget.limit(30), 30);
    }
}
