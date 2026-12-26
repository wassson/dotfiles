#define WLR_USE_UNSTABLE

#include <GLES3/gl32.h>
#include <GLES2/gl2ext.h>

#include <hyprland/src/Compositor.hpp>
#include <hyprland/src/config/ConfigValue.hpp>
#include <hyprland/src/config/shared/complex/ComplexDataTypes.hpp>
#include <hyprland/src/desktop/rule/windowRule/WindowRuleApplicator.hpp>
#include <hyprland/src/desktop/state/FocusState.hpp>
#include <hyprland/src/desktop/state/LayerState.hpp>
#include <hyprland/src/desktop/state/WindowState.hpp>
#include <hyprland/src/desktop/view/LayerSurface.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/desktop/view/window/WindowGroupMembership.hpp>
#include <hyprland/src/desktop/view/window/WindowPresentation.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/managers/fullscreen/FullscreenController.hpp>
#include <hyprland/src/output/Monitor.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/protocols/core/Compositor.hpp>
#include <hyprland/src/render/OpenGL.hpp>
#include <hyprland/src/render/Renderer.hpp>
#include <hyprland/src/render/pass/PassElement.hpp>

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <memory>
#include <sstream>
#include <string>
#include <unordered_map>
#include <vector>

namespace {

inline HANDLE PHANDLE = nullptr;

using SteadyClock = std::chrono::steady_clock;

// Match Omarchy's default border animation (speed = 4.31 -> ~431ms, easeOutQuint).
constexpr double BORDER_ANIM_MS = 431.0;

std::unique_ptr<CConfigValue<Config::IComplexConfigValue>> g_cfgActiveBorder;
std::unique_ptr<CConfigValue<Config::IComplexConfigValue>> g_cfgInactiveBorder;
std::unique_ptr<CConfigValue<Config::IComplexConfigValue>> g_cfgGroupActiveBorder;
std::unique_ptr<CConfigValue<Config::IComplexConfigValue>> g_cfgGroupInactiveBorder;
std::unique_ptr<CConfigValue<Hyprlang::FLOAT>>             g_cfgRoundingPower;

struct SPanelCornerInfo {
    bool  loaded      = false;
    float panelWidth  = 0.f;
    float panelHeight = 0.f;
    float radiusBL    = 0.f;
    float radiusBR    = 0.f;
    float power       = 2.f;
};

struct SCornerSpec {
    PHLWINDOWREF window;
    CBox         outerBoxPx; // monitor-local physical pixels (main surface + border)
    float        radiusPx    = 0.f;
    float        borderPx    = 0.f;
    float        power       = 2.f;
    float        windowAlpha = 1.f;
    CHyprColor   borderColV  = {0.f, 0.f, 0.f, 0.f}; // straight sRGB + alpha at vertical tangent
    CHyprColor   borderColH  = {0.f, 0.f, 0.f, 0.f}; // straight sRGB + alpha at horizontal tangent
    bool         isActive    = false;
    bool         isRight     = false;
    bool         valid       = false;
};

struct SBorderAnimState {
    PHLWINDOWREF               window;
    Config::CGradientValueData currentGrad;
    Config::CGradientValueData prevGrad;
    SteadyClock::time_point    animStart{};
    bool                       initialized      = false;
    bool                       animating        = false;
    bool                       needsFinalDamage = false;
};

struct SMonitorCornerState {
    SCornerSpec      bl;
    SCornerSpec      br;
    SBorderAnimState animBL;
    SBorderAnimState animBR;
    CBox             prevDamageBL{};
    CBox             prevDamageBR{};
    bool             blEmittedThisFrame = false;
    bool             brEmittedThisFrame = false;
    uint64_t         drawCalls          = 0;
    bool             lastBgExternal     = false;
    bool             lastBgFound        = false;
    bool             lastOffloadedFB    = false;
};

std::unordered_map<std::string, SPanelCornerInfo>    g_panelCache;
std::unordered_map<std::string, SMonitorCornerState> g_monitorStates;

Config::CGradientValueData readConfigGradient(const std::unique_ptr<CConfigValue<Config::IComplexConfigValue>>& cfg) {
    if (cfg && cfg->good()) {
        auto* base = cfg->ptr();
        if (base && base->getDataType() == Config::CVD_TYPE_GRADIENT)
            return *static_cast<const Config::CGradientValueData*>(base);
    }
    return {};
}

Config::CGradientValueData resolveWindowBorderGradient(const PHLWINDOW& w, bool isActive) {
    if (!w)
        return {};

    if (w->m_ruleApplicator) {
        if (isActive && w->m_ruleApplicator->activeBorderColor().hasValue())
            return w->m_ruleApplicator->activeBorderColor().value();
        if (!isActive && w->m_ruleApplicator->inactiveBorderColor().hasValue())
            return w->m_ruleApplicator->inactiveBorderColor().value();
    }

    const bool isGrouped = static_cast<bool>(w->grouping().group());
    if (isGrouped) {
        auto g = readConfigGradient(isActive ? g_cfgGroupActiveBorder : g_cfgGroupInactiveBorder);
        if (!g.m_colors.empty())
            return g;
    }

    return readConfigGradient(isActive ? g_cfgActiveBorder : g_cfgInactiveBorder);
}

// Verbatim port of Hyprland's gradient.glsl.inc OkLabA evaluation.
std::array<float, 4> evalGradientOkLabA(const Config::CGradientValueData& grad, float normX, float normY) {
    const size_t n = grad.m_colors.size();
    if (n == 0)
        return {0.f, 0.f, 0.f, 0.f};

    auto getStop = [&](size_t idx) -> std::array<float, 4> {
        if (grad.m_colorsOkLabA.size() >= (idx + 1) * 4) {
            return {
                grad.m_colorsOkLabA[idx * 4 + 0],
                grad.m_colorsOkLabA[idx * 4 + 1],
                grad.m_colorsOkLabA[idx * 4 + 2],
                grad.m_colorsOkLabA[idx * 4 + 3],
            };
        }
        const auto& c  = grad.m_colors[idx];
        const auto  ok = c.asOkLab();
        return {static_cast<float>(ok.l), static_cast<float>(ok.a), static_cast<float>(ok.b), static_cast<float>(c.a)};
    };

    if (n == 1)
        return getStop(0);

    float nx       = std::clamp(normX, 0.f, 1.f);
    float ny       = std::clamp(normY, 0.f, 1.f);
    float angle    = grad.m_angle;
    float finalAng = 0.f;

    if (angle > 4.71f) {
        ny       = 1.f - ny;
        finalAng = 6.28f - angle;
    } else if (angle > 3.14f) {
        nx       = 1.f - nx;
        ny       = 1.f - ny;
        finalAng = angle - 3.14f;
    } else if (angle > 1.57f) {
        nx       = 1.f - nx;
        finalAng = 3.14f - angle;
    } else {
        finalAng = angle;
    }

    const float sine     = std::sin(finalAng);
    const float progress = (ny * sine + nx * (1.f - sine)) * static_cast<float>(n - 1);

    if (progress <= 0.f)
        return getStop(0);
    if (progress >= static_cast<float>(n - 1))
        return getStop(n - 1);

    const size_t bottom = static_cast<size_t>(std::floor(progress));
    const size_t top    = std::min(bottom + 1, n - 1);
    const float  f      = progress - static_cast<float>(bottom);
    const auto   c0     = getStop(bottom);
    const auto   c1     = getStop(top);

    return {
        c0[0] * (1.f - f) + c1[0] * f,
        c0[1] * (1.f - f) + c1[1] * f,
        c0[2] * (1.f - f) + c1[2] * f,
        c0[3] * (1.f - f) + c1[3] * f,
    };
}

CHyprColor okLabAToSrgbColor(const std::array<float, 4>& lab) {
    const float l_ = lab[0] + lab[1] * 0.3963377774f + lab[2] * 0.2158037573f;
    const float m_ = lab[0] + lab[1] * (-0.1055613458f) + lab[2] * (-0.0638541728f);
    const float s_ = lab[0] + lab[1] * (-0.0894841775f) + lab[2] * (-1.2914855480f);

    const float l = l_ * l_ * l_;
    const float m = m_ * m_ * m_;
    const float s = s_ * s_ * s_;

    auto toGamma22 = [](float lin) -> float {
        return std::pow(std::clamp(lin, 0.f, 1.f), 1.f / 2.2f);
    };

    const float r = toGamma22(l * 4.0767416621f + m * (-3.3077115913f) + s * 0.2309699292f);
    const float g = toGamma22(l * (-1.2684380046f) + m * 2.6097574011f + s * (-0.3413193965f));
    const float b = toGamma22(l * (-0.0041960863f) + m * (-0.7034186147f) + s * 1.7076147010f);
    const float a = std::clamp(lab[3], 0.f, 1.f);

    return CHyprColor{r, g, b, a};
}

CHyprColor evalAnimatedBorderColor(const SBorderAnimState& anim, float lerpT, float normX, float normY) {
    const auto currLab = evalGradientOkLabA(anim.currentGrad, normX, normY);
    if (!anim.animating || lerpT >= 0.9999f || anim.prevGrad.m_colors.empty())
        return okLabAToSrgbColor(currLab);

    const auto prevLab = evalGradientOkLabA(anim.prevGrad, normX, normY);
    std::array<float, 4> mixed;
    for (size_t i = 0; i < 4; ++i)
        mixed[i] = prevLab[i] * (1.f - lerpT) + currLab[i] * lerpT;
    return okLabAToSrgbColor(mixed);
}

float updateBorderAnimState(SBorderAnimState& anim, const PHLWINDOW& win, const Config::CGradientValueData& targetGrad, bool& outRequestDamage) {
    const auto now = SteadyClock::now();

    if (!anim.initialized || anim.window.lock() != win) {
        anim.window           = win;
        anim.currentGrad      = targetGrad;
        anim.prevGrad         = targetGrad;
        anim.initialized      = true;
        anim.animating        = false;
        anim.needsFinalDamage = false;
        outRequestDamage      = true;
        return 1.f;
    }

    if (!(anim.currentGrad == targetGrad)) {
        anim.prevGrad         = anim.currentGrad;
        anim.currentGrad      = targetGrad;
        anim.animStart        = now;
        anim.animating        = true;
        anim.needsFinalDamage = true;
        outRequestDamage      = true;
    }

    if (!anim.animating) {
        if (anim.needsFinalDamage) {
            anim.needsFinalDamage = false;
            outRequestDamage      = true;
        }
        return 1.f;
    }

    const double elapsedMs = std::chrono::duration<double, std::milli>(now - anim.animStart).count();
    const double rawT      = std::clamp(elapsedMs / BORDER_ANIM_MS, 0.0, 1.0);
    // easeOutQuint: 1 - (1 - t)^5
    const double inv       = 1.0 - rawT;
    const float  easedT    = static_cast<float>(1.0 - inv * inv * inv * inv * inv);

    outRequestDamage = true;
    if (rawT >= 1.0) {
        anim.animating        = false;
        anim.needsFinalDamage = true; // guarantee final settled frame damages all swapchain buffers
        return 1.f;
    }
    return easedT;
}

SPanelCornerInfo readPanelCornerInfo(const std::string& monitorName) {
    if (auto it = g_panelCache.find(monitorName); it != g_panelCache.end())
        return it->second;

    SPanelCornerInfo info;
    info.loaded = true;

    namespace fs = std::filesystem;
    const std::string suffix = "-" + monitorName;
    std::error_code   ec;

    for (const auto& entry : fs::directory_iterator("/sys/class/drm", ec)) {
        const auto name = entry.path().filename().string();
        if (name.rfind("card", 0) != 0)
            continue;
        if (name.size() <= suffix.size() || name.compare(name.size() - suffix.size(), suffix.size(), suffix) != 0)
            continue;

        const auto geomPath = entry.path() / "panel_geometry";
        if (fs::exists(geomPath, ec)) {
            std::ifstream in(geomPath);
            std::string   line;
            while (std::getline(in, line)) {
                std::istringstream iss(line);
                std::string        key;
                iss >> key;
                if (key == "panel_width") {
                    iss >> info.panelWidth;
                } else if (key == "panel_height") {
                    iss >> info.panelHeight;
                } else if (key == "corner_radius") {
                    float tl = 0.f, tr = 0.f, bl = 0.f, br = 0.f;
                    if (iss >> tl >> tr >> bl >> br) {
                        info.radiusBL = bl;
                        info.radiusBR = br;
                    }
                } else if (key == "corner_exponent") {
                    float expMilli = 2000.f;
                    if (iss >> expMilli && expMilli > 0.f)
                        info.power = expMilli / 1000.f;
                }
            }
            break;
        }

        const auto radiusPath = entry.path() / "corner_radius";
        if (fs::exists(radiusPath, ec)) {
            std::ifstream in(radiusPath);
            float         tl = 0.f, tr = 0.f, bl = 0.f, br = 0.f;
            if (in >> tl >> tr >> bl >> br) {
                info.radiusBL = bl;
                info.radiusBR = br;
            }
            break;
        }
    }

    g_panelCache[monitorName] = info;
    return info;
}

class CCornerPatchGL {
  public:
    struct SProgram {
        GLuint id            = 0;
        GLint  locWinTex     = -1;
        GLint  locBgTex      = -1;
        GLint  locCopySize   = -1;
        GLint  locPatchRect  = -1; // (patchX, patchY, patchW, patchH) in monitor physical px
        GLint  locOuterRect  = -1; // (outerX, outerY, outerW, outerH) in monitor physical px
        GLint  locBgRect     = -1; // (bgX, bgY, bgW, bgH) in monitor physical px
        GLint  locBorderColV = -1; // (r, g, b, effectiveAlpha) at vertical tangent
        GLint  locBorderColH = -1; // (r, g, b, effectiveAlpha) at horizontal tangent
        GLint  locRadius     = -1;
        GLint  locBorderPx   = -1;
        GLint  locPower      = -1;
        GLint  locIsRight    = -1;
        GLint  locHasBg      = -1;
    };

