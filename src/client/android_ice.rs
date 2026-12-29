use std::time::Duration;

// The encrypted answer may arrive after several interfaces have already gathered.
// Keep the first path, then offer a NAT mapping before more local addresses.
pub(crate) fn initial_candidates(next: impl FnMut() -> Option<String>) -> Vec<String> {
    let mut batch: Vec<_> = std::iter::from_fn(next).take(16).collect();
    // Local RTCIceCandidateInit JSON embeds the unescaped SDP "typ" tokens.
    if let Some(pos) = batch.iter().position(|s| s.contains(" typ srflx")) {
        if pos > 1 {
            batch[1..=pos].rotate_right(1);
        }
    }
    batch
}

pub(crate) fn poll_ms(ages: impl Iterator<Item = Duration>, retry: Duration) -> u64 {
    // swap_remove leaves the retry queue unordered.
    let remaining = retry.saturating_sub(ages.max().unwrap_or_default());
    remaining.as_nanos().div_ceil(1_000_000).clamp(1, 100) as u64
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn first_mapping_follows_first_path_without_losing_other_interfaces() {
        let host = r#"{"candidate":"candidate:1 1 udp 1 192.0.2.1 5000 typ host"}"#;
        let other = host.replace("192.0.2.1", "192.0.2.2");
        let mapped = r#"{"candidate":"candidate:2 1 udp 1 203.0.113.1 8000 typ srflx raddr 192.0.2.1 rport 5000"}"#;
        let mut ready = [host, other.as_str(), mapped, mapped]
            .into_iter()
            .map(str::to_owned);
        assert_eq!(
            initial_candidates(|| ready.next()),
            [host, mapped, other.as_str(), mapped]
        );
    }

    #[test]
    fn quiet_socket_wakes_for_the_earliest_resend() {
        let ms = Duration::from_millis;
        assert_eq!(poll_ms([ms(18), ms(387), ms(200)].into_iter(), ms(400)), 13);
        assert_eq!(poll_ms(std::iter::empty(), ms(400)), 100);
    }
}
