// hyprcube: PowerPoint-style 3D cube transition between workspaces.
//
// Hyprland only offers 2D slide/fade workspace animations, so this plugin does
// the transition itself. Every normal frame the finished image is copied into a
// snapshot texture (the "outgoing" face). Hyprland repaints only what changed, so
// after one full frame just the damaged regions are copied, which keeps the
// snapshot whole. When the active workspace changes, the following frames copy
// the live image of the new workspace into a second texture (the "incoming"
// face) and replace the frame with two faces of a cube rotating about its
// vertical axis under a perspective projection. The stone sound from the meme
// starts together with the rotation.
#define WLR_USE_UNSTABLE

#include <sys/wait.h>
#include <cstdio>
#include <cstdlib>
#include <unistd.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <string>
#include <unordered_map>

#include <hyprland/src/desktop/Workspace.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/managers/eventLoop/EventLoopManager.hpp>
#include <hyprland/src/output/Monitor.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/render/OpenGL.hpp>
#include <hyprland/src/render/Renderer.hpp>
#include <hyprland/src/render/gl/GLFramebuffer.hpp>
#include <hyprland/src/render/pass/PassElement.hpp>
#include <hyprland/src/state/MonitorState.hpp>

#ifndef CUBE_DURATION_MS
#define CUBE_DURATION_MS 1400
#endif
#ifndef CUBE_PLAYER
#define CUBE_PLAYER ""
#endif
#ifndef CUBE_SOUND
#define CUBE_SOUND ""
#endif
#ifndef CUBE_FALLBACK_ANIMATION
#define CUBE_FALLBACK_ANIMATION "workspaces, 1, 4, default, slide"
#endif
#ifndef CUBE_DEPTH
#define CUBE_DEPTH 1.6
#endif

using namespace Render::GL;
using Clock = std::chrono::steady_clock;

namespace {

    struct SMonitorState {
        SP<CGLFramebuffer> outgoing;
        SP<CGLFramebuffer> incoming;
        Vector2D           size;
        uint32_t           format     = 0;
        bool               haveSnap     = false; // outgoing holds a complete, current image
        bool               haveIncoming = false; // incoming holds a complete image of the new workspace
        bool               animating    = false;
        float              direction  = 1.F; // +1: new workspace enters from the right
        Clock::time_point  start;
        WORKSPACEID        lastWs = WORKSPACE_INVALID;
    };

    std::unordered_map<std::string, SMonitorState> g_state;

    CHyprSignalListener g_workspaceListener;
    CHyprSignalListener g_renderListener;
    CHyprSignalListener g_reloadListener;
    bool                g_enabled = true;
    HANDLE              PHANDLE = nullptr;

    struct SGL {
        GLuint program = 0;
        GLuint vao     = 0;
        GLuint vbo     = 0;
        GLint  locTex  = -1;
        GLint  locShade = -1;
        bool   ready   = false;
    } g_gl;

    constexpr const char* VERT = R"(#version 300 es
layout(location = 0) in vec4 inPos;
layout(location = 1) in vec2 inUV;
out vec2 vUV;
void main() {
    gl_Position = inPos;
    vUV         = inUV;
}
)";

    constexpr const char* FRAG = R"(#version 300 es
