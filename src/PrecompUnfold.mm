// PrecompUnfold.mm
// Native macOS (arm64) AEGP Plugin for Adobe After Effects 2025
// Unfolds & folds Precomps inline in AE's native Timeline panel with
// Group Therapy-style visuals: real indentation, clickable open/closed
// folder icons, tinted washes, and continuous label-colored group outlines.

#import <Cocoa/Cocoa.h>
#include <dlfcn.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <unistd.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <sstream>
#include <string>
#include <unordered_map>
#include <vector>

#include "AEConfig.h"
#include "entry.h"
#include "AE_GeneralPlug.h"
#include "AE_Macros.h"
#include "AEGP_SuiteHandler.h"

// ============================================================================
// Internal AE / dvaui ABI Structs (verified from AfterFXLib 25.1 arm64)
// ============================================================================

struct M_Rect {
    int16_t top;
    int16_t left;
    int16_t bottom;
    int16_t right;
};

struct M_FloatRect {
    double left;
    double top;
    double right;
    double bottom;
};

struct ColorRGBA {
    float r;
    float g;
    float b;
    float a;
};

struct RGBColor16 {
    uint16_t red;
    uint16_t green;
    uint16_t blue;
};

struct M_Point {
    int16_t v; // y
    int16_t h; // x
};

// ============================================================================
// Function Pointer Types for AfterFXLib & dvaui
// ============================================================================

using Fn_EDB_PaintRect_M = void (*)(void* drawbot, const ColorRGBA& color, const M_Rect& rect);
using Fn_EDB_PaintRect_F = void (*)(void* drawbot, const ColorRGBA& color, const M_FloatRect& rect);
using Fn_EDB_FrameRect_M = void (*)(void* drawbot, const ColorRGBA& color, const M_Rect& rect, float width, bool inside);
using Fn_EDB_FrameRect_F = void (*)(void* drawbot, const ColorRGBA& color, const M_FloatRect& rect, float width);
using Fn_CAppearance_GetColor = RGBColor16 (*)(void* appearance, int32_t colorType, int16_t a2, bool a3);
using Fn_GetTopicBackColor = const ColorRGBA* (*)(bool isSelected);
using Fn_MouseEvent_GetClickCount = int32_t (*)(const void* mouseEvent);
using Fn_MouseEvent_IsContextClick = bool (*)(const void* mouseEvent);

// CTLLayer / CTLOutlinePano vtable method signatures
using Fn_TLLayer_Draw = void (*)(void* self, void* drawbot);
using Fn_TLLayer_DrawName = void (*)(void* self, void* drawbot);
using Fn_TLLayer_DrawNameAndIcon = void (*)(void* self, void* drawbot);
using Fn_TLLayer_DoClickNameAndIcon = uint8_t (*)(void* self, const void* mouseEvent);
using Fn_TLLayer_DoubleClick = void (*)(void* self, int16_t mods);
using Fn_TLLayer_GetSubPaneRect = M_Rect (*)(void* self, int16_t subpane);
using Fn_TLLayer_GetRenameInfo = void (*)(void* self, int16_t a1, void* info);
using Fn_TLLayer_IsSelected = uint8_t (*)(void* self);
using Fn_TLLayer_GetLocalMouse = M_Point (*)(void* self);
using Fn_TLLayer_GetLabel = int8_t (*)(void* self);
using Fn_TLLayer_GetODataPtr = void* (*)(void* self);
using Fn_TLLayer_SumCellHeight = int32_t (*)(void* self);

using Fn_OutlinePano_Dispose  = void (*)(void* self);
using Fn_OutlinePano_Draw     = void (*)(void* self, void* drawbot, M_Rect* dirtyRect);
using Fn_OutlinePano_DrawDone = void (*)(void* self, void* drawbot);
using Fn_OutlinePano_InvalPano= void (*)(void* self, uint8_t flag);

// ============================================================================
// Resolved Symbols & Vtable Backup
// ============================================================================

static Fn_EDB_PaintRect_M          S_paintRectM = nullptr;
static Fn_EDB_PaintRect_F          S_paintRectF = nullptr;
static Fn_EDB_FrameRect_M          S_frameRectM = nullptr;
static Fn_EDB_FrameRect_F          S_frameRectF = nullptr;
static Fn_CAppearance_GetColor     S_getAppearanceColor = nullptr;
static void**                      S_gAppearancePtr = nullptr;
static Fn_GetTopicBackColor        S_getTopicBackColor = nullptr;
static Fn_MouseEvent_GetClickCount S_getClickCount = nullptr;
static Fn_MouseEvent_IsContextClick S_isContextClick = nullptr;

// Vtable slot indices in _ZTV8CTLLayer and _ZTV14CTLOutlinePano (AE 25.1 arm64)
static constexpr size_t kSlot_TLLayer_IsSelected         = 104;
static constexpr size_t kSlot_TLLayer_GetLocalMouse      = 124;
static constexpr size_t kSlot_TLLayer_Draw               = 131;
static constexpr size_t kSlot_TLLayer_DrawName           = 132;
static constexpr size_t kSlot_TLLayer_GetRenameInfo      = 149;
static constexpr size_t kSlot_TLLayer_GetTopicSubPaneRect= 156;
static constexpr size_t kSlot_TLLayer_SumCellHeight      = 204;
static constexpr size_t kSlot_TLLayer_GetLabel           = 218;
static constexpr size_t kSlot_TLLayer_DrawNameAndIcon    = 248;
static constexpr size_t kSlot_TLLayer_DoClickNameAndIcon = 249;
static constexpr size_t kSlot_TLLayer_GetODataPtr        = 272;
static constexpr size_t kSlot_TLLayer_DoubleClick        = 299;

static constexpr size_t kSlot_Pano_Dispose               = 3;
static constexpr size_t kSlot_Pano_Draw                  = 122;
static constexpr size_t kSlot_Pano_DrawDone              = 174;
static constexpr size_t kSlot_Pano_InvalPano             = 239;

static void** S_vtbl_TLLayer = nullptr;
static void** S_vtbl_Pano    = nullptr;
static bool   S_hooksInstalled = false;
static void*  S_lastPano     = nullptr;
static bool   S_loggedFirstDraw = false;

static Fn_TLLayer_Draw               S_orig_TLLayer_Draw = nullptr;
static Fn_TLLayer_DrawName           S_orig_TLLayer_DrawName = nullptr;
static Fn_TLLayer_GetRenameInfo      S_orig_TLLayer_GetRenameInfo = nullptr;
static Fn_TLLayer_GetSubPaneRect     S_orig_TLLayer_GetSubPaneRect = nullptr;
static Fn_TLLayer_DrawNameAndIcon    S_orig_TLLayer_DrawNameAndIcon = nullptr;
static Fn_TLLayer_DoClickNameAndIcon S_orig_TLLayer_DoClickNameAndIcon = nullptr;
static Fn_TLLayer_DoubleClick        S_orig_TLLayer_DoubleClick = nullptr;

static Fn_OutlinePano_Dispose        S_orig_Pano_Dispose = nullptr;
static Fn_OutlinePano_Draw           S_orig_Pano_Draw = nullptr;
static Fn_OutlinePano_DrawDone       S_orig_Pano_DrawDone = nullptr;

// ============================================================================
// Plugin Global State & Cached Hierarchy Data
// ============================================================================

static AEGP_PluginID S_my_id = 0L;
static SPBasicSuite* sP = nullptr;
static std::string   S_coreScriptPath;
static bool          S_coreScriptLoaded = false;
static bool          S_visualsEnabled = true;

static AEGP_Command  S_cmdToggle   = 0L;
static AEGP_Command  S_cmdFoldAll  = 0L;
static AEGP_Command  S_cmdVisuals  = 0L;

static id            S_keyEventMonitor = nil;

// Pending async action executed cleanly on AE main thread / IdleHook
enum class PendingOp {
    None = 0,
    ToggleByLayerID,
    ToggleSelected,
    FoldAll
};

struct PendingAction {
    PendingOp op = PendingOp::None;
    int32_t compId = 0;
    int32_t layerId = 0;
    bool allowMulti = false;
};

static PendingAction S_pending;
static bool          S_forceRefresh = true;
static uint64_t      S_lastFingerprint = 0;
static int32_t       S_cachedCompId = 0;

