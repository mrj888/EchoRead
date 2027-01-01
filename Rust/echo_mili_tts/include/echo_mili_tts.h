#ifndef ECHO_MILI_TTS_H
#define ECHO_MILI_TTS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct EchoMiliHandle EchoMiliHandle;

/// Creates an offline bilingual ZH-EN mili-tts engine loading the 5 GGUF files from `models_dir`.
/// Optional `user_dict_zh` (nullable) provides custom Mandarin polyphone overrides (one `word pinyin` per line).
/// Returns NULL on error (call `echo_mili_last_error()` for diagnostics).
EchoMiliHandle *echo_mili_create(const char *models_dir, const char *user_dict_zh);

/// Synthesizes `text` using `voice_index` (0 = suqing, 1 = linxi, 2 = luchuan) and `speed` (e.g. 1.0).
/// Outputs a freshly allocated 24 kHz 16-bit mono PCM WAV buffer via `out_wav_ptr` / `out_wav_len`.
/// Caller MUST release the buffer with `echo_mili_free_bytes(out_wav_ptr, out_wav_len)`.
/// Returns 0 on success, non-zero on failure.
int32_t echo_mili_synthesize_wav(
    EchoMiliHandle *handle,
    const char *text,
    int32_t voice_index,
    float speed,
    uint8_t **out_wav_ptr,
    size_t *out_wav_len
);

/// Frees a buffer previously allocated by `echo_mili_synthesize_wav`.
void echo_mili_free_bytes(uint8_t *ptr, size_t len);

/// Destroys the engine handle and releases resources.
void echo_mili_destroy(EchoMiliHandle *handle);

/// Returns the last thread-local error message (valid until next call on same thread), or NULL.
const char *echo_mili_last_error(void);

#ifdef __cplusplus
}
#endif

#endif /* ECHO_MILI_TTS_H */
