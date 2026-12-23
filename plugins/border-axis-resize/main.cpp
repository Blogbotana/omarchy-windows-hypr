#define WLR_USE_UNSTABLE

#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/ipc/s1/S1.hpp>
#include <hyprland/src/layout/LayoutManager.hpp>
#include <hyprland/src/layout/target/Target.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/desktop/view/window/WindowPresentation.hpp>
#include <hyprland/src/desktop/state/WindowState.hpp>
#include <hyprland/src/workspace/HLWorkspace.hpp>
#include <hyprland/src/output/Monitor.hpp>
#include <hyprland/src/state/MonitorState.hpp>
#include <hyprland/src/managers/input/InputManager.hpp>
#include <hyprland/src/render/Renderer.hpp>
#include <hyprland/src/render/Context.hpp>
#include <hyprland/src/render/pass/RectPassElement.hpp>
#include <hyprland/src/render/pass/BorderPassElement.hpp>
#include <hyprland/src/config/ConfigValue.hpp>
#include <hyprland/src/config/shared/complex/ComplexDataTypes.hpp>

#include <sys/stat.h>
#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <filesystem>
#include <format>
#include <fstream>
#include <optional>
#include <string>
#include <unordered_map>

inline HANDLE                      PHANDLE          = nullptr;
inline CFunctionHook*              g_pBeginDragHook = nullptr;
inline CFunctionHook*              g_pMoveMouseHook = nullptr;
inline CFunctionHook*              g_pEndDragHook   = nullptr;
inline SP<IPC::Socket1::SCommand>  g_pWinInsetsCmd  = nullptr;
inline CHyprSignalListener         g_renderListener;
inline CHyprSignalListener         g_moveWsListener;
inline CHyprSignalListener         g_closeListener;

using origBeginDragTarget_t = void (*)(Layout::CLayoutManager*, SP<Layout::ITarget>, eMouseBindMode, std::optional<Layout::eRectCorner>, bool);
using origMoveMouse_t       = void (*)(Layout::CLayoutManager*, const Vector2D&);
using origEndDragTarget_t   = bool (*)(Layout::CLayoutManager*);

struct SWindowInsets {
    double left   = 0.0;
    double top    = 0.0;
    double right  = 0.0;
    double bottom = 0.0;
};

struct SPendingMoveRestore {
    bool                active    = false;
    WP<Layout::ITarget> target;
    Vector2D            startMouse;
    double              rw        = 0.0;
    double              rh        = 0.0;
    bool                exclusive = false;
    std::string         stateFile;
};

struct SEdgeSnapDrag {
    bool                active          = false;
    WP<Layout::ITarget> target;
    Vector2D            startMouse;
    double              origX           = 0.0;
    double              origY           = 0.0;
    double              origW           = 0.0;
    double              origH           = 0.0;
    int64_t             origMon         = 0;
    bool                startedNearTop  = false;
    bool                leftTopStrip    = false;

    std::string         zone;       // "", "max", "L", "R", "TL", "TR", "BL", "BR"
    PHLMONITORREF       monitor;
    CBox                slotBox;    // Full work-area slot box (logical global coords)
    CBox                previewBox; // Slightly inset visual preview box (logical global coords)
};

static SPendingMoveRestore                  g_pendingRestore;
static SEdgeSnapDrag                        g_edgeSnap;
static bool                                 s_inRestoreReentry = false;
static std::unordered_map<uintptr_t, CBox>  g_preMinimizeBox;

static CBox logicalClientBox(PHLWINDOW w) {
    return w ? w->geometricBox(Desktop::View::IGeometric::GEOMETRIC_GOAL) : CBox{};
}

static SWindowInsets computeWindowInsets(PHLWINDOW w) {
    if (!w)
        return {};
    const double      border = std::max(0, w->presentation().borderSize());
    const SBoxExtents ext    = w->getWindowExtentsUnified(Desktop::View::RESERVED_EXTENTS);

    // RESERVED_EXTENTS directly queries active decorations (CHyprBorderDecoration 2px + Hyprbar 30px when drawn)
    // without subtracting animated boxes, so it stays exact even while slide/popin animations are in flight.
    return {
        std::round(std::max(border, std::max(0.0, ext.topLeft.x))),
        std::round(std::max(border, std::max(0.0, ext.topLeft.y))),
        std::round(std::max(border, std::max(0.0, ext.bottomRight.x))),
        std::round(std::max(border, std::max(0.0, ext.bottomRight.y))),
    };
}