struct GroupDef {
    std::string gid;
    int32_t headerLayerId = 0;
    int     depth = 0;
    int8_t  labelIdx = 1;
    int32_t startIdx = 0; // 1-based layer index in comp
    int32_t endIdx = 0;   // 1-based inclusive last layer index in block
};

struct LayerVisInfo {
    int32_t compId = 0;
    int32_t layerId = 0;
    int32_t layerIndex = 0; // 1-based
    bool    isPrecomp = false;
    bool    isExpandedHeader = false;
    int     indentDepth = 0;
    int8_t  labelIdx = 0;
    int8_t  innerGroupLabel = 0;
    int     innerGroupDepth = -1; // >= 0 if header or inside an expanded group
    std::vector<int> enclosingGroupIndices; // indices into S_groups
};

static std::vector<GroupDef> S_groups;
static std::unordered_map<void*, LayerVisInfo> S_layerMap; // AEGP_LayerH (BEE_Layer*) -> info

// Per-frame outline accumulator during CTLOutlinePano::Draw -> DrawDone
struct FrameGroupBox {
    int     groupIndex = -1;
    int     depth = 0;
    int8_t  labelIdx = 1;
    int32_t endIdx = 0;
    int16_t minTop = 32767;
    int16_t maxBottom = -32768;
    int16_t headerBottom = -32768;
    int16_t left = 0;
    int16_t right = 0;
    bool    seenAny = false;
    bool    sawHeader = false;
    bool    sawLast = false;
    bool    snappedByNextRow = false;
};

static std::vector<FrameGroupBox> S_frameBoxes;
static bool S_inPanoDraw = false;
static thread_local int t_inIndentDraw = 0;

// ============================================================================
// Diagnostics Logger
// ============================================================================

static void LogMsg(const char* fmt, ...) {
    FILE* f = fopen("/tmp/precomp_unfold.log", "a");
    if (!f) return;
    va_list ap;
    va_start(ap, fmt);
    vfprintf(f, fmt, ap);
    fprintf(f, "\n");
    va_end(ap);
    fclose(f);
}

// ============================================================================
// Label Color Resolution (exact AE user preference color)
// ============================================================================

static ColorRGBA GetAELabelColor(int8_t labelIdx, float alpha) {
    if (labelIdx < 0 || labelIdx > 16) labelIdx = 0;
    if (S_getAppearanceColor && S_gAppearancePtr && *S_gAppearancePtr) {
        RGBColor16 c16 = S_getAppearanceColor(*S_gAppearancePtr, (int32_t)labelIdx + 0x3e, 0, true);
        return ColorRGBA{
            c16.red   / 65535.0f,
            c16.green / 65535.0f,
            c16.blue  / 65535.0f,
            alpha
        };
    }
    // Fallback AE default label palette
    static const float kFallback[17][3] = {
        {0.50f, 0.50f, 0.50f}, // 0 None
        {0.71f, 0.24f, 0.24f}, // 1 Red
        {0.89f, 0.84f, 0.30f}, // 2 Yellow
        {0.47f, 0.76f, 0.80f}, // 3 Aqua
        {0.90f, 0.60f, 0.72f}, // 4 Pink
        {0.66f, 0.66f, 0.88f}, // 5 Lavender
        {0.91f, 0.76f, 0.62f}, // 6 Peach
        {0.70f, 0.84f, 0.78f}, // 7 Sea Foam
        {0.40f, 0.45f, 0.88f}, // 8 Blue
        {0.32f, 0.64f, 0.35f}, // 9 Green
        {0.56f, 0.24f, 0.58f}, // 10 Purple
        {0.91f, 0.57f, 0.05f}, // 11 Orange
        {0.50f, 0.33f, 0.16f}, // 12 Brown
        {0.96f, 0.27f, 0.84f}, // 13 Fuchsia
        {0.25f, 0.64f, 0.65f}, // 14 Cyan
        {0.66f, 0.59f, 0.47f}, // 15 Sandstone
        {0.12f, 0.25f, 0.12f}  // 16 Dark Green
    };
    return ColorRGBA{
        kFallback[labelIdx][0],
        kFallback[labelIdx][1],
        kFallback[labelIdx][2],
        alpha
    };
}

static inline ColorRGBA LerpColor(const ColorRGBA& a, const ColorRGBA& b, float t, float alpha) {
    return ColorRGBA{
        a.r + (b.r - a.r) * t,
        a.g + (b.g - a.g) * t,
        a.b + (b.b - a.b) * t,
        alpha
    };
}

// ============================================================================
// Safe Internal Accessors on CTLLayer
// ============================================================================

static inline void* GetBEELayerFromTLLayer(void* tlLayer) {
    if (!tlLayer) return nullptr;
    void* clayer = *(void**)((uint8_t*)tlLayer + 0xb8);
    if (!clayer) return nullptr;
    return *(void**)((uint8_t*)clayer + 0x238);
}

static inline bool CallTLLayerIsSelected(void* tlLayer) {
    if (!tlLayer || !S_vtbl_TLLayer) return false;
    auto fn = reinterpret_cast<Fn_TLLayer_IsSelected>(S_vtbl_TLLayer[kSlot_TLLayer_IsSelected]);
    return fn ? (fn(tlLayer) != 0) : false;
}

static inline int8_t CallTLLayerGetLabel(void* tlLayer) {
    if (!tlLayer || !S_vtbl_TLLayer) return 0;
    auto fn = reinterpret_cast<Fn_TLLayer_GetLabel>(S_vtbl_TLLayer[kSlot_TLLayer_GetLabel]);
    return fn ? fn(tlLayer) : 0;
}

static inline void* CallTLLayerGetODataPtr(void* tlLayer) {
    if (!tlLayer || !S_vtbl_TLLayer) return nullptr;
    auto fn = reinterpret_cast<Fn_TLLayer_GetODataPtr>(S_vtbl_TLLayer[kSlot_TLLayer_GetODataPtr]);
    return fn ? fn(tlLayer) : nullptr;
}

static inline M_Point CallTLLayerGetLocalMouse(void* tlLayer) {
    if (!tlLayer || !S_vtbl_TLLayer) return M_Point{-32768, -32768};
    auto fn = reinterpret_cast<Fn_TLLayer_GetLocalMouse>(S_vtbl_TLLayer[kSlot_TLLayer_GetLocalMouse]);
    return fn ? fn(tlLayer) : M_Point{-32768, -32768};
}

static inline int32_t CallTLLayerSumCellHeight(void* tlLayer) {
    if (!tlLayer || !S_vtbl_TLLayer) return 1;
    auto fn = reinterpret_cast<Fn_TLLayer_SumCellHeight>(S_vtbl_TLLayer[kSlot_TLLayer_SumCellHeight]);
    return fn ? fn(tlLayer) : 1;
}

// ============================================================================
// ExtendScript Bridge (outside UndoGroup, memory-leak free)
// ============================================================================

static std::string RunExtendScript(const std::string& code) {
    if (!sP) return "";
    try {
        AEGP_SuiteHandler suites(sP);
        AEGP_MemHandle outResultH = nullptr;
        AEGP_MemHandle outErrorH = nullptr;
        A_Err err = suites.UtilitySuite6()->AEGP_ExecuteScript(
            S_my_id, code.c_str(), FALSE, &outResultH, &outErrorH);

        std::string result;
        if (outResultH) {
            A_char* ptr = nullptr;
            if (suites.MemorySuite1()->AEGP_LockMemHandle(outResultH, (void**)&ptr) == A_Err_NONE && ptr) {
                result = ptr;
                suites.MemorySuite1()->AEGP_UnlockMemHandle(outResultH);
            }
            suites.MemorySuite1()->AEGP_FreeMemHandle(outResultH);
        }
        if (outErrorH) {
            A_char* errPtr = nullptr;
            if (suites.MemorySuite1()->AEGP_LockMemHandle(outErrorH, (void**)&errPtr) == A_Err_NONE && errPtr) {
                if (errPtr[0] != '\0') {
                    LogMsg("[ScriptErr] %s", errPtr);
                }
                suites.MemorySuite1()->AEGP_UnlockMemHandle(outErrorH);
            }
            suites.MemorySuite1()->AEGP_FreeMemHandle(outErrorH);
        }
        (void)err;
        return result;
    } catch (...) {
        LogMsg("[ScriptErr] Exception in RunExtendScript");
        return "";
    }
}

