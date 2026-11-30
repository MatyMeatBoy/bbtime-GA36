// OpenGL ES 2.0 backend of bb::render::Renderer for handhelds with Mali-400 class GPUs (GA36-MB: Allwinner A33,
// Mali-400 MP2 under Mesa Lima, 640x480). Same interface and drawing order as renderer.cpp (desktop GL 3.3), built
// instead of it with -DBBTIME_GLES2=ON (engine/render/CMakeLists.txt). Differences forced by ES 2.0:
//   * no VAOs, sampler objects or glDrawElementsBaseVertex: attributes are re-pointed per mesh at
//     baseVertex * sizeof(Vertex) and indices are stored relative to their mesh (16-bit when the mesh fits);
//   * filtering / wrap are texture parameters, set on bind when they differ from the texture's current state;
//   * GLSL ES 1.00 with one program per feature combination (additive mode, PC texel gamma, fog, alpha test, UV
//     clamp) instead of uniform branches: Mali-400 fragment shaders are mediump and branch poorly;
//   * NPOT textures are resampled to a power of two when GL_OES_texture_npot is missing (ES 2.0 core NPOT cannot
//     REPEAT); no mipmaps (the originals have none: bugs.exe sets GL_LINEAR min/mag, 0x4220c4);
//   * no MSAA, no anisotropy: Original Fidelity is the intended mode on these devices.
#include "bb/render/renderer.h"
#include "bb/render/pc_order.h"

#include <SDL3/SDL.h>
#include <GLES2/gl2.h>
#include <GLES2/gl2ext.h>
#include <glm/gtc/type_ptr.hpp>

#include <algorithm>
#include <tuple>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <print>
#include <unordered_map>
#include <functional>

namespace bb::render {
namespace {

constexpr const char* kVs3D = R"(
attribute vec3 aPos;
attribute vec2 aUv;
attribute vec4 aCol;
attribute float aFogEnd;  // the mesh's own fog end (LiT Original: zone fog 0.75 e .. e), 0 = the global range
uniform mat4 uViewProj;
uniform mat4 uView;
uniform vec2 uLinearZ;  // near, far: LiT Original Fidelity depth = eye depth linear in screen space (bugs.exe glOrtho)
uniform vec2 uFog;      // global fog start, end
uniform float uMeshFog; // 1: aFogEnd > 0 picks the mesh's range
varying vec2 vUv;
varying vec4 vCol;
varying float vFog;     // (end - dist) / (end - start): affine in the eye depth, so interpolating it = per-pixel fog
void main() {
    vec4 p = vec4(aPos, 1.0);
    gl_Position = uViewProj * p;
    vUv = aUv;
    vCol = aCol;
    float dist = -(uView * p).z;
    vec2 f = uMeshFog > 0.5 && aFogEnd > 0.0 ? vec2(0.75 * aFogEnd, aFogEnd) : uFog;
    vFog = f.y > f.x ? (f.y - dist) / (f.y - f.x) : 1.0;
    if (uLinearZ.y > uLinearZ.x) gl_Position.z = (2.0 * (dist - uLinearZ.x) / (uLinearZ.y - uLinearZ.x) - 1.0) * gl_Position.w;
})";

// Feature macros (one program each): ADDITIVE 0..3 (see renderer.cpp uAdditive), SCALE (vertex colour scale != 1),
// FOG, ALPHATEST, UVCLAMP. Every per-texel step of renderer.cpp (PC texel gamma, the ABR 0/1/3 max-channel lift and its
// alpha, the ABR 2 luma) is a function of the texel alone, so it is baked into the texture on the CPU (bakeTexel):
// identical output, and the Mali-400 runs one texture fetch, one multiply and the fog.
constexpr const char* kFs3D = R"(
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#else
precision mediump float;
#endif
uniform sampler2D uTex;
uniform float uAlphaRef;
uniform vec3 uFogColor;
uniform float uColorScale;
uniform vec2 uHalfTexel;
varying vec2 vUv;
varying vec4 vCol;
varying float vFog;
void main() {
    vec2 uv = vUv;
#if UVCLAMP
    uv = clamp(uv, uHalfTexel, 1.0 - uHalfTexel);
#endif
    vec4 t = texture2D(uTex, uv);
#if ADDITIVE == 3
    // Baked: rgb = gamma(texel + 255 - max), alpha = max (0 where the texel is transparent); the vertex alpha names the
    // mode: 128 -> max/2, 64 -> max/4, else max - max/4 (bugs.exe 0x420d10).
    float mx = floor(t.a * 255.0 + 0.5), va = floor(vCol.a * 255.0 + 0.5);
    vec4 c = vec4(t.rgb * vCol.rgb, (va == 128.0 ? floor(mx / 2.0) : va == 64.0 ? floor(mx / 4.0) : mx - floor(mx / 4.0)) / 255.0);
#elif ADDITIVE == 2
    vec4 c = vec4(0.0, 0.0, 0.0, t.a * vCol.a);  // baked alpha = trunc luma of the raw texel
#else
    vec4 c = t * vCol;  // baked rgb = PC texel gamma
#endif
#if SCALE
    c.rgb = min(c.rgb * uColorScale, vec3(1.0));
#endif
#if ALPHATEST
    if (c.a < uAlphaRef) discard;
#endif
#if FOG
    float f = clamp(vFog, 0.0, 1.0);
#if ADDITIVE == 3
    c.a *= f;
#elif ADDITIVE != 0
    c.rgb *= f;
#else
    c.rgb = mix(uFogColor, c.rgb, f);
#endif
#endif
    gl_FragColor = c;
})";

constexpr const char* kVs2D = R"(
attribute vec2 aPos;
attribute vec2 aUv;
attribute vec4 aCol;
uniform vec2 uScreen;
varying vec2 vUv;
varying vec4 vCol;
void main() {
    gl_Position = vec4(aPos.x / uScreen.x * 2.0 - 1.0, 1.0 - aPos.y / uScreen.y * 2.0, 0.0, 1.0);
    vUv = aUv;
    vCol = aCol;
})";

constexpr const char* kFs2D = R"(
precision mediump float;
uniform sampler2D uTex;
varying vec2 vUv;
varying vec4 vCol;
void main() { gl_FragColor = texture2D(uTex, vUv) * vCol; })";

// Filter / wrap modes kept in the header's sampler slots (no sampler objects in ES 2.0).
enum Samp : uint32_t { kNearestRepeat = 1, kLinearRepeat, kNearestClamp, kLinearClamp };

GLuint compile(GLenum type, const std::string& src) {
    GLuint s = glCreateShader(type);
    const char* p = src.c_str();
    glShaderSource(s, 1, &p, nullptr);
    glCompileShader(s);
    GLint ok = 0;
    glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        char log[2048];
        glGetShaderInfoLog(s, sizeof log, nullptr, log);
        std::println(stderr, "gles2: shader compile failed: {}", log);
    }
    return s;
}

GLuint link(const std::string& vs, const std::string& fs) {
    GLuint p = glCreateProgram(), v = compile(GL_VERTEX_SHADER, vs), f = compile(GL_FRAGMENT_SHADER, fs);
    glAttachShader(p, v);
    glAttachShader(p, f);
    glBindAttribLocation(p, 0, "aPos");
    glBindAttribLocation(p, 1, "aUv");
    glBindAttribLocation(p, 2, "aCol");
    glBindAttribLocation(p, 3, "aFogEnd");
    glLinkProgram(p);
    glDeleteShader(v);
    glDeleteShader(f);
    GLint ok = 0;
    glGetProgramiv(p, GL_LINK_STATUS, &ok);
    if (!ok) {
        char log[2048];
        glGetProgramInfoLog(p, sizeof log, nullptr, log);
        std::println(stderr, "gles2: shader link failed: {}", log);
    }
    return p;
}

bool pow2(uint32_t v) { return v && !(v & (v - 1)); }
uint32_t nextPow2(uint32_t v) {
    uint32_t p = 1;
    while (p < v) p <<= 1;
    return p;
}

