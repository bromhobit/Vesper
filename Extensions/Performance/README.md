# Extensions/Performance — VESPER Tuning & Thermal Management

**Target hardware:** iPhone 11 Pro (`iPhone12,3`, A13 Bionic: 2P + 4E cores, 4 GB RAM, OLED 60 Hz, iOS 18.5).  
**Shared ABI:** strictly matches `VESPER_PERF_*` (`0..4`) in `RustCore/vesper-ffi/include/vesper_ffi.h`.

## Modules

| File | Purpose | Host / iOS Status |
|------|---------|-------------------|
| `Core/vesper_perf_policy.{h,c}` | Pure C11 deterministic mode table, thermal/LPM/memory/cellular/background override resolver, RustCore ceiling merger, bounded-queue backpressure & eviction math | **Verified:** ASan/UBSan host tests `6/6 PASS`; cross-compiled `arm64-apple-ios15.0` (`-Werror`, `2,805` B) |
| `Tests/test_perf_policy.c` | Unit tests covering all 5 modes, thermal & LPM escalation, memory pressure eviction, RustCore ceiling merge, backpressure overflow protection | **PASS (6/6)** |
| `VesperPerformanceModes.swift` | `VesperPerformanceMode` (`0..4`), `VesperThermalLevel`, `VesperMemoryPressureLevel`, `VesperEffectivePerfConfig` | Requires macOS/Xcode (`swiftc`) |
| `VesperAdaptiveThrottler.swift` | `NSProcessInfoThermalState`, `isLowPowerModeEnabled`, background transitions, kernel `DispatchSourceMemoryPressure` with 3 s cooling hysteresis | Requires macOS/Xcode (`swiftc`) |
| `VesperLazyInitRegistry.swift` | 3-phase lazy initialization (`criticalStartup`, `postFirstFrame`, `onDemand`) with pressure-aware teardown | Requires macOS/Xcode (`swiftc`) |
| `VesperBoundedQueuePool.swift` | 5 bounded concurrent GCD lanes (`downloads`, `image-decode`, `search`, `indexing`, `export`) with backpressure rejection & cancellation | Requires macOS/Xcode (`swiftc`) |
| `VesperSQLiteBatchPolicy.swift` | Safe WAL batching & conservative `mmap` PRAGMAs (never sets `synchronous=OFF`) | Requires macOS/Xcode (`swiftc`) |
| `VesperMediaGPUTuning.swift` | VideoToolbox HW decode, ImageIO thumbnail downsampling, Metal command-buffer/prewarm tuning, CoreImage GPU/SW fallback, Accelerate SIMD, AVFoundation low-power audio IO | Requires macOS/Xcode (`swiftc`) |
| `VesperPerformanceManager.swift` | Top-level coordinator persisting user mode, enforcing RustCore ceilings, and dispatching cache trims | Requires macOS/Xcode (`swiftc`) |

## 5 Performance Modes (A13 Bionic Matrix)

| Parameter | `PERFORMANCE` (`0`) | `BALANCED` (`1`) | `BATTERY_SAVER` (`2`) | `ULTRA_LIGHT` (`3`) | `THERMAL_PROTECTION` (`4`) |
|-----------|---------------------|------------------|-----------------------|---------------------|----------------------------|
| Max FPS (OLED 60 Hz ceiling) | 60 | 60 | 30 | 30 | 24 (15 critical) |
| Animation scale | 100% | 90% | 50% | 0% | 0% |
| Blur / Parallax | ON / ON | ON / OFF | OFF / OFF | OFF / OFF | OFF / OFF |
| Autoplay (sticker / GIF / video) | ON / ON / ON | ON / ON / OFF | OFF / OFF / OFF | OFF / OFF / OFF | OFF / OFF / OFF |
| Max downloads / decodes / search | 4 / 4 / 2 | 3 / 3 / 2 | 2 / 2 / 1 | 1 / 1 / 1 | 1 / 1 / 1 |
| Queue cap per lane | 64 | 48 | 24 | 16 | 12 |
| Memory / Thumb / Disk prefetch (MB) | 192 / 96 / 256 | 128 / 64 / 128 | 80 / 40 / 48 | 48 / 24 / 16 | 48 (32 crit) / 20 / 0 |
| SQLite batch rows / flush ms | 256 / 50 | 128 / 120 | 64 / 250 | 32 / 500 | 24 / 750 |
| SQLite `mmap_size` (MB) | 64 | 32 | 16 | 0 (disabled) | 0 (disabled) |
| ImageIO max decode px | 2048 | 1600 | 1125 | 750 | 640 |
| Metal shader prewarm / CI GPU | ON / ON | ON / ON | OFF / OFF | OFF / OFF | OFF / OFF |
| Hardware VideoToolbox | ON | ON | ON | ON | ON |
| Background indexing | ON | ON | OFF | OFF | OFF |
