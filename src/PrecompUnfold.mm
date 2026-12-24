// PrecompUnfold.mm
// Native macOS (arm64) AEGP Plugin for Adobe After Effects 2025
// Unfolds & folds Precomps inline in AE's native Timeline panel with
// collapsible folder visuals: real indentation, clickable open/closed
// folder icons, tinted washes, and continuous label-colored group outlines.

#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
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
using Fn_TLLayer_DragReorderHitTest = void* (*)(void* self, int16_t adjY, void* topicArray, int16_t* outBarY, int16_t* outSide);
using Fn_TLLayer_DragReorder = void (*)(void* self, M_Point startPt);
using Fn_TLLayer_ReorderSelection = void (*)(void* self, int32_t newIdx);

using Fn_OutlinePano_Dispose  = void (*)(void* self);
using Fn_OutlinePano_Draw     = void (*)(void* self, void* drawbot, M_Rect* dirtyRect);
using Fn_OutlinePano_DrawDone = void (*)(void* self, void* drawbot);
using Fn_OutlinePano_InvalPano= void (*)(void* self, uint8_t flag);
using Fn_OutlinePano_SetRolloverTopic = void (*)(void* self, void* topicPane, int16_t subpane, int32_t btnClass);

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
static constexpr size_t kSlot_TLLayer_DragReorderHitTest = 78;
static constexpr size_t kSlot_TLLayer_DragReorder        = 81;
static constexpr size_t kSlot_TLLayer_ReorderSelection   = 83;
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
static constexpr size_t kSlot_Pano_SetRolloverTopic      = 245;

static void** S_vtbl_TLLayer = nullptr;
static void** S_vtbl_Pano    = nullptr;
static void*  S_tlLayerVptr  = nullptr;
static bool   S_hooksInstalled = false;
static void*  S_lastPano     = nullptr;
static bool   S_loggedFirstDraw = false;

static Fn_TLLayer_DragReorderHitTest S_orig_TLLayer_DragReorderHitTest = nullptr;
static Fn_TLLayer_DragReorder        S_orig_TLLayer_DragReorder = nullptr;
static Fn_TLLayer_ReorderSelection   S_orig_TLLayer_ReorderSelection = nullptr;
static Fn_TLLayer_Draw               S_orig_TLLayer_Draw = nullptr;
static Fn_TLLayer_DrawName           S_orig_TLLayer_DrawName = nullptr;
static Fn_TLLayer_GetRenameInfo      S_orig_TLLayer_GetRenameInfo = nullptr;
static Fn_TLLayer_GetSubPaneRect     S_orig_TLLayer_GetSubPaneRect = nullptr;
static Fn_TLLayer_DrawNameAndIcon    S_orig_TLLayer_DrawNameAndIcon = nullptr;
static Fn_TLLayer_DoClickNameAndIcon S_orig_TLLayer_DoClickNameAndIcon = nullptr;
static Fn_TLLayer_DoubleClick        S_orig_TLLayer_DoubleClick = nullptr;

static Fn_OutlinePano_Dispose          S_orig_Pano_Dispose = nullptr;
static Fn_OutlinePano_Draw             S_orig_Pano_Draw = nullptr;
static Fn_OutlinePano_DrawDone         S_orig_Pano_DrawDone = nullptr;
static Fn_OutlinePano_SetRolloverTopic S_orig_Pano_SetRolloverTopic = nullptr;

// ============================================================================
// Plugin Global State & Cached Hierarchy Data
// ============================================================================

static AEGP_PluginID S_my_id = 0L;
static SPBasicSuite* sP = nullptr;
static std::string   S_coreScriptPath;
static bool          S_coreScriptLoaded = false;
static bool          S_visualsEnabled = true;

static AEGP_Command  S_cmdToggle    = 0L;
static AEGP_Command  S_cmdGroupOpen = 0L;
static AEGP_Command  S_cmdFoldAll   = 0L;
static AEGP_Command  S_cmdVisuals   = 0L;

static id            S_keyEventMonitor = nil;
static id            S_hoverEventMonitor = nil;

// Pending async action executed cleanly on AE main thread / IdleHook
enum class PendingOp {
    None = 0,
    ToggleByLayerID,
    ToggleSelected,
    FoldAll,
    GroupSelectedOpen,
    DropSelectedIntoPrecomp
};

struct PendingAction {
    PendingOp op = PendingOp::None;
    int32_t compId = 0;
    int32_t layerId = 0;
    bool allowMulti = false;
};

static PendingAction S_pending;
static bool          S_forceRefresh = true;
static bool          S_pendingUndoFlag = false;
static int           S_inScriptExec = 0;
static uint64_t      S_lastFingerprint = 0;
static int32_t       S_cachedCompId = 0;

struct ScopedScriptGuard {
    ScopedScriptGuard()  { ++S_inScriptExec; }
    ~ScopedScriptGuard() { --S_inScriptExec; }
};

static void WakeAEEventLoop() {
    NSEvent* ev = [NSEvent otherEventWithType:NSEventTypeApplicationDefined
                                     location:NSZeroPoint
                                modifierFlags:0
                                    timestamp:0
                                 windowNumber:0
                                      context:nil
                                      subtype:0x5055
                                        data1:0
                                        data2:0];
    if (ev) {
        [NSApp postEvent:ev atStart:NO];
    }
}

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

// Visible row geometry snapshot populated during CTLOutlinePano::Draw
// Used by Drag-Drop onto closed folders and Option+Hover live frame preview
struct VisibleRowInfo {
    void*   tlLayer = nullptr;
    void*   beeLayer = nullptr;
    int32_t compId = 0;
    int32_t layerId = 0;
    int8_t  labelIdx = 0;
    bool    isPrecomp = false;
    bool    isExpandedHeader = false;
    bool    isSelected = false;
    bool    hasIconRect = false;
    M_Rect  fullRow{};
    M_Rect  iconRect{};
    int16_t boxLeft = 0;
    int16_t boxRight = 0;
};

static std::vector<VisibleRowInfo> S_visibleRows;

// Drag-and-drop onto closed precomp state
static bool    S_inLayerDrag = false;
static bool    S_dropHandledInReorder = false;
static int32_t S_dropTargetCompId = 0;
static int32_t S_dropTargetLayerId = 0;
static int8_t  S_dropTargetLabel = 15;
static M_Rect  S_dropTargetRow{};
static int16_t S_dropTargetBoxLeft = 0;
static int16_t S_dropTargetBoxRight = 0;