// Backend state the shared header has no slots for (one renderer per process).
struct Prog3D {
    GLuint prog = 0;
    GLint viewProj = -1, view = -1, linearZ = -1, alphaRef = -1, fog = -1, fogColor = -1, colorScale = -1,
          halfTexel = -1, tex = -1, meshFog = -1;
};
struct ProgCache { int mvp = 0; float fogX = NAN, fogY = NAN, alphaRef = NAN, htX = NAN, htY = NAN; };
struct State {
    bool npot = false, uint32Idx = false;
    std::unordered_map<uint32_t, Prog3D> progs;              // feature key -> program
    std::unordered_map<GLuint, uint32_t> texMode;            // texture -> current Samp
    std::unordered_map<GLuint, std::pair<uint32_t, uint32_t>> texSize;
    GLuint sceneIbo32 = 0, actorIbo32 = 0;                   // unused (32-bit indices everywhere)
    std::vector<uint32_t> sceneIdx, stream;                  // scene indices (CPU copy), merged batch indices
    GLuint streamIbo = 0;
    std::vector<std::pair<uint32_t, uint32_t>> ranges;       // pending batch: (first index, count)
    std::unordered_map<GLuint, ProgCache> progCache;         // per-frame uniform cache per program
    std::vector<const void*> translucent;
    std::vector<PcTri> tris;
    bool profOn = [] { const char* e = std::getenv("BBTIME_PROFILE"); return e && *e == '1'; }();
    uint64_t profScene = 0, profActors = 0, items = 0, profFrames = 0, profFlush = 0, profSort = 0, profZones = 0;
    uint64_t brk[10] = {};  // batch breaks: texture, program, fog, alpha ref, cull, blend, vertex span, back, buffer; [9] in the sorted pass
    uint64_t spanSum = 0;  // vertices in [min,max] of the draws (Lima shades that whole range)
    GLint u2dTex = -1;
    struct Cpu { uint32_t w = 0, h = 0; std::vector<uint8_t> rgba; };
    std::unordered_map<GLuint, Cpu> cpu;                     // scene texture -> its texels (bleedTransparent applied)
    std::unordered_map<uint64_t, GLuint> bakes;              // (texture << 2 | kind) -> baked copy
    float bakeGamma = 1.0f;
    // Texture atlas (scene textures up to 256 texels a side, 1024² pages with a 1-texel wrapped border): meshes whose
    // UVs stay in [0, 1] draw from the page with remapped UVs, so the texture switches that split batches go away.
    struct AtlasRect { GLuint page; uint16_t x, y, w, h; };
    std::unordered_map<GLuint, AtlasRect> atlas;
    std::vector<GLuint> pages;
    // Per-vertex fog end (attribute 3), one float per vertex of the scene / actor buffers: the fog range no longer
    // splits batches (the depth-sorted translucent layer mixes meshes of different zone fog every few triangles).
    GLuint sceneFog = 0, actorFog = 0;
    std::vector<float> fogTmp;
    // The depth-sorted translucent layer is copied each frame into one vertex stream (buffer 3, glDrawArrays): scene
    // and actor triangles alternate there, and with separate buffers every switch was a new draw.
    std::vector<Vertex> sceneVerts, sortVerts;  // scene vertices (CPU copy), this frame's sorted triangles
    std::vector<float> sortFog;
    GLuint sortVbo = 0, sortFogVbo = 0;
    size_t sortCap = 0;
    bool sortStream = std::getenv("BBTIME_NOSORTSTREAM") == nullptr;
    // Back faces of one-sided translucent triangles are dropped on the CPU (the sort already visits every triangle),
    // so those draws run without GL culling and merge with two-sided ones. BBTIME_GPUCULL=1: GL culling as before.
    bool cpuCull = std::getenv("BBTIME_GPUCULL") == nullptr;
};
State g;

void uploadFog(GLuint& buf, const std::vector<float>& f, GLenum usage) {
    if (!buf) glGenBuffers(1, &buf);
    glBindBuffer(GL_ARRAY_BUFFER, buf);
    glBufferData(GL_ARRAY_BUFFER, GLsizeiptr(std::max<size_t>(f.size(), 1) * sizeof(float)), f.empty() ? nullptr : f.data(), usage);
    glBindBuffer(GL_ARRAY_BUFFER, 0);
}

void setMode(GLuint tex, uint32_t mode) {
    auto it = g.texMode.find(tex);
    if (it != g.texMode.end() && it->second == mode) return;
    const bool lin = mode == kLinearRepeat || mode == kLinearClamp;
    const bool rep = mode == kNearestRepeat || mode == kLinearRepeat;
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, lin ? GL_LINEAR : GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, lin ? GL_LINEAR : GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, rep ? GL_REPEAT : GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, rep ? GL_REPEAT : GL_CLAMP_TO_EDGE);
    g.texMode[tex] = mode;
}

GLuint makeTexture(uint32_t w, uint32_t h, const void* rgba, bool repeat) {
    std::vector<uint8_t> scaled;
    // ES 2.0 core: NPOT textures only with CLAMP_TO_EDGE. Scene textures tile, so resample (nearest) to a power of two.
    if (repeat && !g.npot && (!pow2(w) || !pow2(h))) {
        const uint32_t pw = nextPow2(w), ph = nextPow2(h);
        scaled.resize(size_t(pw) * ph * 4);
        const auto* src = static_cast<const uint8_t*>(rgba);
        for (uint32_t y = 0; y < ph; ++y)
            for (uint32_t x = 0; x < pw; ++x)
                std::memcpy(&scaled[(size_t(y) * pw + x) * 4], &src[(size_t(y * h / ph) * w + x * w / pw) * 4], 4);
        w = pw, h = ph, rgba = scaled.data();
    }
    GLuint t;
    glGenTextures(1, &t);
    glBindTexture(GL_TEXTURE_2D, t);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, GLsizei(w), GLsizei(h), 0, GL_RGBA, GL_UNSIGNED_BYTE, rgba);
    setMode(t, repeat ? kLinearRepeat : kNearestClamp);
    g.texSize[t] = {w, h};
    return t;
}

void deleteTexture(GLuint t) {
    if (!t) return;
    glDeleteTextures(1, &t);
    g.texMode.erase(t);
    g.texSize.erase(t);
}

const Prog3D& program(uint32_t key) {
    auto it = g.progs.find(key);
    if (it != g.progs.end()) return it->second;
    const std::string defs = std::format("#define ADDITIVE {}\n#define SCALE {}\n#define FOG {}\n#define ALPHATEST {}\n#define UVCLAMP {}\n",
                                         key & 3, (key >> 2) & 1, (key >> 3) & 1, (key >> 4) & 1, (key >> 5) & 1);
    Prog3D p;
    if (g.profOn) std::println(stderr, "gles2 program: key {}", key);
    p.prog = link(kVs3D, defs + kFs3D);
    p.viewProj = glGetUniformLocation(p.prog, "uViewProj");
    p.view = glGetUniformLocation(p.prog, "uView");
    p.linearZ = glGetUniformLocation(p.prog, "uLinearZ");
    p.alphaRef = glGetUniformLocation(p.prog, "uAlphaRef");
    p.fog = glGetUniformLocation(p.prog, "uFog");
    p.meshFog = glGetUniformLocation(p.prog, "uMeshFog");
    p.fogColor = glGetUniformLocation(p.prog, "uFogColor");
    p.colorScale = glGetUniformLocation(p.prog, "uColorScale");
    p.halfTexel = glGetUniformLocation(p.prog, "uHalfTexel");
    p.tex = glGetUniformLocation(p.prog, "uTex");
    glUseProgram(p.prog);
    glUniform1i(p.tex, 0);
    return g.progs.emplace(key, p).first->second;
}

void pointVertex(size_t base) {
    const auto off = [&](size_t o) { return reinterpret_cast<void*>(base * sizeof(Vertex) + o); };
    glVertexAttribPointer(0, 3, GL_FLOAT, GL_FALSE, sizeof(Vertex), off(offsetof(Vertex, pos)));
    glVertexAttribPointer(1, 2, GL_FLOAT, GL_FALSE, sizeof(Vertex), off(offsetof(Vertex, uv)));
    glVertexAttribPointer(2, 4, GL_UNSIGNED_BYTE, GL_TRUE, sizeof(Vertex), off(offsetof(Vertex, rgba)));
}

} // namespace