    bool ensureInit() {
        if (m_vao != 0 && m_prog2D.id != 0)
            return true;

        static constexpr const char* VERT_SRC = R"(#version 300 es
out vec2 v_uv;
void main() {
    vec2 pos = vec2((gl_VertexID == 1) ? 3.0 : -1.0,
                    (gl_VertexID == 2) ? 3.0 : -1.0);
    v_uv = pos * 0.5 + 0.5;
    gl_Position = vec4(pos, 0.0, 1.0);
}
)";

        static constexpr const char* FRAG_BODY = R"(
precision highp float;

in vec2 v_uv;
out vec4 fragColor;

uniform sampler2D   u_winTex;
uniform BG_SAMPLER  u_bgTex;
uniform vec2        u_copySize;
uniform vec4        u_patchRect;
uniform vec4        u_outerRect;
uniform vec4        u_bgRect;
uniform vec4        u_borderColV;
uniform vec4        u_borderColH;
uniform float       u_radius;
uniform float       u_borderPx;
uniform float       u_power;
uniform int         u_isRight;
uniform int         u_hasBg;

const float HALF_PI = 1.57079632679;
const float AA      = 0.65;

vec4 sampleWinAtMonPx(vec2 monPx) {
    vec2 local = monPx - u_patchRect.xy;
    vec2 uv    = clamp(local, vec2(0.5), max(vec2(0.5), u_patchRect.zw - vec2(0.5))) / u_copySize;
    return texture(u_winTex, uv);
}

vec4 sampleBgAtMonPx(vec2 monPx) {
    if (u_hasBg == 0)
        return vec4(0.0, 0.0, 0.0, 1.0);
    vec2 uv = clamp((monPx - u_bgRect.xy) / max(vec2(1.0), u_bgRect.zw), vec2(0.0), vec2(1.0));
    vec4 c  = texture(u_bgTex, uv);
    return vec4(c.rgb, 1.0);
}

void main() {
    vec2  monPx = u_patchRect.xy + v_uv * u_patchRect.zw;
    float R     = min(u_radius, min(u_outerRect.z * 0.5, u_outerRect.w * 0.5));
    float B     = u_borderPx;

    float localX = monPx.x - u_outerRect.x;
    float localY = monPx.y - u_outerRect.y;
    float lx     = (u_isRight != 0) ? (u_outerRect.z - localX) : localX;
    float ly     = u_outerRect.w - localY;

    if (lx >= R || ly >= R || lx < -2.0 || ly < -2.0)
        discard;

    if (lx < 0.0 || ly < 0.0) {
        fragColor = sampleBgAtMonPx(monPx);
        return;
    }

    vec2  d    = vec2(R - lx, R - ly);
    float dist = (abs(u_power - 2.0) < 0.001)
                     ? length(d)
                     : pow(pow(d.x, u_power) + pow(d.y, u_power), 1.0 / u_power);

    // Convert L_p norm residual to Euclidean pixel distance so both border
    // thickness and anti-aliasing stay uniform around squircle corners.
    float gradLen = 1.0;
    if (abs(u_power - 2.0) >= 0.001 && dist > 1e-4) {
        vec2 g  = pow(d / dist, vec2(u_power - 1.0));
        gradLen = max(0.5, length(g));
    }

    float sdOuter = (dist - R) / gradLen;
    float sdInner = sdOuter + B;
    if (sdInner < -AA)
        discard;

    vec4  bgCol      = sampleBgAtMonPx(monPx);
    float outerAlpha = 1.0 - smoothstep(-AA, AA, sdOuter);

    vec4 fgCol;
    if (B > 0.5) {
        float borderFactor = smoothstep(-AA, AA, sdInner);
        float t            = clamp(atan(d.x, d.y) / HALF_PI, 0.0, 1.0);
        vec4  bCol         = mix(u_borderColH, u_borderColV, t);
        vec4  borderOverBg = vec4(mix(bgCol.rgb, bCol.rgb, clamp(bCol.a, 0.0, 1.0)), 1.0);

        if (borderFactor >= 0.9999) {
            fgCol = borderOverBg;
        } else {
            vec4 winCol = sampleWinAtMonPx(monPx);
            fgCol       = mix(winCol, borderOverBg, borderFactor);
        }
    } else {
        fgCol = sampleWinAtMonPx(monPx);
    }

    fragColor = mix(bgCol, fgCol, outerAlpha);
}
)";

