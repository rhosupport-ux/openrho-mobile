// Temporary, walk branch only: the drawing engine has no Intel simulator build. Everything answers "not supported".
#include "rune_svg.h"
#include "rune_mermaid.h"
RuneSVGRenderResult rune_svg_render(const uint8_t *p, size_t n, uint32_t m, bool d, RuneSVGRasterDecodeFn a, RuneSVGRasterFreeFn b, void *c) { RuneSVGRenderResult r = {0}; return r; }
void rune_svg_free_result(RuneSVGRenderResult r) {}
uint8_t *rune_mermaid_render_json(const uint8_t *p, size_t n, bool d, float w, uint8_t s, uint64_t i, RuneMermaidMeasureFn f, void *c, size_t *out) { if (out) *out = 0; return 0; }
bool rune_mermaid_is_supported(const uint8_t *p, size_t n) { return false; }
void rune_mermaid_drop_stream(uint64_t i) {}
void rune_mermaid_free_string(uint8_t *p, size_t n) {}