precision highp float;
in vec2 vUV;
uniform sampler2D tex;
uniform float shade;
out vec4 fragColor;
void main() {
    fragColor = vec4(texture(tex, vUV).rgb * shade, 1.0);
}
)";

    GLuint compile(GLenum type, const char* src) {
        GLuint s = glCreateShader(type);
        glShaderSource(s, 1, &src, nullptr);
        glCompileShader(s);
        GLint ok = 0;
        glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
        if (!ok) {
            char log[512];
            glGetShaderInfoLog(s, sizeof(log), nullptr, log);
            Log::logger->log(Log::ERR, "[hyprcube] shader compile failed: {}", log);
            glDeleteShader(s);
            return 0;
        }
        return s;
    }

    bool initGL() {
        if (g_gl.ready)
            return true;

        GLuint vs = compile(GL_VERTEX_SHADER, VERT);
        GLuint fs = compile(GL_FRAGMENT_SHADER, FRAG);
        if (!vs || !fs)
            return false;

        g_gl.program = glCreateProgram();
        glAttachShader(g_gl.program, vs);
        glAttachShader(g_gl.program, fs);
        glLinkProgram(g_gl.program);
        glDeleteShader(vs);
        glDeleteShader(fs);

        GLint ok = 0;
        glGetProgramiv(g_gl.program, GL_LINK_STATUS, &ok);
        if (!ok) {
            Log::logger->log(Log::ERR, "[hyprcube] program link failed");
            return false;
        }

        g_gl.locTex   = glGetUniformLocation(g_gl.program, "tex");
        g_gl.locShade = glGetUniformLocation(g_gl.program, "shade");

        glGenVertexArrays(1, &g_gl.vao);
        glGenBuffers(1, &g_gl.vbo);
        glBindVertexArray(g_gl.vao);
        glBindBuffer(GL_ARRAY_BUFFER, g_gl.vbo);
        glBufferData(GL_ARRAY_BUFFER, sizeof(float) * 6 * 4, nullptr, GL_DYNAMIC_DRAW);
        glEnableVertexAttribArray(0);
        glVertexAttribPointer(0, 4, GL_FLOAT, GL_FALSE, sizeof(float) * 6, (void*)0);
        glEnableVertexAttribArray(1);
        glVertexAttribPointer(1, 2, GL_FLOAT, GL_FALSE, sizeof(float) * 6, (void*)(sizeof(float) * 4));
        g_gl.ready = true;
        return true;
    }

    void ensureBuffers(SMonitorState& s, const SP<Render::IFramebuffer>& fb) {
        if (s.outgoing && s.incoming && s.size == fb->m_size && s.format == fb->m_drmFormat)
            return;

        s.outgoing = makeShared<CGLFramebuffer>("hyprcube-outgoing");
        s.incoming = makeShared<CGLFramebuffer>("hyprcube-incoming");
        s.outgoing->alloc(fb->m_size.x, fb->m_size.y, fb->m_drmFormat);
        s.incoming->alloc(fb->m_size.x, fb->m_size.y, fb->m_drmFormat);
        s.size         = fb->m_size;
        s.format       = fb->m_drmFormat;
        s.haveSnap     = false;
        s.haveIncoming = false;
    }

    // Hyprland only repaints the damaged part of a frame, so the rest of the
    // buffer it renders into is whatever was there before, not necessarily the
    // image on screen. A copy is only trustworthy where the frame was repainted.
    bool fullyDamaged(const Vector2D& size) {
        CRegion rest = CRegion(CBox{0, 0, size.x, size.y});
        rest.subtract(g_pHyprRenderer->m_renderData.damage);
        return rest.empty();
    }

    // Copies the image being rendered into one of the plugin's framebuffers.
    // With `onlyDamaged` just the repainted regions are copied, so an image
    // that was complete once stays complete as small changes arrive.
    void copyCurrentTo(const SP<CGLFramebuffer>& dst, const SP<Render::IFramebuffer>& cur, bool onlyDamaged = false) {
        const auto SRC = dynamic_cast<CGLFramebuffer*>(cur.get());
        if (!SRC)
            return;

        const GLint W = cur->m_size.x, H = cur->m_size.y;
        glBindFramebuffer(GL_READ_FRAMEBUFFER, SRC->getFBID());
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, dst->getFBID());
        if (onlyDamaged) {
            // The scissor does the clipping, and Hyprland's own scissor helper
            // takes care of the monitor's orientation.
            for (const auto& r : g_pHyprRenderer->m_renderData.damage.getRects()) {
                pixman_box32 box = r;
                g_pHyprOpenGL->scissor(&box);
                glBlitFramebuffer(0, 0, W, H, 0, 0, W, H, GL_COLOR_BUFFER_BIT, GL_NEAREST);
            }
            g_pHyprOpenGL->scissor(nullptr);
        } else {
            g_pHyprOpenGL->scissor(nullptr);
            glBlitFramebuffer(0, 0, W, H, 0, 0, W, H, GL_COLOR_BUFFER_BIT, GL_NEAREST);
        }
        glBindFramebuffer(GL_FRAMEBUFFER, SRC->getFBID());
    }

    float easeInOut(float t) {
        return t < 0.5F ? 4.F * t * t * t : 1.F - std::pow(-2.F * t + 2.F, 3.F) / 2.F;
    }

    struct SVertex {
        float x, y, z, w, u, v;
    };

    // One face of the cube. `rightFace` selects the face that starts on the right
    // side of the cube; the other is the one that starts facing the viewer.
    // Geometry is built for a cube that turns towards the left and mirrored for
    // the opposite direction. Units are pixels, the cube is W wide and W deep and
    // turns around the vertical axis at z = -W / 2, so that at angle 0 the front
    // face is exactly the screen.
    void drawFace(bool rightFace, float angle, float dir, float W, float H, GLuint tex, float shade) {
        const float C = std::cos(angle), S = std::sin(angle);
        const float D = CUBE_DEPTH * W;

        SVertex verts[4];
        int     i = 0;
        // triangle strip order: (u0,v0) (u1,v0) (u0,v1) (u1,v1)
        for (int vy = 0; vy < 2; ++vy) {
            for (int ux = 0; ux < 2; ++ux) {
                const float u = ux, v = vy;
                float       xl, zl;
                if (!rightFace) {
                    xl = (u - 0.5F) * W;
                    zl = W / 2.F;
                } else {
                    xl = W / 2.F;
                    zl = W / 2.F - u * W;
                }
                float x = xl * C - zl * S;
                float z = xl * S + zl * C - W / 2.F;
                float y = (v - 0.5F) * H;

                float uu = u;
                if (dir < 0.F) {
                    x  = -x;
                    uu = 1.F - u;
                }

                const float w = (D - z) / D;
                verts[i++]    = {x / (W / 2.F), y / (H / 2.F), 0.F, w, uu, v};
            }
        }

        glBindBuffer(GL_ARRAY_BUFFER, g_gl.vbo);
        glBufferSubData(GL_ARRAY_BUFFER, 0, sizeof(verts), verts);
        glActiveTexture(GL_TEXTURE0);
        glBindTexture(GL_TEXTURE_2D, tex);
        glUniform1i(g_gl.locTex, 0);
        glUniform1f(g_gl.locShade, shade);
        glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
    }

    void requestFrame(const std::string& name);

    class CSnapshotElement : public IPassElement {
      public:
        std::vector<UP<IPassElement>> draw() override {
            const auto MON = g_pHyprRenderer->m_renderData.pMonitor.lock();
            const auto CUR = g_pHyprRenderer->m_renderData.currentFB;
            if (!MON || !CUR || !CUR->isAllocated())
                return {};

            auto& s = g_state[MON->m_name];
            ensureBuffers(s, CUR);
            if (fullyDamaged(MON->m_transformedSize)) {
                copyCurrentTo(s.outgoing, CUR);
                s.haveSnap = true;
            } else if (s.haveSnap)
                copyCurrentTo(s.outgoing, CUR, true);
            else
                requestFrame(MON->m_name); // no complete image yet: ask for a full repaint
            return {};
        }
        bool                needsLiveBlur() override { return false; }
        bool                needsPrecomputeBlur() override { return false; }
        bool                undiscardable() override { return true; }
        bool                disableSimplification() override { return true; }
        std::optional<CBox> boundingBox() override { return std::nullopt; }
        ePassElementType    type() override { return EK_CUSTOM; }
        const char*         passName() override { return "hyprcube-snapshot"; }
    };

    class CCubeElement : public IPassElement {
      public:
        explicit CCubeElement(float progress) : m_progress(progress) {}

        std::vector<UP<IPassElement>> draw() override {
            const auto MON = g_pHyprRenderer->m_renderData.pMonitor.lock();
            const auto CUR = g_pHyprRenderer->m_renderData.currentFB;
            if (!MON || !CUR || !CUR->isAllocated() || !initGL())
                return {};

            auto& s = g_state[MON->m_name];
            ensureBuffers(s, CUR);
            if (!s.haveSnap)
                return {};

            // The frame as Hyprland rendered it is the new workspace, live. Only
            // a fully repainted frame is the whole workspace; until one arrives
            // the cube keeps showing the outgoing face flat, which is exactly
            // what was on screen.
            if (fullyDamaged(MON->m_transformedSize)) {
                copyCurrentTo(s.incoming, CUR);
                s.haveIncoming = true;
            }

            GLint prevProgram = 0, prevVAO = 0, prevArrayBuf = 0, prevTex = 0, prevActive = 0;
            GLint prevViewport[4];
            glGetIntegerv(GL_CURRENT_PROGRAM, &prevProgram);
            glGetIntegerv(GL_VERTEX_ARRAY_BINDING, &prevVAO);
            glGetIntegerv(GL_ARRAY_BUFFER_BINDING, &prevArrayBuf);
            glGetIntegerv(GL_ACTIVE_TEXTURE, &prevActive);
            glActiveTexture(GL_TEXTURE0);
            glGetIntegerv(GL_TEXTURE_BINDING_2D, &prevTex);
            glGetIntegerv(GL_VIEWPORT, prevViewport);

            const float W = s.size.x, H = s.size.y;
            g_pHyprOpenGL->scissor(nullptr);
            g_pHyprOpenGL->blend(false);
            glViewport(0, 0, W, H);
            glDisable(GL_DEPTH_TEST);
            glDisable(GL_CULL_FACE);
            glClearColor(0.02F, 0.02F, 0.025F, 1.F);
            glClear(GL_COLOR_BUFFER_BIT);

            glUseProgram(g_gl.program);
            glBindVertexArray(g_gl.vao);

            const float PROGRESS = s.haveIncoming ? m_progress : 0.F;
            const float ANGLE    = PROGRESS * float(M_PI) / 2.F;
            // The face turning away darkens, the one coming into view brightens.
            const float OUTSHADE = 1.F - 0.55F * PROGRESS;
            const float INSHADE  = 0.45F + 0.55F * PROGRESS;
            // Depth testing is off, so the nearer face has to be drawn last. The
            // outgoing face is nearer until the cube has turned 45 degrees, then
            // the incoming one is.
            const bool INCOMING_NEARER = ANGLE > float(M_PI) / 4.F;
            if (s.haveIncoming && !INCOMING_NEARER)
                drawFace(true, ANGLE, s.direction, W, H, s.incoming->getTexture()->m_texID, INSHADE);
            drawFace(false, ANGLE, s.direction, W, H, s.outgoing->getTexture()->m_texID, OUTSHADE);
            if (s.haveIncoming && INCOMING_NEARER)
                drawFace(true, ANGLE, s.direction, W, H, s.incoming->getTexture()->m_texID, INSHADE);

            glBindTexture(GL_TEXTURE_2D, prevTex);
            glActiveTexture(prevActive);
            glBindBuffer(GL_ARRAY_BUFFER, prevArrayBuf);
            glBindVertexArray(prevVAO);
            glUseProgram(prevProgram);
            glViewport(prevViewport[0], prevViewport[1], prevViewport[2], prevViewport[3]);
            return {};
        }
        bool                needsLiveBlur() override { return false; }
        bool                needsPrecomputeBlur() override { return false; }
        bool                undiscardable() override { return true; }
        bool                disableSimplification() override { return true; }
        std::optional<CBox> boundingBox() override { return std::nullopt; }
        ePassElementType    type() override { return EK_CUSTOM; }
        const char*         passName() override { return "hyprcube-cube"; }

      private:
        float m_progress = 0.F;
    };

    void playSound() {
        if (!*CUBE_PLAYER || !*CUBE_SOUND)
            return;

        // Detached twice so the player never becomes a zombie of the compositor.
        const pid_t PID = fork();
        if (PID == 0) {
            setsid();
            if (fork() == 0) {
                execl(CUBE_PLAYER, CUBE_PLAYER, CUBE_SOUND, nullptr);
                _exit(1);
            }
            _exit(0);
        } else if (PID > 0)
            waitpid(PID, nullptr, 0);
    }

    void requestFrame(const std::string& name) {
        g_pEventLoopManager->doLater([name] {
            for (const auto& m : State::monitorState()->monitors()) {
                if (m->m_name != name)
                    continue;
                g_pHyprRenderer->damageMonitor(m);
                m->scheduleFrame();
            }
        });
    }

    std::string stateFile() {
        const char* RT = getenv("XDG_RUNTIME_DIR");
        return std::string(RT ? RT : "/tmp") + "/hyprcube-state";
    }

    // The compositor's own workspace slide would move the incoming workspace
    // while it is being captured, so it is off while the cube is on and comes
    // back when the cube is off. Independent of animations:enabled, which keeps
    // governing every other animation (and the slide, once the cube is off).
    void applyState() {
        HyprlandAPI::invokeHyprctlCommand("keyword", std::string("animation ") + (g_enabled ? "workspaces, 0" : CUBE_FALLBACK_ANIMATION));
        if (FILE* f = fopen(stateFile().c_str(), "w")) {
            fputs(g_enabled ? "on\n" : "off\n", f);
            fclose(f);
        }
        // Nothing is captured while off, so what is held goes stale.
        if (!g_enabled)
            for (auto& [name, s] : g_state)
                s.animating = s.haveSnap = false;
    }

    SDispatchResult dispatchToggle(std::string arg) {
        if (arg == "on")
            g_enabled = true;
        else if (arg == "off")
            g_enabled = false;
        else
            g_enabled = !g_enabled;
        applyState();
        for (const auto& m : State::monitorState()->monitors())
            requestFrame(m->m_name);
        return {};
    }

    void onWorkspaceActive(PHLWORKSPACE ws) {
        if (!ws || ws->m_isSpecialWorkspace)
            return;
        const auto MON = ws->m_monitor.lock();
        if (!MON)
            return;

        auto& s = g_state[MON->m_name];
        if (g_enabled && s.lastWs != WORKSPACE_INVALID && s.lastWs != ws->m_id && s.haveSnap) {
            // Switching again mid-rotation: the workspace being turned towards
            // is what was last on screen, so it becomes the outgoing face.
            if (s.animating && s.haveIncoming)
                std::swap(s.outgoing, s.incoming);
            s.direction    = ws->m_id > s.lastWs ? 1.F : -1.F;
            s.animating    = true;
            s.haveIncoming = false;
            s.start        = Clock::now();
            playSound();
            requestFrame(MON->m_name);
        }
        s.lastWs = ws->m_id;
    }

    void onRenderStage(eRenderStage stage) {
        if (stage != RENDER_LAST_MOMENT || !g_enabled)
            return;

        const auto MON = g_pHyprRenderer->m_renderData.pMonitor.lock();
        if (!MON)
            return;

        auto& s = g_state[MON->m_name];
        if (s.animating) {
            const float T = std::chrono::duration<float, std::milli>(Clock::now() - s.start).count() / float(CUBE_DURATION_MS);
            if (T < 1.F) {
                g_pHyprRenderer->m_renderPass.add(makeUnique<CCubeElement>(easeInOut(std::clamp(T, 0.F, 1.F))));
                requestFrame(MON->m_name);
                return;
            }
            // The old image is of the workspace that was left. Take a new one
            // from a full repaint of this one.
            s.animating = false;
            s.haveSnap  = false;
            requestFrame(MON->m_name);
        }

        g_pHyprRenderer->m_renderPass.add(makeUnique<CSnapshotElement>());
    }
}

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    PHANDLE = handle;

    g_workspaceListener = Event::bus()->m_events.workspace.active.listen([](PHLWORKSPACE ws) { onWorkspaceActive(ws); });
    g_renderListener    = Event::bus()->m_events.render.stage.listen([](eRenderStage stage) { onRenderStage(stage); });
    g_reloadListener    = Event::bus()->m_events.config.reloaded.listen([] { applyState(); });
    HyprlandAPI::addDispatcherV2(PHANDLE, "hyprcube:toggle", dispatchToggle);
    applyState();

    return {"hyprcube", "PowerPoint-style 3D cube workspace transition", "djh", "0.1"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    g_workspaceListener.reset();
    g_renderListener.reset();
    g_reloadListener.reset();
    HyprlandAPI::removeDispatcher(PHANDLE, "hyprcube:toggle");
    g_enabled = false;
    applyState();
    unlink(stateFile().c_str());
    // The renderer keeps the last frame's pass elements until the next frame
    // begins. Ours must be destroyed now, while their code is still mapped:
    // left in place, the compositor segfaults on the first frame after unload.
    g_pHyprRenderer->m_renderPass.clear();
    g_state.clear();
}
