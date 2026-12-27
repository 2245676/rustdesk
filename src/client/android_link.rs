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
        let change = self.previous.replace(delay).map_or(0, |d| d.abs_diff(delay));
        if delay >= 320 || change >= 140 {
            self.congestion = (self.congestion + 3).min(12);
        } else if delay >= 160 || change >= 65 {
            if self.congestion < 7 {
                self.congestion += 1;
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

#[cfg(test)]
mod tests {
    use super::*;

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