static void EnsureCoreScriptLoaded() {
    if (S_coreScriptLoaded || S_coreScriptPath.empty()) return;
    // Escape single quotes in path
    std::string escaped;
    for (char c : S_coreScriptPath) {
        if (c == '\\' || c == '\'') escaped.push_back('\\');
        escaped.push_back(c);
    }
    std::string cmd = "$.evalFile('" + escaped + "');";
    RunExtendScript(cmd);
    S_coreScriptLoaded = true;
}

// ============================================================================
// Fast AEGP Structural Fingerprint & Hierarchy Cache Refresh
// ============================================================================

static inline uint64_t MixHash(uint64_t h, uint64_t v) {
    h ^= v + 0x9e3779b97f4a7c15ULL + (h << 6) + (h >> 2);
    return h;
}

static void RefreshCompCacheIfNeeded(bool force) {
    if (!sP) return;
    AEGP_SuiteHandler suites(sP);

    AEGP_ItemH activeItem = nullptr;
    if (suites.ItemSuite9()->AEGP_GetActiveItem(&activeItem) != A_Err_NONE || !activeItem) {
        if (S_cachedCompId != 0) {
            S_cachedCompId = 0;
            S_lastFingerprint = 0;
            S_layerMap.clear();
            S_groups.clear();
        }
        return;
    }

    AEGP_ItemType itemType = AEGP_ItemType_NONE;
    if (suites.ItemSuite9()->AEGP_GetItemType(activeItem, &itemType) != A_Err_NONE ||
        itemType != AEGP_ItemType_COMP) {
        return;
    }

    A_long compId = 0;
    suites.ItemSuite9()->AEGP_GetItemID(activeItem, &compId);

    AEGP_CompH compH = nullptr;
    if (suites.CompSuite11()->AEGP_GetCompFromItem(activeItem, &compH) != A_Err_NONE || !compH) {
        return;
    }

    A_long numLayers = 0;
    if (suites.LayerSuite9()->AEGP_GetCompNumLayers(compH, &numLayers) != A_Err_NONE) {
        return;
    }

    // Build fast C++ fingerprint (< 0.05ms) and layerID -> AEGP_LayerH map
    uint64_t fp = MixHash(0x5055464f4c44ULL, (uint64_t)compId);
    fp = MixHash(fp, (uint64_t)numLayers);

    struct RawLayer {
        AEGP_LayerH handle;
        AEGP_LayerIDVal id;
        int32_t index1;
        bool isPrecomp;
        int8_t label;
    };
    std::vector<RawLayer> rawLayers;
    rawLayers.reserve((size_t)numLayers);

    for (A_long i = 0; i < numLayers; ++i) {
        AEGP_LayerH lyrH = nullptr;
        if (suites.LayerSuite9()->AEGP_GetCompLayerByIndex(compH, i, &lyrH) != A_Err_NONE || !lyrH) {
            continue;
        }
        AEGP_LayerIDVal lyrId = 0;
        suites.LayerSuite9()->AEGP_GetLayerID(lyrH, &lyrId);

        AEGP_LabelID labelId = AEGP_Label_NONE;
        suites.LayerSuite9()->AEGP_GetLayerLabel(lyrH, &labelId);

        AEGP_LayerFlags flags = 0;
        suites.LayerSuite9()->AEGP_GetLayerFlags(lyrH, &flags);

        AEGP_ItemH srcItem = nullptr;
        bool isPrecomp = false;
        A_long srcId = 0;
        if (suites.LayerSuite9()->AEGP_GetLayerSourceItem(lyrH, &srcItem) == A_Err_NONE && srcItem) {
            AEGP_ItemType st = AEGP_ItemType_NONE;
            if (suites.ItemSuite9()->AEGP_GetItemType(srcItem, &st) == A_Err_NONE && st == AEGP_ItemType_COMP) {
                isPrecomp = true;
            }
            suites.ItemSuite9()->AEGP_GetItemID(srcItem, &srcId);
        }

        AEGP_LayerH parentH = nullptr;
        suites.LayerSuite9()->AEGP_GetLayerParent(lyrH, &parentH);

        fp = MixHash(fp, (uint64_t)(uintptr_t)lyrH);
        fp = MixHash(fp, (uint64_t)lyrId);
        fp = MixHash(fp, ((uint64_t)(uint8_t)labelId) | ((uint64_t)flags << 8));
        fp = MixHash(fp, (uint64_t)srcId);
        fp = MixHash(fp, (uint64_t)(uintptr_t)parentH);

        rawLayers.push_back(RawLayer{lyrH, lyrId, (int32_t)(i + 1), isPrecomp, (int8_t)labelId});
    }

    if (!force && compId == S_cachedCompId && fp == S_lastFingerprint) {
        return;
    }

    S_cachedCompId = (int32_t)compId;
    S_lastFingerprint = fp;

    // Seed base map with pure C++ info (instant precomp detection even before script scan)
    std::unordered_map<int32_t, void*> idToHandle;
    idToHandle.reserve(rawLayers.size() * 2 + 1);
    std::unordered_map<void*, LayerVisInfo> newMap;
    newMap.reserve(rawLayers.size() * 2 + 1);

    for (const auto& rl : rawLayers) {
        idToHandle[(int32_t)rl.id] = (void*)rl.handle;
        LayerVisInfo info;
        info.compId = (int32_t)compId;
        info.layerId = (int32_t)rl.id;
        info.layerIndex = rl.index1;
        info.isPrecomp = rl.isPrecomp;
        info.labelIdx = rl.label;
        newMap[(void*)rl.handle] = info;
    }

    // Query ExtendScript core for expanded group hierarchy tags (only when fingerprint changed)
    EnsureCoreScriptLoaded();
    std::string scanCmd = "(typeof __PU_scanComp === 'function') ? __PU_scanComp(" +
                          std::to_string((int32_t)compId) + ") : '';";
    std::string scanOut = RunExtendScript(scanCmd);

    std::vector<GroupDef> newGroups;
    if (!scanOut.empty()) {
        std::istringstream ss(scanOut);
        std::string line;
        while (std::getline(ss, line)) {
            if (!line.empty() && line.back() == '\r') line.pop_back();
            if (line.rfind("GRP|", 0) == 0) {
                // GRP|gid|headerLayerId|depth|labelIdx|startIdx|endIdx
                std::vector<std::string> toks;
                std::istringstream ls(line);
                std::string tok;
                while (std::getline(ls, tok, '|')) toks.push_back(tok);
                if (toks.size() >= 7) {
                    GroupDef g;
                    g.gid = toks[1];
                    g.headerLayerId = std::atoi(toks[2].c_str());
                    g.depth = std::atoi(toks[3].c_str());
                    g.labelIdx = (int8_t)std::atoi(toks[4].c_str());
                    g.startIdx = std::atoi(toks[5].c_str());
                    g.endIdx = std::atoi(toks[6].c_str());
                    newGroups.push_back(g);
                }
            } else if (line.rfind("LYR|", 0) == 0) {
                // LYR|layerId|layerIndex|isPrecomp|isHeader|indentDepth|innermostGid|innermostLabel
                std::vector<std::string> toks;
                std::istringstream ls(line);
                std::string tok;
                while (std::getline(ls, tok, '|')) toks.push_back(tok);
                if (toks.size() >= 8) {
                    int32_t lid = std::atoi(toks[1].c_str());
                    auto itH = idToHandle.find(lid);
                    if (itH != idToHandle.end()) {
                        auto itInfo = newMap.find(itH->second);
                        if (itInfo != newMap.end()) {
                            LayerVisInfo& info = itInfo->second;
                            info.isPrecomp = (std::atoi(toks[3].c_str()) != 0) || info.isPrecomp;
                            info.isExpandedHeader = (std::atoi(toks[4].c_str()) != 0);
                            info.indentDepth = std::atoi(toks[5].c_str());
                            info.innerGroupLabel = (int8_t)std::atoi(toks[7].c_str());
                        }
                    }
                }
            }
        }
    }

    // Link enclosing groups onto every layer in O(layers * groups)
    for (auto& kv : newMap) {
        LayerVisInfo& info = kv.second;
        int maxD = -1;
        for (int gi = 0; gi < (int)newGroups.size(); ++gi) {
            const GroupDef& g = newGroups[gi];
            if (info.layerIndex >= g.startIdx && info.layerIndex <= g.endIdx) {
                info.enclosingGroupIndices.push_back(gi);
                if (g.depth > maxD) {
                    maxD = g.depth;
                    info.innerGroupDepth = g.depth;
                    info.innerGroupLabel = g.labelIdx;
                }
            }
        }
    }

    S_groups = std::move(newGroups);
    S_layerMap = std::move(newMap);
    S_loggedFirstDraw = false;
    LogMsg("[Cache] comp=%d layers=%zu groups=%zu", S_cachedCompId, S_layerMap.size(), S_groups.size());

    if (S_lastPano && S_vtbl_Pano) {
        auto fnInval = reinterpret_cast<Fn_OutlinePano_InvalPano>(S_vtbl_Pano[kSlot_Pano_InvalPano]);
        if (fnInval) fnInval(S_lastPano, 1);
    }
}