// 16x6 atlas of ASCII 32..127 from SDL's built-in 8x8 debug font (same as renderer.cpp).
Texture fontAtlas() {
    constexpr int G = SDL_DEBUG_TEXT_FONT_CHARACTER_SIZE;
    static_assert(G == Renderer::kGlyph);
    Texture t;
    t.name = "font8x8";
    SDL_Surface* s = SDL_CreateSurface(16 * G, 6 * G, SDL_PIXELFORMAT_RGBA32);
    SDL_Renderer* r = s ? SDL_CreateSoftwareRenderer(s) : nullptr;
    if (!r) {
        std::println(stderr, "font atlas: {}", SDL_GetError());
        SDL_DestroySurface(s);
        return t;
    }
    SDL_SetRenderDrawColor(r, 0, 0, 0, 0);
    SDL_RenderClear(r);
    SDL_SetRenderDrawColor(r, 255, 255, 255, 255);
    for (int c = 32; c < 128; ++c) {
        const char str[2] = {char(c), 0};
        SDL_RenderDebugText(r, float((c - 32) % 16 * G), float((c - 32) / 16 * G), str);
    }
    SDL_RenderPresent(r);
    SDL_DestroyRenderer(r);
    t.width = uint32_t(s->w), t.height = uint32_t(s->h), t.hasAlpha = true;
    t.rgba.resize(size_t(t.width) * t.height * 4);
    for (uint32_t y = 0; y < t.height; ++y)
        std::copy_n(static_cast<const uint8_t*>(s->pixels) + size_t(y) * size_t(s->pitch), size_t(t.width) * 4,
                    t.rgba.data() + size_t(y) * t.width * 4);
    SDL_DestroySurface(s);
    return t;
}

std::vector<uint8_t> bleedTransparent(const Texture& t) {
    std::vector<uint8_t> px = t.rgba;
    const int w = int(t.width), h = int(t.height);
    std::vector<uint8_t> filled(size_t(w) * h);
    for (size_t i = 0; i < filled.size(); ++i) filled[i] = px[i * 4 + 3] != 0;
    for (;;) {
        std::vector<uint8_t> next = filled;
        bool changed = false;
        for (int y = 0; y < h; ++y)
            for (int x = 0; x < w; ++x) {
                const size_t i = size_t(y) * w + x;
                if (filled[i]) continue;
                int sum[3] = {}, n = 0;
                for (auto [dx, dy] : {std::pair{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) {
                    const int nx = (x + dx + w) % w, ny = (y + dy + h) % h;
                    const size_t j = size_t(ny) * w + nx;
                    if (!filled[j]) continue;
                    for (int c = 0; c < 3; ++c) sum[c] += px[j * 4 + c];
                    ++n;
                }
                if (!n) continue;
                for (int c = 0; c < 3; ++c) px[i * 4 + c] = uint8_t(sum[c] / n);
                next[i] = 1;
                changed = true;
            }
        filled.swap(next);
        if (!changed) break;
    }
    return px;
}

Renderer::~Renderer() {
    if (glContext_) {
        freeScene();
        deleteTexture(white_);
        deleteTexture(font_);
        glDeleteBuffers(1, &vbo2D_);
        for (auto& [k, p] : g.progs) glDeleteProgram(p.prog);
        g.progs.clear();
        glDeleteProgram(prog2D_);
        SDL_GL_DestroyContext(SDL_GLContext(glContext_));
    }
    if (window_) SDL_DestroyWindow(window_);
}

std::string Renderer::init(const WindowConfig& cfg) {
    SDL_WindowFlags flags = SDL_WINDOW_OPENGL;
    if (cfg.fullscreen) flags |= SDL_WINDOW_FULLSCREEN;
    if (cfg.hidden) flags |= SDL_WINDOW_HIDDEN;
    // MSAA (settings.ini msaa; R36S Mali-G31: 4x on a tiler is close to free), else without; 24-bit depth, else 16.
    int samples = 0;
    for (int attempt = 0; attempt < 4 && !glContext_; ++attempt) {
        const int depth = attempt % 2 ? 16 : 24;
        samples = attempt < 2 ? std::max(cfg.msaaSamples, 0) : 0;
        SDL_GL_ResetAttributes();
        SDL_GL_SetAttribute(SDL_GL_MULTISAMPLEBUFFERS, samples > 0 ? 1 : 0);
        SDL_GL_SetAttribute(SDL_GL_MULTISAMPLESAMPLES, samples);
        SDL_GL_SetAttribute(SDL_GL_CONTEXT_PROFILE_MASK, SDL_GL_CONTEXT_PROFILE_ES);
        SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 2);
        SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 0);
        SDL_GL_SetAttribute(SDL_GL_DOUBLEBUFFER, 1);
        SDL_GL_SetAttribute(SDL_GL_DEPTH_SIZE, depth);
        SDL_GL_SetAttribute(SDL_GL_RED_SIZE, 8);
        SDL_GL_SetAttribute(SDL_GL_GREEN_SIZE, 8);
        SDL_GL_SetAttribute(SDL_GL_BLUE_SIZE, 8);
        window_ = SDL_CreateWindow(cfg.title, cfg.width, cfg.height, flags);
        if (!window_) continue;
        glContext_ = SDL_GL_CreateContext(window_);
        if (glContext_) break;
        SDL_DestroyWindow(window_);
        window_ = nullptr;
    }
    if (!glContext_) return std::string("cannot create OpenGL ES 2.0 context: ") + SDL_GetError();
    SDL_GL_MakeCurrent(window_, SDL_GLContext(glContext_));
    msaaSamples_ = samples;

    vendor_ = reinterpret_cast<const char*>(glGetString(GL_VENDOR));
    rendererName_ = reinterpret_cast<const char*>(glGetString(GL_RENDERER));
    version_ = reinterpret_cast<const char*>(glGetString(GL_VERSION));
    const std::string ext = reinterpret_cast<const char*>(glGetString(GL_EXTENSIONS));
    g.npot = ext.find("GL_OES_texture_npot") != std::string::npos || ext.find("GL_ARB_texture_non_power_of_two") != std::string::npos;
    g.uint32Idx = ext.find("GL_OES_element_index_uint") != std::string::npos;
    GLint depthBits = 0;
    SDL_GL_GetAttribute(SDL_GL_DEPTH_SIZE, &depthBits);
    std::println(stderr, "gles2: {} | {} | {} | depth {} | npot {} | uint32 indices {}", vendor_, rendererName_, version_,
                 depthBits, g.npot, g.uint32Idx);

    prog2D_ = link(kVs2D, kFs2D);
    uScreen_ = glGetUniformLocation(prog2D_, "uScreen");
    g.u2dTex = glGetUniformLocation(prog2D_, "uTex");
    glUseProgram(prog2D_);
    glUniform1i(g.u2dTex, 0);
    // The common Original Fidelity programs up front: no shader compile hitch on the first level.
    for (uint32_t add = 0; add < 4; ++add)  // every additive mode x fog x alpha test (16 programs)
        for (uint32_t k : {0u, 8u, 16u, 24u}) program(add | k);

    sampNearest_ = kNearestRepeat;
    sampLinear_ = kLinearRepeat;
    sampTrilinear_ = kLinearRepeat;  // no mipmaps on ES 2.0 NPOT; Enhanced falls back to bilinear
    sampUiNearest_ = kNearestClamp;
    sampUiLinear_ = kLinearClamp;

    const uint8_t whitePx[4] = {255, 255, 255, 255};
    white_ = makeTexture(1, 1, whitePx, true);
    {
        const Texture f = fontAtlas();
        font_ = f.rgba.empty() ? 0 : makeTexture(f.width, f.height, f.rgba.data(), false);
    }
    glGenBuffers(1, &vbo2D_);
    glEnableVertexAttribArray(0);
    glEnableVertexAttribArray(1);
    glEnableVertexAttribArray(2);
    return {};
}

void Renderer::setVsync(bool on) { SDL_GL_SetSwapInterval(on ? 1 : 0); }

void Renderer::setFullscreen(bool on) { SDL_SetWindowFullscreen(window_, on); }

void dropBakes() {
    for (auto& [k, t] : g.bakes) deleteTexture(t);
    g.bakes.clear();
}

// The texture a draw samples: scene textures carry the per-texel work of renderer.cpp's fragment shader, baked once.
// additive (shader mode) 0/1: PC texel gamma floor(256 (c/256)^g); 3 (LiT ABR 0/1/3): rgb = gamma(c + 255 - max),
// alpha = max where the texel is opaque; 2 (ABR 2): alpha = trunc luma of the raw texel. Non-scene textures (white,
// 2-D images) are their own bake: white stays white in every mode.
GLuint baked(GLuint raw, uint32_t additive, float gamma) {
    const uint32_t kind = additive == 1 ? 0 : additive;
    if (kind == 0 && gamma == 1.0f) return raw;
    const auto src = g.cpu.find(raw);
    if (src == g.cpu.end()) return raw;
    if (gamma != g.bakeGamma) {
        dropBakes();
        g.bakeGamma = gamma;
    }
    const uint64_t key = uint64_t(raw) << 2 | kind;
    if (auto it = g.bakes.find(key); it != g.bakes.end()) return it->second;
    uint8_t lut[256];
    for (int c = 0; c < 256; ++c)
        lut[c] = uint8_t(std::min(255.0, std::floor(256.0 * std::pow(double(c) / 256.0, double(gamma)) + 1e-3)));
    std::vector<uint8_t> px = src->second.rgba;
    for (size_t i = 0; i + 3 < px.size(); i += 4) {
        uint8_t* t = &px[i];
        if (kind == 0) {
            t[0] = lut[t[0]], t[1] = lut[t[1]], t[2] = lut[t[2]];
        } else if (kind == 3) {
            const int m = std::max({t[0], t[1], t[2]});
            for (int c = 0; c < 3; ++c) t[c] = lut[std::min(255, t[c] + 255 - m)];
            t[3] = uint8_t((t[3] * m + 127) / 255);
        } else {  // 2
            t[3] = uint8_t(std::floor(0.299 * t[0] + 0.587 * t[1] + 0.114 * t[2] + 1e-3));
            t[0] = t[1] = t[2] = 0;
        }
    }
    const GLuint t = makeTexture(src->second.w, src->second.h, px.data(), true);
    g.bakes.emplace(key, t);
    if (g.profOn) std::println(stderr, "gles2 bake: texture {} {}x{} kind {}", raw, src->second.w, src->second.h, kind);
    return t;
}