// Option+Hover live frame preview state & LRU thumbnail cache
static void*    S_hoverTopic = nullptr;
static int32_t  S_previewTargetCompId = 0;
static int32_t  S_previewTargetLayerId = 0;
static int8_t   S_previewTargetLabel = 15;
static bool     S_previewRenderQueued = false;
static NSPanel*     S_previewPanel = nil;
static NSImageView* S_previewImageView = nil;
static NSTextField* S_previewTitleLabel = nil;
static NSTextField* S_previewMetaLabel = nil;
static NSView*      S_previewRootView = nil;

struct ThumbCacheEntry {
    int32_t   srcItemId = 0;
    int32_t   frameNum = 0;
    uint32_t  tsTag = 0;
    NSImage*  image = nil;
    NSString* title = nil;
    NSString* meta = nil;
};
static std::vector<ThumbCacheEntry> S_thumbCache;

static void HideHoverPreview();
static void UpdateHoverPreviewFromCurrentMouse();
static void InvalidateLastPano();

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
    if (!sP || S_inScriptExec > 0) return "";
    ScopedScriptGuard guard;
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
    if (!sP || S_inScriptExec > 0 || S_inLayerDrag) return;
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
    bool wasUndo = S_pendingUndoFlag;
    S_pendingUndoFlag = false;
    std::string scanCmd = "(typeof __PU_scanComp === 'function') ? __PU_scanComp(" +
                          std::to_string((int32_t)compId) + ", " +
                          (wasUndo ? "true" : "false") + ") : '';";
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
    S_hoverTopic = nullptr;
    S_loggedFirstDraw = false;
    LogMsg("[Cache] comp=%d layers=%zu groups=%zu", S_cachedCompId, S_layerMap.size(), S_groups.size());

    InvalidateLastPano();
}

static void InvalidateLastPano() {
    if (S_lastPano && S_vtbl_Pano) {
        auto fnInval = reinterpret_cast<Fn_OutlinePano_InvalPano>(S_vtbl_Pano[kSlot_Pano_InvalPano]);
        if (fnInval) fnInval(S_lastPano, 1);
    }
}

// ============================================================================
// Native Option+Hover Live Frame Preview (AEGP RenderSuite5 + Floating NSPanel)
// ============================================================================

static void ClearThumbCache() {
    for (auto& e : S_thumbCache) {
        if (e.image) { [e.image release]; e.image = nil; }
        if (e.title) { [e.title release]; e.title = nil; }
        if (e.meta)  { [e.meta release];  e.meta = nil; }
    }
    S_thumbCache.clear();
}

