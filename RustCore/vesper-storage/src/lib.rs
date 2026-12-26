//! Local storage deduplication hash, quotas, and cleanup planning.

use std::collections::HashSet;
use vesper_core::fnv1a_64;

pub fn content_hash(bytes: &[u8]) -> u64 {
    fnv1a_64(bytes)
}

pub fn quota_exceeded(current_bytes: u64, max_bytes: u64) -> bool {
    max_bytes > 0 && current_bytes > max_bytes
}

#[derive(Debug, Default)]
pub struct DedupIndex {
    seen: HashSet<u64>,
    saved_bytes: u64,
}

impl DedupIndex {
    pub fn new() -> Self {
        Self::default()
    }

    /// Returns `true` if `bytes` is a duplicate of a previously recorded blob.
    pub fn record(&mut self, bytes: &[u8]) -> bool {
        let h = content_hash(bytes);
        if !self.seen.insert(h) {
            self.saved_bytes = self.saved_bytes.saturating_add(bytes.len() as u64);
            true
        } else {
            false
        }
    }

    pub fn saved_bytes(&self) -> u64 {
        self.saved_bytes
    }

    pub fn unique_count(&self) -> usize {
        self.seen.len()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn deduplicates_and_checks_quota() {
        let mut d = DedupIndex::new();
        assert!(!d.record(b"hello"));
        assert!(d.record(b"hello"));
        assert_eq!(d.saved_bytes(), 5);
        assert!(quota_exceeded(101, 100));
        assert!(!quota_exceeded(100, 100));
    }
}