void Renderer::freeScene() {
    dropBakes();
    for (GLuint t : g.pages) g.cpu.erase(t), deleteTexture(t);
    g.pages.clear();
    g.atlas.clear();
    for (GLuint t : sceneTextures_) g.cpu.erase(t);
    for (GLuint t : sceneTextures_) deleteTexture(t);
    sceneTextures_.clear();
    meshes_.clear();
    actorMeshes_.clear();
    texAnims_.clear();
    g.sceneVerts.clear();
    g.sceneVerts.shrink_to_fit();
    const GLuint bufs[] = {sceneVbo_, sceneIbo_, actorVbo_, actorIbo_, g.sceneIbo32, g.actorIbo32, g.sceneFog, g.actorFog};
    glDeleteBuffers(8, bufs);
    sceneVbo_ = sceneIbo_ = actorVbo_ = actorIbo_ = g.sceneIbo32 = g.actorIbo32 = g.sceneFog = g.actorFog = 0;
}

void Renderer::uploadScene(const Scene& scene) {
    freeScene();
    colorScale_ = scene.colorScale;
    texGamma_ = scene.pcTexGamma;
    linearOriginal_ = scene.game == GameId::LostInTime;
    for (const Texture& t : scene.textures) {
        const bool valid = t.width && t.height && t.rgba.size() == size_t(t.width) * t.height * 4;
        if (!valid) {
            sceneTextures_.push_back(0);
            continue;
        }
        State::Cpu c{t.width, t.height, t.hasAlpha ? bleedTransparent(t) : t.rgba};
        const GLuint gl = makeTexture(t.width, t.height, c.rgba.data(), true);
        sceneTextures_.push_back(gl);
        g.cpu.emplace(gl, std::move(c));
        if (scene.pcTexGamma != 1.0f) baked(gl, 0, scene.pcTexGamma);  // Original Fidelity's set, at load (no hitch)
    }
    static const bool noAtlas = std::getenv("BBTIME_NOATLAS") != nullptr;  // A/B check of the atlas
    if (!noAtlas) {
        constexpr uint32_t P = 1024, kMax = 256;
        std::vector<GLuint> cand;
        for (GLuint t : sceneTextures_)
            if (t && !g.atlas.contains(t)) {
                const State::Cpu& c = g.cpu.at(t);
                if (c.w <= kMax && c.h <= kMax && std::ranges::find(cand, t) == cand.end()) cand.push_back(t);
            }
        std::ranges::stable_sort(cand, std::greater<>{}, [](GLuint t) { return g.cpu.at(t).h; });
        std::vector<std::vector<uint8_t>> data;
        uint32_t x = P, y = 0, shelf = 0;
        for (GLuint t : cand) {
            const State::Cpu& c = g.cpu.at(t);
            const uint32_t tw = c.w + 2, th = c.h + 2;
            if (x + tw > P) x = 0, y += shelf, shelf = 0;
            if (data.empty() || y + th > P) data.emplace_back(size_t(P) * P * 4, uint8_t(0)), x = 0, y = 0, shelf = 0;
            std::vector<uint8_t>& d = data.back();
            for (uint32_t py = 0; py < th; ++py) {
                const uint32_t sy = (py + c.h - 1) % c.h;  // border rows / columns = the opposite edge (GL_REPEAT)
                for (uint32_t px = 0; px < tw; ++px) {
                    const uint32_t sx = (px + c.w - 1) % c.w;
                    std::memcpy(&d[(size_t(y + py) * P + x + px) * 4], &c.rgba[(size_t(sy) * c.w + sx) * 4], 4);
                }
            }
            g.atlas[t] = {GLuint(data.size() - 1), uint16_t(x), uint16_t(y), uint16_t(c.w), uint16_t(c.h)};
            x += tw, shelf = std::max(shelf, th);
        }
        for (std::vector<uint8_t>& d : data) {
            const GLuint page = makeTexture(P, P, d.data(), true);
            g.pages.push_back(page);
            g.cpu.emplace(page, State::Cpu{P, P, std::move(d)});
            if (scene.pcTexGamma != 1.0f) baked(page, 0, scene.pcTexGamma);
        }
        for (auto& [t, r] : g.atlas) r.page = g.pages[r.page];
        std::println(stderr, "gles2: atlas {} textures in {} pages", g.atlas.size(), g.pages.size());
    }
    auto glTex = [&](int32_t i) { return i >= 0 && size_t(i) < sceneTextures_.size() && sceneTextures_[size_t(i)] ? sceneTextures_[size_t(i)] : white_; };
    for (const TextureAnim& a : scene.textureAnims) {
        GpuTexAnim& ga = texAnims_.emplace_back(GpuTexAnim{{}, a.startFrame, std::max(a.holdTicks, 1u)});
        for (int32_t f : a.frames) ga.frames.push_back(glTex(f));
    }
    {
        size_t bytes = 0, npot = 0;
        for (const Texture& t : scene.textures) bytes += t.rgba.size(), npot += !pow2(t.width) || !pow2(t.height);
        std::println(stderr, "gles2: scene {} textures {:.1f} MiB ({} NPOT), gamma {:.3f}, colorScale {:.3f}", scene.textures.size(),
                     double(bytes) / 1048576.0, npot, scene.pcTexGamma, scene.colorScale);
    }
    std::vector<Vertex> verts;
    std::vector<uint32_t> idx;
    appendMeshes(scene.meshes, 1, verts, idx, meshes_);
    zones_ = scene.zones;
    upload(1, sceneVbo_, sceneIbo_, verts, idx, GL_STATIC_DRAW);
    g.sceneVerts = verts;
    // Bake now, while the level loads, what Original Fidelity will sample: a first-use bake of the 1024² atlas page in
    // the PC semi-transparent mode (kind 3) cost ~80 ms in the middle of play on the GA36 (the first translucent face).
    {
        const uint64_t t0 = SDL_GetTicksNS();
        const float gm = texGamma_;
        for (GLuint pg : g.pages) baked(pg, 0, gm), baked(pg, 2, gm), baked(pg, 3, gm);
        for (GLuint t : sceneTextures_) if (t) baked(t, 0, gm);
        for (const GpuMesh& m : meshes_) {
            const uint32_t kind = linearOriginal_ && (m.blend == Blend::Alpha || m.blend == Blend::Additive) ? 3
                                : m.blend == Blend::Subtract ? 2 : 0;
            if (!kind) continue;
            if (m.texture != white_) baked(m.texture, kind, gm);
            if (m.textureAnim >= 0 && size_t(m.textureAnim) < texAnims_.size())
                for (GLuint f : texAnims_[size_t(m.textureAnim)].frames) baked(f, kind, gm);
        }
        if (g.profOn) std::println(stderr, "gles2: prebake {} textures in {:.1f} ms", g.bakes.size(), double(SDL_GetTicksNS() - t0) / 1e6);
    }
    g.fogTmp.assign(verts.size(), 0.0f);
    for (const GpuMesh& m : meshes_) std::fill_n(g.fogTmp.begin() + m.baseVertex, m.vertexCount, m.fogEnd);
    uploadFog(g.sceneFog, g.fogTmp, GL_STATIC_DRAW);
}