static void EnsurePreviewPanelCreated() {
    if (S_previewPanel != nil) return;
    NSRect frame = NSMakeRect(0, 0, 320, 224);
    S_previewPanel = [[NSPanel alloc] initWithContentRect:frame
                                                styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    [S_previewPanel setLevel:NSPopUpMenuWindowLevel];
    [S_previewPanel setOpaque:NO];
    [S_previewPanel setBackgroundColor:[NSColor clearColor]];
    [S_previewPanel setHasShadow:YES];
    [S_previewPanel setIgnoresMouseEvents:YES];
    [S_previewPanel setHidesOnDeactivate:YES];
    [S_previewPanel setReleasedWhenClosed:NO];

    S_previewRootView = [[NSView alloc] initWithFrame:frame];
    [S_previewRootView setWantsLayer:YES];
    S_previewRootView.layer.backgroundColor = [NSColor colorWithSRGBRed:0.114 green:0.114 blue:0.122 alpha:0.96].CGColor;
    S_previewRootView.layer.cornerRadius = 8.0;
    S_previewRootView.layer.masksToBounds = YES;
    S_previewRootView.layer.borderWidth = 1.0;
    S_previewRootView.layer.borderColor = [NSColor colorWithSRGBRed:0.42 green:0.42 blue:0.46 alpha:0.85].CGColor;

    S_previewImageView = [[NSImageView alloc] initWithFrame:NSMakeRect(6, 36, 308, 182)];
    [S_previewImageView setImageScaling:NSImageScaleProportionallyUpOrDown];
    [S_previewImageView setWantsLayer:YES];
    S_previewImageView.layer.cornerRadius = 4.0;
    S_previewImageView.layer.masksToBounds = YES;
    [S_previewRootView addSubview:S_previewImageView];

    S_previewTitleLabel = [[NSTextField alloc] initWithFrame:NSMakeRect(10, 18, 300, 15)];
    [S_previewTitleLabel setBezeled:NO];
    [S_previewTitleLabel setDrawsBackground:NO];
    [S_previewTitleLabel setEditable:NO];
    [S_previewTitleLabel setSelectable:NO];
    [S_previewTitleLabel setFont:[NSFont systemFontOfSize:11.5 weight:NSFontWeightSemibold]];
    [S_previewTitleLabel setTextColor:[NSColor colorWithSRGBRed:0.94 green:0.94 blue:0.96 alpha:1.0]];
    [[S_previewTitleLabel cell] setLineBreakMode:NSLineBreakByTruncatingTail];
    [S_previewRootView addSubview:S_previewTitleLabel];

    S_previewMetaLabel = [[NSTextField alloc] initWithFrame:NSMakeRect(10, 5, 300, 13)];
    [S_previewMetaLabel setBezeled:NO];
    [S_previewMetaLabel setDrawsBackground:NO];
    [S_previewMetaLabel setEditable:NO];
    [S_previewMetaLabel setSelectable:NO];
    [S_previewMetaLabel setFont:[NSFont monospacedDigitSystemFontOfSize:10.0 weight:NSFontWeightRegular]];
    [S_previewMetaLabel setTextColor:[NSColor colorWithSRGBRed:0.65 green:0.66 blue:0.70 alpha:1.0]];
    [[S_previewMetaLabel cell] setLineBreakMode:NSLineBreakByTruncatingTail];
    [S_previewRootView addSubview:S_previewMetaLabel];

    [S_previewPanel setContentView:S_previewRootView];
}

static void PositionPreviewPanelNearMouse(CGFloat panelW, CGFloat panelH) {
    if (!S_previewPanel) return;
    NSPoint mouse = [NSEvent mouseLocation];

    // Pick screen containing mouse cursor
    NSRect vis = [[NSScreen mainScreen] visibleFrame];
    for (NSScreen* sc in [NSScreen screens]) {
        if (NSPointInRect(mouse, [sc frame])) {
            vis = [sc visibleFrame];
            break;
        }
    }

    CGFloat x = mouse.x + 20.0;
    CGFloat y = mouse.y - panelH * 0.5;
    if (x + panelW > NSMaxX(vis) - 8.0) {
        x = mouse.x - panelW - 18.0;
    }
    if (x < NSMinX(vis) + 8.0) x = NSMinX(vis) + 8.0;
    if (y + panelH > NSMaxY(vis) - 8.0) y = NSMaxY(vis) - panelH - 8.0;
    if (y < NSMinY(vis) + 8.0) y = NSMinY(vis) + 8.0;

    [S_previewPanel setFrame:NSMakeRect(std::round(x), std::round(y), panelW, panelH) display:YES];
}

static void HideHoverPreview() {
    S_previewTargetCompId = 0;
    S_previewTargetLayerId = 0;
    if (S_previewPanel && [S_previewPanel isVisible]) {
        [S_previewPanel orderOut:nil];
    }
}

static bool RenderPrecompThumbnail(
    int32_t compId,
    int32_t layerId,
    NSImage** outImage,
    NSString** outTitle,
    NSString** outMeta)
{
    if (!sP || !outImage || !outTitle || !outMeta) return false;
    try {
        AEGP_SuiteHandler suites(sP);

        AEGP_ItemH activeItem = nullptr;
        if (suites.ItemSuite9()->AEGP_GetActiveItem(&activeItem) != A_Err_NONE || !activeItem) return false;
        A_long curCompId = 0;
        suites.ItemSuite9()->AEGP_GetItemID(activeItem, &curCompId);
        if ((int32_t)curCompId != compId) return false;

        AEGP_CompH activeCompH = nullptr;
        if (suites.CompSuite11()->AEGP_GetCompFromItem(activeItem, &activeCompH) != A_Err_NONE || !activeCompH) return false;

        A_long numLayers = 0;
        if (suites.LayerSuite9()->AEGP_GetCompNumLayers(activeCompH, &numLayers) != A_Err_NONE) return false;

        AEGP_LayerH targetLyrH = nullptr;
        for (A_long i = 0; i < numLayers; ++i) {
            AEGP_LayerH lh = nullptr;
            if (suites.LayerSuite9()->AEGP_GetCompLayerByIndex(activeCompH, i, &lh) != A_Err_NONE || !lh) continue;
            AEGP_LayerIDVal lid = 0;
            suites.LayerSuite9()->AEGP_GetLayerID(lh, &lid);
            if ((int32_t)lid == layerId) {
                targetLyrH = lh;
                break;
            }
        }
        if (!targetLyrH) return false;

        AEGP_ItemH srcItemH = nullptr;
        if (suites.LayerSuite9()->AEGP_GetLayerSourceItem(targetLyrH, &srcItemH) != A_Err_NONE || !srcItemH) return false;
        AEGP_ItemType st = AEGP_ItemType_NONE;
        if (suites.ItemSuite9()->AEGP_GetItemType(srcItemH, &st) != A_Err_NONE || st != AEGP_ItemType_COMP) return false;

        A_long srcItemId = 0;
        suites.ItemSuite9()->AEGP_GetItemID(srcItemH, &srcItemId);

        AEGP_CompH srcCompH = nullptr;
        if (suites.CompSuite11()->AEGP_GetCompFromItem(srcItemH, &srcCompH) != A_Err_NONE || !srcCompH) return false;

        A_long compW = 0, compH = 0;
        suites.ItemSuite9()->AEGP_GetItemDimensions(srcItemH, &compW, &compH);
        if (compW <= 0 || compH <= 0) return false;

        A_long subLayerCount = 0;
        suites.LayerSuite9()->AEGP_GetCompNumLayers(srcCompH, &subLayerCount);

        A_Time dur{0, 1};
        suites.ItemSuite9()->AEGP_GetItemDuration(srcItemH, &dur);
        A_Time frameDur{1, 30};
        suites.CompSuite11()->AEGP_GetCompFrameDuration(srcCompH, &frameDur);

        A_Time localTime{0, 1};
        if (suites.LayerSuite9()->AEGP_GetLayerCurrentTime(targetLyrH, AEGP_LTimeMode_LayerTime, &localTime) != A_Err_NONE) {
            suites.ItemSuite9()->AEGP_GetItemCurrentTime(srcItemH, &localTime);
        }

        double fdSec = (frameDur.scale > 0 && frameDur.value > 0) ? ((double)frameDur.value / (double)frameDur.scale) : (1.0 / 30.0);
        double durSec = (dur.scale > 0) ? ((double)dur.value / (double)dur.scale) : 0.0;
        double tSec = (localTime.scale > 0) ? ((double)localTime.value / (double)localTime.scale) : 0.0;
        double maxSec = std::max(0.0, durSec - fdSec);
        if (tSec < 0.0) tSec = 0.0;
        if (tSec > maxSec) tSec = maxSec;

        int32_t frameNum = (int32_t)std::llround(tSec / fdSec);
        if (frameNum < 0) frameNum = 0;

        AEGP_TimeStamp ts{};
        suites.RenderSuite5()->AEGP_GetCurrentTimestamp(&ts);
        uint32_t tsTag = 0;
        std::memcpy(&tsTag, ts.a, 4);

        // Check LRU cache first (0ms hit!)
        for (size_t ci = 0; ci < S_thumbCache.size(); ++ci) {
            const auto& ce = S_thumbCache[ci];
            if (ce.srcItemId == (int32_t)srcItemId && ce.frameNum == frameNum && ce.tsTag == tsTag && ce.image) {
                *outImage = [[ce.image retain] autorelease];
                *outTitle = [[ce.title retain] autorelease];
                *outMeta  = [[ce.meta retain] autorelease];
                return true;
            }
        }

        // Resolve UTF-16 comp name
        NSString* titleStr = @"Precomp";
        AEGP_MemHandle nameH = nullptr;
        if (suites.ItemSuite9()->AEGP_GetItemName(S_my_id, srcItemH, &nameH) == A_Err_NONE && nameH) {
            A_UTF16Char* u16 = nullptr;
            if (suites.MemorySuite1()->AEGP_LockMemHandle(nameH, (void**)&u16) == A_Err_NONE && u16) {
                size_t len = 0;
                while (u16[len] != 0 && len < 256) len++;
                titleStr = [NSString stringWithCharacters:u16 length:len];
                suites.MemorySuite1()->AEGP_UnlockMemHandle(nameH);
            }
            suites.MemorySuite1()->AEGP_FreeMemHandle(nameH);
        }

        int mins = (int)(tSec / 60.0);
        double secs = tSec - mins * 60.0;
        NSString* metaStr = [NSString stringWithFormat:@"%dx%d  ·  %d %@  ·  %02d:%05.2f",
                             (int)compW, (int)compH, (int)subLayerCount,
                             (subLayerCount == 1 ? @"layer" : @"layers"),
                             mins, secs];

        // Compute fast downsampled render factor (~320px wide)
        A_short dsf = (A_short)std::lround((double)compW / 320.0);
        if (dsf < 1) dsf = 1;
        if (dsf > 16) dsf = 16;

        A_Time renderTime;
        renderTime.scale = (frameDur.scale > 0) ? frameDur.scale : 10000;
        renderTime.value = (A_long)std::llround(tSec * (double)renderTime.scale);

        AEGP_RenderOptionsH optsH = nullptr;
        if (suites.RenderOptionsSuite3()->AEGP_NewFromItem(S_my_id, srcItemH, &optsH) != A_Err_NONE || !optsH) {
            return false;
        }
        suites.RenderOptionsSuite3()->AEGP_SetTime(optsH, renderTime);
        suites.RenderOptionsSuite3()->AEGP_SetWorldType(optsH, AEGP_WorldType_8);
        suites.RenderOptionsSuite3()->AEGP_SetDownsampleFactor(optsH, dsf, dsf);

        AEGP_FrameReceiptH receiptH = nullptr;
        A_Err rErr = suites.RenderSuite5()->AEGP_RenderAndCheckoutFrame(optsH, nullptr, nullptr, &receiptH);
        suites.RenderOptionsSuite3()->AEGP_Dispose(optsH);
        if (rErr != A_Err_NONE || !receiptH) {
            return false;
        }

        NSImage* renderedImg = nil;
        AEGP_WorldH worldH = nullptr;
        if (suites.RenderSuite5()->AEGP_GetReceiptWorld(receiptH, &worldH) == A_Err_NONE && worldH) {
            A_long w = 0, h = 0;
            A_u_long rowBytes = 0;
            PF_Pixel8* base = nullptr;
            if (suites.WorldSuite3()->AEGP_GetSize(worldH, &w, &h) == A_Err_NONE &&
                suites.WorldSuite3()->AEGP_GetRowBytes(worldH, &rowBytes) == A_Err_NONE &&
                suites.WorldSuite3()->AEGP_GetBaseAddr8(worldH, &base) == A_Err_NONE &&
                w > 0 && h > 0 && base)
            {
                std::vector<uint8_t> rgba((size_t)w * (size_t)h * 4);
                for (A_long y = 0; y < h; ++y) {
                    const PF_Pixel8* srcRow = reinterpret_cast<const PF_Pixel8*>(
                        reinterpret_cast<const uint8_t*>(base) + (size_t)y * (size_t)rowBytes);
                    uint8_t* dstRow = &rgba[(size_t)y * (size_t)w * 4];
                    for (A_long x = 0; x < w; ++x) {
                        const PF_Pixel8 px = srcRow[x];
                        // Subtle dark checkerboard behind transparent pixels
                        uint8_t bg = (((x >> 3) ^ (y >> 3)) & 1) ? 38 : 26;
                        int invA = 255 - (int)px.alpha;
                        int r = (int)px.red   + (bg * invA + 127) / 255;
                        int g = (int)px.green + (bg * invA + 127) / 255;
                        int b = (int)px.blue  + (bg * invA + 127) / 255;
                        dstRow[x * 4 + 0] = (uint8_t)(r > 255 ? 255 : r);
                        dstRow[x * 4 + 1] = (uint8_t)(g > 255 ? 255 : g);
                        dstRow[x * 4 + 2] = (uint8_t)(b > 255 ? 255 : b);
                        dstRow[x * 4 + 3] = 255;
                    }
                }

                CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
                CGDataProviderRef prov = CGDataProviderCreateWithData(nullptr, rgba.data(), rgba.size(), nullptr);
                CGImageRef cgImg = CGImageCreate(
                    (size_t)w, (size_t)h, 8, 32, (size_t)w * 4, cs,
                    kCGBitmapByteOrderDefault | kCGImageAlphaNoneSkipLast,
                    prov, nullptr, true, kCGRenderingIntentDefault);
                if (cgImg) {
                    renderedImg = [[[NSImage alloc] initWithCGImage:cgImg size:NSMakeSize((CGFloat)w, (CGFloat)h)] autorelease];
                    CGImageRelease(cgImg);
                }
                CGDataProviderRelease(prov);
                CGColorSpaceRelease(cs);
            }
        }
        suites.RenderSuite5()->AEGP_CheckinFrame(receiptH);

        if (!renderedImg) return false;

        // Store in LRU cache (max 24 frames)
        if (S_thumbCache.size() >= 24) {
            if (S_thumbCache.front().image) [S_thumbCache.front().image release];
            if (S_thumbCache.front().title) [S_thumbCache.front().title release];
            if (S_thumbCache.front().meta)  [S_thumbCache.front().meta release];
            S_thumbCache.erase(S_thumbCache.begin());
        }
        ThumbCacheEntry entry;
        entry.srcItemId = (int32_t)srcItemId;
        entry.frameNum = frameNum;
        entry.tsTag = tsTag;
        entry.image = [renderedImg retain];
        entry.title = [titleStr retain];
        entry.meta  = [metaStr retain];
        S_thumbCache.push_back(entry);

        *outImage = renderedImg;
        *outTitle = titleStr;
        *outMeta  = metaStr;
        return true;
    } catch (...) {
        LogMsg("[Preview] Caught exception rendering thumbnail");
        return false;
    }
}

static void ExecuteQueuedHoverPreview() {
    S_previewRenderQueued = false;
    if (S_inScriptExec > 0 || S_inLayerDrag || S_previewTargetCompId == 0 || S_previewTargetLayerId == 0) {
        HideHoverPreview();
        return;
    }
    if ([NSEvent pressedMouseButtons] != 0) {
        HideHoverPreview();
        return;
    }
    NSEventModifierFlags mods = [NSEvent modifierFlags] & NSEventModifierFlagDeviceIndependentFlagsMask;
    bool optOnly = ((mods & NSEventModifierFlagOption) != 0) &&
                   ((mods & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) == 0);
    if (!optOnly) {
        HideHoverPreview();
        return;
    }

    NSImage* img = nil;
    NSString* title = nil;
    NSString* meta = nil;
    if (!RenderPrecompThumbnail(S_previewTargetCompId, S_previewTargetLayerId, &img, &title, &meta) || !img) {
        HideHoverPreview();
        return;
    }

    EnsurePreviewPanelCreated();

    // Size popover cleanly to comp aspect ratio (width ~308pt, max height 210pt)
    NSSize imgSz = [img size];
    CGFloat aspect = (imgSz.height > 1.0) ? (imgSz.width / imgSz.height) : (16.0 / 9.0);
    CGFloat viewW = 308.0;
    CGFloat viewH = std::round(viewW / std::max<CGFloat>(0.5, aspect));
    if (viewH > 210.0) {
        viewH = 210.0;
        viewW = std::round(viewH * aspect);
        if (viewW < 180.0) viewW = 180.0;
    }
    if (viewH < 90.0) viewH = 90.0;

    CGFloat panelW = viewW + 12.0;
    CGFloat panelH = viewH + 46.0;

    [S_previewRootView setFrame:NSMakeRect(0, 0, panelW, panelH)];
    [S_previewImageView setFrame:NSMakeRect(6, 40, viewW, viewH)];
    [S_previewTitleLabel setFrame:NSMakeRect(10, 21, panelW - 20, 15)];
    [S_previewMetaLabel setFrame:NSMakeRect(10, 6, panelW - 20, 13)];

    ColorRGBA lbl = GetAELabelColor(S_previewTargetLabel, 0.85f);
    S_previewRootView.layer.borderColor = [NSColor colorWithSRGBRed:lbl.r green:lbl.g blue:lbl.b alpha:0.85].CGColor;

    [S_previewImageView setImage:img];
    [S_previewTitleLabel setStringValue:title];
    [S_previewMetaLabel setStringValue:meta];

    PositionPreviewPanelNearMouse(panelW, panelH);
    [S_previewPanel orderFrontRegardless];
}

static void UpdateHoverPreviewFromCurrentMouse() {
    if (!S_visualsEnabled || S_inLayerDrag || !S_hoverTopic || S_visibleRows.empty()) {
        HideHoverPreview();
        return;
    }
    NSEventModifierFlags mods = [NSEvent modifierFlags] & NSEventModifierFlagDeviceIndependentFlagsMask;
    bool optOnly = ((mods & NSEventModifierFlagOption) != 0) &&
                   ((mods & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) == 0);
    if (!optOnly) {
        HideHoverPreview();
        return;
    }

    // Verify S_hoverTopic is a visible CLOSED precomp row from the latest frame
    const VisibleRowInfo* hitRow = nullptr;
    for (const auto& r : S_visibleRows) {
        if (r.tlLayer == S_hoverTopic && r.isPrecomp && !r.isExpandedHeader && r.hasIconRect) {
            hitRow = &r;
            break;
        }
    }
    if (!hitRow) {
        HideHoverPreview();
        return;
    }

    M_Point pt = CallTLLayerGetLocalMouse(S_hoverTopic);
    bool overIcon = (pt.h >= hitRow->iconRect.left - 4 &&
                     pt.h <= hitRow->iconRect.right + 12 &&
                     pt.v >= hitRow->fullRow.top &&
                     pt.v <= hitRow->fullRow.bottom);
    if (!overIcon) {
        HideHoverPreview();
        return;
    }

    bool targetChanged = (S_previewTargetCompId != hitRow->compId || S_previewTargetLayerId != hitRow->layerId);
    S_previewTargetCompId = hitRow->compId;
    S_previewTargetLayerId = hitRow->layerId;
    S_previewTargetLabel = hitRow->labelIdx;

    if (!targetChanged && S_previewPanel && [S_previewPanel isVisible]) {
        NSRect fr = [S_previewPanel frame];
        PositionPreviewPanelNearMouse(fr.size.width, fr.size.height);
        return;
    }

    if (!S_previewRenderQueued) {
        S_previewRenderQueued = true;
        WakeAEEventLoop();
    }
}

// ============================================================================
// Execute Queued Action Safely on AE Top-Level IdleHook (Never Re-entrant!)
// ============================================================================

static void ProcessPendingAction() {
    if (S_pending.op == PendingOp::None || !sP || S_inScriptExec > 0 || S_inLayerDrag) return;
    PendingAction act = S_pending;
    S_pending = PendingAction{};

    HideHoverPreview();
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
    } else if (act.op == PendingOp::GroupSelectedOpen) {
        res = RunExtendScript("__PU_groupSelectedOpen();");
    } else if (act.op == PendingOp::DropSelectedIntoPrecomp) {
        std::string cmd = "__PU_dropSelectedIntoPrecomp(" +
                          std::to_string(act.compId) + ", " +
                          std::to_string(act.layerId) + ");";
        res = RunExtendScript(cmd);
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
    WakeAEEventLoop();
}

// ============================================================================
// Custom Crisp Vector Folder Icon Drawing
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
        // OPEN FOLDER (top tab + darker back + angled lighter open front flap)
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

    // Record icon rect into S_visibleRows for Hover Preview & Drag-Drop visual cue
    if (S_inPanoDraw) {
        VisibleRowInfo* vr = nullptr;
        for (auto& existing : S_visibleRows) {
            if (existing.beeLayer == beeLayer) { vr = &existing; break; }
        }
        if (!vr) {
            S_visibleRows.push_back(VisibleRowInfo{});
            vr = &S_visibleRows.back();
        }
        vr->tlLayer = self;
        vr->beeLayer = beeLayer;
        vr->compId = info.compId;
        vr->layerId = info.layerId;
        vr->labelIdx = lbl;
        vr->isPrecomp = info.isPrecomp;
        vr->isExpandedHeader = info.isExpandedHeader;
        vr->isSelected = isSel;
        vr->iconRect = iconRect;
        vr->hasIconRect = true;
    }

    // Spring-open folder icon visually when hovering a layer drag over this closed folder!
    bool drawOpen = info.isExpandedHeader || (S_inLayerDrag && S_dropTargetLayerId == info.layerId && S_dropTargetCompId == info.compId);
    DrawFolderIcon(drawbot, iconRect, lbl, drawOpen, isSel);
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
    if (!S_tlLayerVptr && self) {
        S_tlLayerVptr = *(void**)self;
    }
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

    // Record row geometry into S_visibleRows for Drag-Drop hit testing & Hover Preview
    if (S_inPanoDraw) {
        VisibleRowInfo* vr = nullptr;
        for (auto& existing : S_visibleRows) {
            if (existing.beeLayer == beeLayer) { vr = &existing; break; }
        }
        if (!vr) {
            S_visibleRows.push_back(VisibleRowInfo{});
            vr = &S_visibleRows.back();
        }
        vr->tlLayer = self;
        vr->beeLayer = beeLayer;
        vr->compId = info.compId;
        vr->layerId = info.layerId;
        vr->labelIdx = CallTLLayerGetLabel(self);
        vr->isPrecomp = info.isPrecomp;
        vr->isExpandedHeader = info.isExpandedHeader;
        vr->isSelected = CallTLLayerIsSelected(self);
        vr->fullRow = fullRow;
        vr->boxLeft = boxLeft;
        vr->boxRight = boxRight;
    }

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

    // 2. Paint soft translucent row wash (never covering right-side switches)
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
    S_hoverTopic = nullptr;
    S_visibleRows.clear();
    HideHoverPreview();
    S_orig_Pano_Dispose(self);
}