// ============================================================================
// Execute Queued Action Safely on Main Thread
// ============================================================================

static void ProcessPendingAction() {
    if (S_pending.op == PendingOp::None || !sP) return;
    PendingAction act = S_pending;
    S_pending = PendingAction{};

    EnsureCoreScriptLoaded();

    std::string res;
    if (act.op == PendingOp::ToggleByLayerID) {
        std::string cmd = "__PU_toggleByLayerID(" +
                          std::to_string(act.compId) + ", " +
                          std::to_string(act.layerId) + ", " +
                          (act.allowMulti ? "true" : "false") + ");";
        res = RunExtendScript(cmd);
    } else if (act.op == PendingOp::ToggleSelected) {
        res = RunExtendScript("__PU_toggleSelected();");
    } else if (act.op == PendingOp::FoldAll) {
        res = RunExtendScript("__PU_foldAll();");
    }

    LogMsg("[Action] op=%d comp=%d layer=%d -> %s", (int)act.op, act.compId, act.layerId, res.c_str());
    S_forceRefresh = true;
    RefreshCompCacheIfNeeded(true);
}

static void ScheduleAction(PendingOp op, int32_t compId, int32_t layerId, bool allowMulti) {
    S_pending.op = op;
    S_pending.compId = compId;
    S_pending.layerId = layerId;
    S_pending.allowMulti = allowMulti;
    dispatch_async(dispatch_get_main_queue(), ^{
        ProcessPendingAction();
    });
}

// ============================================================================
// Custom Crisp Vector Folder Icon Drawing (Group Therapy Style)
// ============================================================================

static void DrawFolderIcon(void* drawbot, const M_Rect& iconRect, int8_t labelIdx, bool isExpanded, bool isSelected) {
    if (!S_paintRectF || !drawbot) return;

    // 1. Cleanly cover AE's default precomp icon inside iconRect with AE's exact row background
    ColorRGBA bg{0.137f, 0.137f, 0.137f, 1.0f};
    if (S_getTopicBackColor) {
        const ColorRGBA* pBg = S_getTopicBackColor(isSelected);
        if (pBg) bg = *pBg;
    }
    M_FloatRect eraseR{
        (double)iconRect.left - 1.0,
        (double)iconRect.top,
        (double)iconRect.right + 1.0,
        (double)iconRect.bottom
    };
    S_paintRectF(drawbot, bg, eraseR);

    // 2. Compute centered 13x10 vector icon box
    double cx = 0.5 * ((double)iconRect.left + (double)iconRect.right);
    double cy = 0.5 * ((double)iconRect.top + (double)iconRect.bottom);
    double x = std::floor(cx - 6.5);
    double y = std::floor(cy - 5.0);

    ColorRGBA lbl = GetAELabelColor(labelIdx, 1.0f);
    ColorRGBA neutralLight{0.76f, 0.76f, 0.78f, 1.0f};
    ColorRGBA neutralBack{0.54f, 0.54f, 0.57f, 1.0f};
    ColorRGBA white{0.96f, 0.96f, 0.97f, 1.0f};

    if (isExpanded) {
        // OPEN FOLDER (matches Group Therapy expanded icon: top tab + darker back + angled lighter open front flap)
        ColorRGBA backCol  = LerpColor(neutralBack, lbl, 0.42f, 0.92f);
        ColorRGBA frontCol = LerpColor(white, lbl, 0.35f, 0.98f);
        ColorRGBA edgeCol  = LerpColor(white, lbl, 0.18f, 0.95f);

        // Folder tab (top-left)
        M_FloatRect tabR{x + 0.5, y + 1.0, x + 5.3, y + 2.8};
        S_paintRectF(drawbot, backCol, tabR);

        // Back plate
        M_FloatRect backR{x + 0.5, y + 2.6, x + 11.3, y + 9.5};
        S_paintRectF(drawbot, backCol, backR);

        // Subtle inner dark crease between back plate and open flap
        ColorRGBA crease{0.08f, 0.08f, 0.09f, 0.55f};
        M_FloatRect creaseR{x + 1.2, y + 4.0, x + 11.2, y + 5.0};
        S_paintRectF(drawbot, crease, creaseR);

        // Angled open front flap (6 subpixel slices forming a smooth tilted parallelogram)
        const int slices = 6;
        const double flapTop = y + 4.6;
        const double flapBot = y + 9.6;
        const double sliceH = (flapBot - flapTop) / (double)slices;
        for (int s = 0; s < slices; ++s) {
            double t = 1.0 - ((double)s / (double)(slices - 1)); // 1 at top -> 0 at bottom
            double shift = t * 1.9;
            double sy0 = flapTop + s * sliceH;
            double sy1 = sy0 + sliceH + 0.25;
            M_FloatRect band{x + 0.6 + shift, sy0, x + 11.4 + shift, sy1};
            S_paintRectF(drawbot, (s == 0) ? edgeCol : frontCol, band);
        }
    } else {
        // CLOSED FOLDER (clean flat folder silhouette tinted with label color + crisp top crease)
        ColorRGBA tabCol   = LerpColor(neutralLight, lbl, 0.48f, 0.92f);
        ColorRGBA bodyCol  = LerpColor(neutralLight, lbl, 0.36f, 0.88f);
        ColorRGBA creaseCol{0.10f, 0.10f, 0.11f, 0.45f};

        // Top tab
        M_FloatRect tabR{x + 0.5, y + 1.2, x + 5.5, y + 3.0};
        S_paintRectF(drawbot, tabCol, tabR);

        // Main closed folder body
        M_FloatRect bodyR{x + 0.5, y + 2.8, x + 12.2, y + 9.6};
        S_paintRectF(drawbot, bodyCol, bodyR);

        // Subtle top fold shadow line
        M_FloatRect foldR{x + 1.0, y + 3.8, x + 11.7, y + 4.6};
        S_paintRectF(drawbot, creaseCol, foldR);

        // Tiny bright top lip highlight on closed folder
        ColorRGBA lip{1.0f, 1.0f, 1.0f, 0.28f};
        M_FloatRect lipR{x + 0.5, y + 4.6, x + 12.2, y + 5.2};
        S_paintRectF(drawbot, lip, lipR);
    }
}

// ============================================================================
// Hooked Vtable Methods for CTLLayer & CTLOutlinePano
// ============================================================================

static constexpr int16_t kIndentStepPx = 14;

static M_Rect Hook_TLLayer_GetSubPaneRect(void* self, int16_t subpane) {
    M_Rect r = S_orig_TLLayer_GetSubPaneRect(self, subpane);
    if (S_visualsEnabled && subpane == 0x41 && t_inIndentDraw > 0) {
        void* beeLayer = GetBEELayerFromTLLayer(self);
        auto it = S_layerMap.find(beeLayer);
        if (it != S_layerMap.end() && it->second.indentDepth > 0) {
            int16_t shift = (int16_t)(it->second.indentDepth * kIndentStepPx);
            int16_t maxLeft = (int16_t)(r.right - 22);
            if (r.left + shift < maxLeft) {
                r.left = (int16_t)(r.left + shift);
            } else if (maxLeft > r.left) {
                r.left = maxLeft;
            }
        }
    }
    return r;
}

