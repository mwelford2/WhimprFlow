# whimpr-apple-intelligence-worker

The Apple Intelligence cleanup engine for WhimprFlow's Settings → Cleanup
Engine → Local → Apple Intelligence option. A tiny Swift executable that talks
to Apple's on-device FoundationModels framework, spoken to by
`src-tauri/src/apple_intelligence.rs` over the same one-JSON-line-per-request
stdio protocol the bundled llama.cpp worker (`crates/whimpr-llm-worker`) uses.

Kept out of the Cargo workspace (and out of `cargo build`) because it's Swift,
not Rust, and needs the FoundationModels framework from an Xcode 26+ toolchain.

## Build

```sh
cd apple-intelligence-worker
swift build -c release
```

Produces `.build/release/whimpr-apple-intelligence-worker`. In dev builds run
from a `~/WhimprFlow` checkout, `apple_intelligence.rs` finds it there
automatically. For a packaged `.app`, copy the binary next to the main
executable (`WhimprFlow.app/Contents/MacOS/`) as part of the release build —
the same place the bundled worker (`whimpr-llm-worker`) needs to land.

## Requirements

- macOS 26+ with Apple Intelligence turned on (System Settings → Apple
  Intelligence & Siri) on an eligible device.
- Xcode 26+ / a Swift 6 toolchain with the FoundationModels SDK to build it.

On anything older, or with Apple Intelligence off, every request comes back
as `{"error": "..."}` — WhimprFlow treats that like any other cleanup-provider
failure and pastes the raw transcript instead.