static void Hook_Pano_SetRolloverTopic(void* self, void* topicPane, int16_t subpane, int32_t btnClass) {
    S_orig_Pano_SetRolloverTopic(self, topicPane, subpane, btnClass);
    if (topicPane && S_tlLayerVptr && *(void**)topicPane == S_tlLayerVptr) {
        S_hoverTopic = topicPane;
    } else {
        S_hoverTopic = nullptr;
    }
    UpdateHoverPreviewFromCurrentMouse();
}

static void Hook_Pano_Draw(void* self, void* drawbot, M_Rect* dirtyRect) {
    S_lastPano = self;
    S_inPanoDraw = true;
    S_visibleRows.clear();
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

    // Paint glowing drop-target feedback when dragging layer(s) onto a closed precomp folder!
    if (S_visualsEnabled && drawbot && S_paintRectF && S_inLayerDrag && S_dropTargetLayerId != 0) {
        double x0 = (double)S_dropTargetBoxLeft;
        double x1 = (double)S_dropTargetBoxRight;
        double y0 = (double)S_dropTargetRow.top;
        double y1 = (double)S_dropTargetRow.bottom;
        if (x1 > x0 + 8.0 && y1 > y0 + 4.0) {
            ColorRGBA fillCol   = GetAELabelColor(S_dropTargetLabel, 0.28f);
            ColorRGBA borderCol = GetAELabelColor(S_dropTargetLabel, 0.98f);
            S_paintRectF(drawbot, fillCol, M_FloatRect{x0, y0, x1, y1});
            const double s = 1.5;
            S_paintRectF(drawbot, borderCol, M_FloatRect{x0, y0, x1, y0 + s});
            S_paintRectF(drawbot, borderCol, M_FloatRect{x0, y1 - s, x1, y1});
            S_paintRectF(drawbot, borderCol, M_FloatRect{x0, y0, x0 + s, y1});
            S_paintRectF(drawbot, borderCol, M_FloatRect{x1 - s, y0, x1, y1});
        }
    }

    S_orig_Pano_DrawDone(self, drawbot);
}

