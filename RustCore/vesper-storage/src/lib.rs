//! Local storage deduplication hash, quotas, cleanup planning, and SQLite WAL
//! write-batching (`StorageBatcher`) with transaction hold-time budgeting.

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

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum WriteOp {
    Upsert { table: &'static str, key: u64, payload_len: usize },
    Delete { table: &'static str, key: u64 },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct FlushReport {
    pub ops_flushed: usize,
    pub total_payload_bytes: usize,
    pub hit_time_budget: bool,
    pub hit_size_budget: bool,
}

/// Batches SQLite/Postbox-adjacent writes to amortize fsync overhead while
/// enforcing an upper transaction hold-time budget (prevents UI stalls / 0xDEAD10CC).
#[derive(Debug)]
pub struct StorageBatcher {
    pending: Vec<WriteOp>,
    max_batch_ops: usize,
    max_hold_ms: u64,
    oldest_op_ms: Option<u64>,
    total_flushed_ops: u64,
    total_flushes: u64,
}

impl StorageBatcher {
    pub fn new(max_batch_ops: usize, max_hold_ms: u64) -> Self {
        Self {
            pending: Vec::with_capacity(max_batch_ops.min(512)),
            max_batch_ops: max_batch_ops.max(1),
            max_hold_ms: max_hold_ms.max(1),
            oldest_op_ms: None,
            total_flushed_ops: 0,
            total_flushes: 0,
        }
    }

    /// Enqueues a write op and returns `true` when the batch should be flushed immediately.
    pub fn push(&mut self, op: WriteOp, now_ms: u64) -> bool {
        if self.oldest_op_ms.is_none() {
            self.oldest_op_ms = Some(now_ms);
        }
        self.pending.push(op);
        self.should_flush(now_ms)
    }

    pub fn should_flush(&self, now_ms: u64) -> bool {
        if self.pending.is_empty() {
            return false;
        }
        if self.pending.len() >= self.max_batch_ops {
            return true;
        }
        if let Some(t0) = self.oldest_op_ms {
            return now_ms.saturating_sub(t0) >= self.max_hold_ms;
        }
        false
    }

    pub fn flush(&mut self, now_ms: u64) -> (Vec<WriteOp>, FlushReport) {
        let hit_time_budget = self
            .oldest_op_ms
            .map(|t0| now_ms.saturating_sub(t0) >= self.max_hold_ms)
            .unwrap_or(false);
        let hit_size_budget = self.pending.len() >= self.max_batch_ops;

        let ops = std::mem::take(&mut self.pending);
        let total_payload_bytes: usize = ops
            .iter()
            .map(|o| match o {
                WriteOp::Upsert { payload_len, .. } => *payload_len,
                WriteOp::Delete { .. } => 0,
            })
            .sum();
        let ops_flushed = ops.len();
        if ops_flushed > 0 {
            self.total_flushed_ops = self.total_flushed_ops.saturating_add(ops_flushed as u64);
            self.total_flushes = self.total_flushes.saturating_add(1);
        }
        self.oldest_op_ms = None;

        (
            ops,
            FlushReport {
                ops_flushed,
                total_payload_bytes,
                hit_time_budget,
                hit_size_budget,
            },
        )
    }

    pub fn pending_len(&self) -> usize {
        self.pending.len()
    }

    pub fn total_flushed_ops(&self) -> u64 {
        self.total_flushed_ops
    }

    pub fn total_flushes(&self) -> u64 {
        self.total_flushes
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

    #[test]
    fn storage_batcher_respects_size_and_hold_time_budgets() {
        let mut b = StorageBatcher::new(3, 50);
        assert!(!b.push(WriteOp::Upsert { table: "msgs", key: 1, payload_len: 120 }, 1000));
        assert!(!b.push(WriteOp::Upsert { table: "msgs", key: 2, payload_len: 80 }, 1010));
        assert!(!b.should_flush(1040));
        // Exceeds hold-time budget (50 ms)
        assert!(b.should_flush(1055));
        let (ops, rep) = b.flush(1055);
        assert_eq!(ops.len(), 2);
        assert_eq!(rep.ops_flushed, 2);
        assert_eq!(rep.total_payload_bytes, 200);
        assert!(rep.hit_time_budget);
        assert!(!rep.hit_size_budget);

        // Size budget trigger
        assert!(!b.push(WriteOp::Delete { table: "msgs", key: 1 }, 2000));
        assert!(!b.push(WriteOp::Delete { table: "msgs", key: 2 }, 2001));
        assert!(b.push(WriteOp::Delete { table: "msgs", key: 3 }, 2002));
        let (_, rep2) = b.flush(2002);
        assert!(rep2.hit_size_budget);
        assert_eq!(b.total_flushed_ops(), 5);
        assert_eq!(b.total_flushes(), 2);
    }
}
