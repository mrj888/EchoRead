package app.echoread.android.speech

object MiliTtsNative {
    @Volatile
    var isNativeLoaded: Boolean = false
        private set

    init {
        isNativeLoaded = try {
            System.loadLibrary("echo_mili_tts")
            true
        } catch (_: UnsatisfiedLinkError) {
            false
        }
    }

    @JvmStatic
    external fun nativeCreate(modelsDir: String, userDictZh: String?): Long

    @JvmStatic
    external fun nativeSynthesizePcm16(
        handle: Long,
        text: String,
        voiceIndex: Int,
        speed: Float
    ): ShortArray?

    @JvmStatic
    external fun nativeDestroy(handle: Long)
}
