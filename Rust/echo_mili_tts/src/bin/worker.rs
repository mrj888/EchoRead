//! Persistent stdin/stdout JSON-lines worker binary for Windows Electron (and local testing).
//! Usage: echo-mili-tts-worker <models_dir> [user_dict_zh_path]
//! Input line:  {"id": 1, "text": "你好 EchoRead", "voice": 0, "speed": 1.0}
//! Output line: {"id": 1, "ok": true, "wav_b64": "..."} or {"id": 1, "ok": false, "error": "..."}

use std::env;
use std::fs;
use std::io::{self, BufRead, Write};
use std::path::PathBuf;

use base64::engine::general_purpose::STANDARD as BASE64;
use base64::Engine;
use echo_mili_tts::EchoMiliEngine;
use serde::{Deserialize, Serialize};

#[derive(Deserialize)]
struct SynthRequest {
    id: u64,
    text: String,
    #[serde(default)]
    voice: usize,
    #[serde(default = "default_speed")]
    speed: f32,
}

fn default_speed() -> f32 {
    1.0
}

#[derive(Serialize)]
struct SynthResponse {
    id: u64,
    ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    wav_b64: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
}

fn main() {
    let args: Vec<String> = env::args().collect();
    if args.len() < 2 {
        eprintln!("Usage: echo-mili-tts-worker <models_dir> [user_dict_zh_path]");
        std::process::exit(2);
    }
    let models_dir = PathBuf::from(&args[1]);
    let user_dict = args.get(2).and_then(|p| fs::read_to_string(p).ok());

    let engine = match EchoMiliEngine::from_directory(&models_dir, user_dict.as_deref()) {
        Ok(e) => e,
        Err(err) => {
            eprintln!("INIT_ERROR: {err}");
            std::process::exit(1);
        }
    };

    let stdout = io::stdout();
    let mut out = io::BufWriter::new(stdout.lock());
    let _ = writeln!(out, "{{\"ready\":true,\"sample_rate\":24000,\"voices\":[\"suqing\",\"linxi\",\"luchuan\"]}}");
    let _ = out.flush();

    let stdin = io::stdin();
    for line in stdin.lock().lines() {
        let line = match line {
            Ok(l) => l,
            Err(_) => break,
        };
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        let req: SynthRequest = match serde_json::from_str(trimmed) {
            Ok(r) => r,
            Err(e) => {
                let resp = SynthResponse {
                    id: 0,
                    ok: false,
                    wav_b64: None,
                    error: Some(format!("bad json: {e}")),
                };
                let _ = writeln!(out, "{}", serde_json::to_string(&resp).unwrap());
                let _ = out.flush();
                continue;
            }
        };

        let resp = match engine.synthesize_wav(&req.text, req.voice, req.speed) {
            Ok(wav) => SynthResponse {
                id: req.id,
                ok: true,
                wav_b64: Some(BASE64.encode(&wav)),
                error: None,
            },
            Err(e) => SynthResponse {
                id: req.id,
                ok: false,
                wav_b64: None,
                error: Some(e),
            },
        };
        let _ = writeln!(out, "{}", serde_json::to_string(&resp).unwrap());
        let _ = out.flush();
    }
}
