// Only bound the wait *after* a relay is ready. ICE still has its original
// timeout when it is the only working path.
pub fn preference_ms(setup_ms: u64) -> u64 {
    (600 + 4 * setup_ms.min(500)).clamp(900, 2500)
}

// Dedicated Windows navigation keys have an E0 prefix. Legacy events instead
// make the Windows peer switch Num Lock off and back on for each key edge.
pub(crate) fn navigation_scan(name: &str) -> Option<u32> {
    Some(match name {
        "VK_HOME" => 0xe047,
        "VK_UP" => 0xe048,
        "VK_PRIOR" => 0xe049,
        "VK_LEFT" => 0xe04b,
        "VK_RIGHT" => 0xe04d,
        "VK_END" => 0xe04f,
        "VK_DOWN" => 0xe050,
        "VK_NEXT" => 0xe051,
        "VK_INSERT" => 0xe052,
        "VK_DELETE" => 0xe053,
        _ => return None,
    })
}

#[derive(Default)]
pub struct FrameBudget {
    previous: Option<u32>,
    pressure: u8,
    capped: bool,
    congestion: u8,
    input: bool,
    good_rtt: bool,
    clear_interval: bool,
    pub applied: Option<StreamProfile>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct StreamProfile {
    pub fps: usize,
    pub quality: i32,
}

#[derive(Clone, Copy)]
pub struct Scene {
    target: StreamProfile,
    pub hevc: Option<bool>,
    route: Option<bool>,
}

impl Scene {
    pub fn parse(value: &str) -> Option<Self> {
        let mut parts = value.split(':');
        let first = parts.next()?;
        let auto = first == "auto";
        let mode = if auto { parts.next()? } else { first };
        let (fps, quality, mut hevc) = match mode {
            "office" => (24, 33, None),
            "game" => (30, 24, Some(false)),
            "video" => (30, 38, Some(true)),
            "weak" => (18, 15, Some(true)),
            "saver" => (12, 11, Some(true)),
            _ => return None,
        };
        let mut route = None;
        if auto {
            hevc = match parts.next()? {
                "h264" => Some(false),
                "h265" => Some(true),
                "-" => hevc,
                _ => return None,
            };
            route = match parts.next()? {
                "direct" => Some(true),
                "relay" => Some(false),
                "-" => None,
                _ => return None,
            };
        }
        if parts.next().is_some() {
            return None;
        }
        Some(Self { target: StreamProfile { fps, quality }, hevc, route })
    }

    pub fn window(self, default: u64) -> u64 {
        match self.route {
            Some(true) => (default + 400).min(2500),
            Some(false) => default.saturating_sub(250).max(900),
            None => default,
        }
    }

