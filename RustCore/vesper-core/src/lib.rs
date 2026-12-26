//! Vesper core types, performance tuning profiles, bounded queue, and cancellation token.
//!
//! Zero external dependencies. Zero custom cryptography.

use std::collections::VecDeque;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

pub mod scheduler;
pub mod sha256;
pub use scheduler::{ScheduledTask, SchedulerStats, TaskScheduler};
pub use sha256::{sha256, sha256_hex};

/// ABI version matching `RustCore/vesper-ffi/include/vesper_ffi.h`.
pub const VESPER_ABI_VERSION: u32 = 1;
pub const VESPER_VERSION_STRING: &str = "0.1.0";

/// Policy decisions (shared contract).
#[repr(u32)]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Decision {
    Allow = 0,
    Deny = 1,
    RequireConfirmation = 2,
    OpenExternal = 3,
    CopyOnly = 4,
}

impl Decision {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Allow => "ALLOW",
            Self::Deny => "DENY",
            Self::RequireConfirmation => "REQUIRE_CONFIRMATION",
            Self::OpenExternal => "OPEN_EXTERNAL",
            Self::CopyOnly => "COPY_ONLY",
        }
    }

    pub const fn from_u32(v: u32) -> Option<Self> {
        match v {
            0 => Some(Self::Allow),
            1 => Some(Self::Deny),
            2 => Some(Self::RequireConfirmation),
            3 => Some(Self::OpenExternal),
            4 => Some(Self::CopyOnly),
            _ => None,
        }
    }
}

/// Performance modes (shared contract).
#[repr(u32)]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum PerfMode {
    Performance = 0,
    Balanced = 1,
    BatterySaver = 2,
    UltraLight = 3,
    ThermalProtection = 4,
}

impl PerfMode {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Performance => "PERFORMANCE",
            Self::Balanced => "BALANCED",
            Self::BatterySaver => "BATTERY_SAVER",
            Self::UltraLight => "ULTRA_LIGHT",
            Self::ThermalProtection => "THERMAL_PROTECTION",
        }
    }

    pub const fn from_u32(v: u32) -> Option<Self> {
        match v {
            0 => Some(Self::Performance),
            1 => Some(Self::Balanced),
            2 => Some(Self::BatterySaver),
            3 => Some(Self::UltraLight),
            4 => Some(Self::ThermalProtection),
            _ => None,
        }
    }
}

/// Effective runtime tuning parameters targeting iPhone 11 Pro (A13, 4 GB RAM, 60 Hz OLED).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PerfProfile {
    pub mode: PerfMode,
    pub max_concurrent_downloads: u32,
    pub max_prefetch_items: u32,
    pub cache_budget_mb: u32,
    pub max_fps: u32,
    pub enable_animations: bool,
    pub enable_blur_effects: bool,
    pub enable_autoplay_video: bool,
    pub enable_background_indexing: bool,
    pub sqlite_batch_size: u32,
}

/// Resolves effective tuning parameters honoring thermal state (`0..=3` matching
/// `NSProcessInfoThermalState`) and Low Power Mode.
pub fn resolve_perf_profile(mode: PerfMode, thermal_state: u8, low_power_mode: bool) -> PerfProfile {
    let effective_mode = if thermal_state >= 2 {
        PerfMode::ThermalProtection
    } else if low_power_mode && matches!(mode, PerfMode::Performance | PerfMode::Balanced) {
        PerfMode::BatterySaver
    } else {
        mode
    };

    match effective_mode {
        PerfMode::Performance => PerfProfile {
            mode: effective_mode,
            max_concurrent_downloads: 4,
            max_prefetch_items: 24,
            cache_budget_mb: 256,
            max_fps: 60,
            enable_animations: true,
            enable_blur_effects: true,
            enable_autoplay_video: true,
            enable_background_indexing: true,
            sqlite_batch_size: 256,
        },
        PerfMode::Balanced => PerfProfile {
            mode: effective_mode,
            max_concurrent_downloads: 3,
            max_prefetch_items: 12,
            cache_budget_mb: 160,
            max_fps: 60,
            enable_animations: true,
            enable_blur_effects: true,
            enable_autoplay_video: true,
            enable_background_indexing: true,
            sqlite_batch_size: 128,
        },
        PerfMode::BatterySaver => PerfProfile {
            mode: effective_mode,
            max_concurrent_downloads: 2,
            max_prefetch_items: 4,
            cache_budget_mb: 96,
            max_fps: 30,
            enable_animations: false,
            enable_blur_effects: false,
            enable_autoplay_video: false,
            enable_background_indexing: false,
            sqlite_batch_size: 64,
        },
        PerfMode::UltraLight => PerfProfile {
            mode: effective_mode,
            max_concurrent_downloads: 1,
            max_prefetch_items: 0,
            cache_budget_mb: 48,
            max_fps: 30,
            enable_animations: false,
            enable_blur_effects: false,
            enable_autoplay_video: false,
            enable_background_indexing: false,
            sqlite_batch_size: 32,
        },
        PerfMode::ThermalProtection => PerfProfile {
            mode: effective_mode,
            max_concurrent_downloads: 1,
            max_prefetch_items: 0,
            cache_budget_mb: 64,
            max_fps: 24,
            enable_animations: false,
            enable_blur_effects: false,
            enable_autoplay_video: false,
            enable_background_indexing: false,
            sqlite_batch_size: 32,
        },
    }
}