// ============================================================================
// Drag & Drop onto Closed Precomp Folder Hooks
// ============================================================================

static void* Hook_TLLayer_DragReorderHitTest(
    void* self,
    int16_t adjY,
    void* topicArray,
    int16_t* outBarY,
    int16_t* outSide)
{
    if (S_visualsEnabled && S_inLayerDrag && !S_visibleRows.empty()) {
        M_Point pt = CallTLLayerGetLocalMouse(self);
        const VisibleRowInfo* hit = nullptr;
        for (const auto& r : S_visibleRows) {
            if (!r.isPrecomp || r.isExpandedHeader || r.isSelected) continue;
            int16_t rowH = (int16_t)(r.fullRow.bottom - r.fullRow.top);
            if (rowH < 8) continue;
            // Generous center drop zone (~65% of row height); top/bottom edges keep normal reorder between rows!
            int16_t margin = std::max<int16_t>(3, (int16_t)(rowH / 5));
            if (pt.v >= r.fullRow.top + margin && pt.v <= r.fullRow.bottom - margin) {
                hit = &r;
                break;
            }
        }

        if (hit) {
            bool changed = (S_dropTargetLayerId != hit->layerId || S_dropTargetCompId != hit->compId);
            S_dropTargetCompId   = hit->compId;
            S_dropTargetLayerId  = hit->layerId;
            S_dropTargetLabel    = hit->labelIdx;
            S_dropTargetRow      = hit->fullRow;
            S_dropTargetBoxLeft  = hit->boxLeft;
            S_dropTargetBoxRight = hit->boxRight;
            if (changed) {
                InvalidateLastPano();
            }
            // Setting *outBarY = -100 hides AE's blue separation bar & suppresses stray reorder on release
            if (outBarY) *outBarY = -100;
            if (outSide) *outSide = 0;
            return nullptr;
        } else if (S_dropTargetLayerId != 0) {
            S_dropTargetLayerId = 0;
            S_dropTargetCompId = 0;
            InvalidateLastPano();
        }
    }

    return S_orig_TLLayer_DragReorderHitTest(self, adjY, topicArray, outBarY, outSide);
}

