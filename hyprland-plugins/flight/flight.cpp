#define protected public
#include <hyprland/src/render/Renderer.hpp>
#undef protected
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/Compositor.hpp>
#include <hyprland/src/desktop/state/WindowState.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/desktop/view/window/WindowEffectsController.hpp>
#include <hyprland/src/desktop/view/window/WindowPresentation.hpp>
#include <hyprland/src/render/transformer/TransformerList.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/desktop/view/WLSurface.hpp>
#include <hyprland/src/protocols/core/Compositor.hpp>
#include <hyprland/src/managers/SessionLockManager.hpp>
#include <hyprland/src/helpers/time/Time.hpp>
#include <hyprland/src/managers/eventLoop/EventLoopManager.hpp>
#include <hyprland/src/managers/eventLoop/EventLoopTimer.hpp>
#include <hyprland/src/config/lua/bindings/LuaBindingsInternal.hpp>
#include <hyprland/src/desktop/view/LayerSurface.hpp>
#include <hyprland/src/managers/fullscreen/FullscreenController.hpp>

extern "C" {
#include <lua.h>
#include <lauxlib.h>
}

namespace {

HANDLE              g_handle = nullptr;
CHyprSignalListener g_stage;
SP<CEventLoopTimer>  g_watch;
Vector2D            g_screen;
std::vector<PHLLSREF> g_uncovered;

constexpr auto      OWNER_SILENCE = std::chrono::seconds(3);

class CFlight : public Render::IWindowTransformer {
  public:
    CFlight(PHLWINDOWREF window) : m_window(window) {}

    PHLWINDOWREF m_window;
    CBox         m_target;
    float        m_alpha = 1.F;
    int          m_order = 0;
    bool         m_on   = false;
    bool         m_late = false;

    std::vector<CHyprSignalListener> m_commits;

    void redrawOnCommit() {
        m_commits.clear();
        const auto w = m_window.lock();
        if (!w || !w->wlSurface() || !w->wlSurface()->resource())
            return;
        w->wlSurface()->resource()->breadthfirst(
            [this](SP<CWLSurfaceResource> surface, const Vector2D&, void*) {
                m_commits.emplace_back(surface->m_events.commit.listen([this] {
                    if (m_on)
                        g_pHyprRenderer->damageBox(m_target.copy().expand(64));
                }));
            },
            nullptr);
    }

    struct SFrame {
        Vector2D extent;
        Vector2D scale;
    };

    std::optional<SFrame> frame() const {
        const auto w = m_window.lock();
        if (!w)
            return std::nullopt;
        const auto size = w->size(Desktop::View::IGeometric::GEOMETRIC_CURRENT);
        if (size.x < 1 || size.y < 1)
            return std::nullopt;
        return SFrame{
            .extent = w->position(Desktop::View::IGeometric::GEOMETRIC_CURRENT) - w->getFullWindowBoundingBox().pos(),
            .scale  = m_target.size() / size,
        };
    }

    static CBox place(const CBox& full, const SFrame& f, const Vector2D& origin) {
        return {origin.x - f.extent.x * f.scale.x, origin.y - f.extent.y * f.scale.y, full.w * f.scale.x, full.h * f.scale.y};
    }

    bool active() const override {
        return m_on;
    }

    bool allocatesOutputBuffer() const override {
        return false;
    }

    int priority() const override {
        return 100;
    }

    CBox transformedExtents(const CBox& currentBox) const override {
        if (!m_late)
            return {};
        const auto f = frame();
        return f ? place(currentBox, *f, m_target.pos() - g_screen) : currentBox;
    }

    CBox transformBoxForDamage(const CBox& currentBox) const override {
        const auto f = frame();
        return f ? place(currentBox, *f, m_target.pos()) : currentBox;
    }

