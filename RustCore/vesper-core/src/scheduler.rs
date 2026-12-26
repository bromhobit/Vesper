//! Bounded priority `TaskScheduler` with concurrency limits, backpressure,
//! cooperative cancellation tokens, and A13 Bionic thermal-state scaling.

use crate::{CancelToken, PerfMode, PerfProfile, resolve_perf_profile};

#[derive(Debug, Clone)]
pub struct ScheduledTask<T> {
    pub id: u64,
    pub priority: u8,
    pub cancel: CancelToken,
    pub payload: T,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct SchedulerStats {
    pub queued: usize,
    pub in_flight: usize,
    pub max_concurrency: usize,
    pub capacity: usize,
    pub submitted: u64,
    pub rejected: u64,
    pub completed: u64,
    pub cancelled: u64,
}

/// Deterministic bounded priority task scheduler with thermal scaling.
#[derive(Debug)]
pub struct TaskScheduler<T> {
    queue: Vec<ScheduledTask<T>>,
    capacity: usize,
    max_concurrency: usize,
    in_flight: usize,
    submitted: u64,
    rejected: u64,
    completed: u64,
    cancelled: u64,
    active_mode: PerfMode,
    thermal_state: u8,
}

impl<T> TaskScheduler<T> {
    pub fn new(capacity: usize, mode: PerfMode, thermal_state: u8) -> Self {
        let prof = resolve_perf_profile(mode, thermal_state, false);
        Self {
            queue: Vec::new(),
            capacity: capacity.max(1),
            max_concurrency: (prof.max_concurrent_downloads as usize).max(1),
            in_flight: 0,
            submitted: 0,
            rejected: 0,
            completed: 0,
            cancelled: 0,
            active_mode: prof.mode,
            thermal_state,
        }
    }

    /// Recomputes concurrency budget for A13 thermal state (`0=Nominal..=3=Critical`)
    /// and performance mode (`PERFORMANCE`..`THERMAL_PROTECTION`).
    pub fn apply_perf_and_thermal(&mut self, mode: PerfMode, thermal_state: u8, low_power: bool) -> PerfProfile {
        let prof = resolve_perf_profile(mode, thermal_state, low_power);
        self.active_mode = prof.mode;
        self.thermal_state = thermal_state;
        self.max_concurrency = (prof.max_concurrent_downloads as usize).max(1);
        prof
    }

    pub fn submit(&mut self, id: u64, priority: u8, payload: T, cancel: CancelToken) -> Result<(), T> {
        if self.queue.len() >= self.capacity {
            self.rejected = self.rejected.saturating_add(1);
            return Err(payload);
        }
        self.queue.push(ScheduledTask {
            id,
            priority,
            cancel,
            payload,
        });
        // Higher priority first; FIFO tie-break by id.
        self.queue
            .sort_by(|a, b| b.priority.cmp(&a.priority).then_with(|| a.id.cmp(&b.id)));
        self.submitted = self.submitted.saturating_add(1);
        Ok(())
    }

    /// Dispatches the highest-priority non-cancelled task if within concurrency cap.
    pub fn dispatch_next(&mut self) -> Option<ScheduledTask<T>> {
        if self.in_flight >= self.max_concurrency {
            return None;
        }
        while !self.queue.is_empty() {
            let task = self.queue.remove(0);
            if task.cancel.is_cancelled() {
                self.cancelled = self.cancelled.saturating_add(1);
                continue;
            }
            self.in_flight += 1;
            return Some(task);
        }
        None
    }

    pub fn finish_one(&mut self) {
        if self.in_flight > 0 {
            self.in_flight -= 1;
            self.completed = self.completed.saturating_add(1);
        }
    }

    pub fn cancel_by_id(&mut self, id: u64) -> bool {
        if let Some(pos) = self.queue.iter().position(|t| t.id == id) {
            let task = self.queue.remove(pos);
            task.cancel.cancel();
            self.cancelled = self.cancelled.saturating_add(1);
            true
        } else {
            false
        }
    }

    pub fn active_mode(&self) -> PerfMode {
        self.active_mode
    }

    pub fn stats(&self) -> SchedulerStats {
        SchedulerStats {
            queued: self.queue.len(),
            in_flight: self.in_flight,
            max_concurrency: self.max_concurrency,
            capacity: self.capacity,
            submitted: self.submitted,
            rejected: self.rejected,
            completed: self.completed,
            cancelled: self.cancelled,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn enforces_priority_concurrency_backpressure_and_thermal_scaling() {
        let mut s = TaskScheduler::new(3, PerfMode::Performance, 0);
        assert_eq!(s.stats().max_concurrency, 4);

        let c_cancel = CancelToken::new();
        assert!(s.submit(1, 2, "low", CancelToken::new()).is_ok());
        assert!(s.submit(2, 9, "cancelled", c_cancel.clone()).is_ok());
        assert!(s.submit(3, 8, "high", CancelToken::new()).is_ok());
        // Full -> backpressure rejection.
        assert_eq!(s.submit(4, 10, "overflow", CancelToken::new()), Err("overflow"));
        assert_eq!(s.stats().rejected, 1);

        c_cancel.cancel();
        // Throttle to Serious thermal state -> concurrency drops to 1.
        let prof = s.apply_perf_and_thermal(PerfMode::Performance, 2, false);
        assert_eq!(prof.mode, PerfMode::ThermalProtection);
        assert_eq!(s.stats().max_concurrency, 1);

        let first = s.dispatch_next().unwrap();
        assert_eq!(first.payload, "high"); // skipped cancelled task #2
        assert_eq!(s.stats().cancelled, 1);
        assert!(s.dispatch_next().is_none()); // capped at concurrency=1
        s.finish_one();
        let second = s.dispatch_next().unwrap();
        assert_eq!(second.payload, "low");
        s.finish_one();
        assert_eq!(s.stats().completed, 2);
    }
}
