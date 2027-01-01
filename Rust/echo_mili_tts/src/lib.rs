//! EchoRead cross-platform offline bilingual ZH-EN TTS engine built on kevinzhow/mili-tts (Apache-2.0).
//! Exposes:
//! - Pure Rust API (`EchoMiliEngine`)
//! - C FFI (`echo_mili_create`, `echo_mili_synthesize_wav`, `echo_mili_free_bytes`, `echo_mili_destroy`)
//! - Android JNI (`Java_app_echoread_android_speech_MiliTtsNative_*`)

pub mod bilingual;

use std::cell::RefCell;
use std::collections::HashMap;
use std::ffi::{CStr, CString};
use std::fs;
use std::os::raw::c_char;
use std::path::Path;
use std::ptr;
use std::sync::Mutex;

use chibi_tts::film::FilmAdapter;
use chibi_tts::model::{Model, Options};
use en_frontend::EnFrontend;
use zh_frontend::{MiliYomiZh, ZhFrontend};

use crate::bilingual::read_sentences;

pub const SAMPLE_RATE: u32 = 24_000;
pub const PEAK_LIMIT: f32 = 0.99;

pub const TRUNK_FILE: &str = "mili-tts-zh-en-v0.3.0-trunk-pn1p0-q8_0.gguf";
pub const YOMI_FILE: &str = "mili-yomi-zh-q8_0.gguf";
pub const VOICE_FILES: [&str; 3] = [
    "mili-tts-zh-en-v0.3.0-suqing-pn1p0-q8_0.film.gguf",
    "mili-tts-zh-en-v0.3.0-linxi-pn1p0-q8_0.film.gguf",
    "mili-tts-zh-en-v0.3.0-luchuan-pn1p0-q8_0.film.gguf",
];

thread_local! {
    static LAST_ERROR: RefCell<Option<CString>> = const { RefCell::new(None) };
}

fn set_last_error(msg: impl Into<String>) {
    let s = msg.into().replace('\0', " ");
    LAST_ERROR.with(|cell| {
        *cell.borrow_mut() = CString::new(s).ok();
    });
}

fn limit_peak(audio: &mut [f32]) -> Result<(), String> {
    let mut loudest = 0.0f32;
    for &sample in audio.iter() {
        if !sample.is_finite() {
            return Err("synthesized audio contained a non-finite sample".to_string());
        }
        let abs = sample.abs();
        if abs > loudest {
            loudest = abs;
        }
    }
    if loudest > PEAK_LIMIT {
        let scale = PEAK_LIMIT / loudest;
        for sample in audio.iter_mut() {
            *sample *= scale;
        }
    }
    Ok(())
}

/// Core offline bilingual engine.
/// Note: `Model<'static>` and `FilmAdapter<'static>` borrow mmap/in-memory GGUF byte slices.
/// In EchoRead, the engine lives as a process-wide singleton (~8.1 MiB total), so leaking
/// the 4 immutable weight buffers once on initialization is zero-copy, thread-safe, and bounded.
pub struct EchoMiliEngine {
    zh_frontend: ZhFrontend,
    en_frontend: EnFrontend,
    yomi: Option<MiliYomiZh>,
    model: Model<'static>,
    symbols_to_id: HashMap<String, usize>,
    adapters: Vec<FilmAdapter<'static>>,
}

impl EchoMiliEngine {
    pub fn from_directory(dir: &Path, user_dict_zh: Option<&str>) -> Result<Self, String> {
        let trunk_bytes: &'static [u8] = Box::leak(
            fs::read(dir.join(TRUNK_FILE))
                .map_err(|e| format!("failed to read {TRUNK_FILE}: {e}"))?
                .into_boxed_slice(),
        );
        let trunk_file = chibi_core::gguf::read(trunk_bytes)?;
        let model = Model::new(&trunk_file)?;
        let symbols_to_id: HashMap<String, usize> = model
            .config
            .symbols
            .iter()
            .enumerate()
            .map(|(id, sym)| (sym.clone(), id))
            .collect();