        const std::string frag2D  = std::string("#version 300 es\n#define BG_SAMPLER sampler2D\n") + FRAG_BODY;
        const std::string fragExt = std::string("#version 300 es\n#extension GL_OES_EGL_image_external_essl3 : require\n#define BG_SAMPLER samplerExternalOES\n") + FRAG_BODY;

        if (!buildProgram(m_prog2D, VERT_SRC, frag2D.c_str()))
            return false;

        buildProgram(m_progExt, VERT_SRC, fragExt.c_str()); // optional if ext unsupported

        glGenVertexArrays(1, &m_vao);
        glGenTextures(1, &m_copyTex);
        return m_vao != 0 && m_copyTex != 0;
    }

    void ensureCopyTexSize(int w, int h) {
        if (w <= m_copyW && h <= m_copyH && m_copyW > 0 && m_copyH > 0)
            return;
        m_copyW = std::max(w, 128);
        m_copyH = std::max(h, 128);
        glBindTexture(GL_TEXTURE_2D, m_copyTex);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
        glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, m_copyW, m_copyH, 0, GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
    }

    void destroy() {
        if (m_copyTex != 0) {
            glDeleteTextures(1, &m_copyTex);
            m_copyTex = 0;
            m_copyW   = 0;
            m_copyH   = 0;
        }
        if (m_vao != 0) {
            glDeleteVertexArrays(1, &m_vao);
            m_vao = 0;
        }
        if (m_prog2D.id != 0) {
            glDeleteProgram(m_prog2D.id);
            m_prog2D.id = 0;
        }
        if (m_progExt.id != 0) {
            glDeleteProgram(m_progExt.id);
            m_progExt.id = 0;
        }
    }

    SProgram m_prog2D;
    SProgram m_progExt;
    GLuint   m_vao     = 0;
    GLuint   m_copyTex = 0;
    int      m_copyW   = 0;
    int      m_copyH   = 0;

  private:
    static GLuint compile(GLenum type, const char* src) {
        GLuint s = glCreateShader(type);
        glShaderSource(s, 1, &src, nullptr);
        glCompileShader(s);
        GLint ok = GL_FALSE;
        glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
        if (ok != GL_TRUE) {
            glDeleteShader(s);
            return 0;
        }
        return s;
    }

    static bool buildProgram(SProgram& out, const char* vertSrc, const char* fragSrc) {
        GLuint v = compile(GL_VERTEX_SHADER, vertSrc);
        if (!v)
            return false;
        GLuint f = compile(GL_FRAGMENT_SHADER, fragSrc);
        if (!f) {
            glDeleteShader(v);
            return false;
        }
        GLuint p = glCreateProgram();
        glAttachShader(p, v);
        glAttachShader(p, f);
        glLinkProgram(p);
        glDeleteShader(v);
        glDeleteShader(f);

        GLint linked = GL_FALSE;
        glGetProgramiv(p, GL_LINK_STATUS, &linked);
        if (linked != GL_TRUE) {
            glDeleteProgram(p);
            return false;
        }

        out.id            = p;
        out.locWinTex     = glGetUniformLocation(p, "u_winTex");
        out.locBgTex      = glGetUniformLocation(p, "u_bgTex");
        out.locCopySize   = glGetUniformLocation(p, "u_copySize");
        out.locPatchRect  = glGetUniformLocation(p, "u_patchRect");
        out.locOuterRect  = glGetUniformLocation(p, "u_outerRect");
        out.locBgRect     = glGetUniformLocation(p, "u_bgRect");
        out.locBorderColV = glGetUniformLocation(p, "u_borderColV");
        out.locBorderColH = glGetUniformLocation(p, "u_borderColH");
        out.locRadius     = glGetUniformLocation(p, "u_radius");
        out.locBorderPx   = glGetUniformLocation(p, "u_borderPx");
        out.locPower      = glGetUniformLocation(p, "u_power");
        out.locIsRight    = glGetUniformLocation(p, "u_isRight");
        out.locHasBg      = glGetUniformLocation(p, "u_hasBg");
        return true;
    }
};