static void setClientBoxGeom(Layout::CLayoutManager* mgr, SP<Layout::ITarget> tgt, PHLWINDOW w, const CBox& desiredClient) {
    if (!mgr || !tgt || !w)
        return;
    // Both tgt->position() and GEOMETRIC_GOAL are non-animated logical coordinates.
    // Never use getWindowMainSurfaceBox() (GEOMETRIC_CURRENT) here, as in-flight workspace/popin animations corrupt offsets.
    const CBox   curTarget = tgt->position();
    const CBox   curGoal   = logicalClientBox(w);
    const double leftOff   = curGoal.x - curTarget.x;
    const double topOff    = curGoal.y - curTarget.y;
    const double extraW    = std::max(0.0, curTarget.w - curGoal.w);
    const double extraH    = std::max(0.0, curTarget.h - curGoal.h);

    const CBox newTargetBox = {
        desiredClient.x - leftOff,
        desiredClient.y - topOff,
        desiredClient.w + extraW,
        desiredClient.h + extraH,
    };
    mgr->setTargetGeom(newTargetBox, tgt);
}

static std::string winsnapDirPath() {
    const char* runtimeDir = std::getenv("XDG_RUNTIME_DIR");
    const char* sig        = std::getenv("HYPRLAND_INSTANCE_SIGNATURE");
    if (!runtimeDir || !sig || !*runtimeDir || !*sig)
        return {};
    return std::format("{}/hypr-winsnap/{}", runtimeDir, sig);
}

static std::string winsnapStatePath(PHLWINDOW w) {
    const std::string dir = winsnapDirPath();
    if (dir.empty() || !w)
        return {};
    return std::format("{}/0x{:x}", dir, reinterpret_cast<uintptr_t>(w.get()));
}

static CBox monitorWorkBox(PHLMONITOR mon) {
    return {
        mon->m_position.x + mon->m_reservedArea.left(),
        mon->m_position.y + mon->m_reservedArea.top(),
        std::max(100.0, mon->m_size.x - mon->m_reservedArea.left() - mon->m_reservedArea.right()),
        std::max(100.0, mon->m_size.y - mon->m_reservedArea.top() - mon->m_reservedArea.bottom()),
    };
}

static PHLMONITOR findMonitorAt(const Vector2D& pos) {
    if (!State::monitorState())
        return nullptr;
    PHLMONITOR best     = nullptr;
    double     bestDist = 1e18;
    for (const auto& m : State::monitorState()->monitors()) {
        if (!m || m->m_size.x <= 0 || m->m_size.y <= 0)
            continue;
        const CBox mbox = {m->m_position.x, m->m_position.y, m->m_size.x, m->m_size.y};
        if (mbox.containsPoint(pos))
            return m;
        const double cx = std::clamp(pos.x, mbox.x, mbox.x + mbox.w);
        const double cy = std::clamp(pos.y, mbox.y, mbox.y + mbox.h);
        const double d  = (pos.x - cx) * (pos.x - cx) + (pos.y - cy) * (pos.y - cy);
        if (d < bestDist) {
            bestDist = d;
            best     = m;
        }
    }
    return best;
}

static void damagePreviewBox(const CBox& b) {
    if (!g_pHyprRenderer || b.w <= 0.0 || b.h <= 0.0)
        return;
    constexpr double PAD = 16.0;
    g_pHyprRenderer->damageBox(CBox{b.x - PAD, b.y - PAD, b.w + 2.0 * PAD, b.h + 2.0 * PAD});
}

static void clearSnapPreview() {
    if (!g_edgeSnap.zone.empty()) {
        damagePreviewBox(g_edgeSnap.previewBox);
        g_edgeSnap.zone.clear();
        g_edgeSnap.previewBox = {};
        g_edgeSnap.slotBox    = {};
        g_edgeSnap.monitor.reset();
    }
}

static CBox computeSlotBox(const CBox& work, const std::string& zone) {
    const double hw = std::floor(work.w / 2.0);
    const double hh = std::floor(work.h / 2.0);
    if (zone == "max")
        return work;
    if (zone == "L")
        return {work.x, work.y, hw, work.h};
    if (zone == "R")
        return {work.x + hw, work.y, work.w - hw, work.h};
    if (zone == "TL")
        return {work.x, work.y, hw, hh};
    if (zone == "TR")
        return {work.x + hw, work.y, work.w - hw, hh};
    if (zone == "BL")
        return {work.x, work.y + hh, hw, work.h - hh};
    if (zone == "BR")
        return {work.x + hw, work.y + hh, work.w - hw, work.h - hh};
    return {};
}