static void Hook_TLLayer_DrawNameAndIcon(void* self, void* drawbot) {
    t_inIndentDraw++;
    S_orig_TLLayer_DrawNameAndIcon(self, drawbot);
    t_inIndentDraw--;

    if (!S_visualsEnabled || !drawbot) return;

    void* beeLayer = GetBEELayerFromTLLayer(self);
    auto it = S_layerMap.find(beeLayer);
    if (it == S_layerMap.end()) return;

    const LayerVisInfo& info = it->second;
    if (!info.isPrecomp && !info.isExpandedHeader) return;

    // Compute exact icon rect matching CTLLayer::Draw_NameAndIcon (with indent applied)
    t_inIndentDraw++;
    M_Rect colRect = Hook_TLLayer_GetSubPaneRect(self, 0x41);
    t_inIndentDraw--;

    int16_t rowH = (int16_t)(colRect.bottom - colRect.top);
    if (rowH < 10 || colRect.right - colRect.left < 14) return;

    M_Rect iconRect;
    iconRect.top    = (int16_t)(colRect.top + 1);
    iconRect.bottom = (int16_t)(colRect.bottom - 1);
    iconRect.left   = (int16_t)(colRect.left + 2);
    iconRect.right  = (int16_t)(colRect.left + rowH - 1);
    if (iconRect.right > colRect.right) iconRect.right = colRect.right;

    int8_t lbl = CallTLLayerGetLabel(self);
    bool isSel = CallTLLayerIsSelected(self);
    static int s_iconLogCount = 0;
    if (s_iconLogCount < 4) {
        s_iconLogCount++;
        LogMsg("[IconDraw] lyr=%d exp=%d ind=%d lbl=%d col=(L=%d,T=%d,R=%d,B=%d) icon=(L=%d,T=%d,R=%d,B=%d)",
               info.layerIndex, info.isExpandedHeader ? 1 : 0, info.indentDepth, (int)lbl,
               colRect.left, colRect.top, colRect.right, colRect.bottom,
               iconRect.left, iconRect.top, iconRect.right, iconRect.bottom);
    }
    DrawFolderIcon(drawbot, iconRect, lbl, info.isExpandedHeader, isSel);
}

static void Hook_TLLayer_DrawName(void* self, void* drawbot) {
    t_inIndentDraw++;
    S_orig_TLLayer_DrawName(self, drawbot);
    t_inIndentDraw--;
}

static void Hook_TLLayer_GetRenameInfo(void* self, int16_t a1, void* renameInfo) {
    t_inIndentDraw++;
    S_orig_TLLayer_GetRenameInfo(self, a1, renameInfo);
    t_inIndentDraw--;
}

static void Hook_TLLayer_Draw(void* self, void* drawbot) {
    S_orig_TLLayer_Draw(self, drawbot);

    if (!S_visualsEnabled || !drawbot || !S_paintRectF) return;

    void* beeLayer = GetBEELayerFromTLLayer(self);
    auto it = S_layerMap.find(beeLayer);
    if (it == S_layerMap.end()) return;

    const LayerVisInfo& info = it->second;

    // Query unshifted row geometry (subpane 2 = left pane row, subpane 0x41 = NameAndIcon column)
    M_Rect fullRow = S_orig_TLLayer_GetSubPaneRect(self, 2);
    M_Rect nameCol = S_orig_TLLayer_GetSubPaneRect(self, 0x41);

    int16_t boxLeft  = (int16_t)(fullRow.left + 1);
    int16_t boxRight = (nameCol.right > fullRow.left + 28) ? (int16_t)(nameCol.right - 1) : (int16_t)(fullRow.right - 1);
    if (boxRight <= boxLeft + 10 || fullRow.bottom <= fullRow.top) return;

    // 1. Update per-frame outline accumulator for CTLOutlinePano::DrawDone
    if (S_inPanoDraw && !S_frameBoxes.empty()) {
        // Snap bottom of any preceding group whose endIdx < this layerIndex
        for (auto& fb : S_frameBoxes) {
            if (fb.seenAny && fb.sawLast && !fb.snappedByNextRow && info.layerIndex > fb.endIdx) {
                if (fullRow.top > fb.minTop && fullRow.top >= fb.maxBottom) {
                    fb.maxBottom = fullRow.top;
                }
                fb.snappedByNextRow = true;
            }
        }

        // Accumulate this row into every enclosing expanded group
        for (int gi : info.enclosingGroupIndices) {
            if (gi < 0 || gi >= (int)S_frameBoxes.size()) continue;
            FrameGroupBox& fb = S_frameBoxes[gi];
            const GroupDef& g = S_groups[gi];

            fb.seenAny = true;
            fb.left  = boxLeft;
            fb.right = boxRight;
            if (fullRow.top < fb.minTop) fb.minTop = fullRow.top;
            if (fullRow.bottom > fb.maxBottom) fb.maxBottom = fullRow.bottom;

            if (info.layerIndex == g.startIdx) {
                fb.sawHeader = true;
                fb.headerBottom = fullRow.bottom;
            }
            if (info.layerIndex == g.endIdx) {
                fb.sawLast = true;
                // SumCellHeightMultiples_D returns exact total visible pixel height of this layer + open sub-rows
                int32_t totalPx = CallTLLayerSumCellHeight(self);
                int16_t rowH = (int16_t)(fullRow.bottom - fullRow.top);
                if (totalPx > rowH && totalPx < 4000) {
                    int16_t extBot = (int16_t)(fullRow.top + totalPx);
                    if (extBot > fb.maxBottom) fb.maxBottom = extBot;
                }
            }
        }
    }

    // 2. Paint soft translucent Group Therapy row wash (never covering right-side switches)
    if (info.innerGroupDepth >= 0) {
        double inset = info.innerGroupDepth * 2.0;
        double x0 = (double)boxLeft + inset;
        double x1 = (double)boxRight - inset;
        if (x1 > x0 + 4.0) {
            int8_t tintLabel = info.isExpandedHeader ? CallTLLayerGetLabel(self) : info.innerGroupLabel;
            float alpha = info.isExpandedHeader ? 0.19f : 0.085f;
            ColorRGBA wash = GetAELabelColor(tintLabel, alpha);
            M_FloatRect r{x0, (double)fullRow.top, x1, (double)fullRow.bottom};
            S_paintRectF(drawbot, wash, r);
        }
    }
}

static void Hook_Pano_Dispose(void* self) {
    if (S_lastPano == self) S_lastPano = nullptr;
    S_orig_Pano_Dispose(self);
}

static void Hook_Pano_Draw(void* self, void* drawbot, M_Rect* dirtyRect) {
    S_lastPano = self;
    S_inPanoDraw = true;
    S_frameBoxes.clear();
    if (S_visualsEnabled && !S_groups.empty()) {
        S_frameBoxes.resize(S_groups.size());
        for (size_t i = 0; i < S_groups.size(); ++i) {
            S_frameBoxes[i].groupIndex = (int)i;
            S_frameBoxes[i].depth      = S_groups[i].depth;
            S_frameBoxes[i].labelIdx   = S_groups[i].labelIdx;
            S_frameBoxes[i].endIdx     = S_groups[i].endIdx;
        }
    }

    S_orig_Pano_Draw(self, drawbot, dirtyRect);
    S_inPanoDraw = false;
}

