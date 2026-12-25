// Narrow declaration of the Moonshine Voice 0.1.6 public C API (version 30000).
// See Voice/Notices/Moonshine-LICENSE.txt. Only the helper links this library.
#include <stdint.h>
#include <stddef.h>
typedef struct {
    const char *text;
    const float *samples;
    size_t count;
    float start, duration;
    uint64_t id;
    int8_t complete, updated, fresh, text_changed, speakers_changed;
    const void *speaker_spans;
    uint64_t speaker_count;
    uint32_t latency;
    const void *words;
    uint64_t word_count;
} VoiceLine;
typedef struct { const VoiceLine *lines; uint64_t count; } VoiceTranscript;
_Static_assert(sizeof(VoiceLine) == 88 && sizeof(VoiceTranscript) == 16, "Unsupported voice ABI");
int32_t moonshine_get_version(void);
int32_t moonshine_load_transcriber_from_files(const char *, uint32_t, const void *, uint64_t, int32_t);
int32_t moonshine_transcriber_set_keyterms(int32_t, const char *);
int32_t moonshine_transcribe_without_streaming(int32_t, const float *, uint64_t, int32_t, uint32_t, const VoiceTranscript **);
void moonshine_free_transcriber(int32_t);

// Avoid re-decoding adjacent words at short pauses, and keep enough leading context.
typedef struct { const char *name, *value; } VoiceOption;
static inline int32_t reflect_load_english(const char *directory) {
    const VoiceOption options[] = {
        {"vad_max_segment_duration","16"}, {"vad_window_duration","0.65"},
        {"vad_look_behind_sample_count","2500"}
    };
    return moonshine_load_transcriber_from_files(directory,5,options,3,30000);
}