        let mut adapters = Vec::with_capacity(VOICE_FILES.len());
        for vf in VOICE_FILES {
            let bytes: &'static [u8] = Box::leak(
                fs::read(dir.join(vf))
                    .map_err(|e| format!("failed to read {vf}: {e}"))?
                    .into_boxed_slice(),
            );
            let file = chibi_core::gguf::read(bytes)?;
            let adapter = FilmAdapter::new(&file, &model.config)?;
            adapters.push(adapter);
        }

        let yomi_path = dir.join(YOMI_FILE);
        let yomi = if yomi_path.exists() {
            let yomi_bytes = fs::read(&yomi_path)
                .map_err(|e| format!("failed to read {YOMI_FILE}: {e}"))?;
            Some(MiliYomiZh::from_bytes(&yomi_bytes)?)
        } else {
            None
        };

        let mut zh_frontend = ZhFrontend::new();
        if let Some(dict) = user_dict_zh {
            if !dict.trim().is_empty() {
                let _ = zh_frontend.replace_user_dict(dict);
            }
        }
        let en_frontend = EnFrontend::new();

        Ok(Self {
            zh_frontend,
            en_frontend,
            yomi,
            model,
            symbols_to_id,
            adapters,
        })
    }

    pub fn synthesize_f32(
        &self,
        text: &str,
        voice_index: usize,
        speed_multiplier: f32,
    ) -> Result<Vec<f32>, String> {
        let trimmed = text.trim();
        if trimmed.is_empty() {
            return Ok(Vec::new());
        }
        let film = self
            .adapters
            .get(voice_index)
            .or_else(|| self.adapters.first())
            .ok_or_else(|| "no voice adapters loaded".to_string())?;

        let sentences = read_sentences(&self.zh_frontend, &self.en_frontend, self.yomi.as_ref(), trimmed);
        if sentences.is_empty() {
            return Ok(Vec::new());
        }

        let clamped_mult = if speed_multiplier.is_finite() {
            speed_multiplier.clamp(0.55, 2.2)
        } else {
            1.0
        };

        let mut combined: Vec<f32> = Vec::new();
        let pause_samples = (SAMPLE_RATE as usize) * 85 / 1000; // 85 ms natural inter-clause breath

        for (idx, sent) in sentences.iter().enumerate() {
            let mut ids = Vec::with_capacity(sent.symbols.len());
            for sym in &sent.symbols {
                if let Some(&id) = self.symbols_to_id.get(sym) {
                    ids.push(id);
                }
            }
            if ids.is_empty() {
                continue;
            }
            let stress: Vec<usize> = sent
                .tones
                .iter()
                .take(ids.len())
                .map(|&t| usize::from(t))
                .collect();

            let eff_speed = (sent.default_speed * clamped_mult).clamp(0.55, 2.3);
            let options = Options {
                voice: 0,
                speed: eff_speed,
                pitch_shift: 0.0,
                pitch_range: 1.0,
                seed: 42u32.wrapping_add(idx as u32),
            };
            let mut out = self
                .model
                .synthesize_with_film::<String>(&ids, &stress, &options, Some(film), None, None, Ok)?;
            limit_peak(&mut out.audio)?;
            if !combined.is_empty() && !out.audio.is_empty() {
                combined.resize(combined.len() + pause_samples, 0.0);
            }
            combined.extend_from_slice(&out.audio);
        }

        Ok(combined)
    }

    pub fn synthesize_pcm16(
        &self,
        text: &str,
        voice_index: usize,
        speed_multiplier: f32,
    ) -> Result<Vec<i16>, String> {
        let f32_samples = self.synthesize_f32(text, voice_index, speed_multiplier)?;
        let mut pcm = Vec::with_capacity(f32_samples.len());
        for s in f32_samples {
            let clamped = s.clamp(-1.0, 1.0);
            pcm.push((clamped * 32767.0).round() as i16);
        }
        Ok(pcm)
    }

    pub fn synthesize_wav(
        &self,
        text: &str,
        voice_index: usize,
        speed_multiplier: f32,
    ) -> Result<Vec<u8>, String> {
        let pcm = self.synthesize_pcm16(text, voice_index, speed_multiplier)?;
        Ok(encode_wav_pcm16(&pcm, SAMPLE_RATE))
    }
}