CCornerPatchGL g_gl;

struct SBgTextureInfo {
    SP<Render::ITexture> tex;
    CBox                 boxPx;
};

SBgTextureInfo findBackgroundTexture(PHLMONITOR monitor) {
    SBgTextureInfo res;
    if (!monitor || !Desktop::layerState())
        return res;

    const CBox  monBox = monitor->logicalBox();
    const float scale  = monitor->m_scale;

    for (const auto& ls : Desktop::layerState()->layers()) {
        if (!ls || !ls->mapped())
            continue;
        if (ls->m_monitor.lock() != monitor)
            continue;
        if (ls->m_layer != 0) // ZWLR_LAYER_SHELL_V1_LAYER_BACKGROUND == 0
            continue;
        const auto surf = ls->resource();
        if (!surf || !surf->m_current.texture || surf->m_current.texture->m_texID == 0)
            continue;

        res.tex   = surf->m_current.texture;
        res.boxPx = CBox{
            (ls->m_geometry.x - monBox.x) * scale,
            (ls->m_geometry.y - monBox.y) * scale,
            ls->m_geometry.w * scale,
            ls->m_geometry.h * scale,
        };
        if (res.boxPx.w <= 1.0 || res.boxPx.h <= 1.0)
            res.boxPx = CBox{0, 0, monitor->m_pixelSize.x, monitor->m_pixelSize.y};
        break;
    }
    return res;
}

class CCornerPatchPassElement : public IPassElement {
  public:
    CCornerPatchPassElement(PHLMONITOR monitor, SCornerSpec spec)
        : m_monitor(monitor), m_spec(std::move(spec)) {}

    bool needsLiveBlur(Render::CRenderContext&) override {
        return false;
    }

    bool needsPrecomputeBlur(Render::CRenderContext&) override {
        return false;
    }

    const char* passName() override {
        return "CProledCornerPatchPassElement";
    }

    ePassElementType type() override {
        return EK_CUSTOM;
    }

    bool undiscardable(Render::CRenderContext&) override {
        return false;
    }

    std::optional<CBox> boundingBox(Render::CRenderContext&) override {
        const auto mon = m_monitor.lock();
        if (!mon || !m_spec.valid || m_spec.radiusPx <= 0.5f)
            return std::nullopt;

        const double scale = mon->m_scale;
        const double pad   = m_spec.radiusPx + 6.0;
        const double bleed = 2.0;
        const double xPx   = m_spec.isRight
                                 ? (m_spec.outerBoxPx.x + m_spec.outerBoxPx.w - pad)
                                 : (m_spec.outerBoxPx.x - bleed);
        const double yPx   = m_spec.outerBoxPx.y + m_spec.outerBoxPx.h - pad;
        const double wPx   = pad + bleed;
        const double hPx   = pad + bleed;

        return CBox{xPx / scale, yPx / scale, wPx / scale, hPx / scale};
    }

