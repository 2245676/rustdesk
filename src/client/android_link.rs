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
}

impl FrameBudget {
    pub fn sample(&mut self, delay: u32) {
        if delay == 0 {
            return;
        }
        let change = self.previous.replace(delay).map_or(0, |d| d.abs_diff(delay));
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
}

#[cfg(test)]
mod tests {
    use super::*;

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