static void prepareMoveAndSnap(SP<Layout::ITarget> target, bool exclusiveDeviceGrab) {
    g_pendingRestore = {};
    clearSnapPreview();
    g_edgeSnap = {};

    if (!target || !target->floating() || !g_pInputManager)
        return;

    auto w = target->window();
    if (!w)
        return;

    const Vector2D      mouseNow  = g_pInputManager->getMouseCoordsInternal();
    const CBox          clientBox = logicalClientBox(w);
    const CBox          targetBox = target->position();
    const SWindowInsets insets    = computeWindowInsets(w);
    const std::string   path      = winsnapStatePath(w);

    g_edgeSnap.active     = true;
    g_edgeSnap.target     = target;
    g_edgeSnap.startMouse = mouseNow;
    g_edgeSnap.origX      = std::round(clientBox.x);
    g_edgeSnap.origY      = std::round(clientBox.y);
    g_edgeSnap.origW      = std::round(clientBox.w);
    g_edgeSnap.origH      = std::round(clientBox.h);
    g_edgeSnap.origMon    = w->monitorID();

    if (auto mon = findMonitorAt(mouseNow); mon) {
        const CBox work = monitorWorkBox(mon);
        if (mouseNow.y <= work.y + 32.0) {
            g_edgeSnap.startedNearTop = true;
            g_edgeSnap.leftTopStrip   = false;
        }
    }

    if (!path.empty() && std::filesystem::exists(path)) {
        std::ifstream in(path);
        std::string   state, rfloat;
        int64_t       rmon = w->monitorID();
        double        rx = 0, ry = 0, rw = 0, rh = 0, px = 0, py = 0, pw = 0, ph = 0;
        if (in >> state >> rx >> ry >> rw >> rh >> rmon >> rfloat >> px >> py >> pw >> ph) {
            constexpr double TOL = 16.0;
            const bool matchesSnap = std::abs(clientBox.x - px) <= TOL && std::abs(clientBox.y - py) <= TOL &&
                                     std::abs(clientBox.w - pw) <= TOL && std::abs(clientBox.h - ph) <= TOL;
            if (state != "normal" && matchesSnap) {
                g_pendingRestore.active     = true;
                g_pendingRestore.target     = target;
                g_pendingRestore.startMouse = mouseNow;
                g_pendingRestore.rw         = rw;
                g_pendingRestore.rh         = rh;
                g_pendingRestore.exclusive  = exclusiveDeviceGrab;
                g_pendingRestore.stateFile  = path;

                if (rw > 50.0 && rh > 50.0) {
                    double minClientY = ry;
                    if (auto mon = w->m_monitor.lock(); mon) {
                        minClientY = std::max(ry, monitorWorkBox(mon).y + insets.top);
                    }
                    g_edgeSnap.origX   = std::round(rx);
                    g_edgeSnap.origY   = std::round(minClientY);
                    g_edgeSnap.origW   = std::round(rw);
                    g_edgeSnap.origH   = std::round(rh);
                    g_edgeSnap.origMon = rmon;
                }
                return;
            } else if (state != "normal" && !matchesSnap) {
                std::error_code ec;
                std::filesystem::remove(path, ec);
            }
        }
    }

    if (auto mon = w->m_monitor.lock(); mon && mon->m_size.x > 100 && mon->m_size.y > 100) {
        const CBox work = monitorWorkBox(mon);
        if (targetBox.w >= work.w * 0.94 && (clientBox.h + insets.top + insets.bottom) >= work.h * 0.90) {
            const double defW = std::round(work.w * 0.70);
            const double defH = std::round((work.h - insets.top - insets.bottom) * 0.75);

            g_pendingRestore.active     = true;
            g_pendingRestore.target     = target;
            g_pendingRestore.startMouse = mouseNow;
            g_pendingRestore.rw         = defW;
            g_pendingRestore.rh         = defH;
            g_pendingRestore.exclusive  = exclusiveDeviceGrab;
            g_pendingRestore.stateFile  = path;

            g_edgeSnap.origW = defW;
            g_edgeSnap.origH = defH;
            g_edgeSnap.origX = std::round(work.x + (work.w - defW) * 0.5);
            g_edgeSnap.origY = std::max(work.y + insets.top, std::round(work.y + insets.top + (work.h - insets.top - insets.bottom - defH) * 0.5));
        }
    }
}

