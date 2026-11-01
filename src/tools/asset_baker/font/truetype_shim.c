// stb_truetype behind a narrow C interface, for `TrueType.zig` to declare by hand — the pattern the
// ImGuizmo shim follows (src/imgui/gizmo/shim.cpp): no translate-c, and no struct layout of stb's
// crossing into Zig. `stbtt_fontinfo` stays on this side, allocated here.

#include <stdlib.h>

#define STB_TRUETYPE_IMPLEMENTATION
#define STBTT_STATIC
#include "stb_truetype.h"

typedef struct egg9_font {
    stbtt_fontinfo info;
} egg9_font;

// `data` must outlive the font: stb reads the file's tables in place. 0 with the font in `out`; 1 when
// `data` is no TrueType font; 2 when out of memory.
int egg9_font_open(const unsigned char *data, int size, egg9_font **out) {
    int offset = stbtt_GetFontOffsetForIndex(data, 0);
    if (offset < 0) return 1;
    egg9_font *font = malloc(sizeof(egg9_font));
    if (font == NULL) return 2;
    (void)size;
    if (!stbtt_InitFont(&font->info, data, offset)) {
        free(font);
        return 1;
    }
    *out = font;
    return 0;
}

void egg9_font_close(egg9_font *font) {
    free(font);
}

// The factor from font units to `pixels` per em.
float egg9_font_scale_for_em(const egg9_font *font, float pixels) {
    return stbtt_ScaleForMappingEmToPixels(&font->info, pixels);
}

// In font units: ascent above the baseline, descent below it (negative), and the gap between lines.
void egg9_font_vertical_metrics(const egg9_font *font, int *ascent, int *descent, int *line_gap) {
    stbtt_GetFontVMetrics(&font->info, ascent, descent, line_gap);
}

// 0 for a codepoint the face has no glyph for.
int egg9_font_glyph_index(const egg9_font *font, int codepoint) {
    return stbtt_FindGlyphIndex(&font->info, codepoint);
}

// In font units.
int egg9_font_advance(const egg9_font *font, int glyph) {
    int advance = 0;
    int left_bearing = 0;
    stbtt_GetGlyphHMetrics(&font->info, glyph, &advance, &left_bearing);
    return advance;
}

// In font units: the face's kerning table, or its GPOS pair adjustments.
int egg9_font_kerning(const egg9_font *font, int left_glyph, int right_glyph) {
    return stbtt_GetGlyphKernAdvance(&font->info, left_glyph, right_glyph);
}

// A glyph's distance field at `scale`, `padding` pixels beyond its outline each side, `onedge` on the
// outline and rising by `pixel_distance_scale` per pixel inward. NULL for a glyph with no outline (a
// space). `x_offset` and `y_offset` place the bitmap's top-left from the pen, y down. Free with
// `egg9_font_free_field`.
unsigned char *egg9_font_distance_field(
    const egg9_font *font,
    float scale,
    int glyph,
    int padding,
    unsigned char onedge,
    float pixel_distance_scale,
    int *width,
    int *height,
    int *x_offset,
    int *y_offset
) {
    return stbtt_GetGlyphSDF(&font->info, scale, glyph, padding, onedge, pixel_distance_scale, width, height, x_offset, y_offset);
}

void egg9_font_free_field(unsigned char *field) {
    stbtt_FreeSDF(field, NULL);
}