static void Hook_Pano_DrawDone(void* self, void* drawbot) {
    if (S_visualsEnabled && drawbot && S_paintRectF && !S_frameBoxes.empty()) {
        // Draw continuous tinted outlines outermost-first (depth 0 -> 1 -> 2 ...)
        std::vector<const FrameGroupBox*> order;
        order.reserve(S_frameBoxes.size());
        for (const auto& fb : S_frameBoxes) {
            if (fb.seenAny && fb.maxBottom > fb.minTop && fb.right > fb.left + 8) {
                order.push_back(&fb);
            }
        }
        std::sort(order.begin(), order.end(), [](const FrameGroupBox* a, const FrameGroupBox* b) {
            if (a->depth != b->depth) return a->depth < b->depth;
            return a->minTop < b->minTop;
        });

        if (!S_loggedFirstDraw && !order.empty()) {
            S_loggedFirstDraw = true;
            for (const FrameGroupBox* fb : order) {
                LogMsg("[DrawBox] depth=%d lbl=%d rect=(L=%d,T=%d,R=%d,B=%d) hdr=%d last=%d hdrB=%d",
                       fb->depth, (int)fb->labelIdx, fb->left, fb->minTop, fb->right, fb->maxBottom,
                       fb->sawHeader ? 1 : 0, fb->sawLast ? 1 : 0, fb->headerBottom);
            }
        }

        // Crisp 1-physical-pixel hairline (0.5pt on 2x Retina, 1.0pt on 1x)
        CGFloat backingScale = [[NSScreen mainScreen] backingScaleFactor];
        const double stroke = (backingScale >= 1.5) ? 0.5 : 1.0;
        const double sepH   = stroke;
        for (const FrameGroupBox* fb : order) {
            double insetX   = fb->depth * 1.5;
            double insetTop = fb->sawHeader ? (fb->depth * 1.0) : 0.0;
            double insetBot = fb->sawLast   ? (fb->depth * 1.0) : 0.0;

            double x0 = (double)fb->left + insetX;
            double x1 = (double)fb->right - insetX;
            double y0 = (double)fb->minTop + insetTop;
            double y1 = (double)fb->maxBottom - insetBot;
            if (x1 <= x0 + 4.0 || y1 <= y0 + 2.0) continue;

            ColorRGBA border = GetAELabelColor(fb->labelIdx, 0.88f);

            // Left vertical line
            S_paintRectF(drawbot, border, M_FloatRect{x0, y0, x0 + stroke, y1});
            // Right vertical line
            S_paintRectF(drawbot, border, M_FloatRect{x1 - stroke, y0, x1, y1});
            // Top horizontal line (only if header row is visible)
            if (fb->sawHeader) {
                S_paintRectF(drawbot, border, M_FloatRect{x0, y0, x1, y0 + stroke});
            }
            // Bottom horizontal line (only if last child row is visible)
            if (fb->sawLast) {
                S_paintRectF(drawbot, border, M_FloatRect{x0, y1 - stroke, x1, y1});
            }
            // Subtle hairline divider separating header row from children
            if (fb->sawHeader && fb->headerBottom > fb->minTop && fb->maxBottom > fb->headerBottom + 2) {
                ColorRGBA sep = GetAELabelColor(fb->labelIdx, 0.28f);
                S_paintRectF(drawbot, sep, M_FloatRect{
                    x0 + stroke,
                    (double)fb->headerBottom - sepH,
                    x1 - stroke,
                    (double)fb->headerBottom
                });
            }
        }
    }

    S_orig_Pano_DrawDone(self, drawbot);
}

static uint8_t Hook_TLLayer_DoClickNameAndIcon(void* self, const void* mouseEvent) {
    // Detect single left-click directly on a precomp's folder icon -> toggle inline!
    if (S_visualsEnabled && mouseEvent && S_getClickCount) {
        bool isCtx = S_isContextClick ? S_isContextClick(mouseEvent) : false;
        int32_t clicks = S_getClickCount(mouseEvent);
        NSEventModifierFlags mods = [NSEvent modifierFlags];
        bool cmdOrCtrl = ((mods & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) != 0);

        if (!isCtx && !cmdOrCtrl && clicks == 1) {
            void* beeLayer = GetBEELayerFromTLLayer(self);
            auto it = S_layerMap.find(beeLayer);
            if (it != S_layerMap.end() && (it->second.isPrecomp || it->second.isExpandedHeader)) {
                M_Point localPt = CallTLLayerGetLocalMouse(self);
                M_Rect nameRect = S_orig_TLLayer_GetSubPaneRect(self, 0x41);
                int16_t rowH    = (int16_t)(nameRect.bottom - nameRect.top);
                int16_t indent  = (int16_t)(it->second.indentDepth * kIndentStepPx);
                int16_t iconLeft  = (int16_t)(nameRect.left + indent);
                int16_t iconRight = (int16_t)(iconLeft + std::max<int16_t>(rowH + 2, 18));

                if (localPt.h >= iconLeft - 2 && localPt.h <= iconRight &&
                    localPt.v >= nameRect.top && localPt.v <= nameRect.bottom) {
                    LogMsg("[IconClick] HIT comp=%d layer=%d pt=(h=%d,v=%d) iconX=[%d..%d]",
                           it->second.compId, it->second.layerId, localPt.h, localPt.v, iconLeft, iconRight);
                    ScheduleAction(PendingOp::ToggleByLayerID, it->second.compId, it->second.layerId, true);
                    return 1; // Consumed!
                }
            }
        }
    }

    return S_orig_TLLayer_DoClickNameAndIcon(self, mouseEvent);
}

static void Hook_TLLayer_DoubleClick(void* self, int16_t mods) {
    // Option + Double-Click on any precomp row -> unfold/fold inline!
    // Normal Double-Click (no Option) -> standard AE behavior (opens precomp tab).
    NSEventModifierFlags nsMods = [NSEvent modifierFlags];
    bool optHeld = ((nsMods & NSEventModifierFlagOption) != 0);
    if (optHeld) {
        void* beeLayer = GetBEELayerFromTLLayer(self);
        auto it = S_layerMap.find(beeLayer);
        if (it != S_layerMap.end() && (it->second.isPrecomp || it->second.isExpandedHeader)) {
            ScheduleAction(PendingOp::ToggleByLayerID, it->second.compId, it->second.layerId, false);
            return;
        }
    }
    S_orig_TLLayer_DoubleClick(self, mods);
}

// ============================================================================
// Safe Vtable Patching & Restoration (Zero Code Patching!)
// ============================================================================