static void updateEdgeSnapZone(const Vector2D& mousePos) {
    if (!g_edgeSnap.active)
        return;

    auto tgt = g_edgeSnap.target.lock();
    if (!tgt || !tgt->floating() || !tgt->window()) {
        clearSnapPreview();
        g_edgeSnap.active = false;
        return;
    }

    if (mousePos.distance(g_edgeSnap.startMouse) < 10.0)
        return;

    PHLMONITOR mon = findMonitorAt(mousePos);
    if (!mon) {
        clearSnapPreview();
        return;
    }

    const CBox work = monitorWorkBox(mon);
    if (g_edgeSnap.startedNearTop && mousePos.y > work.y + 36.0)
        g_edgeSnap.leftTopStrip = true;

    bool hasLeftNeighbor = false, hasRightNeighbor = false, hasTopNeighbor = false, hasBottomNeighbor = false;
    if (State::monitorState()) {
        for (const auto& other : State::monitorState()->monitors()) {
            if (!other || other == mon)
                continue;
            if (other->m_position.x + other->m_size.x <= mon->m_position.x + 4.0)
                hasLeftNeighbor = true;
            if (other->m_position.x >= mon->m_position.x + mon->m_size.x - 4.0)
                hasRightNeighbor = true;
            if (other->m_position.y + other->m_size.y <= mon->m_position.y + 4.0)
                hasTopNeighbor = true;
            if (other->m_position.y >= mon->m_position.y + mon->m_size.y - 4.0)
                hasBottomNeighbor = true;
        }
    }

    const double trigLeft   = hasLeftNeighbor ? 7.0 : 16.0;
    const double trigRight  = hasRightNeighbor ? 7.0 : 16.0;
    const double trigTop    = hasTopNeighbor ? 7.0 : 16.0;
    const double trigBottom = hasBottomNeighbor ? 7.0 : 16.0;

    const bool nearLeft   = mousePos.x <= work.x + trigLeft;
    const bool nearRight  = mousePos.x >= work.x + work.w - trigRight;
    const bool nearTop    = mousePos.y <= work.y + trigTop;
    const bool nearBottom = mousePos.y >= work.y + work.h - trigBottom;

    const double cornerSpan  = std::min({130.0, work.w * 0.22, work.h * 0.22});
    const bool   inTopCorner = mousePos.y <= work.y + cornerSpan;
    const bool   inBotCorner = mousePos.y >= work.y + work.h - cornerSpan;
    const bool   inLftCorner = mousePos.x <= work.x + cornerSpan;
    const bool   inRgtCorner = mousePos.x >= work.x + work.w - cornerSpan;

    std::string newZone;
    if ((nearLeft && inTopCorner) || (nearTop && inLftCorner))
        newZone = "TL";
    else if ((nearRight && inTopCorner) || (nearTop && inRgtCorner))
        newZone = "TR";
    else if ((nearLeft && inBotCorner) || (nearBottom && inLftCorner))
        newZone = "BL";
    else if ((nearRight && inBotCorner) || (nearBottom && inRgtCorner))
        newZone = "BR";
    else if (nearLeft)
        newZone = "L";
    else if (nearRight)
        newZone = "R";
    else if (nearTop && (!g_edgeSnap.startedNearTop || g_edgeSnap.leftTopStrip))
        newZone = "max";

    if (newZone == g_edgeSnap.zone && g_edgeSnap.monitor.lock() == mon)
        return;

    if (!g_edgeSnap.zone.empty())
        damagePreviewBox(g_edgeSnap.previewBox);

    g_edgeSnap.zone = newZone;
    if (newZone.empty()) {
        g_edgeSnap.monitor.reset();
        g_edgeSnap.slotBox    = {};
        g_edgeSnap.previewBox = {};
        return;
    }

    constexpr double INSET    = 6.0;
    const CBox       slot     = computeSlotBox(work, newZone);
    const CBox       preview  = {slot.x + INSET, slot.y + INSET, std::max(20.0, slot.w - 2.0 * INSET), std::max(20.0, slot.h - 2.0 * INSET)};
    g_edgeSnap.monitor        = mon;
    g_edgeSnap.slotBox        = slot;
    g_edgeSnap.previewBox     = preview;
    damagePreviewBox(preview);
}

static void saveWinsnapState(PHLWINDOW w, const std::string& state, const SEdgeSnapDrag& snap, double px, double py, double pw, double ph) {
    const std::string dir = winsnapDirPath();
    if (dir.empty() || !w)
        return;

    std::error_code ec;
    std::filesystem::create_directories(dir, ec);
    ::chmod(dir.c_str(), 0700);

    const std::string path = std::format("{}/0x{:x}", dir, reinterpret_cast<uintptr_t>(w.get()));
    std::ofstream     out(path, std::ios::trunc);
    if (!out)
        return;

    out << state << ' '
        << static_cast<long>(std::llround(snap.origX)) << ' '
        << static_cast<long>(std::llround(snap.origY)) << ' '
        << static_cast<long>(std::llround(snap.origW)) << ' '
        << static_cast<long>(std::llround(snap.origH)) << ' '
        << snap.origMon << " true "
        << static_cast<long>(std::llround(px)) << ' '
        << static_cast<long>(std::llround(py)) << ' '
        << static_cast<long>(std::llround(pw)) << ' '
        << static_cast<long>(std::llround(ph)) << '\n';
}

