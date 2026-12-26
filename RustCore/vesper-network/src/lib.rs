//! Rate-limit (`FLOOD_WAIT`), retry, and exponential backoff scheduler.
//!
//! Strictly NO custom cryptography: Telegram MTProto encryption, key exchange,
//! and transport remain solely inside upstream `MTProtoKit`.

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct BackoffDecision {
    pub should_retry: bool,
    pub wait_ms: u64,
    pub attempt: u32,
}

pub const MAX_BACKOFF_MS: u64 = 60_000;

/// Computes retry wait interval honoring Telegram's server-provided `FLOOD_WAIT_X`.
pub fn eval_flood_wait(flood_wait_secs: u32, attempt: u32, max_attempts: u32) -> BackoffDecision {
    if max_attempts == 0 || attempt >= max_attempts {
        return BackoffDecision {
            should_retry: false,
            wait_ms: 0,
            attempt,
        };
    }

    let wait_ms = if flood_wait_secs > 0 {
        (flood_wait_secs as u64).saturating_mul(1000).min(3_600_000)
    } else {
        let exp = attempt.min(6);
        500u64.saturating_mul(1u64 << exp).min(MAX_BACKOFF_MS)
    };

    BackoffDecision {
        should_retry: true,
        wait_ms,
        attempt: attempt.saturating_add(1),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn honors_flood_wait_and_caps_attempts() {
        let d = eval_flood_wait(12, 0, 3);
        assert!(d.should_retry);
        assert_eq!(d.wait_ms, 12_000);
        assert_eq!(d.attempt, 1);

        let exp = eval_flood_wait(0, 2, 5);
        assert_eq!(exp.wait_ms, 2_000);

        let stop = eval_flood_wait(5, 3, 3);
        assert!(!stop.should_retry);
        assert_eq!(stop.wait_ms, 0);
    }
}
