//! Spawns and talks to the Apple Intelligence cleanup worker — a small Swift
//! helper (`whimpr-apple-intelligence-worker`, see `apple-intelligence-worker/`
//! at the repo root) built against Apple's on-device FoundationModels
//! framework (macOS 26+, "Apple Intelligence" turned on in System Settings).
//!
//! Same one-JSON-request-per-line stdio protocol as the bundled llama.cpp
//! worker (`local_llm.rs`): `{"messages":[...],"max_tokens":N}` in, `{"text":
//! "..."}` or `{"error":"..."}` out. That symmetry is deliberate — from
//! `clean_transcript`'s point of view the two on-device backends are
//! interchangeable.
#![cfg(target_os = "macos")]

use std::io::{BufRead, BufReader, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};

pub struct AppleIntelligenceWorker {
    child: Child,
    stdin: ChildStdin,
    stdout: BufReader<ChildStdout>,
}

impl AppleIntelligenceWorker {
    pub fn spawn(worker_bin: &Path) -> anyhow::Result<Self> {
        let mut child = Command::new(worker_bin)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::inherit())
            .spawn()?;
        let stdin = child.stdin.take().ok_or_else(|| anyhow::anyhow!("no stdin"))?;
        let stdout = BufReader::new(child.stdout.take().ok_or_else(|| anyhow::anyhow!("no stdout"))?);
        Ok(Self { child, stdin, stdout })
    }

    /// Send one cleanup request (system prompt + few-shot turns + transcript) and
    /// read the response (blocks until Apple's on-device session answers —
    /// typically well under a second once the model is warm).
    pub fn cleanup(
        &mut self,
        messages: &[whimpr_core::cleanup::CleanupMsg],
    ) -> anyhow::Result<String> {
        let req = serde_json::json!({ "messages": messages, "max_tokens": 400 });
        let mut line = serde_json::to_string(&req)?;
        line.push('\n');
        self.stdin.write_all(line.as_bytes())?;
        self.stdin.flush()?;

        let mut resp = String::new();
        if self.stdout.read_line(&mut resp)? == 0 {
            anyhow::bail!("apple intelligence worker closed");
        }
        let v: serde_json::Value = serde_json::from_str(&resp)?;
        if let Some(err) = v.get("error").and_then(|e| e.as_str()) {
            anyhow::bail!("apple intelligence: {err}");
        }
        Ok(v.get("text").and_then(|t| t.as_str()).unwrap_or("").to_string())
    }
}

impl Drop for AppleIntelligenceWorker {
    fn drop(&mut self) {
        let _ = self.child.kill();
    }
}

/// Find the worker binary: next to the app executable (bundled), else the dev
/// build dir produced by `swift build -c release` in `apple-intelligence-worker/`
/// at the repo root — the Swift analogue of `local_llm::worker_bin_path`'s
/// `target/release` fallback for the Rust/llama.cpp worker.
pub fn worker_bin_path() -> Option<PathBuf> {
    let exe_name = "whimpr-apple-intelligence-worker";
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            let cand = dir.join(exe_name);
            if cand.exists() {
                return Some(cand);
            }
        }
    }
    let home = std::env::var("HOME").unwrap_or_default();
    let dev = PathBuf::from(home)
        .join("WhimprFlow/apple-intelligence-worker/.build/release")
        .join(exe_name);
    dev.exists().then_some(dev)
}

/// Spawn the worker if the binary is present. Whether Apple Intelligence is
/// actually *usable* (OS version, the user's toggle, region/device eligibility)
/// is the worker's own call at request time — it reports a clear `error` string
/// per request instead of us guessing availability here, and the caller treats
/// that exactly like any other cleanup-provider failure (fall back to raw).
pub fn spawn_default() -> Option<AppleIntelligenceWorker> {
    let bin = worker_bin_path()?;
    match AppleIntelligenceWorker::spawn(&bin) {
        Ok(w) => {
            eprintln!("[whimpr] Apple Intelligence worker started ({})", bin.display());
            Some(w)
        }
        Err(e) => {
            eprintln!("[whimpr] Apple Intelligence worker failed to start: {e}");
            None
        }
    }
}
