load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@rules_cc//cc:objc_library.bzl", "objc_library")
load("@rules_rust//rust:defs.bzl", "rust_library", "rust_static_library")

# Vesper RustCore + Swift integration module (staged into Telegram-iOS/submodules/VesperRustCore/).
#
# CRITICAL: Follows third-party/tinyasr/BUILD & third-party/tinylid/BUILD verbatim:
#   - Uses Bazel's cached @rules_rust (1.98.1) so ALL Rust archives in TelegramUIFramework
#     share ONE copy of std (NO duplicate _rust_eh_personality / EMPTY_PANIC).
#   - NO -Clto (LTO would internalize std into vesper_ffi_archive and collide with tinyasr/tinylid).
#   - -Cpanic=abort (zero unwind across extern "C"; FFI still uses catch_unwind defensively).
#   - Zero external crates, zero custom crypto, zero WebKit/SafariServices/JavaScriptCore.
_VESPER_RUST_FLAGS = [
    "-Copt-level=3",
    "-Ccodegen-units=1",
    "-Cpanic=abort",
]

# Leaf crates (0 internal deps)
rust_library(
    name = "vesper_core",
    crate_name = "vesper_core",
    crate_root = "crates/vesper-core/src/lib.rs",
    srcs = glob(["crates/vesper-core/src/**/*.rs"]),
    edition = "2021",
    rustc_flags = _VESPER_RUST_FLAGS,
)

rust_library(
    name = "vesper_diagnostics",
    crate_name = "vesper_diagnostics",
    crate_root = "crates/vesper-diagnostics/src/lib.rs",
    srcs = glob(["crates/vesper-diagnostics/src/**/*.rs"]),
    edition = "2021",
    rustc_flags = _VESPER_RUST_FLAGS,
)

rust_library(
    name = "vesper_export",
    crate_name = "vesper_export",
    crate_root = "crates/vesper-export/src/lib.rs",
    srcs = glob(["crates/vesper-export/src/**/*.rs"]),
    edition = "2021",
    rustc_flags = _VESPER_RUST_FLAGS,
)

rust_library(
    name = "vesper_filters",
    crate_name = "vesper_filters",
    crate_root = "crates/vesper-filters/src/lib.rs",
    srcs = glob(["crates/vesper-filters/src/**/*.rs"]),
    edition = "2021",
    rustc_flags = _VESPER_RUST_FLAGS,
)

rust_library(
    name = "vesper_network",
    crate_name = "vesper_network",
    crate_root = "crates/vesper-network/src/lib.rs",
    srcs = glob(["crates/vesper-network/src/**/*.rs"]),
    edition = "2021",
    rustc_flags = _VESPER_RUST_FLAGS,
)

rust_library(
    name = "vesper_search",
    crate_name = "vesper_search",
    crate_root = "crates/vesper-search/src/lib.rs",
    srcs = glob(["crates/vesper-search/src/**/*.rs"]),
    edition = "2021",
    rustc_flags = _VESPER_RUST_FLAGS,
)

# Level 1 crates
rust_library(
    name = "vesper_cache",
    crate_name = "vesper_cache",
    crate_root = "crates/vesper-cache/src/lib.rs",
    srcs = glob(["crates/vesper-cache/src/**/*.rs"]),
    deps = [":vesper_core"],
    edition = "2021",
    rustc_flags = _VESPER_RUST_FLAGS,
)

rust_library(
    name = "vesper_downloads",
    crate_name = "vesper_downloads",
    crate_root = "crates/vesper-downloads/src/lib.rs",
    srcs = glob(["crates/vesper-downloads/src/**/*.rs"]),
    deps = [":vesper_core"],
    edition = "2021",
    rustc_flags = _VESPER_RUST_FLAGS,
)

rust_library(
    name = "vesper_media",
    crate_name = "vesper_media",
    crate_root = "crates/vesper-media/src/lib.rs",
    srcs = glob(["crates/vesper-media/src/**/*.rs"]),
    deps = [":vesper_core"],
    edition = "2021",
    rustc_flags = _VESPER_RUST_FLAGS,
)

rust_library(
    name = "vesper_security",
    crate_name = "vesper_security",
    crate_root = "crates/vesper-security/src/lib.rs",
    srcs = glob(["crates/vesper-security/src/**/*.rs"]),
    deps = [":vesper_core"],
    edition = "2021",
    rustc_flags = _VESPER_RUST_FLAGS,
)

rust_library(
    name = "vesper_storage",
    crate_name = "vesper_storage",
    crate_root = "crates/vesper-storage/src/lib.rs",
    srcs = glob(["crates/vesper-storage/src/**/*.rs"]),
    deps = [":vesper_core"],
    edition = "2021",
    rustc_flags = _VESPER_RUST_FLAGS,
)

# Level 2 crate
rust_library(
    name = "vesper_indexer",
    crate_name = "vesper_indexer",
    crate_root = "crates/vesper-indexer/src/lib.rs",
    srcs = glob(["crates/vesper-indexer/src/**/*.rs"]),
    deps = [
        ":vesper_core",
        ":vesper_search",
    ],
    edition = "2021",
    rustc_flags = _VESPER_RUST_FLAGS,
)

# Single umbrella static archive exporting vesper_ffi.h C ABI
rust_static_library(
    name = "vesper_ffi_archive",
    crate_name = "vesper_ffi",
    crate_root = "crates/vesper-ffi/src/lib.rs",
    srcs = glob(["crates/vesper-ffi/src/**/*.rs"]),
    deps = [
        ":vesper_cache",
        ":vesper_core",
        ":vesper_diagnostics",
        ":vesper_downloads",
        ":vesper_export",
        ":vesper_filters",
        ":vesper_indexer",
        ":vesper_media",
        ":vesper_network",
        ":vesper_search",
        ":vesper_security",
        ":vesper_storage",
    ],
    edition = "2021",
    rustc_flags = _VESPER_RUST_FLAGS,
)

# Clang module exposing `import VesperFFI` to Swift (same pattern as TinyASR/TinyLID)
objc_library(
    name = "VesperFFI",
    module_name = "VesperFFI",
    enable_modules = True,
    hdrs = ["include/vesper_ffi.h"],
    includes = ["include"],
    deps = [":vesper_ffi_archive"],
    visibility = ["//visibility:public"],
)

# Native Swift bridge & live Settings -> Vesper screen (0 WebKit, -warnings-as-errors clean)
swift_library(
    name = "VesperRustCore",
    module_name = "VesperRustCore",
    srcs = [
        "Sources/VesperRustBridge.swift",
        "Sources/VesperBackgroundKeepalive.swift",
        "Sources/VesperSettingsScreen.swift",
        "Sources/VesperMediaCacheScreen.swift",
    ],
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":VesperFFI",
        "//submodules/AsyncDisplayKit:AsyncDisplayKit",
        "//submodules/Display",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/TelegramPresentationData",
        "//submodules/AccountContext",
        "//submodules/FFMpegBinding:FFMpegBinding",
    ],
    visibility = ["//visibility:public"],
)