static void applyEdgeSnapOnRelease(Layout::CLayoutManager* self, const SEdgeSnapDrag& snap) {
    auto tgt = snap.target.lock();
    auto mon = snap.monitor.lock();
    if (!tgt || !mon || !tgt->floating() || snap.zone.empty() || snap.slotBox.w <= 10.0 || snap.slotBox.h <= 10.0)
        return;

    auto w = tgt->window();
    if (!w)
        return;

    if (mon->m_activeWorkspace && w->m_workspace != mon->m_activeWorkspace) {
        const bool fromMinimized = w->m_workspace && w->m_workspace->addressableName() == "special:minimized";
        // Clear pre-minimize restore entry first so onWindowMoveToWorkspace doesn't overwrite our snap geometry.
        g_preMinimizeBox.erase(reinterpret_cast<uintptr_t>(w.get()));
        w->moveToWorkspace(mon->m_activeWorkspace);
        w->presentation().clearFloatingOffset();
        if (fromMinimized && mon->m_activeSpecialWorkspace && mon->m_activeSpecialWorkspace->addressableName() == "special:minimized")
            mon->setSpecialWorkspace(nullptr);
    } else {
        w->presentation().clearFloatingOffset();
    }

    const SWindowInsets insets = computeWindowInsets(w);
    const double        px     = std::round(snap.slotBox.x + insets.left);
    const double        py     = std::round(snap.slotBox.y + insets.top);
    const double        pw     = std::round(snap.slotBox.w - insets.left - insets.right);
    const double        ph     = std::round(snap.slotBox.h - insets.top - insets.bottom);

    if (pw <= 20.0 || ph <= 20.0)
        return;

    setClientBoxGeom(self, tgt, w, CBox{px, py, pw, ph});

    if (Desktop::windowState())
        Desktop::windowState()->raise(w);

    saveWinsnapState(w, snap.zone, snap, px, py, pw, ph);
}

static void onWindowMoveToWorkspace(PHLWINDOW w, PHLWORKSPACE ws) {
    if (!w || !ws || !w->isFloating())
        return;

    const uintptr_t key = reinterpret_cast<uintptr_t>(w.get());
    if (ws->addressableName() == "special:minimized") {
        if (!g_preMinimizeBox.contains(key))
            g_preMinimizeBox[key] = logicalClientBox(w);
        return;
    }

    // Clear any stale CFloatingOffset left over from closing special:minimized (Super+M)
    // when Omarchy's Dock restores the window with `no_anim = 1` (which skips animation-end cleanup in Hyprland 0.57).
    w->presentation().clearFloatingOffset();

    auto it = g_preMinimizeBox.find(key);
    if (it == g_preMinimizeBox.end())
        return;

    CBox saved = it->second;
    g_preMinimizeBox.erase(it);

    auto tgt = w->layoutTarget();
    if (!tgt || !g_layoutManager || saved.w <= 20.0 || saved.h <= 20.0)
        return;

    if (auto mon = w->m_monitor.lock(); mon) {
        // Leave genuine fullscreen windows (covering full monitor from y == mon.y) alone
        if (saved.y <= mon->m_position.y && saved.h >= mon->m_size.y)
            return;
        const CBox          work   = monitorWorkBox(mon);
        const SWindowInsets insets = computeWindowInsets(w);
        saved.y                    = std::max(saved.y, work.y + insets.top);
    }

    setClientBoxGeom(g_layoutManager.get(), tgt, w, saved);
    tgt->warpPositionSize();
    w->finishAnimation();
    w->presentation().clearFloatingOffset();
}

static IPC::Socket1::SResponse onWinInsetsCmd(const IPC::Socket1::SRequest& req) {
    uintptr_t targetAddr = 0;
    if (const auto pos = req.command.find("0x"); pos != std::string::npos) {
        try {
            targetAddr = static_cast<uintptr_t>(std::stoull(req.command.substr(pos), nullptr, 16));
        } catch (...) {
            targetAddr = 0;
        }
    }

    if (targetAddr != 0 && Desktop::windowState()) {
        for (const auto& w : Desktop::windowState()->windows()) {
            if (w && reinterpret_cast<uintptr_t>(w.get()) == targetAddr) {
                const SWindowInsets in = computeWindowInsets(w);
                return IPC::Socket1::SResponse(std::format("{} {} {} {}",
                                                           static_cast<long>(std::llround(in.left)),
                                                           static_cast<long>(std::llround(in.top)),
                                                           static_cast<long>(std::llround(in.right)),
                                                           static_cast<long>(std::llround(in.bottom))));
            }
        }
    }
    return IPC::Socket1::SResponse("");
}