// Indices are absolute (mesh index + its first vertex) and 32-bit (OES_element_index_uint: Lima and Panfrost both
// have it), so the attributes are pointed once per buffer and a run of draws with the same GL state is merged into one
// glDrawElements over a streamed index list (A7 + Mesa: the cost of a frame was the per-draw driver work, not the GPU).
// GpuMesh::vao: 1 = scene buffers, 2 = actor buffers.
void Renderer::appendMeshes(std::span<const Mesh> in, uint32_t vao, std::vector<Vertex>& verts, std::vector<uint32_t>& idx,
                            std::vector<GpuMesh>& out) const {
    // Opaque / alpha-tested meshes grouped by GL state (depth-tested: their order does not change the picture), so
    // the ones sharing a texture are contiguous in the buffers and go out as one draw; translucent meshes keep their
    // order (PC order / sorting) after them.
    static thread_local std::vector<uint32_t> order;
    static thread_local std::vector<const State::AtlasRect*> rect;  // per mesh: drawn from the atlas page
    static thread_local std::vector<GLuint> texKey;
    rect.assign(in.size(), nullptr);
    texKey.assign(in.size(), 0);
    for (size_t i = 0; i < in.size(); ++i) {
        const Mesh& m = in[i];
        const bool texOk = m.texture >= 0 && size_t(m.texture) < sceneTextures_.size() && sceneTextures_[size_t(m.texture)];
        texKey[i] = texOk ? sceneTextures_[size_t(m.texture)] : white_;
        if (!texOk || m.textureAnim >= 0 || g.atlas.empty()) continue;
        const auto it = g.atlas.find(texKey[i]);
        if (it == g.atlas.end()) continue;
        if (std::all_of(m.vertices.begin(), m.vertices.end(), [](const Vertex& v) {
                return v.uv[0] >= -1e-4f && v.uv[0] <= 1.0001f && v.uv[1] >= -1e-4f && v.uv[1] <= 1.0001f;
            }))
            rect[i] = &it->second, texKey[i] = it->second.page;
    }
    order.resize(in.size());
    for (uint32_t i = 0; i < order.size(); ++i) order[i] = i;
    static const bool noSort = std::getenv("BBTIME_NOSORT") != nullptr;  // A/B check of the grouping
    auto cls = [&](const Mesh& m) { return m.blend == Blend::Opaque ? 0 : m.blend == Blend::AlphaTest ? 1 : 2; };
    std::stable_sort(order.begin(), order.end(), [&](uint32_t x, uint32_t y) {
        const Mesh &a = in[x], &b = in[y];
        const int ca = cls(a), cb = cls(b);
        if (ca != cb) return ca < cb;
        if (ca == 2 || noSort) return false;
        return std::tie(a.background, texKey[x], a.textureAnim, a.twoSided, a.fogEnd, a.farClip, a.zone) <
               std::tie(b.background, texKey[y], b.textureAnim, b.twoSided, b.fogEnd, b.farClip, b.zone);
    });
    for (const uint32_t oi : order) {
        const Mesh& m = in[oi];
        if (m.vertices.empty() || m.indices.empty()) continue;
        // GpuMesh::center is not read by this renderer (no per-vertex bounds pass), and unitUv only for translucent
        // meshes (drawScene's uvClamp): scanned for those alone, stopping at the first UV outside [0, 1].
        const State::AtlasRect* r = rect[oi];
        const bool unitUv = !r && m.blend != Blend::Opaque && m.blend != Blend::AlphaTest &&
                            std::all_of(m.vertices.begin(), m.vertices.end(), [](const Vertex& v) {
                                return v.uv[0] >= -1e-4f && v.uv[0] <= 1.0001f && v.uv[1] >= -1e-4f && v.uv[1] <= 1.0001f;
                            });
        const bool texOk = m.texture >= 0 && size_t(m.texture) < sceneTextures_.size() && sceneTextures_[size_t(m.texture)];
        const bool animOk = m.textureAnim >= 0 && size_t(m.textureAnim) < texAnims_.size() && !texAnims_[size_t(m.textureAnim)].frames.empty();
        const uint32_t base = uint32_t(verts.size());
        out.push_back({r ? r->page : texOk ? sceneTextures_[size_t(m.texture)] : white_, m.blend, m.twoSided, int32_t(base),
                       uint32_t(idx.size()), uint32_t(m.indices.size()), glm::vec3(0.0f), vao,
                       animOk ? m.textureAnim : -1, m.zone, m.late, m.background, m.farClip, m.fogEnd, triCentroids(m), unitUv, uint32_t(m.vertices.size()), {}});
        if (!m.twoSided && !out.back().tris.empty()) {  // plane (n, n.a) per triangle, n = (b - a) x (c - a)
            std::vector<glm::vec4>& pl = out.back().planes;
            pl.reserve(m.indices.size() / 3);
            auto P = [&](uint32_t i) { return glm::vec3(m.vertices[i].pos[0], m.vertices[i].pos[1], m.vertices[i].pos[2]); };
            for (size_t k = 0; k + 2 < m.indices.size(); k += 3) {
                const glm::vec3 a = P(m.indices[k]), n = glm::cross(P(m.indices[k + 1]) - a, P(m.indices[k + 2]) - a);
                pl.emplace_back(n, glm::dot(n, a));
            }
        }
        verts.insert(verts.end(), m.vertices.begin(), m.vertices.end());
        if (r) {  // texel (x+1, y+1) of the page is the texture's (0, 0): same texel centres, full-precision varyings
            constexpr float inv = 1.0f / 1024.0f;
            for (size_t k = base; k < verts.size(); ++k) {
                verts[k].uv[0] = (float(r->x + 1) + verts[k].uv[0] * float(r->w)) * inv;
                verts[k].uv[1] = (float(r->y + 1) + verts[k].uv[1] * float(r->h)) * inv;
            }
        }
        const size_t at = idx.size();
        idx.resize(at + m.indices.size());
        for (size_t i = 0; i < m.indices.size(); ++i) idx[at + i] = m.indices[i] + base;
    }
}

void Renderer::upload(uint32_t vao, uint32_t& vbo, uint32_t& ibo, const std::vector<Vertex>& verts,
                      const std::vector<uint32_t>& idx, uint32_t usage) {
    if (!vbo) {
        glGenBuffers(1, &vbo);
        glGenBuffers(1, &ibo);
    }
    glBindBuffer(GL_ARRAY_BUFFER, vbo);
    glBufferData(GL_ARRAY_BUFFER, GLsizeiptr(verts.size() * sizeof(Vertex)), verts.data(), usage);
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, ibo);
    glBufferData(GL_ELEMENT_ARRAY_BUFFER, GLsizeiptr(idx.size() * sizeof(uint32_t)), idx.data(), usage);
    if (vao == 1) g.sceneIdx = idx;  // CPU copy for merged draws (actors keep theirs in actorIdx_)
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, 0);
    glBindBuffer(GL_ARRAY_BUFFER, 0);
}

void Renderer::setActorMeshes(std::span<const Mesh> meshes) {
    const uint64_t t0 = SDL_GetTicksNS();
    actorMeshes_.clear();
    actorVerts_.clear();
    actorIdx_.clear();
    appendMeshes(meshes, 2, actorVerts_, actorIdx_, actorMeshes_);
    upload(2, actorVbo_, actorIbo_, actorVerts_, actorIdx_, GL_STREAM_DRAW);
    g.fogTmp.assign(actorVerts_.size(), 0.0f);
    for (const GpuMesh& m : actorMeshes_) std::fill_n(g.fogTmp.begin() + m.baseVertex, m.vertexCount, m.fogEnd);
    uploadFog(g.actorFog, g.fogTmp, GL_STREAM_DRAW);
    g.profActors += SDL_GetTicksNS() - t0;
}

uint32_t Renderer::createImage(const Texture& t) {
    if (!t.width || !t.height || t.rgba.size() != size_t(t.width) * t.height * 4) return 0;
    return makeTexture(t.width, t.height, t.rgba.data(), false);
}

void Renderer::destroyImage(uint32_t image) { deleteTexture(image); }

void Renderer::beginFrame(const Settings&) {
    SDL_GetWindowSizeInPixels(window_, &w_, &h_);
    drawCalls_ = 0;
    glViewport(0, 0, w_, h_);
    glDisable(GL_SCISSOR_TEST);
    glDepthMask(GL_TRUE);
    glClearColor(0.0f, 0.0f, 0.0f, 1.0f);
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);
}

