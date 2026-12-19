// stb_vorbis behind a narrow C interface, for `Vorbis.zig` to declare by hand — the pattern the
// TrueType shim follows (font/truetype_shim.c): no translate-c, and no struct of stb's crossing into
// Zig. A file is decoded from memory only, so stdio and the push API are left out. The stb_vorbis.c
// included is the build's patched copy, fixed where a corrupt stream breaks it
// (`build/internal/modules.zig`'s `stb_vorbis_fixes`).

#define STB_VORBIS_NO_STDIO
#define STB_VORBIS_NO_PUSHDATA_API
#include "stb_vorbis.c"

// `data` must outlive the stream: stb reads the pages in place. 0 with the stream in `out`; 1 when
// `data` is no Ogg Vorbis stream stb reads; 2 when out of memory.
int egg9_vorbis_open(const unsigned char *data, int size, stb_vorbis **out) {
    int error = 0;
    stb_vorbis *stream = stb_vorbis_open_memory(data, size, &error, NULL);
    if (stream == NULL) return error == VORBIS_outofmem ? 2 : 1;
    *out = stream;
    return 0;
}

void egg9_vorbis_close(stb_vorbis *stream) {
    stb_vorbis_close(stream);
}

// The stream's channels and its rate in frames per second.
void egg9_vorbis_info(stb_vorbis *stream, int *channels, unsigned int *rate) {
    stb_vorbis_info info = stb_vorbis_get_info(stream);
    *channels = info.channels;
    *rate = info.sample_rate;
}

// Up to `capacity` samples — whole frames of the stream's channels, interleaved — into `samples`: the
// frames decoded, 0 once the stream ends.
int egg9_vorbis_decode(stb_vorbis *stream, short *samples, int capacity) {
    return stb_vorbis_get_samples_short_interleaved(stream, stb_vorbis_get_info(stream).channels, samples, capacity);
}

// The frames the stream's last page counts, as its granule position says; 0 when no last page is found.
unsigned int egg9_vorbis_length(stb_vorbis *stream) {
    return stb_vorbis_stream_length_in_samples(stream);
}

// Whether decoding met a fault in the stream: 0 for none, 1 for a corrupt stream, 2 when out of memory.
// A stream cut short is no fault of stb's: it ends early, which `egg9_vorbis_length` tells.
int egg9_vorbis_fault(stb_vorbis *stream) {
    int error = stb_vorbis_get_error(stream);
    if (error == VORBIS__no_error) return 0;
    return error == VORBIS_outofmem ? 2 : 1;
}