    Render::SWindowTransformBuffer transform(Render::CRenderContext& ctx, const Render::SWindowTransformBuffer& in, const Render::SWindowTransformContext& context) override {
        const auto f   = frame();
        const auto mon = context.monitor.lock();
        if (!f || !mon || !in.framebuffer)
            return in;
        const double   S      = mon->m_scale;
        const Vector2D origin = (m_target.pos() - mon->m_position) * S;
        const Vector2D window = (context.currentBox.pos() + f->extent) * S;
        return {
            .framebuffer = in.framebuffer,
            .box         = {origin.x + (in.box.x - window.x) * f->scale.x, origin.y + (in.box.y - window.y) * f->scale.y, in.box.w * f->scale.x, in.box.h * f->scale.y},
        };
    }
};

static CFlight* flightOf(const PHLWINDOW& w) {
    return w->effects().transformers()->get<CFlight>();
}

static void damageTarget(const CBox& target) {
    g_pHyprRenderer->damageBox(target.copy().expand(64));
}

static void land(const PHLWINDOW& w) {
    const auto f = flightOf(w);
    if (!f)
        return;
    g_pHyprRenderer->damageWindow(w, true);
    damageTarget(f->m_target);
    f->m_on = false;
    w->effects().transformers()->removeInactive();
    g_pHyprRenderer->damageWindow(w, true);
}

static void landAll() {
    for (auto const& w : Desktop::windowState()->windows())
        land(w);
}

static double field(lua_State* L, int table, const char* name, double fallback) {
    lua_getfield(L, table, name);
    const double v = lua_isnumber(L, -1) ? lua_tonumber(L, -1) : fallback;
    lua_pop(L, 1);
    return v;
}

static int luaShow(lua_State* L) {
    luaL_checktype(L, 1, LUA_TTABLE);
    std::vector<PHLWINDOW> shown;
    const auto             count = luaL_len(L, 1);
    for (lua_Integer i = 1; i <= count; i++) {
        lua_geti(L, 1, i);
        const int entry = lua_gettop(L);
        if (!lua_istable(L, entry))
            return luaL_error(L, "hl.plugin.flight.show: entry %d is not a table", sc<int>(i));
        lua_getfield(L, entry, "window");
        const auto w = Config::Lua::Bindings::Internal::windowFromLuaSelectorOrObject(L, lua_gettop(L), "hl.plugin.flight.show");
        lua_pop(L, 1);
        const CBox target = {field(L, entry, "x", 0), field(L, entry, "y", 0), field(L, entry, "w", 0), field(L, entry, "h", 0)};
        const auto alpha  = sc<float>(std::clamp(field(L, entry, "a", 1), 0.0, 1.0));
        lua_pop(L, 1);
        if (!w || target.w < 1 || target.h < 1)
            continue;
        auto f = flightOf(w);
        if (!f)
            f = w->effects().transformers()->emplace<CFlight>(w);
        if (!f->m_on)
            g_pHyprRenderer->damageWindow(w, true);
        else if (f->m_target != target || f->m_alpha != alpha)
            damageTarget(f->m_target);
        if (!f->m_on || f->m_target != target || f->m_alpha != alpha)
            damageTarget(target);
        f->m_target = target;
        f->m_alpha  = alpha;
        f->m_order  = sc<int>(shown.size());
        f->m_on     = true;
        shown.push_back(w);
    }
    for (auto const& w : Desktop::windowState()->windows()) {
        const auto f = flightOf(w);
        if (f && f->m_on && std::ranges::find(shown, w) == shown.end())
            land(w);
    }
    if (!g_watch) {
        g_watch = makeShared<CEventLoopTimer>(std::nullopt, [](SP<CEventLoopTimer>, void*) { landAll(); }, nullptr);
        g_pEventLoopManager->addTimer(g_watch);
    }
    g_watch->updateTimeout(shown.empty() ? std::nullopt : std::optional<Time::steady_dur>{OWNER_SILENCE});
    return 0;
}

static void uncover(const PHLMONITOR& monitor) {
    using namespace Desktop::View;
    const auto full = Fullscreen::controller()->getFullscreenWindow(monitor, true);
    const auto f    = full ? flightOf(full) : nullptr;
    const bool away = f && f->m_on;
    for (auto const& ref : monitor->m_layerSurfaceLayers[2]) {
        const auto ls = ref.lock();
        if (!ls)
            continue;
        const auto ours = std::ranges::find(g_uncovered, ref);
        if (away && !(ls->m_flags & LAYER_FLAG_ABOVE_FULLSCREEN)) {
            ls->m_flags |= LAYER_FLAG_ABOVE_FULLSCREEN;
            ls->alpha().get(LS_ALPHA_FADE)->setValueAndWarp(1.F);
            if (ours == g_uncovered.end())
                g_uncovered.push_back(ref);
        } else if (!away && ours != g_uncovered.end()) {
            g_uncovered.erase(ours);
            ls->m_flags &= ~LAYER_FLAG_ABOVE_FULLSCREEN;
            ls->alpha().get(LS_ALPHA_FADE)->setValueAndWarp(ls->isHiddenByFullscreen(monitor) ? 0.F : 1.F);
        }
    }
    std::erase_if(g_uncovered, [](const auto& ref) { return ref.expired(); });
}

static void onStage(const Event::SRenderStageEvent& e) {
    if (e.stage != RENDER_PRE && e.stage != RENDER_LAST_MOMENT)
        return;
    if (e.stage == RENDER_PRE && e.monitor)
        uncover(e.monitor);
    if (e.stage == RENDER_PRE && e.monitor && e.monitor->m_solitaryClient) {
        const auto f = flightOf(e.monitor->m_solitaryClient.lock());
        if (f && f->m_on)
            e.monitor->m_solitaryClient.reset();
    }
    std::vector<std::pair<CFlight*, PHLWINDOW>> late;
    for (auto const& w : Desktop::windowState()->windows()) {
        const auto f = flightOf(w);
        if (!f || !f->m_on)
            continue;
        if (e.stage == RENDER_PRE) {
            f->m_late = false;
            continue;
        }
        if (!e.context || !e.monitor || !w->mapped() || g_pSessionLockManager->isSessionLocked())
            continue;
        if (f->m_target.copy().expand(64).intersection(CBox{e.monitor->m_position, e.monitor->m_size}).empty())
            continue;
        late.emplace_back(f, w);
    }
    std::ranges::sort(late, {}, [](const auto& p) { return p.first->m_order; });
    if (!late.empty())
        g_screen = e.monitor->m_position;
    for (auto const& [f, w] : late) {
        f->m_late = true;
        Render::SWindowRenderPresentation presentation;
        presentation.alpha = f->m_alpha;
        g_pHyprRenderer->renderWindow(e.context->get(), w, e.monitor, presentation, Time::steadyNow(), true, Render::RENDER_PASS_MAIN);
        f->redrawOnCommit();
    }
}

}

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    g_handle = handle;
    if (std::string_view{__hyprland_api_get_hash()} != __hyprland_api_get_client_hash())
        throw std::runtime_error("flight: built for a different Hyprland");
    HyprlandAPI::addLuaFunction(handle, "flight", "show", luaShow);
    g_stage = Event::bus()->m_events.render.stage.listen([](const Event::SRenderStageEvent& e) { onStage(e); });
    return {"flight", "Draws windows scaled into given boxes, above the layers", "expertbook-tweaks", "1"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    g_stage.reset();
    if (g_watch)
        g_pEventLoopManager->removeTimer(g_watch);
    g_watch.reset();
    landAll();
}