static void Hook_TLLayer_DragReorder(void* self, M_Point startPt) {
    HideHoverPreview();
    S_inLayerDrag = true;
    S_dropHandledInReorder = false;
    S_dropTargetLayerId = 0;
    S_dropTargetCompId = 0;

    S_orig_TLLayer_DragReorder(self, startPt);

    int32_t dropComp = S_dropTargetCompId;
    int32_t dropLyr  = S_dropTargetLayerId;
    bool handled     = S_dropHandledInReorder;

    S_inLayerDrag = false;
    S_dropHandledInReorder = false;
    S_dropTargetLayerId = 0;
    S_dropTargetCompId = 0;
    InvalidateLastPano();

    // Check if user released mouse over a closed folder without pressing Escape (keyCode 53)
    if (!handled && dropLyr != 0 && dropComp != 0) {
        bool escDown = CGEventSourceKeyState(kCGEventSourceStateCombinedSessionState, (CGKeyCode)53);
        if (!escDown) {
            LogMsg("[DropIntoFolder] comp=%d targetLayer=%d", dropComp, dropLyr);
            ScheduleAction(PendingOp::DropSelectedIntoPrecomp, dropComp, dropLyr, false);
        }
    }
}

static void Hook_TLLayer_ReorderSelection(void* self, int32_t newIdx) {
    if (S_inLayerDrag && S_dropTargetLayerId != 0 && S_dropTargetCompId != 0) {
        S_dropHandledInReorder = true;
        int32_t dropComp = S_dropTargetCompId;
        int32_t dropLyr  = S_dropTargetLayerId;
        S_dropTargetLayerId = 0;
        S_dropTargetCompId = 0;
        LogMsg("[DropIntoFolder/Reorder] comp=%d targetLayer=%d", dropComp, dropLyr);
        ScheduleAction(PendingOp::DropSelectedIntoPrecomp, dropComp, dropLyr, false);
        return;
    }
    S_orig_TLLayer_ReorderSelection(self, newIdx);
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
        !MakeRangeWritable(&S_vtbl_Pano[0],    sizeof(void*) * 260)) {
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

    // Install core vtable hooks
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

    // Anchor-verified optional hooks: Drag & Drop onto closed folders
    void* anchorDragHit = dlsym(RTLD_DEFAULT, "_ZN10CTopicPane19DragReorder_HitTestEsP11CTopicArrayPsS2_");
    void* anchorDrag    = dlsym(RTLD_DEFAULT, "_ZN10CTopicPane11DragReorderE7M_Point");
    if (anchorDragHit && anchorDrag &&
        S_vtbl_TLLayer[kSlot_TLLayer_DragReorderHitTest] == anchorDragHit &&
        S_vtbl_TLLayer[kSlot_TLLayer_DragReorder]        == anchorDrag &&
        S_vtbl_TLLayer[kSlot_TLLayer_ReorderSelection]   != nullptr) {
        S_orig_TLLayer_DragReorderHitTest = (Fn_TLLayer_DragReorderHitTest)S_vtbl_TLLayer[kSlot_TLLayer_DragReorderHitTest];
        S_orig_TLLayer_DragReorder        = (Fn_TLLayer_DragReorder)S_vtbl_TLLayer[kSlot_TLLayer_DragReorder];
        S_orig_TLLayer_ReorderSelection   = (Fn_TLLayer_ReorderSelection)S_vtbl_TLLayer[kSlot_TLLayer_ReorderSelection];
        S_vtbl_TLLayer[kSlot_TLLayer_DragReorderHitTest] = (void*)Hook_TLLayer_DragReorderHitTest;
        S_vtbl_TLLayer[kSlot_TLLayer_DragReorder]        = (void*)Hook_TLLayer_DragReorder;
        S_vtbl_TLLayer[kSlot_TLLayer_ReorderSelection]   = (void*)Hook_TLLayer_ReorderSelection;
        LogMsg("[Hooks] Installed Drag & Drop onto closed folder hooks!");
    } else {
        LogMsg("[Hooks] DragReorder anchors did not match -> skipping drop-into-folder hook safely");
    }

    // Anchor-verified optional hook: Rollover tracking for Option+Hover preview
    // Verified via exported secondary-vtable boundary anchors at [256] (typeinfo) & [259] (thunk GetSupervisor)
    void* anchorPanoTI  = dlsym(RTLD_DEFAULT, "_ZTI14CTLOutlinePano");
    void* anchorPanoSup = dlsym(RTLD_DEFAULT, "_ZThn48_N11CBureaucrat13GetSupervisorEv");
    if (anchorPanoTI && anchorPanoSup &&
        S_vtbl_Pano[256] == anchorPanoTI &&
        S_vtbl_Pano[259] == anchorPanoSup &&
        S_vtbl_Pano[kSlot_Pano_SetRolloverTopic] != nullptr) {
        S_orig_Pano_SetRolloverTopic = (Fn_OutlinePano_SetRolloverTopic)S_vtbl_Pano[kSlot_Pano_SetRolloverTopic];
        S_vtbl_Pano[kSlot_Pano_SetRolloverTopic] = (void*)Hook_Pano_SetRolloverTopic;
        LogMsg("[Hooks] Installed SetRolloverTopic hook for Option+Hover preview!");
    } else {
        LogMsg("[Hooks] CTLOutlinePano rollover anchors did not match -> skipping hover preview hook safely");
    }

    S_hooksInstalled = true;
    LogMsg("[Hooks] Installed native CTLLayer + CTLOutlinePano hooks successfully!");
    return true;
}