void Renderer::drawScene(const Camera& cam, const Settings& s) {
    if ((meshes_.empty() && actorMeshes_.empty()) || w_ <= 0 || h_ <= 0) return;
    const uint64_t prof0 = SDL_GetTicksNS();
    flush2D();
    const bool original = s.fidelity == Fidelity::Original;
    const Viewport vp = (original && s.pillarbox) || s.frame43 ? fitAspect(w_, h_, 4.0f / 3.0f) : Viewport{0, 0, w_, h_};
    glViewport(vp.x, vp.y, vp.w, vp.h);
    glEnable(GL_SCISSOR_TEST);
    glScissor(vp.x, vp.y, vp.w, vp.h);
    glClearColor(s.fogColor[0], s.fogColor[1], s.fogColor[2], 1.0f);
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);

    const glm::mat4 view = cam.view();
    const glm::vec3 eye = glm::vec3(glm::inverse(view)[3]);
    glEnableVertexAttribArray(3);
    const glm::mat4 vp3 = projection(s.vfovRad(), float(vp.w) / float(vp.h), s.zNear, s.zFar) * view;
    const uint64_t profZ = SDL_GetTicksNS();
    const bool zoned = walkZones(zones_, vp3, zoneView_, zoneTable_, zoneDrawn_);
    g.profZones += SDL_GetTicksNS() - profZ;
    auto shown = [&](const GpuMesh& m) { return (!zoned || m.zone < 0 || zoneDrawn_[size_t(m.zone)]); };
    const bool pcLit = original && linearOriginal_;
    const bool meshFog = original;
    const glm::mat4 vpBack = projection(s.vfovRad(), float(vp.w) / float(vp.h), s.zNear, std::max(s.zFar, 64000.0f)) * view;
    const float colorScale = s.colorScale(colorScale_), texGamma = s.texGamma(texGamma_);
    const uint32_t samp = original ? (linearOriginal_ ? sampLinear_ : sampNearest_) : sampTrilinear_;
    glActiveTexture(GL_TEXTURE0);
    glEnable(GL_DEPTH_TEST);
    glDepthFunc(GL_LEQUAL);
    glFrontFace(GL_CCW);
    glCullFace(GL_BACK);

    // GL state of one batch; consecutive draws with equal state are merged (their index ranges concatenated, order kept).
    struct Batch {
        uint32_t key = ~0u, buffer = 0, blend = 0;  // blend: 0 alpha, 1 add, 2 reverse-subtract (the pass enables it)
        GLuint tex = 0;
        bool cull = false, back = false;
        float fogX = 0, fogY = 0, alphaRef = -1, htX = 0, htY = 0;
        bool operator==(const Batch&) const = default;
    };
    Batch cur, sent;
    bool sentValid = false;
    auto& ranges = g.ranges;
    ranges.clear();
    g.progCache.clear();
    GLuint boundVbo = 0, boundIbo = 0, boundProg = 0;
    uint32_t items = 0;
    bool inSort = false;

    // The frame is recorded first (batches + pass markers), the merged index lists go up in ONE glBufferData, then
    // the commands are replayed (Lima: one stream upload per frame instead of one per merged batch).
    struct Cmd { Batch b; uint8_t kind; bool stream; uint32_t first, count; };  // kind 0 draw, 1-3 pass markers
    static std::vector<Cmd> cmds;
    cmds.clear();
    g.stream.clear();
    g.sortVerts.clear();
    g.sortFog.clear();
    // BBTIME_SPAN = most vertices a merged draw may span (0 = no limit).
    static const uint32_t spanCap = [] { const char* e = std::getenv("BBTIME_SPAN"); return e ? uint32_t(std::atoi(e)) : 8192u; }();
    uint32_t spanLo = 0, spanHi = 0;
    auto flush = [&] {
        if (ranges.empty()) return;
        g.spanSum += spanHi - spanLo;
        if (ranges.size() == 1) {
            cmds.push_back({cur, 0, false, ranges[0].first, ranges[0].second});
        } else {
            const std::vector<uint32_t>& src = cur.buffer == 2 ? actorIdx_ : g.sceneIdx;
            const uint32_t at = uint32_t(g.stream.size());
            for (auto [f, n] : ranges) g.stream.insert(g.stream.end(), src.begin() + f, src.begin() + f + n);
            cmds.push_back({cur, 0, true, at, uint32_t(g.stream.size()) - at});
        }
        ranges.clear();
    };
    auto mark = [&](uint8_t kind, bool arg) { cmds.push_back({Batch{}, kind, arg, 0, 0}); };
    // Background layer in depth [0.5, 1], the scene in [0, 0.5]: the same result as clearing depth between them,
    // without a second Lima job (flush + full colour reload). BBTIME_MIDCLEAR=1 restores the clear.
    static const bool midClear = std::getenv("BBTIME_MIDCLEAR") != nullptr;
    auto exec = [&](const Cmd& cmd) {
        if (cmd.kind == 1) { glDisable(GL_BLEND); glDepthMask(GL_TRUE); return; }
        if (cmd.kind == 2) { glEnable(GL_BLEND); glDepthMask(cmd.stream ? GL_TRUE : GL_FALSE); return; }
        if (cmd.kind == 3) {
            if (midClear) { glDepthMask(GL_TRUE); glClear(GL_DEPTH_BUFFER_BIT); }
            else glDepthRangef(0.0f, 0.5f);  // the scene in front of every background depth: no mid-frame clear
            return;
        }
        const Batch& b = cmd.b;
        const Prog3D& p = program(b.key);
        if (p.prog != boundProg) glUseProgram(boundProg = p.prog);
        auto [pc, fresh] = g.progCache.try_emplace(p.prog);
        if (fresh) {
            glUniformMatrix4fv(p.view, 1, GL_FALSE, glm::value_ptr(view));
            glUniform2f(p.linearZ, pcLit ? s.zNear : 0.0f, pcLit ? s.zFar : 0.0f);
            glUniform3fv(p.fogColor, 1, s.fogColor);
            glUniform1f(p.meshFog, meshFog ? 1.0f : 0.0f);
            glUniform1f(p.colorScale, colorScale);
        }
        ProgCache& c = pc->second;
        if (const int want = b.back ? 2 : 1; c.mvp != want) {
            glUniformMatrix4fv(p.viewProj, 1, GL_FALSE, glm::value_ptr(b.back ? vpBack : vp3));
            c.mvp = want;
        }
        if ((b.key & 8u) && (c.fogX != b.fogX || c.fogY != b.fogY)) glUniform2f(p.fog, c.fogX = b.fogX, c.fogY = b.fogY);
        if ((b.key & 16u) && c.alphaRef != b.alphaRef) glUniform1f(p.alphaRef, c.alphaRef = b.alphaRef);
        if ((b.key & 32u) && (c.htX != b.htX || c.htY != b.htY)) glUniform2f(p.halfTexel, c.htX = b.htX, c.htY = b.htY);
        if (!sentValid || sent.cull != b.cull) {
            if (b.cull) glEnable(GL_CULL_FACE);
            else glDisable(GL_CULL_FACE);
        }
        if (!sentValid || sent.blend != b.blend) {
            if (b.blend == 0) glBlendFuncSeparate(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA, GL_ZERO, GL_ONE);
            else glBlendFuncSeparate(GL_SRC_ALPHA, GL_ONE, GL_ZERO, GL_ONE);
            glBlendEquationSeparate(b.blend == 2 ? GL_FUNC_REVERSE_SUBTRACT : GL_FUNC_ADD, GL_FUNC_ADD);
        }
        if (!sentValid || sent.tex != b.tex) {
            glBindTexture(GL_TEXTURE_2D, b.tex);
            setMode(b.tex, samp);
        }
        const GLuint vbo = b.buffer == 3 ? g.sortVbo : b.buffer == 2 ? actorVbo_ : sceneVbo_;
        if (vbo != boundVbo) {
            glBindBuffer(GL_ARRAY_BUFFER, b.buffer == 3 ? g.sortFogVbo : b.buffer == 2 ? g.actorFog : g.sceneFog);
            glVertexAttribPointer(3, 1, GL_FLOAT, GL_FALSE, sizeof(float), nullptr);
            glBindBuffer(GL_ARRAY_BUFFER, boundVbo = vbo);
            pointVertex(0);
        }
        const GLuint ibo = cmd.stream ? g.streamIbo : b.buffer == 2 ? actorIbo_ : sceneIbo_;
        if (ibo != boundIbo) glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, boundIbo = ibo);
        if (b.buffer == 3) glDrawArrays(GL_TRIANGLES, GLint(cmd.first), GLsizei(cmd.count));
        else glDrawElements(GL_TRIANGLES, GLsizei(cmd.count), GL_UNSIGNED_INT, reinterpret_cast<void*>(size_t(cmd.first) * sizeof(uint32_t)));
        sent = b;
        sentValid = true;
        ++drawCalls_;
    };

    auto pcSemi = [&](const GpuMesh& m) {
        return original && linearOriginal_ && (m.blend == Blend::Alpha || m.blend == Blend::Additive) &&
               (m.texture != white_ || m.textureAnim >= 0);
    };
    // FOG program for every fogged mesh: the range comes per vertex (aFogEnd, Original) or from the global uniform, so
    // the uniform is the same for all of them and the fog no longer splits batches.
    const glm::vec2 f = s.fog ? glm::vec2(s.fogStart, s.fogEnd) : glm::vec2(0.0f);
    auto draw = [&](const GpuMesh& m, uint32_t tri = 0, uint32_t tris = UINT32_MAX, float ref = -1.0f, bool noCull = false,
                    bool sorted = false) {
        Batch b;
        const bool fogged = s.fog && !m.background && ((meshFog && m.fogEnd > 0.0f) || f.y > f.x);
        const float alphaRef = m.blend == Blend::AlphaTest ? 0.5f : ref;
        const uint32_t additive = pcSemi(m) ? 3 : original && m.blend == Blend::Subtract ? 2 : m.blend == Blend::Additive || m.blend == Blend::Subtract;
        const bool uvClamp = !original && m.blend != Blend::Opaque && m.blend != Blend::AlphaTest && m.unitUv;
        b.key = additive | (colorScale != 1.0f ? 4u : 0u) | (fogged ? 8u : 0u) | (alphaRef >= 0.0f ? 16u : 0u) | (uvClamp ? 32u : 0u);
        b.buffer = sorted ? 3 : m.vao;
        b.back = m.background && m.farClip > 0.0f;
        b.cull = !m.twoSided && !noCull;
        if (fogged) b.fogX = f.x, b.fogY = f.y;
        if (alphaRef >= 0.0f) b.alphaRef = alphaRef;
        const bool pcSub = original && m.blend == Blend::Subtract;
        b.blend = m.blend == Blend::Alpha || pcSub || pcSemi(m) ? 0 : m.blend == Blend::Subtract ? 2 : 1;
        GLuint tex = m.texture;
        if (m.textureAnim >= 0) {
            const GpuTexAnim& a = texAnims_[size_t(m.textureAnim)];
            const int32_t lt = size_t(m.textureAnim) < linkTex_.size() ? linkTex_[size_t(m.textureAnim)] : -1;
            tex = lt < 0 ? a.frames[(a.start + texTick_ / a.hold) % a.frames.size()]
                         : size_t(lt) < sceneTextures_.size() && sceneTextures_[size_t(lt)] ? sceneTextures_[size_t(lt)] : white_;
        }
        b.tex = baked(tex, additive, texGamma);
        if (uvClamp) {
            const auto sz = g.texSize[b.tex];
            b.htX = 0.5f / float(std::max(sz.first, 1u)), b.htY = 0.5f / float(std::max(sz.second, 1u));
        }
        const uint32_t count = std::min(m.indexCount - 3 * tri, 3 * tris);
        uint32_t first = m.firstIndex + 3 * tri;
        ++items;
        uint32_t vLo = uint32_t(m.baseVertex), vHi = vLo + std::max(m.vertexCount, 1u);
        if (sorted) {  // copy the triangles' vertices to the frame's sorted stream: always contiguous with the last
            const std::vector<uint32_t>& si = m.vao == 2 ? actorIdx_ : g.sceneIdx;
            const std::vector<Vertex>& sv = m.vao == 2 ? actorVerts_ : g.sceneVerts;
            const uint32_t at = uint32_t(g.sortVerts.size());
            for (uint32_t k = first; k < first + count; ++k) g.sortVerts.push_back(sv[si[k]]);
            g.sortFog.resize(g.sortVerts.size(), m.fogEnd);
            first = vLo = at, vHi = at + count;
        }
        if (!(b == cur)) {
            if (g.profOn && !ranges.empty()) {
                const int why = b.tex != cur.tex ? 0 : b.key != cur.key ? 1 : b.fogX != cur.fogX || b.fogY != cur.fogY ? 2
                              : b.alphaRef != cur.alphaRef ? 3 : b.blend != cur.blend ? 5 : b.cull != cur.cull ? 4
                              : b.back != cur.back ? 7 : 8;
                ++g.brk[why];
                if (inSort) ++g.brk[9];
            }
            flush();
            cur = b;
            spanLo = vLo, spanHi = vHi;
        } else if (!ranges.empty() && ranges.back().first + ranges.back().second == first) {
            ranges.back().second += count;  // contiguous with the last range: extend it
            spanLo = std::min(spanLo, vLo), spanHi = std::max(spanHi, vHi);
            return;
        } else if (spanCap && !ranges.empty() && std::max(spanHi, vHi) - std::min(spanLo, vLo) > spanCap) {
            // Merging would make Lima shade (and allocate varyings for) every vertex in between: a new draw instead.
            if (g.profOn) ++g.brk[6];
            flush();
            spanLo = vLo, spanHi = vHi;
        } else {
            spanLo = std::min(spanLo, vLo), spanHi = std::max(spanHi, vHi);
        }
        ranges.emplace_back(first, count);
    };

    const bool pcOrder = original && linearOriginal_;
    static std::vector<const GpuMesh*> translucent;
    static std::vector<PcTri> tris;
    for (const bool bg : {true, false}) {
        flush();
        mark(1, true);
        for (Blend pass : {Blend::Opaque, Blend::AlphaTest})
            for (const std::vector<GpuMesh>* list : {&meshes_, &actorMeshes_})
                for (const GpuMesh& m : *list)
                    if (m.blend == pass && m.background == bg && shown(m)) draw(m);
        flush();
        translucent.clear();
        for (const std::vector<GpuMesh>* list : {&meshes_, &actorMeshes_})
            for (const GpuMesh& m : *list)
                if (m.blend != Blend::Opaque && m.blend != Blend::AlphaTest && m.background == bg && shown(m))
                    translucent.push_back(&m);
        mark(2, pcOrder);
        constexpr float kGreater0 = 0.5f / 255.0f;
        auto apart = [&](const GpuMesh& m) { return pcOrder && ((m.texture == white_ && m.textureAnim < 0) || m.late); };
        for (const GpuMesh* m : translucent)
            if (pcOrder && m->texture == white_ && m->textureAnim < 0 && !m->late) draw(*m, 0, UINT32_MAX, kGreater0);
        const uint64_t ps0 = SDL_GetTicksNS();
        inSort = true;
        tris.clear();
        const glm::vec4 zRow(view[0][2], view[1][2], view[2][2], view[3][2]);
        for (uint32_t i = 0; i < translucent.size(); ++i) {
            const GpuMesh& m = *translucent[i];
            if (apart(m)) continue;
            const bool cpu = g.cpuCull && m.planes.size() == m.tris.size();
            for (uint32_t t = 0; t < m.tris.size(); ++t)
                if (!cpu || glm::dot(glm::vec3(m.planes[t]), eye) > m.planes[t].w)  // front face: the one GL keeps
                    tris.push_back({glm::dot(zRow, glm::vec4(m.tris[t], 1.0f)), i, t});
        }
        drawPcSorted(tris, [&](uint32_t i, uint32_t t, uint32_t n) {
            const GpuMesh& m = *translucent[i];
            draw(m, t, n, -1.0f, g.cpuCull && m.planes.size() == m.tris.size(), g.sortStream);
        });
        g.profSort += SDL_GetTicksNS() - ps0;  // includes the flushes it triggers
        inSort = false;
        for (const GpuMesh* m : translucent)
            if (pcOrder && m->late) draw(*m, 0, UINT32_MAX, kGreater0);
        flush();
        if (bg) mark(3, true);
    }
    {
        const uint64_t pf0 = SDL_GetTicksNS();
        if (!g.stream.empty()) {
            // Same size every frame (grown by powers of two): Mesa's glBufferData DISCARD path swaps in a cached BO
            // instead of a new resource (and lima index cache) each frame.
            static size_t cap = 4096;
            while (cap < g.stream.size()) cap *= 2;
            g.stream.resize(cap, 0u);
            if (!g.streamIbo) glGenBuffers(1, &g.streamIbo);
            glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, boundIbo = g.streamIbo);
            glBufferData(GL_ELEMENT_ARRAY_BUFFER, GLsizeiptr(cap * sizeof(uint32_t)), g.stream.data(), GL_STREAM_DRAW);
        }
        if (!g.sortVerts.empty()) {  // fixed power-of-two size, as the index stream
            if (!g.sortVbo) glGenBuffers(1, &g.sortVbo), glGenBuffers(1, &g.sortFogVbo);
            g.sortCap = std::max<size_t>(g.sortCap, 4096);
            while (g.sortCap < g.sortVerts.size()) g.sortCap *= 2;
            g.sortVerts.resize(g.sortCap);
            g.sortFog.resize(g.sortCap, 0.0f);
            glBindBuffer(GL_ARRAY_BUFFER, g.sortVbo);
            glBufferData(GL_ARRAY_BUFFER, GLsizeiptr(g.sortCap * sizeof(Vertex)), g.sortVerts.data(), GL_STREAM_DRAW);
            glBindBuffer(GL_ARRAY_BUFFER, g.sortFogVbo);
            glBufferData(GL_ARRAY_BUFFER, GLsizeiptr(g.sortCap * sizeof(float)), g.sortFog.data(), GL_STREAM_DRAW);
            glBindBuffer(GL_ARRAY_BUFFER, boundVbo = 0);
        }
        if (!midClear) glDepthRangef(0.5f, 1.0f);
        for (const Cmd& cmd : cmds) exec(cmd);
        glDepthRangef(0.0f, 1.0f);
        g.profFlush += SDL_GetTicksNS() - pf0;
    }
    glBlendEquation(GL_FUNC_ADD);
    glDisable(GL_CULL_FACE);
    glDisableVertexAttribArray(3);
    glDepthMask(GL_TRUE);
    glDisable(GL_DEPTH_TEST);
    glDisable(GL_SCISSOR_TEST);
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, 0);
    glBindBuffer(GL_ARRAY_BUFFER, 0);
    glViewport(0, 0, w_, h_);
    g.items += items;
    g.profScene += SDL_GetTicksNS() - prof0;
    if (g.profOn && ++g.profFrames >= 60) {
        std::println(stderr, "gles2 prof: scene {:.2f} ms (zones {:.2f} gl {:.2f} sort+ {:.2f})  actors upload {:.2f} ms  items {} -> batches {}  tris {}",
                     double(g.profScene) / 6e7, double(g.profZones) / 6e7, double(g.profFlush) / 6e7, double(g.profSort) / 6e7,
                     double(g.profActors) / 6e7, g.items / 60, drawCalls_, tris.size());
        std::println(stderr, "gles2 breaks/frame: tex {} prog {} fog {} aref {} cull {} back {} buffer {} blend {} span {} (in sorted pass {})  span verts/frame {}",
                     g.brk[0] / 60, g.brk[1] / 60, g.brk[2] / 60, g.brk[3] / 60, g.brk[4] / 60, g.brk[7] / 60, g.brk[8] / 60,
                     g.brk[5] / 60, g.brk[6] / 60, g.brk[9] / 60, g.spanSum / 60);
        for (uint64_t& v : g.brk) v = 0;
        g.spanSum = 0;
        g.profScene = g.profActors = g.items = g.profFrames = g.profFlush = g.profSort = g.profZones = 0;
    }
}