static void onRenderStage(const Event::SRenderStageEvent& ev) {
    if (ev.stage != RENDER_POST_WINDOWS || !ev.context.has_value() || !g_edgeSnap.active || g_edgeSnap.zone.empty())
        return;

    auto snapMon = g_edgeSnap.monitor.lock();
    if (!snapMon || ev.monitor != snapMon)
        return;

    auto&        ctx   = ev.context->get();
    const double scale = snapMon->m_scale > 0.0f ? snapMon->m_scale : 1.0;

    CBox localBox = {
        (g_edgeSnap.previewBox.x - snapMon->m_position.x) * scale,
        (g_edgeSnap.previewBox.y - snapMon->m_position.y) * scale,
        g_edgeSnap.previewBox.w * scale,
        g_edgeSnap.previewBox.h * scale,
    };
    localBox.round();
    if (localBox.w <= 2.0 || localBox.h <= 2.0)
        return;

    static auto PROUNDING = CConfigValue<Hyprlang::INT>("decoration:rounding");
    static auto PBORDER   = CConfigValue<Hyprlang::INT>("general:border_size");
    static auto PCOL      = CConfigValue<Config::IComplexConfigValue>("general:col.active_border");

    const int roundPx  = std::max(0, static_cast<int>(std::lround(std::max<Hyprlang::INT>(8, *PROUNDING) * scale)));
    const int borderPx = std::max(1, static_cast<int>(std::lround(std::max<Hyprlang::INT>(2, *PBORDER) * scale)));

    CHyprColor accent = CHyprColor(0.35f, 0.68f, 1.0f, 1.0f);
    Config::CGradientValueData grad(accent);
    if (auto* g = dynamic_cast<Config::CGradientValueData*>(PCOL.ptr()); g && !g->m_colors.empty()) {
        grad   = *g;
        accent = g->m_colors.front();
    }

    CRectPassElement::SRectData rectData;
    rectData.box           = localBox;
    rectData.color         = CHyprColor(accent.r, accent.g, accent.b, 0.18f);
    rectData.round         = roundPx;
    rectData.roundingPower = 2.0f;
    Render::IHyprRenderer::addPassElement(ctx, makeUnique<CRectPassElement>(rectData));

    CBorderPassElement::SBorderData borderData;
    borderData.box           = localBox;
    borderData.grad1         = grad;
    borderData.round         = roundPx;
    borderData.borderSize    = borderPx;
    borderData.a             = 0.80f;
    borderData.roundingPower = 2.0f;
    Render::IHyprRenderer::addPassElement(ctx, makeUnique<CBorderPassElement>(borderData));
}