/// Cooperative cancellation token shared across background RustCore tasks.
#[derive(Debug, Clone, Default)]
pub struct CancelToken {
    cancelled: Arc<AtomicBool>,
}

impl CancelToken {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn cancel(&self) {
        self.cancelled.store(true, Ordering::Release);
    }

    pub fn is_cancelled(&self) -> bool {
        self.cancelled.load(Ordering::Acquire)
    }
}

/// Bounded FIFO queue providing explicit backpressure (`try_push` returns `Err` when full).
#[derive(Debug)]
pub struct BoundedQueue<T> {
    items: VecDeque<T>,
    capacity: usize,
    dropped: u64,
}

impl<T> BoundedQueue<T> {
    pub fn new(capacity: usize) -> Self {
        Self {
            items: VecDeque::with_capacity(capacity.min(1024)),
            capacity: capacity.max(1),
            dropped: 0,
        }
    }

    pub fn try_push(&mut self, value: T) -> Result<(), T> {
        if self.items.len() >= self.capacity {
            self.dropped = self.dropped.saturating_add(1);
            return Err(value);
        }
        self.items.push_back(value);
        Ok(())
    }

    pub fn pop(&mut self) -> Option<T> {
        self.items.pop_front()
    }

    pub fn len(&self) -> usize {
        self.items.len()
    }

    pub fn is_empty(&self) -> bool {
        self.items.is_empty()
    }

    pub fn capacity(&self) -> usize {
        self.capacity
    }

    pub fn dropped_count(&self) -> u64 {
        self.dropped
    }
}

/// Deterministic FNV-1a 64-bit hash for local cache/storage deduplication (non-cryptographic).
pub fn fnv1a_64(bytes: &[u8]) -> u64 {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for &b in bytes {
        h ^= b as u64;
        h = h.wrapping_mul(0x0000_0100_0000_01b3);
    }
    h
}

/// Copies a UTF-8 string into a fixed C byte buffer safely, always NUL-terminated.
pub fn copy_str_to_c_buf(src: &str, dst: &mut [u8]) {
    if dst.is_empty() {
        return;
    }
    let max_bytes = dst.len() - 1;
    let mut end = src.len().min(max_bytes);
    while end > 0 && !src.is_char_boundary(end) {
        end -= 1;
    }
    dst[..end].copy_from_slice(&src.as_bytes()[..end]);
    dst[end] = 0;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn thermal_and_low_power_override_perf_mode() {
        assert_eq!(resolve_perf_profile(PerfMode::Performance, 2, false).mode, PerfMode::ThermalProtection);
        assert_eq!(resolve_perf_profile(PerfMode::Performance, 0, true).mode, PerfMode::BatterySaver);
        assert_eq!(resolve_perf_profile(PerfMode::UltraLight, 0, true).mode, PerfMode::UltraLight);
        assert_eq!(resolve_perf_profile(PerfMode::Balanced, 0, false).max_fps, 60);
    }

    #[test]
    fn bounded_queue_enforces_backpressure() {
        let mut q = BoundedQueue::new(2);
        assert!(q.try_push(1).is_ok());
        assert!(q.try_push(2).is_ok());
        assert_eq!(q.try_push(3), Err(3));
        assert_eq!(q.dropped_count(), 1);
        assert_eq!(q.pop(), Some(1));
        assert!(q.try_push(4).is_ok());
    }

    #[test]
    fn cancel_token_and_c_buf_truncation() {
        let tok = CancelToken::new();
        assert!(!tok.is_cancelled());
        tok.cancel();
        assert!(tok.is_cancelled());

        let mut buf = [0xFFu8; 6];
        copy_str_to_c_buf("abcdefg", &mut buf);
        assert_eq!(&buf, b"abcde\0");
    }
}