void Renderer::quad2D(uint32_t tex, uint32_t sampler, float x, float y, float w, float h,
                      float u0, float v0, float u1, float v1, const uint8_t rgba[4]) {
    if (tex != batchTex_ || sampler != batchSampler_) {
        flush2D();
        batchTex_ = tex;
        batchSampler_ = sampler;
    }
    static constexpr uint8_t kWhite[4] = {255, 255, 255, 255};
    if (!rgba) rgba = kWhite;
    auto v = [&](float px, float py, float u, float vv) { return V2{px, py, u, vv, {rgba[0], rgba[1], rgba[2], rgba[3]}}; };
    batch_.insert(batch_.end(), {v(x, y, u0, v0), v(x + w, y, u1, v0), v(x + w, y + h, u1, v1),
                                 v(x, y, u0, v0), v(x + w, y + h, u1, v1), v(x, y + h, u0, v1)});
}

void Renderer::drawImage(uint32_t image, float x, float y, float w, float h, bool smooth, const uint8_t rgba[4]) {
    if (image) quad2D(image, smooth ? sampUiLinear_ : sampUiNearest_, x, y, w, h, 0, 0, 1, 1, rgba);
}

void Renderer::drawRect(float x, float y, float w, float h, const uint8_t rgba[4]) {
    quad2D(white_, sampUiNearest_, x, y, w, h, 0, 0, 1, 1, rgba);
}