pub fn encode_wav_pcm16(samples: &[i16], sample_rate: u32) -> Vec<u8> {
    let data_bytes = (samples.len() * 2) as u32;
    let riff_size = 36u32.saturating_add(data_bytes);
    let byte_rate = sample_rate * 2;
    let mut wav = Vec::with_capacity(44 + samples.len() * 2);
    wav.extend_from_slice(b"RIFF");
    wav.extend_from_slice(&riff_size.to_le_bytes());
    wav.extend_from_slice(b"WAVE");
    wav.extend_from_slice(b"fmt ");
    wav.extend_from_slice(&16u32.to_le_bytes()); // PCM chunk size
    wav.extend_from_slice(&1u16.to_le_bytes());  // PCM format
    wav.extend_from_slice(&1u16.to_le_bytes());  // mono
    wav.extend_from_slice(&sample_rate.to_le_bytes());
    wav.extend_from_slice(&byte_rate.to_le_bytes());
    wav.extend_from_slice(&2u16.to_le_bytes());  // block align
    wav.extend_from_slice(&16u16.to_le_bytes()); // bits per sample
    wav.extend_from_slice(b"data");
    wav.extend_from_slice(&data_bytes.to_le_bytes());
    for &s in samples {
        wav.extend_from_slice(&s.to_le_bytes());
    }
    wav
}

// MARK: - C FFI (macOS / iOS / C callers)

pub struct EchoMiliHandle {
    engine: Mutex<EchoMiliEngine>,
}