    std::vector<UP<IPassElement>> draw(Render::CRenderContext& ctx) override {
        const auto mon = m_monitor.lock();
        if (!mon || !m_spec.valid || m_spec.radiusPx <= 0.5f || !Render::GL::g_pHyprOpenGL || !ctx.m_data.currentFB)
            return {};

        if (!g_gl.ensureInit())
            return {};

        const int fbW = static_cast<int>(std::lround(ctx.m_data.currentFB->m_size.x));
        const int fbH = static_cast<int>(std::lround(ctx.m_data.currentFB->m_size.y));
        if (fbW <= 0 || fbH <= 0)
            return {};

        const int pad   = static_cast<int>(std::ceil(m_spec.radiusPx)) + 6;
        const int bleed = 2;
        int       px    = m_spec.isRight
                              ? static_cast<int>(std::floor(m_spec.outerBoxPx.x + m_spec.outerBoxPx.w)) - pad
                              : static_cast<int>(std::floor(m_spec.outerBoxPx.x)) - bleed;
        int       py    = static_cast<int>(std::floor(m_spec.outerBoxPx.y + m_spec.outerBoxPx.h)) - pad;
        int       pw    = pad + bleed;
        int       ph    = pad + bleed;

        if (px < 0) {
            pw += px;
            px = 0;
        }
        if (py < 0) {
            ph += py;
            py = 0;
        }
        if (px + pw > fbW)
            pw = fbW - px;
        if (py + ph > fbH)
            ph = fbH - py;
        if (pw <= 0 || ph <= 0)
            return {};

        const auto  bgInfo     = findBackgroundTexture(mon);
        const bool  isExternal = bgInfo.tex && (bgInfo.tex->m_type == Render::TEXTURE_EXTERNAL);
        const auto& prog       = (isExternal && g_gl.m_progExt.id != 0) ? g_gl.m_progExt : g_gl.m_prog2D;
        const bool  hasBg      = bgInfo.tex && (!isExternal || g_gl.m_progExt.id != 0);

        auto& st          = g_monitorStates[mon->m_name];
        st.lastBgFound    = hasBg;
        st.lastBgExternal = isExternal;
        st.lastOffloadedFB = ctx.m_gl.offloadedFramebuffer;
        st.drawCalls++;

        // Convert evaluated border colors to the working FB color space via Hyprland's CM pipeline.
        CHyprColor borderV = m_spec.borderColV;
        CHyprColor borderH = m_spec.borderColH;
        if (g_pHyprRenderer) {
            borderV = g_pHyprRenderer->getConvertedColor(ctx, borderV);
            borderH = g_pHyprRenderer->getConvertedColor(ctx, borderH);
        }
        const float effAlphaV = std::clamp(static_cast<float>(borderV.a) * m_spec.windowAlpha, 0.f, 1.f);
        const float effAlphaH = std::clamp(static_cast<float>(borderH.a) * m_spec.windowAlpha, 0.f, 1.f);

        // Save GL state
        const bool   prevBlend   = Render::GL::g_pHyprOpenGL->blendEnabled();
        const GLboolean prevScissorOn = glIsEnabled(GL_SCISSOR_TEST);
        GLint        prevScissorBox[4] = {};
        GLint        prevProg = 0, prevVao = 0, prevDrawFB = 0, prevReadFB = 0;
        GLint        prevViewport[4] = {};
        GLint        prevTex0 = 0, prevTex1_2D = 0, prevTex1_Ext = 0;

        glGetIntegerv(GL_SCISSOR_BOX, prevScissorBox);
        glGetIntegerv(GL_CURRENT_PROGRAM, &prevProg);
        glGetIntegerv(GL_VERTEX_ARRAY_BINDING, &prevVao);
        glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &prevDrawFB);
        glGetIntegerv(GL_READ_FRAMEBUFFER_BINDING, &prevReadFB);
        glGetIntegerv(GL_VIEWPORT, prevViewport);

        // Copy only this tiny corner patch (~54x54 px) from the current draw framebuffer
        // (needed only for the 1.3px inner AA edge against the window surface).
        Render::GL::g_pHyprOpenGL->setActiveTexture(GL_TEXTURE0);
        glGetIntegerv(GL_TEXTURE_BINDING_2D, &prevTex0);
        g_gl.ensureCopyTexSize(pw, ph);
        glBindTexture(GL_TEXTURE_2D, g_gl.m_copyTex);
        glBindFramebuffer(GL_READ_FRAMEBUFFER, static_cast<GLuint>(prevDrawFB));
        glCopyTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, px, py, pw, ph);
        glBindFramebuffer(GL_READ_FRAMEBUFFER, static_cast<GLuint>(prevReadFB));

        // Bind background texture on unit 1
        Render::GL::g_pHyprOpenGL->setActiveTexture(GL_TEXTURE1);
        if (isExternal) {
            glGetIntegerv(GL_TEXTURE_BINDING_EXTERNAL_OES, &prevTex1_Ext);
            if (hasBg)
                glBindTexture(GL_TEXTURE_EXTERNAL_OES, bgInfo.tex->m_texID);
        } else {
            glGetIntegerv(GL_TEXTURE_BINDING_2D, &prevTex1_2D);
            if (hasBg)
                glBindTexture(GL_TEXTURE_2D, bgInfo.tex->m_texID);
        }

        // Draw corner patch back onto currentFB
        Render::GL::g_pHyprOpenGL->setViewport(px, py, pw, ph);
        Render::GL::g_pHyprOpenGL->disableScissor();
        Render::GL::g_pHyprOpenGL->blend(false);

        glUseProgram(prog.id);
        glUniform1i(prog.locWinTex, 0);
        glUniform1i(prog.locBgTex, 1);
        glUniform2f(prog.locCopySize, static_cast<float>(g_gl.m_copyW), static_cast<float>(g_gl.m_copyH));
        glUniform4f(prog.locPatchRect, static_cast<float>(px), static_cast<float>(py),
                    static_cast<float>(pw), static_cast<float>(ph));
        glUniform4f(prog.locOuterRect, static_cast<float>(m_spec.outerBoxPx.x), static_cast<float>(m_spec.outerBoxPx.y),
                    static_cast<float>(m_spec.outerBoxPx.w), static_cast<float>(m_spec.outerBoxPx.h));
        glUniform4f(prog.locBgRect, static_cast<float>(bgInfo.boxPx.x), static_cast<float>(bgInfo.boxPx.y),
                    static_cast<float>(bgInfo.boxPx.w), static_cast<float>(bgInfo.boxPx.h));
        glUniform4f(prog.locBorderColV, static_cast<float>(borderV.r), static_cast<float>(borderV.g),
                    static_cast<float>(borderV.b), effAlphaV);
        glUniform4f(prog.locBorderColH, static_cast<float>(borderH.r), static_cast<float>(borderH.g),
                    static_cast<float>(borderH.b), effAlphaH);
        glUniform1f(prog.locRadius, m_spec.radiusPx);
        glUniform1f(prog.locBorderPx, m_spec.borderPx);
        glUniform1f(prog.locPower, m_spec.power);
        glUniform1i(prog.locIsRight, m_spec.isRight ? 1 : 0);
        glUniform1i(prog.locHasBg, hasBg ? 1 : 0);

        glBindVertexArray(g_gl.m_vao);
        glDrawArrays(GL_TRIANGLES, 0, 3);

        // Restore GL state (including scissor state so Hyprland's cached state stays accurate)
        glBindVertexArray(static_cast<GLuint>(prevVao));
        glUseProgram(static_cast<GLuint>(prevProg));
        if (isExternal)
            glBindTexture(GL_TEXTURE_EXTERNAL_OES, static_cast<GLuint>(prevTex1_Ext));
        else
            glBindTexture(GL_TEXTURE_2D, static_cast<GLuint>(prevTex1_2D));
        Render::GL::g_pHyprOpenGL->setActiveTexture(GL_TEXTURE0);
        glBindTexture(GL_TEXTURE_2D, static_cast<GLuint>(prevTex0));
        Render::GL::g_pHyprOpenGL->setViewport(prevViewport[0], prevViewport[1], prevViewport[2], prevViewport[3]);
        if (prevScissorOn) {
            Render::GL::g_pHyprOpenGL->setCapStatus(Render::GL::CHyprOpenGLImpl::CAP_STATUS_SCISSOR_TEST, true);
            glScissor(prevScissorBox[0], prevScissorBox[1], prevScissorBox[2], prevScissorBox[3]);
        }
        Render::GL::g_pHyprOpenGL->blend(prevBlend);

        return {};
    }

  private:
    PHLMONITORREF m_monitor;
    SCornerSpec   m_spec;
};

