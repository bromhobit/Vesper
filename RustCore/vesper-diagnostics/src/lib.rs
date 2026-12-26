//! Thread-safe secret-free runtime diagnostics counters for Vesper.

use std::sync::atomic::{AtomicU32, AtomicU64, Ordering};

#[derive(Debug, Default)]
pub struct DiagnosticsCounters {
    pub total_link_checks: AtomicU64,
    pub total_links_denied: AtomicU64,
    pub total_links_confirmed: AtomicU64,
    pub total_redactions: AtomicU64,
    pub total_downloads_queued: AtomicU64,
    pub total_search_queries: AtomicU64,
    pub total_exports: AtomicU64,
    pub active_perf_mode: AtomicU32,
}

impl DiagnosticsCounters {
    pub fn new(initial_perf_mode: u32) -> Self {
        Self {
            active_perf_mode: AtomicU32::new(initial_perf_mode),
            ..Self::default()
        }
    }

    pub fn inc_link_check(&self, denied: bool, confirmed: bool) {
        self.total_link_checks.fetch_add(1, Ordering::Relaxed);
        if denied {
            self.total_links_denied.fetch_add(1, Ordering::Relaxed);
        }
        if confirmed {
            self.total_links_confirmed.fetch_add(1, Ordering::Relaxed);
        }
    }

    pub fn add_redactions(&self, n: u64) {
        self.total_redactions.fetch_add(n, Ordering::Relaxed);
    }

    pub fn inc_download(&self) {
        self.total_downloads_queued.fetch_add(1, Ordering::Relaxed);
    }

    pub fn inc_search(&self) {
        self.total_search_queries.fetch_add(1, Ordering::Relaxed);
    }

    pub fn inc_export(&self) {
        self.total_exports.fetch_add(1, Ordering::Relaxed);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tracks_atomic_counters() {
        let d = DiagnosticsCounters::new(1);
        d.inc_link_check(true, false);
        d.inc_link_check(false, true);
        d.add_redactions(3);
        assert_eq!(d.total_link_checks.load(Ordering::Relaxed), 2);
        assert_eq!(d.total_links_denied.load(Ordering::Relaxed), 1);
        assert_eq!(d.total_links_confirmed.load(Ordering::Relaxed), 1);
        assert_eq!(d.total_redactions.load(Ordering::Relaxed), 3);
    }
}