static void hkBeginDragTarget(Layout::CLayoutManager* self, SP<Layout::ITarget> target, eMouseBindMode mode, std::optional<Layout::eRectCorner> forcedEdge, bool exclusiveDeviceGrab) {
    if (!s_inRestoreReentry) {
        if (mode == MBIND_MOVE) {
            prepareMoveAndSnap(target, exclusiveDeviceGrab);
        } else {
            g_pendingRestore = {};
            clearSnapPreview();
            g_edgeSnap = {};
        }

        if (mode == MBIND_RESIZE && !forcedEdge.has_value() && target && target->floating() && g_pInputManager) {
            if (auto w = target->window(); w) {
                const CBox box = w->getWindowBoxUnified(Desktop::View::RESERVED_EXTENTS);
                if (box.w > 1.0 && box.h > 1.0) {
                    static auto PEXTEND      = CConfigValue<Hyprlang::INT>("general:extend_border_grab_area");
                    static auto PRESIZEONBRD = CConfigValue<Hyprlang::INT>("general:resize_on_border");

                    if (*PRESIZEONBRD) {
                        const Vector2D pos      = g_pInputManager->getMouseCoordsInternal();
                        const double   border   = std::max(0, w->presentation().borderSize());
                        const double   rounding = std::max(0.0f, w->presentation().rounding());
                        const double   extend   = std::max<Hyprlang::INT>(0, *PEXTEND);

                        const double cornerInset = std::min({
                            std::floor(rounding) + border + 10.0,
                            box.w * 0.30,
                            box.h * 0.30,
                        });

                        const double outerPad = border + extend + 4.0;
                        const double innerPad = 6.0;
                        const CBox   outerBox = {box.x - outerPad, box.y - outerPad, box.w + 2.0 * outerPad, box.h + 2.0 * outerPad};
                        const CBox   innerBox = {box.x + innerPad, box.y + innerPad, std::max(0.0, box.w - 2.0 * innerPad), std::max(0.0, box.h - 2.0 * innerPad)};

                        const bool inCurvedCorner = innerBox.containsPoint(pos) && w->presentation().isInCurvedCorner(pos.x, pos.y);
                        const bool onBorder       = outerBox.containsPoint(pos) && (!innerBox.containsPoint(pos) || inCurvedCorner);

                        if (onBorder) {
                            uint8_t mask = Layout::CORNER_NONE;

                            if (pos.x < box.x + cornerInset)
                                mask |= Layout::CORNER_LEFT;
                            else if (pos.x > box.x + box.w - cornerInset)
                                mask |= Layout::CORNER_RIGHT;

                            if (pos.y < box.y + cornerInset)
                                mask |= Layout::CORNER_TOP;
                            else if (pos.y > box.y + box.h - cornerInset)
                                mask |= Layout::CORNER_BOTTOM;

                            if (mask != Layout::CORNER_NONE)
                                forcedEdge = static_cast<Layout::eRectCorner>(mask);
                        }
                    }
                }
            }
        }
    }

    reinterpret_cast<origBeginDragTarget_t>(g_pBeginDragHook->m_original)(self, target, mode, forcedEdge, exclusiveDeviceGrab);
}

static void hkMoveMouse(Layout::CLayoutManager* self, const Vector2D& mousePos) {
    if (g_pendingRestore.active && !s_inRestoreReentry) {
        auto tgt = g_pendingRestore.target.lock();
        if (!tgt || !tgt->floating() || !tgt->window()) {
            g_pendingRestore = {};
        } else if (mousePos.distance(g_pendingRestore.startMouse) >= 4.0) {
            const auto pending = g_pendingRestore;
            g_pendingRestore   = {};

            if (!pending.stateFile.empty()) {
                std::error_code ec;
                std::filesystem::remove(pending.stateFile, ec);
            }

            auto                w         = tgt->window();
            const CBox          clientBox = logicalClientBox(w);
            const SWindowInsets insets    = computeWindowInsets(w);

            double rw = pending.rw;
            double rh = pending.rh;
            if (rw <= 50.0 || rh <= 50.0) {
                if (auto mon = w->m_monitor.lock(); mon && mon->m_size.x > 100 && mon->m_size.y > 100) {
                    const CBox work = monitorWorkBox(mon);
                    rw              = std::round(work.w * 0.70);
                    rh              = std::round((work.h - insets.top - insets.bottom) * 0.75);
                } else {
                    rw = std::round(clientBox.w * 0.70);
                    rh = std::round(clientBox.h * 0.75);
                }
            }

            // Compute grab offset relative to the true outer top of the window (including Hyprbar + border),
            // so grabbing inside the 30px Hyprbar titlebar never clamps negative and jumps the window under the top bar.
            const double outerX  = clientBox.x - insets.left;
            const double outerY  = clientBox.y - insets.top;
            const double outerW  = clientBox.w + insets.left + insets.right;
            const double newOutW = rw + insets.left + insets.right;
            const double ratioX  = (outerW > 1.0) ? std::clamp((mousePos.x - outerX) / outerW, 0.08, 0.92) : 0.5;
            const double grabY   = std::clamp(mousePos.y - outerY, 0.0, std::min(60.0, insets.top + rh * 0.5));

            double newOuterX = mousePos.x - ratioX * newOutW;
            double newOuterY = mousePos.y - grabY;
            if (auto mon = findMonitorAt(mousePos); mon) {
                newOuterY = std::max(newOuterY, monitorWorkBox(mon).y);
            }

            const double newClientX = std::round(newOuterX + insets.left);
            const double newClientY = std::round(newOuterY + insets.top);

            s_inRestoreReentry = true;
            self->endDragTarget();
            setClientBoxGeom(self, tgt, w, CBox{newClientX, newClientY, rw, rh});
            tgt->warpPositionSize();
            self->beginDragTarget(tgt, MBIND_MOVE, std::nullopt, pending.exclusive);
            s_inRestoreReentry = false;
        }
    }

    reinterpret_cast<origMoveMouse_t>(g_pMoveMouseHook->m_original)(self, mousePos);

    if (!s_inRestoreReentry && g_edgeSnap.active)
        updateEdgeSnapZone(mousePos);
}