void damageAllCorners() {
    if (!g_pHyprRenderer)
        return;
    for (const auto& [_, st] : g_monitorStates) {
        if (st.prevDamageBL.w > 0)
            g_pHyprRenderer->damageBox(st.prevDamageBL);
        if (st.prevDamageBR.w > 0)
            g_pHyprRenderer->damageBox(st.prevDamageBR);
    }
}

void computeMonitorCorners(PHLMONITOR monitor) {
    if (!monitor || !Desktop::windowState() || !g_pHyprRenderer)
        return;

    auto& st              = g_monitorStates[monitor->m_name];
    st.blEmittedThisFrame = false;
    st.brEmittedThisFrame = false;

    const auto panelInfo  = readPanelCornerInfo(monitor->m_name);
    const bool hasCorners = (panelInfo.radiusBL > 0.5f || panelInfo.radiusBR > 0.5f);

    const CBox  monBox  = monitor->logicalBox();
    const CBox  workBox = monitor->logicalBoxMinusReserved();
    const float scale   = monitor->m_scale;

    float modeScale = 1.f;
    if (panelInfo.panelWidth > 0.f && monitor->m_pixelSize.x > 0.f)
        modeScale = static_cast<float>(monitor->m_pixelSize.x / panelInfo.panelWidth);

    const float displayBLPx = panelInfo.radiusBL * modeScale;
    const float displayBRPx = panelInfo.radiusBR * modeScale;
    const float panelPower  = (panelInfo.power > 0.5f) ? panelInfo.power : 2.f;
    float       cfgPower    = 0.f;
    if (g_cfgRoundingPower && g_cfgRoundingPower->good())
        cfgPower = **g_cfgRoundingPower;
    const float power      = (cfgPower > 0.5f) ? std::max(panelPower, cfgPower) : panelPower;
    // Scale superellipse radius so the 45° corner inset stays concentric with
    // the physical panel corner when smoothing with a higher exponent.
    const float panelInset = 1.f - std::pow(2.f, -1.f / panelPower);
    const float curveInset = 1.f - std::pow(2.f, -1.f / power);
    const float insetScale = (curveInset > 1e-4f) ? (panelInset / curveInset) : 1.f;

    struct SCandidate {
        PHLWINDOW window;
        CBox      outerBox; // logical coords (surface + border)
        float     borderL;
    };

    std::vector<SCandidate> candidates;
    const auto              activeWS = monitor->m_activeWorkspace;

    if (hasCorners && activeWS) {
        for (const auto& w : Desktop::windowState()->windows()) {
            if (!w || !w->mapped() || w->isHidden())
                continue;
            if (w->m_workspace != activeWS)
                continue;
            if (w->isFloating())
                continue;
            if (Fullscreen::controller() && Fullscreen::controller()->isFullscreen(w))
                continue;

            const CBox   surf    = w->getWindowMainSurfaceBox();
            const double borderL = std::max(0, w->presentation().borderSize());
            const CBox   box{surf.x - borderL, surf.y - borderL, surf.w + 2.0 * borderL, surf.h + 2.0 * borderL};
            if (box.w <= 1.0 || box.h <= 1.0)
                continue;

            if (box.x + box.w <= workBox.x + 1.0 || box.x >= workBox.x + workBox.w - 1.0 ||
                box.y + box.h <= workBox.y + 1.0 || box.y >= workBox.y + workBox.h - 1.0)
                continue;

            candidates.push_back({w, box, static_cast<float>(borderL)});
        }
    }

    SCornerSpec newBL{};
    SCornerSpec newBR{};
    bool        animDamageBL = false;
    bool        animDamageBR = false;

    auto populateBorderColors = [](SCornerSpec& spec, SBorderAnimState& anim, const PHLWINDOW& win, bool& requestDamage) {
        const bool isActive   = Desktop::focusState() && Desktop::focusState()->isWindowActive(win);
        const auto targetGrad = resolveWindowBorderGradient(win, isActive);
        const float lerpT     = updateBorderAnimState(anim, win, targetGrad, requestDamage);

        spec.isActive    = isActive;
        spec.windowAlpha = std::clamp(win->presentation().alphaTotal(), 0.f, 1.f);

        const float wPx          = std::max(1.f, static_cast<float>(spec.outerBoxPx.w));
        const float hPx          = std::max(1.f, static_cast<float>(spec.outerBoxPx.h));
        const float R            = std::min(spec.radiusPx, std::min(wPx * 0.5f, hPx * 0.5f));
        const float sampleOffset = spec.borderPx * 0.5f;
        const float pastCorner   = R + 2.f;

        const float vNormX = spec.isRight ? ((wPx - sampleOffset) / wPx) : (sampleOffset / wPx);
        const float vNormY = (hPx - pastCorner) / hPx;
        const float hNormX = spec.isRight ? ((wPx - pastCorner) / wPx) : (pastCorner / wPx);
        const float hNormY = (hPx - sampleOffset) / hPx;

        spec.borderColV = evalAnimatedBorderColor(anim, lerpT, vNormX, vNormY);
        spec.borderColH = evalAnimatedBorderColor(anim, lerpT, hNormX, hNormY);
    };

    if (!candidates.empty()) {
        double maxBottom = -1e9;
        for (const auto& c : candidates)
            maxBottom = std::max(maxBottom, c.outerBox.y + c.outerBox.h);

        const SCandidate* blCand = nullptr;
        const SCandidate* brCand = nullptr;
        double            minL   = 1e9;
        double            maxR   = -1e9;

        for (const auto& c : candidates) {
            if ((c.outerBox.y + c.outerBox.h) < maxBottom - 2.0)
                continue;

            if (c.outerBox.x < minL) {
                minL   = c.outerBox.x;
                blCand = &c;
            }
            if ((c.outerBox.x + c.outerBox.w) > maxR) {
                maxR   = c.outerBox.x + c.outerBox.w;
                brCand = &c;
            }
        }

        if (blCand) {
            const float gapL   = std::max(0.f, static_cast<float>((blCand->outerBox.x - monBox.x) * scale));
            const float gapB   = std::max(0.f, static_cast<float>(((monBox.y + monBox.h) - (blCand->outerBox.y + blCand->outerBox.h)) * scale));
            const float radius = std::max(0.f, displayBLPx - std::max(gapL, gapB)) * insetScale;
            if (radius > 0.5f) {
                const double x0 = std::round((blCand->outerBox.x - monBox.x) * scale);
                const double y0 = std::round((blCand->outerBox.y - monBox.y) * scale);
                const double x1 = std::round((blCand->outerBox.x + blCand->outerBox.w - monBox.x) * scale);
                const double y1 = std::round((blCand->outerBox.y + blCand->outerBox.h - monBox.y) * scale);
                newBL.window     = blCand->window;
                newBL.outerBoxPx = CBox{x0, y0, x1 - x0, y1 - y0};
                newBL.radiusPx   = radius;
                newBL.borderPx   = std::round(blCand->borderL * scale);
                newBL.power      = power;
                newBL.isRight    = false;
                newBL.valid      = true;
                populateBorderColors(newBL, st.animBL, blCand->window, animDamageBL);
            }
        }

        if (brCand) {
            const float gapR   = std::max(0.f, static_cast<float>(((monBox.x + monBox.w) - (brCand->outerBox.x + brCand->outerBox.w)) * scale));
            const float gapB   = std::max(0.f, static_cast<float>(((monBox.y + monBox.h) - (brCand->outerBox.y + brCand->outerBox.h)) * scale));
            const float radius = std::max(0.f, displayBRPx - std::max(gapR, gapB)) * insetScale;
            if (radius > 0.5f) {
                const double x0 = std::round((brCand->outerBox.x - monBox.x) * scale);
                const double y0 = std::round((brCand->outerBox.y - monBox.y) * scale);
                const double x1 = std::round((brCand->outerBox.x + brCand->outerBox.w - monBox.x) * scale);
                const double y1 = std::round((brCand->outerBox.y + brCand->outerBox.h - monBox.y) * scale);
                newBR.window     = brCand->window;
                newBR.outerBoxPx = CBox{x0, y0, x1 - x0, y1 - y0};
                newBR.radiusPx   = radius;
                newBR.borderPx   = std::round(brCand->borderL * scale);
                newBR.power      = power;
                newBR.isRight    = true;
                newBR.valid      = true;
                populateBorderColors(newBR, st.animBR, brCand->window, animDamageBR);
            }
        }
    }

    if (!newBL.valid)
        st.animBL.initialized = false;
    if (!newBR.valid)
        st.animBR.initialized = false;

    auto colorDiffers = [](const CHyprColor& a, const CHyprColor& b) {
        return std::fabs(a.r - b.r) > 0.002 || std::fabs(a.g - b.g) > 0.002 ||
               std::fabs(a.b - b.b) > 0.002 || std::fabs(a.a - b.a) > 0.002;
    };

    auto specsChanged = [&](const SCornerSpec& a, const SCornerSpec& b) {
        if (a.valid != b.valid)
            return true;
        if (!a.valid)
            return false;
        return a.window.lock() != b.window.lock() ||
               a.isActive != b.isActive ||
               std::fabs(a.windowAlpha - b.windowAlpha) > 0.002f ||
               colorDiffers(a.borderColV, b.borderColV) ||
               colorDiffers(a.borderColH, b.borderColH) ||
               std::fabs(a.radiusPx - b.radiusPx) > 0.25f ||
               std::fabs(a.borderPx - b.borderPx) > 0.25f ||
               std::fabs(a.power - b.power) > 0.002f ||
               std::fabs(a.outerBoxPx.x - b.outerBoxPx.x) > 0.5 ||
               std::fabs(a.outerBoxPx.y - b.outerBoxPx.y) > 0.5 ||
               std::fabs(a.outerBoxPx.w - b.outerBoxPx.w) > 0.5 ||
               std::fabs(a.outerBoxPx.h - b.outerBoxPx.h) > 0.5;
    };

    auto cornerGlobalBox = [&](const SCornerSpec& s) -> CBox {
        if (!s.valid)
            return {};
        const double pad   = (s.radiusPx + 8.0) / scale;
        const double bleed = 4.0 / scale;
        const double gx    = monBox.x + (s.isRight
                                             ? ((s.outerBoxPx.x + s.outerBoxPx.w) / scale - pad)
                                             : (s.outerBoxPx.x / scale - bleed));
        const double gy    = monBox.y + (s.outerBoxPx.y + s.outerBoxPx.h) / scale - pad;
        return CBox{gx, gy, pad + bleed, pad + bleed};
    };

    if (specsChanged(st.bl, newBL) || animDamageBL) {
        if (st.prevDamageBL.w > 0)
            g_pHyprRenderer->damageBox(st.prevDamageBL);
        st.bl           = newBL;
        st.prevDamageBL = cornerGlobalBox(newBL);
        if (st.prevDamageBL.w > 0)
            g_pHyprRenderer->damageBox(st.prevDamageBL);
    }

    if (specsChanged(st.br, newBR) || animDamageBR) {
        if (st.prevDamageBR.w > 0)
            g_pHyprRenderer->damageBox(st.prevDamageBR);
        st.br           = newBR;
        st.prevDamageBR = cornerGlobalBox(newBR);
        if (st.prevDamageBR.w > 0)
            g_pHyprRenderer->damageBox(st.prevDamageBR);
    }
}