static bool MakeRangeWritable(void* addr, size_t len) {
    vm_size_t pageSize = (vm_size_t)getpagesize();
    mach_vm_address_t start = ((mach_vm_address_t)(uintptr_t)addr) & ~(mach_vm_address_t)(pageSize - 1);
    mach_vm_address_t end   = ((mach_vm_address_t)(uintptr_t)addr + len + pageSize - 1) & ~(mach_vm_address_t)(pageSize - 1);
    mach_vm_size_t    size  = end - start;

    kern_return_t kr = mach_vm_protect(
        mach_task_self(), start, size, FALSE,
        VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    if (kr != KERN_SUCCESS) {
        // Fallback without VM_PROT_COPY
        kr = mach_vm_protect(
            mach_task_self(), start, size, FALSE,
            VM_PROT_READ | VM_PROT_WRITE);
    }
    return (kr == KERN_SUCCESS);
}

static bool InstallTimelineHooks() {
    S_vtbl_TLLayer = (void**)dlsym(RTLD_DEFAULT, "_ZTV8CTLLayer");
    S_vtbl_Pano    = (void**)dlsym(RTLD_DEFAULT, "_ZTV14CTLOutlinePano");

    S_paintRectM         = (Fn_EDB_PaintRect_M)dlsym(RTLD_DEFAULT, "_Z13EDB_PaintRectPN5dvaui7drawbot7DrawbotERKNS0_9ColorRGBAERK6M_Rect");
    S_paintRectF         = (Fn_EDB_PaintRect_F)dlsym(RTLD_DEFAULT, "_Z13EDB_PaintRectPN5dvaui7drawbot7DrawbotERKNS0_9ColorRGBAERK11M_FloatRect");
    S_frameRectM         = (Fn_EDB_FrameRect_M)dlsym(RTLD_DEFAULT, "_Z13EDB_FrameRectPN5dvaui7drawbot7DrawbotERKNS0_9ColorRGBAERK6M_Rectfb");
    S_frameRectF         = (Fn_EDB_FrameRect_F)dlsym(RTLD_DEFAULT, "_Z13EDB_FrameRectPN5dvaui7drawbot7DrawbotERKNS0_9ColorRGBAERK11M_FloatRectf");
    S_getAppearanceColor = (Fn_CAppearance_GetColor)dlsym(RTLD_DEFAULT, "_ZN11CAppearance8GetColorE13APR_ColorTypesb");
    S_gAppearancePtr     = (void**)dlsym(RTLD_DEFAULT, "gAppearance");
    S_getTopicBackColor  = (Fn_GetTopicBackColor)dlsym(RTLD_DEFAULT, "_ZN2ae13skinutilities8timeline17GetTopicBackColorEb");
    S_getClickCount      = (Fn_MouseEvent_GetClickCount)dlsym(RTLD_DEFAULT, "_ZNK5dvaui2ui10MouseEvent13GetClickCountEv");
    S_isContextClick     = (Fn_MouseEvent_IsContextClick)dlsym(RTLD_DEFAULT, "_ZNK5dvaui2ui10MouseEvent18IsContextMenuClickEv");

    if (!S_vtbl_TLLayer || !S_vtbl_Pano || !S_paintRectF) {
        LogMsg("[Hooks] Missing required symbols (vtbl_TLLayer=%p vtbl_Pano=%p paintRectF=%p) -> fallback mode",
               (void*)S_vtbl_TLLayer, (void*)S_vtbl_Pano, (void*)S_paintRectF);
        return false;
    }

    // Mathematical anchor verification: confirm vtable layout matches AE 25.1 exactly!
    void* anchorDraw  = dlsym(RTLD_DEFAULT, "_ZN12CTLTopicPane4DrawEPN5dvaui7drawbot7DrawbotE");
    void* anchorOData = dlsym(RTLD_DEFAULT, "_ZN12CTLTopicPane11GetODataPtrEv");
    if (!anchorDraw || !anchorOData ||
        S_vtbl_TLLayer[kSlot_TLLayer_Draw] != anchorDraw ||
        S_vtbl_TLLayer[kSlot_TLLayer_GetODataPtr] != anchorOData) {
        LogMsg("[Hooks] Vtable layout mismatch! expected draw=%p got=%p, expected odata=%p got=%p -> safe fallback",
               anchorDraw, S_vtbl_TLLayer[kSlot_TLLayer_Draw],
               anchorOData, S_vtbl_TLLayer[kSlot_TLLayer_GetODataPtr]);
        return false;
    }

    if (!MakeRangeWritable(&S_vtbl_TLLayer[0], sizeof(void*) * 305) ||
        !MakeRangeWritable(&S_vtbl_Pano[0],    sizeof(void*) * 245)) {
        LogMsg("[Hooks] mach_vm_protect failed -> safe fallback");
        return false;
    }

    // Save originals
    S_orig_TLLayer_Draw               = (Fn_TLLayer_Draw)S_vtbl_TLLayer[kSlot_TLLayer_Draw];
    S_orig_TLLayer_DrawName           = (Fn_TLLayer_DrawName)S_vtbl_TLLayer[kSlot_TLLayer_DrawName];
    S_orig_TLLayer_GetRenameInfo      = (Fn_TLLayer_GetRenameInfo)S_vtbl_TLLayer[kSlot_TLLayer_GetRenameInfo];
    S_orig_TLLayer_GetSubPaneRect     = (Fn_TLLayer_GetSubPaneRect)S_vtbl_TLLayer[kSlot_TLLayer_GetTopicSubPaneRect];
    S_orig_TLLayer_DrawNameAndIcon    = (Fn_TLLayer_DrawNameAndIcon)S_vtbl_TLLayer[kSlot_TLLayer_DrawNameAndIcon];
    S_orig_TLLayer_DoClickNameAndIcon = (Fn_TLLayer_DoClickNameAndIcon)S_vtbl_TLLayer[kSlot_TLLayer_DoClickNameAndIcon];
    S_orig_TLLayer_DoubleClick        = (Fn_TLLayer_DoubleClick)S_vtbl_TLLayer[kSlot_TLLayer_DoubleClick];

    S_orig_Pano_Dispose               = (Fn_OutlinePano_Dispose)S_vtbl_Pano[kSlot_Pano_Dispose];
    S_orig_Pano_Draw                  = (Fn_OutlinePano_Draw)S_vtbl_Pano[kSlot_Pano_Draw];
    S_orig_Pano_DrawDone              = (Fn_OutlinePano_DrawDone)S_vtbl_Pano[kSlot_Pano_DrawDone];

    // Install vtable hooks
    S_vtbl_TLLayer[kSlot_TLLayer_Draw]                = (void*)Hook_TLLayer_Draw;
    S_vtbl_TLLayer[kSlot_TLLayer_DrawName]            = (void*)Hook_TLLayer_DrawName;
    S_vtbl_TLLayer[kSlot_TLLayer_GetRenameInfo]       = (void*)Hook_TLLayer_GetRenameInfo;
    S_vtbl_TLLayer[kSlot_TLLayer_GetTopicSubPaneRect] = (void*)Hook_TLLayer_GetSubPaneRect;
    S_vtbl_TLLayer[kSlot_TLLayer_DrawNameAndIcon]     = (void*)Hook_TLLayer_DrawNameAndIcon;
    S_vtbl_TLLayer[kSlot_TLLayer_DoClickNameAndIcon]  = (void*)Hook_TLLayer_DoClickNameAndIcon;
    S_vtbl_TLLayer[kSlot_TLLayer_DoubleClick]         = (void*)Hook_TLLayer_DoubleClick;

    S_vtbl_Pano[kSlot_Pano_Dispose]                   = (void*)Hook_Pano_Dispose;
    S_vtbl_Pano[kSlot_Pano_Draw]                      = (void*)Hook_Pano_Draw;
    S_vtbl_Pano[kSlot_Pano_DrawDone]                  = (void*)Hook_Pano_DrawDone;

    S_hooksInstalled = true;
    LogMsg("[Hooks] Installed native CTLLayer + CTLOutlinePano hooks successfully!");
    return true;
}

static void RestoreTimelineHooks() {
    if (!S_hooksInstalled) return;
    if (S_vtbl_TLLayer) {
        if (S_orig_TLLayer_Draw)               S_vtbl_TLLayer[kSlot_TLLayer_Draw]                = (void*)S_orig_TLLayer_Draw;
        if (S_orig_TLLayer_DrawName)           S_vtbl_TLLayer[kSlot_TLLayer_DrawName]            = (void*)S_orig_TLLayer_DrawName;
        if (S_orig_TLLayer_GetRenameInfo)      S_vtbl_TLLayer[kSlot_TLLayer_GetRenameInfo]       = (void*)S_orig_TLLayer_GetRenameInfo;
        if (S_orig_TLLayer_GetSubPaneRect)     S_vtbl_TLLayer[kSlot_TLLayer_GetTopicSubPaneRect] = (void*)S_orig_TLLayer_GetSubPaneRect;
        if (S_orig_TLLayer_DrawNameAndIcon)    S_vtbl_TLLayer[kSlot_TLLayer_DrawNameAndIcon]     = (void*)S_orig_TLLayer_DrawNameAndIcon;
        if (S_orig_TLLayer_DoClickNameAndIcon) S_vtbl_TLLayer[kSlot_TLLayer_DoClickNameAndIcon]  = (void*)S_orig_TLLayer_DoClickNameAndIcon;
        if (S_orig_TLLayer_DoubleClick)        S_vtbl_TLLayer[kSlot_TLLayer_DoubleClick]         = (void*)S_orig_TLLayer_DoubleClick;
    }
    if (S_vtbl_Pano) {
        if (S_orig_Pano_Dispose)  S_vtbl_Pano[kSlot_Pano_Dispose]  = (void*)S_orig_Pano_Dispose;
        if (S_orig_Pano_Draw)     S_vtbl_Pano[kSlot_Pano_Draw]     = (void*)S_orig_Pano_Draw;
        if (S_orig_Pano_DrawDone) S_vtbl_Pano[kSlot_Pano_DrawDone] = (void*)S_orig_Pano_DrawDone;
    }
    S_lastPano = nullptr;
    S_hooksInstalled = false;
    LogMsg("[Hooks] Restored original vtables cleanly.");
}

// ============================================================================
// Text Input Guard for Local Hotkey Monitor
// ============================================================================

static bool IsUserTypingInTextField() {
    NSWindow* kw = [NSApp keyWindow];
    if (!kw) return false;
    NSResponder* fr = [kw firstResponder];
    if (!fr) return false;
    if ([fr isKindOfClass:[NSText class]] || [fr isKindOfClass:[NSTextView class]] || [fr isKindOfClass:[NSTextField class]]) {
        return true;
    }
    NSString* cls = NSStringFromClass([fr class]);
    if ([cls rangeOfString:@"Text" options:NSCaseInsensitiveSearch].location != NSNotFound ||
        [cls rangeOfString:@"Edit" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        return true;
    }
    return false;
}

// ============================================================================
// AEGP Hooks (Idle, Command, UpdateMenu, Death, EntryPoint)
// ============================================================================

static A_Err IdleHook(
    AEGP_GlobalRefcon plugin_refconP,
    AEGP_IdleRefcon refconP,
    A_long* max_sleepPL)
{
    try {
        if (S_pending.op != PendingOp::None) {
            ProcessPendingAction();
        }
        bool force = S_forceRefresh;
        S_forceRefresh = false;
        RefreshCompCacheIfNeeded(force);
    } catch (...) {
        LogMsg("[IdleHook] Caught exception");
    }
    return A_Err_NONE;
}

static A_Err CommandHook(
    AEGP_GlobalRefcon plugin_refconP,
    AEGP_CommandRefcon refconP,
    AEGP_Command command,
    AEGP_HookPriority hook_priority,
    A_Boolean already_handledB,
    A_Boolean* handledPB)
{
    if (command == S_cmdToggle) {
        ScheduleAction(PendingOp::ToggleSelected, 0, 0, true);
        if (handledPB) *handledPB = TRUE;
        return A_Err_NONE;
    }
    if (command == S_cmdFoldAll) {
        ScheduleAction(PendingOp::FoldAll, 0, 0, false);
        if (handledPB) *handledPB = TRUE;
        return A_Err_NONE;
    }
    if (command == S_cmdVisuals) {
        S_visualsEnabled = !S_visualsEnabled;
        if (S_lastPano && S_vtbl_Pano) {
            auto fnInval = reinterpret_cast<Fn_OutlinePano_InvalPano>(S_vtbl_Pano[kSlot_Pano_InvalPano]);
            if (fnInval) fnInval(S_lastPano, 1);
        }
        if (handledPB) *handledPB = TRUE;
        return A_Err_NONE;
    }

    // Any other AE command (Undo, Redo, Open, Duplicate, Delete, etc.) -> mark cache dirty
    S_forceRefresh = true;
    return A_Err_NONE;
}

static A_Err UpdateMenuHook(
    AEGP_GlobalRefcon plugin_refconP,
    AEGP_UpdateMenuRefcon refconP,
    AEGP_WindowType active_window)
{
    if (!sP) return A_Err_NONE;
    try {
        AEGP_SuiteHandler suites(sP);
        suites.CommandSuite1()->AEGP_EnableCommand(S_cmdToggle);
        suites.CommandSuite1()->AEGP_EnableCommand(S_cmdFoldAll);
        suites.CommandSuite1()->AEGP_EnableCommand(S_cmdVisuals);
        suites.CommandSuite1()->AEGP_CheckMarkMenuCommand(S_cmdVisuals, S_visualsEnabled ? TRUE : FALSE);
    } catch (...) {}
    return A_Err_NONE;
}

static A_Err DeathHook(
    AEGP_GlobalRefcon plugin_refconP,
    AEGP_DeathRefcon refconP)
{
    if (S_keyEventMonitor != nil) {
        [NSEvent removeMonitor:S_keyEventMonitor];
        S_keyEventMonitor = nil;
    }
    RestoreTimelineHooks();
    S_layerMap.clear();
    S_groups.clear();
    S_frameBoxes.clear();
    return A_Err_NONE;
}

extern "C" __attribute__((visibility("default"))) A_Err EntryPointFunc(
    struct SPBasicSuite* pica_basicP,
    A_long major_versionL,
    A_long minor_versionL,
    const A_char* file_pathZ,
    const A_char* res_pathZ,
    AEGP_PluginID aegp_plugin_id,
    void* global_refconPV)
{
    A_Err err = A_Err_NONE;
    sP = pica_basicP;

    // Locate bundled core ExtendScript inside PrecompUnfold.plugin/Contents/Resources/
    if (res_pathZ && res_pathZ[0] != '\0') {
        std::string rpath(res_pathZ);
        // On macOS AE passes .../PrecompUnfold.plugin/Contents/Resources or .../PrecompUnfold.rsrc
        size_t slash = rpath.find_last_of('/');
        if (rpath.size() > 5 && rpath.substr(rpath.size() - 5) == ".rsrc" && slash != std::string::npos) {
            rpath = rpath.substr(0, slash);
        }
        S_coreScriptPath = rpath + "/precomp_unfold_core.jsx";
    }
    if (S_coreScriptPath.empty() || access(S_coreScriptPath.c_str(), R_OK) != 0) {
        // Fallback via dladdr on our own binary path
        Dl_info selfInfo{};
        if (dladdr((void*)&EntryPointFunc, &selfInfo) && selfInfo.dli_fname) {
            std::string binPath(selfInfo.dli_fname);
            size_t pos = binPath.rfind("/MacOS/");
            if (pos != std::string::npos) {
                S_coreScriptPath = binPath.substr(0, pos) + "/Resources/precomp_unfold_core.jsx";
            }
        }
    }

    LogMsg("=== PrecompUnfold Init (script=%s) ===", S_coreScriptPath.c_str());

    AEGP_SuiteHandler suites(pica_basicP);

    ERR(suites.UtilitySuite6()->AEGP_RegisterWithAEGP(
        reinterpret_cast<AEGP_GlobalRefcon>(global_refconPV), "PrecompUnfold", &S_my_id));

    // Register menu commands under Layer menu
    ERR(suites.CommandSuite1()->AEGP_GetUniqueCommand(&S_cmdToggle));
    ERR(suites.CommandSuite1()->AEGP_GetUniqueCommand(&S_cmdFoldAll));
    ERR(suites.CommandSuite1()->AEGP_GetUniqueCommand(&S_cmdVisuals));

    if (!err) {
        suites.CommandSuite1()->AEGP_InsertMenuCommand(
            S_cmdToggle, "PrecompUnfold: Toggle Precomp Inline (Opt+E)", AEGP_Menu_LAYER, AEGP_MENU_INSERT_AT_BOTTOM);
        suites.CommandSuite1()->AEGP_InsertMenuCommand(
            S_cmdFoldAll, "PrecompUnfold: Fold All Precomps (Opt+Shift+E)", AEGP_Menu_LAYER, AEGP_MENU_INSERT_AT_BOTTOM);
        suites.CommandSuite1()->AEGP_InsertMenuCommand(
            S_cmdVisuals, "PrecompUnfold: Native Timeline Visuals", AEGP_Menu_LAYER, AEGP_MENU_INSERT_AT_BOTTOM);
    }

    ERR(suites.RegisterSuite5()->AEGP_RegisterCommandHook(
        S_my_id, AEGP_HP_BeforeAE, AEGP_Command_ALL, CommandHook, NULL));
    ERR(suites.RegisterSuite5()->AEGP_RegisterUpdateMenuHook(S_my_id, UpdateMenuHook, NULL));
    ERR(suites.RegisterSuite5()->AEGP_RegisterIdleHook(S_my_id, IdleHook, NULL));
    ERR(suites.RegisterSuite5()->AEGP_RegisterDeathHook(S_my_id, DeathHook, NULL));

    // Install native Group Therapy timeline rendering & icon-click hooks
    InstallTimelineHooks();

    // Install local hotkey monitor: Option+E (toggle) and Option+Shift+E (fold all)
    // Uses physical keyCode 14 ('E') so it works on both EN and RU keyboard layouts!
    if (!err && S_keyEventMonitor == nil) {
        S_keyEventMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                                                  handler:^NSEvent* (NSEvent* event) {
            if ([event isARepeat]) return event;
            unsigned short code = [event keyCode];
            if (code == 14) { // physical 'E' key (works in EN & RU layouts!)
                NSEventModifierFlags flags = [event modifierFlags] & NSEventModifierFlagDeviceIndependentFlagsMask;
                bool opt   = (flags & NSEventModifierFlagOption) != 0;
                bool shift = (flags & NSEventModifierFlagShift) != 0;
                bool cmd   = (flags & NSEventModifierFlagCommand) != 0;
                bool ctrl  = (flags & NSEventModifierFlagControl) != 0;
                if (opt && !cmd && !ctrl && !IsUserTypingInTextField()) {
                    ScheduleAction(shift ? PendingOp::FoldAll : PendingOp::ToggleSelected, 0, 0, true);
                    return nil;
                }
            }
            return event;
        }];
    }

    return err;
}