static void RestoreTimelineHooks() {
    if (!S_hooksInstalled) return;
    if (S_vtbl_TLLayer) {
        if (S_orig_TLLayer_DragReorderHitTest) S_vtbl_TLLayer[kSlot_TLLayer_DragReorderHitTest] = (void*)S_orig_TLLayer_DragReorderHitTest;
        if (S_orig_TLLayer_DragReorder)        S_vtbl_TLLayer[kSlot_TLLayer_DragReorder]        = (void*)S_orig_TLLayer_DragReorder;
        if (S_orig_TLLayer_ReorderSelection)   S_vtbl_TLLayer[kSlot_TLLayer_ReorderSelection]   = (void*)S_orig_TLLayer_ReorderSelection;
        if (S_orig_TLLayer_Draw)               S_vtbl_TLLayer[kSlot_TLLayer_Draw]                = (void*)S_orig_TLLayer_Draw;
        if (S_orig_TLLayer_DrawName)           S_vtbl_TLLayer[kSlot_TLLayer_DrawName]            = (void*)S_orig_TLLayer_DrawName;
        if (S_orig_TLLayer_GetRenameInfo)      S_vtbl_TLLayer[kSlot_TLLayer_GetRenameInfo]       = (void*)S_orig_TLLayer_GetRenameInfo;
        if (S_orig_TLLayer_GetSubPaneRect)     S_vtbl_TLLayer[kSlot_TLLayer_GetTopicSubPaneRect] = (void*)S_orig_TLLayer_GetSubPaneRect;
        if (S_orig_TLLayer_DrawNameAndIcon)    S_vtbl_TLLayer[kSlot_TLLayer_DrawNameAndIcon]     = (void*)S_orig_TLLayer_DrawNameAndIcon;
        if (S_orig_TLLayer_DoClickNameAndIcon) S_vtbl_TLLayer[kSlot_TLLayer_DoClickNameAndIcon]  = (void*)S_orig_TLLayer_DoClickNameAndIcon;
        if (S_orig_TLLayer_DoubleClick)        S_vtbl_TLLayer[kSlot_TLLayer_DoubleClick]         = (void*)S_orig_TLLayer_DoubleClick;
    }
    if (S_vtbl_Pano) {
        if (S_orig_Pano_Dispose)          S_vtbl_Pano[kSlot_Pano_Dispose]          = (void*)S_orig_Pano_Dispose;
        if (S_orig_Pano_Draw)             S_vtbl_Pano[kSlot_Pano_Draw]             = (void*)S_orig_Pano_Draw;
        if (S_orig_Pano_DrawDone)         S_vtbl_Pano[kSlot_Pano_DrawDone]         = (void*)S_orig_Pano_DrawDone;
        if (S_orig_Pano_SetRolloverTopic) S_vtbl_Pano[kSlot_Pano_SetRolloverTopic] = (void*)S_orig_Pano_SetRolloverTopic;
    }
    S_lastPano = nullptr;
    S_hoverTopic = nullptr;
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
        // Never invoke ExtendScript or AEGP Render re-entrantly or while mouse button is held
        // (AE may hold an internal modal drag / scrub UndoGroup while mouse is pressed!)
        if (S_inScriptExec > 0 || S_inLayerDrag || [NSEvent pressedMouseButtons] != 0) {
            return A_Err_NONE;
        }
        if (S_pending.op != PendingOp::None) {
            ProcessPendingAction();
            if (max_sleepPL) *max_sleepPL = 1;
            return A_Err_NONE;
        }
        if (S_previewRenderQueued) {
            ExecuteQueuedHoverPreview();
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
    if (command == S_cmdGroupOpen) {
        ScheduleAction(PendingOp::GroupSelectedOpen, 0, 0, false);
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
        if (!S_visualsEnabled) HideHoverPreview();
        InvalidateLastPano();
        if (handledPB) *handledPB = TRUE;
        return A_Err_NONE;
    }

    // Any other AE command (Undo, Redo, Open, Duplicate, Delete, etc.) -> mark cache dirty
    if (command == 16 || command == 2371) {
        S_pendingUndoFlag = true;
    }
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
        suites.CommandSuite1()->AEGP_EnableCommand(S_cmdGroupOpen);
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
    if (S_hoverEventMonitor != nil) {
        [NSEvent removeMonitor:S_hoverEventMonitor];
        S_hoverEventMonitor = nil;
    }
    HideHoverPreview();
    ClearThumbCache();
    if (S_previewPanel != nil) {
        [S_previewPanel close];
        [S_previewPanel release];
        S_previewPanel = nil;
    }
    if (S_previewImageView != nil)  { [S_previewImageView release];  S_previewImageView = nil; }
    if (S_previewTitleLabel != nil) { [S_previewTitleLabel release]; S_previewTitleLabel = nil; }
    if (S_previewMetaLabel != nil)  { [S_previewMetaLabel release];  S_previewMetaLabel = nil; }
    if (S_previewRootView != nil)   { [S_previewRootView release];   S_previewRootView = nil; }
    RestoreTimelineHooks();
    S_layerMap.clear();
    S_groups.clear();
    S_frameBoxes.clear();
    S_visibleRows.clear();
    return A_Err_NONE;
}

extern "C" __attribute__((visibility("default"))) A_Err EntryPointFunc(
    struct SPBasicSuite* pica_basicP,
    A_long major_versionL,
    A_long minor_versionL,
    AEGP_PluginID aegp_plugin_id,
    AEGP_GlobalRefcon* global_refconP)
{
    (void)major_versionL;
    (void)minor_versionL;
    (void)global_refconP;
    A_Err err = A_Err_NONE;
    sP = pica_basicP;
    S_my_id = aegp_plugin_id;

    // Locate bundled core ExtendScript inside PrecompUnfold.plugin/Contents/Resources/
    Dl_info selfInfo{};
    if (dladdr((void*)&EntryPointFunc, &selfInfo) && selfInfo.dli_fname) {
        std::string binPath(selfInfo.dli_fname);
        size_t pos = binPath.rfind("/MacOS/");
        if (pos != std::string::npos) {
            S_coreScriptPath = binPath.substr(0, pos) + "/Resources/precomp_unfold_core.jsx";
        }
    }

    LogMsg("=== PrecompUnfold Init (script=%s) ===", S_coreScriptPath.c_str());

    AEGP_SuiteHandler suites(pica_basicP);

    // Register menu commands under Layer menu
    ERR(suites.CommandSuite1()->AEGP_GetUniqueCommand(&S_cmdToggle));
    ERR(suites.CommandSuite1()->AEGP_GetUniqueCommand(&S_cmdGroupOpen));
    ERR(suites.CommandSuite1()->AEGP_GetUniqueCommand(&S_cmdFoldAll));
    ERR(suites.CommandSuite1()->AEGP_GetUniqueCommand(&S_cmdVisuals));

    if (!err) {
        suites.CommandSuite1()->AEGP_InsertMenuCommand(
            S_cmdToggle, "PrecompUnfold: Toggle Precomp Inline (Opt+E)", AEGP_Menu_LAYER, AEGP_MENU_INSERT_AT_BOTTOM);
        suites.CommandSuite1()->AEGP_InsertMenuCommand(
            S_cmdGroupOpen, "PrecompUnfold: Group Selected into Open Folder (Opt+G)", AEGP_Menu_LAYER, AEGP_MENU_INSERT_AT_BOTTOM);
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

    // Install native timeline rendering, icon-click, drag-drop & rollover hooks
    InstallTimelineHooks();

    // Install local hotkey monitor:
    //   Option+E (keyCode 14): Toggle Precomp Inline
    //   Option+Shift+E:        Fold All Precomps
    //   Option+G (keyCode 5):  Group Selected Layers into Open Folder
    // Uses physical keyCodes so shortcuts work on both EN and RU keyboard layouts!
    if (!err && S_keyEventMonitor == nil) {
        S_keyEventMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                                                  handler:^NSEvent* (NSEvent* event) {
            if ([event isARepeat]) return event;
            unsigned short code = [event keyCode];
            if (code == 14 || code == 5) { // physical 'E' (14) or 'G' (5)
                NSEventModifierFlags flags = [event modifierFlags] & NSEventModifierFlagDeviceIndependentFlagsMask;
                bool opt   = (flags & NSEventModifierFlagOption) != 0;
                bool shift = (flags & NSEventModifierFlagShift) != 0;
                bool cmd   = (flags & NSEventModifierFlagCommand) != 0;
                bool ctrl  = (flags & NSEventModifierFlagControl) != 0;
                if (opt && !cmd && !ctrl && !IsUserTypingInTextField()) {
                    if (code == 5) {
                        if (!shift) {
                            HideHoverPreview();
                            ScheduleAction(PendingOp::GroupSelectedOpen, 0, 0, false);
                            return nil;
                        }
                    } else {
                        HideHoverPreview();
                        ScheduleAction(shift ? PendingOp::FoldAll : PendingOp::ToggleSelected, 0, 0, true);
                        return nil;
                    }
                }
            }
            return event;
        }];
    }

    // Install local hover/modifier monitor for Option+Hover live frame preview over closed folder icons
    // Also wakes AE's IdleHook right on LeftMouseUp so queued icon clicks execute immediately after release!
    if (!err && S_hoverEventMonitor == nil) {
        NSEventMask hoverMask = NSEventMaskMouseMoved | NSEventMaskFlagsChanged |
                                NSEventMaskLeftMouseDown | NSEventMaskLeftMouseUp |
                                NSEventMaskRightMouseDown | NSEventMaskScrollWheel;
        S_hoverEventMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:hoverMask
                                                                    handler:^NSEvent* (NSEvent* event) {
            NSEventType t = [event type];
            if (t == NSEventTypeLeftMouseUp) {
                if (S_pending.op != PendingOp::None) {
                    WakeAEEventLoop();
                }
            } else if (t == NSEventTypeLeftMouseDown || t == NSEventTypeRightMouseDown || t == NSEventTypeScrollWheel) {
                HideHoverPreview();
            } else {
                UpdateHoverPreviewFromCurrentMouse();
            }
            return event;
        }];
    }

    return err;
}