#[no_mangle]
pub unsafe extern "C" fn echo_mili_create(
    models_dir: *const c_char,
    user_dict_zh: *const c_char,
) -> *mut EchoMiliHandle {
    if models_dir.is_null() {
        set_last_error("models_dir is null");
        return ptr::null_mut();
    }
    let dir_str = match CStr::from_ptr(models_dir).to_str() {
        Ok(s) => s,
        Err(e) => {
            set_last_error(format!("invalid UTF-8 models_dir: {e}"));
            return ptr::null_mut();
        }
    };
    let dict_opt = if user_dict_zh.is_null() {
        None
    } else {
        CStr::from_ptr(user_dict_zh).to_str().ok()
    };

    match EchoMiliEngine::from_directory(Path::new(dir_str), dict_opt) {
        Ok(engine) => Box::into_raw(Box::new(EchoMiliHandle {
            engine: Mutex::new(engine),
        })),
        Err(e) => {
            set_last_error(e);
            ptr::null_mut()
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn echo_mili_synthesize_wav(
    handle: *mut EchoMiliHandle,
    text: *const c_char,
    voice_index: i32,
    speed: f32,
    out_wav_ptr: *mut *mut u8,
    out_wav_len: *mut usize,
) -> i32 {
    if handle.is_null() || text.is_null() || out_wav_ptr.is_null() || out_wav_len.is_null() {
        set_last_error("null argument passed to echo_mili_synthesize_wav");
        return -1;
    }
    *out_wav_ptr = ptr::null_mut();
    *out_wav_len = 0;

    let text_str = match CStr::from_ptr(text).to_str() {
        Ok(s) => s,
        Err(e) => {
            set_last_error(format!("invalid UTF-8 text: {e}"));
            return -2;
        }
    };
    let h = &*handle;
    let guard = match h.engine.lock() {
        Ok(g) => g,
        Err(_) => {
            set_last_error("engine mutex poisoned");
            return -3;
        }
    };

    let idx = voice_index.clamp(0, 2) as usize;
    match guard.synthesize_wav(text_str, idx, speed) {
        Ok(wav) => {
            let mut boxed = wav.into_boxed_slice();
            let len = boxed.len();
            let ptr = boxed.as_mut_ptr();
            std::mem::forget(boxed);
            *out_wav_ptr = ptr;
            *out_wav_len = len;
            0
        }
        Err(e) => {
            set_last_error(e);
            -4
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn echo_mili_free_bytes(ptr: *mut u8, len: usize) {
    if !ptr.is_null() && len > 0 {
        let slice = std::ptr::slice_from_raw_parts_mut(ptr, len);
        drop(Box::from_raw(slice));
    }
}

#[no_mangle]
pub unsafe extern "C" fn echo_mili_destroy(handle: *mut EchoMiliHandle) {
    if !handle.is_null() {
        drop(Box::from_raw(handle));
    }
}

#[no_mangle]
pub extern "C" fn echo_mili_last_error() -> *const c_char {
    LAST_ERROR.with(|cell| {
        cell.borrow()
            .as_ref()
            .map(|c| c.as_ptr())
            .unwrap_or(ptr::null())
    })
}

// MARK: - Android JNI

#[cfg(target_os = "android")]
mod android_jni {
    use super::*;
    use jni::objects::{JClass, JString};
    use jni::sys::{jfloat, jint, jlong, jshortArray};
    use jni::JNIEnv;

    #[no_mangle]
    pub extern "system" fn Java_app_echoread_android_speech_MiliTtsNative_nativeCreate(
        mut env: JNIEnv,
        _class: JClass,
        models_dir: JString,
        user_dict_zh: JString,
    ) -> jlong {
        let dir: String = match env.get_string(&models_dir) {
            Ok(s) => s.into(),
            Err(_) => return 0,
        };
        let dict: Option<String> = if user_dict_zh.is_null() {
            None
        } else {
            env.get_string(&user_dict_zh).ok().map(Into::into)
        };
        match EchoMiliEngine::from_directory(Path::new(&dir), dict.as_deref()) {
            Ok(engine) => Box::into_raw(Box::new(EchoMiliHandle {
                engine: Mutex::new(engine),
            })) as jlong,
            Err(e) => {
                set_last_error(e);
                0
            }
        }
    }

    #[no_mangle]
    pub extern "system" fn Java_app_echoread_android_speech_MiliTtsNative_nativeSynthesizePcm16(
        mut env: JNIEnv,
        _class: JClass,
        handle: jlong,
        text: JString,
        voice_index: jint,
        speed: jfloat,
    ) -> jshortArray {
        if handle == 0 {
            return ptr::null_mut();
        }
        let text_str: String = match env.get_string(&text) {
            Ok(s) => s.into(),
            Err(_) => return ptr::null_mut(),
        };
        let h = unsafe { &*(handle as *const EchoMiliHandle) };
        let guard = match h.engine.lock() {
            Ok(g) => g,
            Err(_) => return ptr::null_mut(),
        };
        let idx = voice_index.clamp(0, 2) as usize;
        match guard.synthesize_pcm16(&text_str, idx, speed) {
            Ok(pcm) => match env.new_short_array(pcm.len() as i32) {
                Ok(arr) => {
                    if env.set_short_array_region(&arr, 0, &pcm).is_ok() {
                        arr.into_raw()
                    } else {
                        ptr::null_mut()
                    }
                }
                Err(_) => ptr::null_mut(),
            },
            Err(e) => {
                set_last_error(e);
                ptr::null_mut()
            }
        }
    }

    #[no_mangle]
    pub extern "system" fn Java_app_echoread_android_speech_MiliTtsNative_nativeDestroy(
        _env: JNIEnv,
        _class: JClass,
        handle: jlong,
    ) {
        if handle != 0 {
            unsafe {
                drop(Box::from_raw(handle as *mut EchoMiliHandle));
            }
        }
    }
}