void Renderer::multiplyRect(float x, float y, float w, float h, const uint8_t rgb[4]) {
    flush2D();
    drawRect(x, y, w, h, rgb);
    flush2D(true);
}

void Renderer::drawText(float x, float y, int scale, std::string_view text, const uint8_t rgba[4]) {
    const float gl = float(kGlyph * scale);
    float cx = x;
    for (char ch : text) {
        if (ch == '\n') {
            cx = x;
            y += gl + float(scale) * 2.0f;
            continue;
        }
        int c = static_cast<unsigned char>(ch);
        if (c < 32 || c > 127) c = '?';
        if (c != ' ') {
            const float u = float((c - 32) % 16) / 16.0f, v = float((c - 32) / 16) / 6.0f;
            quad2D(font_, sampUiNearest_, cx, y, gl, gl, u, v, u + 1.0f / 16.0f, v + 1.0f / 6.0f, rgba);
        }
        cx += gl;
    }
}

void Renderer::flush2D(bool multiply) {
    if (batch_.empty()) return;
    glUseProgram(prog2D_);
    glUniform2f(uScreen_, float(std::max(w_, 1)), float(std::max(h_, 1)));
    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D, batchTex_);
    // The white texture tiles in 3-D; in 2-D it is sampled at constant UVs, so its mode does not matter.
    if (batchTex_ != white_) setMode(batchTex_, batchSampler_);
    glDisable(GL_DEPTH_TEST);
    glEnable(GL_BLEND);
    if (multiply) glBlendFuncSeparate(GL_DST_COLOR, GL_ZERO, GL_ZERO, GL_ONE);
    else glBlendFuncSeparate(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA, GL_ZERO, GL_ONE);
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, 0);
    glBindBuffer(GL_ARRAY_BUFFER, vbo2D_);
    glBufferData(GL_ARRAY_BUFFER, GLsizeiptr(batch_.size() * sizeof(V2)), batch_.data(), GL_STREAM_DRAW);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, sizeof(V2), reinterpret_cast<void*>(offsetof(V2, x)));
    glVertexAttribPointer(1, 2, GL_FLOAT, GL_FALSE, sizeof(V2), reinterpret_cast<void*>(offsetof(V2, u)));
    glVertexAttribPointer(2, 4, GL_UNSIGNED_BYTE, GL_TRUE, sizeof(V2), reinterpret_cast<void*>(offsetof(V2, rgba)));
    glDrawArrays(GL_TRIANGLES, 0, GLsizei(batch_.size()));
    glBindBuffer(GL_ARRAY_BUFFER, 0);
    ++drawCalls_;
    batch_.clear();
}

bool Renderer::screenshot(const std::filesystem::path& path) {
    flush2D();
    std::vector<uint8_t> px(size_t(w_) * h_ * 4);
    glPixelStorei(GL_PACK_ALIGNMENT, 1);
    glReadPixels(0, 0, w_, h_, GL_RGBA, GL_UNSIGNED_BYTE, px.data());  // ES 2.0 guarantees RGBA only
    std::vector<uint8_t> flipped(size_t(w_) * h_ * 3);
    for (int y = 0; y < h_; ++y)
        for (int x = 0; x < w_; ++x)
            std::memcpy(&flipped[(size_t(y) * w_ + x) * 3], &px[(size_t(h_ - 1 - y) * w_ + x) * 4], 3);
    const size_t row = size_t(w_) * 3;
    if (path.extension() == ".png") {
        SDL_Surface* s = SDL_CreateSurfaceFrom(w_, h_, SDL_PIXELFORMAT_RGB24, flipped.data(), int(row));
#if SDL_VERSION_ATLEAST(3, 4, 0)
        const bool ok = s && SDL_SavePNG(s, path.string().c_str());
#else  // SDL 3.2 (Debian trixie, the R36S build): BMP under the .png name
        const bool ok = s && SDL_SaveBMP(s, path.string().c_str());
#endif
        if (!ok) std::println(stderr, "screenshot: {}", SDL_GetError());
        SDL_DestroySurface(s);
        return ok;
    }
    std::ofstream out(path, std::ios::binary);
    out << "P6\n" << w_ << ' ' << h_ << "\n255\n";
    out.write(reinterpret_cast<const char*>(flipped.data()), std::streamsize(flipped.size()));
    return bool(out);
}

void Renderer::present() {
    flush2D();
    SDL_GL_SwapWindow(window_);
}

} // namespace bb::render