static bool hkEndDragTarget(Layout::CLayoutManager* self) {
    SEdgeSnapDrag finishedSnap;
    if (!s_inRestoreReentry) {
        g_pendingRestore = {};
        finishedSnap     = g_edgeSnap;
        clearSnapPreview();
        g_edgeSnap = {};
    }

    const bool res = reinterpret_cast<origEndDragTarget_t>(g_pEndDragHook->m_original)(self);

    if (!s_inRestoreReentry && finishedSnap.active && !finishedSnap.zone.empty())
        applyEdgeSnapOnRelease(self, finishedSnap);

    return res;
}

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    PHANDLE = handle;

    const std::string HASH        = __hyprland_api_get_hash();
    const std::string CLIENT_HASH = __hyprland_api_get_client_hash();
    if (HASH != CLIENT_HASH)
        throw std::runtime_error("[border-axis-resize] Version mismatch with running Hyprland");

    for (const auto& m : HyprlandAPI::findFunctionsByName(PHANDLE, "beginDragTarget")) {
        if (m.demangled.contains("CLayoutManager::beginDragTarget(")) {
            g_pBeginDragHook = HyprlandAPI::createFunctionHook(PHANDLE, m.address, reinterpret_cast<void*>(&hkBeginDragTarget));
            if (g_pBeginDragHook)
                g_pBeginDragHook->hook();
            break;
        }
    }

    for (const auto& m : HyprlandAPI::findFunctionsByName(PHANDLE, "moveMouse")) {
        if (m.demangled.contains("CLayoutManager::moveMouse(")) {
            g_pMoveMouseHook = HyprlandAPI::createFunctionHook(PHANDLE, m.address, reinterpret_cast<void*>(&hkMoveMouse));
            if (g_pMoveMouseHook)
                g_pMoveMouseHook->hook();
            break;
        }
    }

    for (const auto& m : HyprlandAPI::findFunctionsByName(PHANDLE, "endDragTarget")) {
        if (m.demangled.contains("CLayoutManager::endDragTarget(")) {
            g_pEndDragHook = HyprlandAPI::createFunctionHook(PHANDLE, m.address, reinterpret_cast<void*>(&hkEndDragTarget));
            if (g_pEndDragHook)
                g_pEndDragHook->hook();
            break;
        }
    }

    if (!g_pBeginDragHook || !g_pMoveMouseHook || !g_pEndDragHook)
        throw std::runtime_error("[border-axis-resize] Could not hook CLayoutManager drag methods");

    g_pWinInsetsCmd = HyprlandAPI::registerHyprCtlCommand(
        PHANDLE,
        IPC::Socket1::SCommand{"wininsets", IPC::Socket1::COMMAND_MATCH_PREFIX, &onWinInsetsCmd});

    if (Event::bus()) {
        g_renderListener = Event::bus()->m_events.render.stage.listen([](const Event::SRenderStageEvent& ev) { onRenderStage(ev); });
        g_moveWsListener = Event::bus()->m_events.window.moveToWorkspace.listen([](PHLWINDOW w, PHLWORKSPACE ws) { onWindowMoveToWorkspace(w, ws); });
        g_closeListener  = Event::bus()->m_events.window.close.listen([](PHLWINDOW w) {
            if (w)
                g_preMinimizeBox.erase(reinterpret_cast<uintptr_t>(w.get()));
        });
    }

    return {"border-axis-resize", "KDE/Windows edge & corner snap with preview, drag-to-restore, and single-axis border resize", "local", "1.3"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    g_pendingRestore = {};
    clearSnapPreview();
    g_edgeSnap = {};
    g_preMinimizeBox.clear();
    g_renderListener.reset();
    g_moveWsListener.reset();
    g_closeListener.reset();

    if (g_pWinInsetsCmd) {
        HyprlandAPI::unregisterHyprCtlCommand(PHANDLE, g_pWinInsetsCmd);
        g_pWinInsetsCmd = nullptr;
    }

    if (g_pBeginDragHook) {
        HyprlandAPI::removeFunctionHook(PHANDLE, g_pBeginDragHook);
        g_pBeginDragHook = nullptr;
    }
    if (g_pMoveMouseHook) {
        HyprlandAPI::removeFunctionHook(PHANDLE, g_pMoveMouseHook);
        g_pMoveMouseHook = nullptr;
    }
    if (g_pEndDragHook) {
        HyprlandAPI::removeFunctionHook(PHANDLE, g_pEndDragHook);
        g_pEndDragHook = nullptr;
    }
}