    pub fn adapt(self, network: StreamProfile) -> StreamProfile {
        if network.fps == 30 {
            return self.target;
        }
        StreamProfile {
            fps: network.fps.min(self.target.fps),
            quality: network.quality.min(self.target.quality),
        }
    }
}

impl FrameBudget {
    pub fn sample(&mut self, delay: u32) {
        if delay == 0 {
            self.good_rtt = false;
            return;
        }
        let previous = self.previous.replace(delay).unwrap_or(delay);
        let change = previous.abs_diff(delay);
        self.good_rtt = delay < 110 && change < 65;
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

    pub fn note_input(&mut self) {
        self.input = self.applied.is_some();
    }

    // Consume both signals once per status tick, even if decoder FPS is unavailable.
    pub fn interaction(&mut self, direct: bool, queued: usize, decoding: bool) -> (bool, bool) {
        let input = std::mem::take(&mut self.input);
        let fresh = std::mem::take(&mut self.good_rtt);
        let active = self.applied.filter(|p| {
            direct && decoding && !self.capped && p.fps >= 24 && p.quality > 19
        });
        let clear = active.is_some() && fresh && queued == 0;
        let recover = input && clear && self.clear_interval;
        self.clear_interval = clear;
        let backlog = input && active.is_some_and(|p| queued >= p.fps.div_ceil(4));
        (recover, backlog)
    }

    pub fn refresh_threshold(&self, decode_fps: usize, capacity: usize) -> usize {
        let original = decode_fps.min(capacity / 2);
        match self.applied {
            Some(profile) => original.min((profile.fps / 2).max(6)),
            None => original,
        }
    }

    pub fn profile(&self) -> StreamProfile {
        // A 24 FPS office scene is not evidence of previous network pressure.
        let last = self.applied.filter(|p| p.quality <= 19).map(|p| p.fps);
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
    // Drain stale positions ahead of a click, but yield under continuous motion.
    for _ in 1..32 {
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

pub fn recover_silent_video(first_frame: bool, elapsed_secs: u64, progressed: bool) -> bool {
    first_frame && elapsed_secs >= 18 && !progressed
}

pub fn quota_scene(until: &str, now: i64) -> Option<Scene> {
    let end = until.parse::<i64>().ok()?;
    if end > now && end.saturating_sub(now) <= 32 * 86_400_000 {
        return Scene::parse("saver");
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn recovery_needs_a_lost_stream_and_saving_expires() {
        assert!(!recover_silent_video(false, 20, false));
        assert!(!recover_silent_video(true, 17, false));
        assert!(!recover_silent_video(true, 18, true));
        assert!(recover_silent_video(true, 18, false));
        assert!(quota_scene("", 0).is_none());
        assert!(quota_scene("100", 100).is_none());
        assert_eq!(quota_scene("100", 99).unwrap().target.fps, 12);
    }

    #[test]
    fn scenes_adapt_without_raising_a_constrained_budget() {
        let normal = FrameBudget::default().profile();
        let slow = StreamProfile { fps: 15, quality: 12 };
        for (name, fps, quality) in [("office", 24, 33), ("game", 30, 24),
            ("video", 30, 38), ("weak", 18, 15), ("saver", 12, 11)] {
            let scene = Scene::parse(name).unwrap();
            assert_eq!(scene.adapt(normal), StreamProfile { fps, quality });
            assert!(scene.adapt(slow).fps <= slow.fps);
            assert!(scene.adapt(slow).quality <= slow.quality);
        }
        let learned = Scene::parse("auto:office:h265:direct").unwrap();
        assert_eq!(learned.window(1400), 1800);
        assert_eq!(learned.hevc, Some(true));
        assert_eq!(Scene::parse("auto:game:-:relay").unwrap().window(950), 900);
        assert!(Scene::parse("auto:unknown:h264:direct").is_none());
    }

    #[test]
    fn move_burst_ends_at_click() {
        for last in [3, 24] {
            let mut events = (2..=last).chain([0, last + 1]);
            assert_eq!(latest_move(1, || events.next(), |e| *e > 0), (last, Some(0)));
            assert_eq!(events.next(), Some(last + 1));
        }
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
    fn recovery_needs_two_clear_intervals_and_current_input() {
        let mut budget = FrameBudget::default();
        budget.applied = Some(budget.profile());
        let mut tick = |input, delay: Option<u32>| {
            if input { budget.note_input(); }
            if let Some(ms) = delay { budget.sample(ms); }
            budget.interaction(true, 0, true).0
        };
        assert!(!tick(true, Some(50)));
        assert!(tick(true, Some(55)));
        assert!(!tick(false, Some(55)));
        assert!(!tick(true, None));
        assert!(!tick(true, Some(50)));
        assert!(!tick(true, Some(160)));
    }

    #[test]
    fn interactive_backlog_requires_a_direct_eligible_stream() {
        let mut budget = FrameBudget::default();
        let normal = budget.profile();
        for (mode, direct, queued, backlog) in [
            ("game", true, 7, false), ("game", true, 8, true),
            ("office", true, 6, true), ("office", false, 8, false),
            ("saver", true, 9, false), ("weak", true, 9, false),
            ("", true, 9, false),
        ] {
            budget.applied = Scene::parse(mode).map(|s| s.adapt(normal));
            budget.note_input();
            assert_eq!(budget.interaction(direct, queued, true), (false, backlog));
            assert_eq!(budget.interaction(direct, queued, true), (false, false));
        }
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
    fn navigation_uses_the_extended_cluster_only() {
        assert_eq!(navigation_scan("VK_UP"), Some(0xe048));
        assert_eq!(navigation_scan("VK_LEFT"), Some(0xe04b));
        assert_eq!(navigation_scan("VK_DOWN"), Some(0xe050));
        assert_eq!(navigation_scan("VK_RIGHT"), Some(0xe04d));
        assert_eq!(navigation_scan("VK_NUMPAD8"), None);
        assert_eq!(navigation_scan("VK_NUMLOCK"), None);
        assert_eq!(navigation_scan("VK_ENTER"), None);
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