CHyprSignalListener        g_preRenderListener;
CHyprSignalListener        g_renderStageListener;
CHyprSignalListener        g_monitorAddedListener;
CHyprSignalListener        g_monitorRemovedListener;
CHyprSignalListener        g_windowActiveListener;
CHyprSignalListener        g_windowUpdateRulesListener;
CHyprSignalListener        g_windowUrgentListener;
CHyprSignalListener        g_workspaceActiveListener;
CHyprSignalListener        g_configReloadedListener;
SP<IPC::Socket1::SCommand> g_ctlCommand;

std::string buildStatusReport() {
    std::ostringstream oss;
    oss << std::fixed << std::setprecision(3);
    oss << "proled-corners v0.3.0 (direct-gradient pass-element mode):\n";
    for (const auto& [name, info] : g_panelCache) {
        oss << "  panel[" << name << "]: " << info.panelWidth << "x" << info.panelHeight
            << " radiusBL=" << info.radiusBL << " radiusBR=" << info.radiusBR
            << " power=" << info.power << "\n";
    }
    for (const auto& [name, st] : g_monitorStates) {
        oss << "  mon[" << name << "]: draws=" << st.drawCalls
            << " bgFound=" << (st.lastBgFound ? 1 : 0)
            << " bgExt=" << (st.lastBgExternal ? 1 : 0)
            << " offloadFB=" << (st.lastOffloadedFB ? 1 : 0) << "\n";
        auto dumpSpec = [&](const char* label, const SCornerSpec& s) {
            if (!s.valid)
                return;
            oss << "    " << label << " win=" << s.window.lock().get()
                << " active=" << (s.isActive ? 1 : 0)
                << " r=" << s.radiusPx << "px border=" << s.borderPx << "px"
                << " power=" << s.power
                << " alpha=" << s.windowAlpha
                << " colV=(" << s.borderColV.r << "," << s.borderColV.g << "," << s.borderColV.b << "," << s.borderColV.a << ")"
                << " colH=(" << s.borderColH.r << "," << s.borderColH.g << "," << s.borderColH.b << "," << s.borderColH.a << ")"
                << " outerPx=[" << s.outerBoxPx.x << "," << s.outerBoxPx.y
                << " " << s.outerBoxPx.w << "x" << s.outerBoxPx.h << "]\n";
        };
        dumpSpec("BL", st.bl);
        dumpSpec("BR", st.br);
    }
    return oss.str();
}

} // namespace

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    PHANDLE = handle;

    const std::string HASH        = __hyprland_api_get_hash();
    const std::string CLIENT_HASH = __hyprland_api_get_client_hash();
    if (HASH != CLIENT_HASH) {
        HyprlandAPI::addNotification(PHANDLE, "[proled-corners] Hyprland version mismatch — rebuild plugin", CHyprColor{1.0, 0.2, 0.2, 1.0}, 5000);
        throw std::runtime_error("[proled-corners] Version mismatch");
    }

    g_panelCache.clear();
    g_monitorStates.clear();

    g_cfgActiveBorder        = std::make_unique<CConfigValue<Config::IComplexConfigValue>>("general:col.active_border");
    g_cfgInactiveBorder      = std::make_unique<CConfigValue<Config::IComplexConfigValue>>("general:col.inactive_border");
    g_cfgGroupActiveBorder   = std::make_unique<CConfigValue<Config::IComplexConfigValue>>("group:col.border_active");
    g_cfgGroupInactiveBorder = std::make_unique<CConfigValue<Config::IComplexConfigValue>>("group:col.border_inactive");
    g_cfgRoundingPower       = std::make_unique<CConfigValue<Hyprlang::FLOAT>>("decoration:rounding_power");

    g_preRenderListener = Event::bus()->m_events.render.pre.listen([](PHLMONITOR monitor) {
        computeMonitorCorners(monitor);
    });

    g_renderStageListener = Event::bus()->m_events.render.stage.listen([](const Event::SRenderStageEvent& ev) {
        if (ev.stage != RENDER_POST_WINDOW || !ev.monitor || !ev.context.has_value())
            return;

        auto& ctx = ev.context->get();
        if (ctx.m_renderingSnapshot)
            return;

        const auto win = ctx.m_data.currentWindow.lock();
        if (!win)
            return;

        auto it = g_monitorStates.find(ev.monitor->m_name);
        if (it == g_monitorStates.end())
            return;

        auto&      st        = it->second;
        const bool isCapture = ctx.m_renderingCapture;

        if (st.bl.valid && (isCapture || !st.blEmittedThisFrame) && st.bl.window.lock() == win) {
            if (!isCapture)
                st.blEmittedThisFrame = true;
            Render::IHyprRenderer::addPassElement(ctx, makeUnique<CCornerPatchPassElement>(ev.monitor, st.bl));
        }
        if (st.br.valid && (isCapture || !st.brEmittedThisFrame) && st.br.window.lock() == win) {
            if (!isCapture)
                st.brEmittedThisFrame = true;
            Render::IHyprRenderer::addPassElement(ctx, makeUnique<CCornerPatchPassElement>(ev.monitor, st.br));
        }
    });

    g_windowActiveListener = Event::bus()->m_events.window.active.listen([](PHLWINDOW, Desktop::eFocusReason) {
        damageAllCorners();
    });

    g_windowUpdateRulesListener = Event::bus()->m_events.window.updateRules.listen([](PHLWINDOW) {
        damageAllCorners();
    });

    g_windowUrgentListener = Event::bus()->m_events.window.urgent.listen([](PHLWINDOW) {
        damageAllCorners();
    });

    g_workspaceActiveListener = Event::bus()->m_events.workspace.active.listen([](PHLWORKSPACE) {
        damageAllCorners();
    });

    g_configReloadedListener = Event::bus()->m_events.config.reloaded.listen([]() {
        damageAllCorners();
    });

    g_monitorAddedListener = Event::bus()->m_events.monitor.added.listen([](PHLMONITOR) {
        g_panelCache.clear();
    });

    g_monitorRemovedListener = Event::bus()->m_events.monitor.removed.listen([](PHLMONITOR) {
        g_panelCache.clear();
    });

    g_ctlCommand = HyprlandAPI::registerHyprCtlCommand(PHANDLE, IPC::Socket1::SCommand{
        .name    = "proled-corners",
        .match   = IPC::Socket1::COMMAND_MATCH_EXACT,
        .handler = [](const IPC::Socket1::SRequest&) -> IPC::Socket1::SResponse {
            return IPC::Socket1::SResponse{buildStatusReport()};
        },
    });

    return {
        .name        = "proled-corners",
        .description = "Rounds only the outer bottom corners of the bottom-left and bottom-right tiled windows to match the display's physical corner radius.",
        .author      = "local",
        .version     = "0.3.0",
    };
}

APICALL EXPORT void PLUGIN_EXIT() {
    if (g_ctlCommand) {
        HyprlandAPI::unregisterHyprCtlCommand(PHANDLE, g_ctlCommand);
        g_ctlCommand.reset();
    }
    g_preRenderListener.reset();
    g_renderStageListener.reset();
    g_windowActiveListener.reset();
    g_windowUpdateRulesListener.reset();
    g_windowUrgentListener.reset();
    g_workspaceActiveListener.reset();
    g_configReloadedListener.reset();
    g_monitorAddedListener.reset();
    g_monitorRemovedListener.reset();

    g_cfgActiveBorder.reset();
    g_cfgInactiveBorder.reset();
    g_cfgGroupActiveBorder.reset();
    g_cfgGroupInactiveBorder.reset();
    g_cfgRoundingPower.reset();

    if (g_pHyprRenderer)
        damageAllCorners();

    g_monitorStates.clear();
    g_panelCache.clear();

    if (Render::GL::g_pHyprOpenGL) {
        Render::GL::g_pHyprOpenGL->makeEGLCurrent();
        g_gl.destroy();
    }
}
