// PrecompUnfold_Win.cpp
// Native Windows (x64) AEGP Plugin for Adobe After Effects
// Unfolds & folds Precomps inline inside the active Timeline panel via
// embedded ExtendScript engine, Layer menu commands, and Alt+E / Alt+Shift+E hotkeys.

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include <atomic>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <sstream>
#include <string>

#include "AEConfig.h"
#include "entry.h"
#include "AE_GeneralPlug.h"
#include "AE_Macros.h"
#include "AEGP_SuiteHandler.h"

#include "precomp_unfold_core_embedded.h"

// Compile-time Windows x64 ABI verification (ensures MinGW cross-builds match MSVC layout)
static_assert(sizeof(A_long) == 4, "A_long must be 4 bytes on Windows x64");
static_assert(sizeof(A_u_long) == 4, "A_u_long must be 4 bytes on Windows x64");
static_assert(sizeof(A_LegacyEnumType) == 4, "A_LegacyEnumType must be 4 bytes on Windows x64");
static_assert(sizeof(AEGP_MenuID) == 4, "AEGP_MenuID must be 4 bytes on Windows x64");
static_assert(sizeof(AEGP_WindowType) == 4, "AEGP_WindowType must be 4 bytes on Windows x64");
static_assert(sizeof(A_Time) == 8, "A_Time must be 8 bytes on Windows x64");
static_assert(sizeof(A_Color) == 32, "A_Color must be 32 bytes on Windows x64");

// ============================================================================
// Globals
// ============================================================================

enum class PendingOp : int {
    None = 0,
    ToggleSelected = 1,
    FoldAll = 2
};

static HMODULE S_hModule = nullptr;
static SPBasicSuite* sP = nullptr;
static AEGP_PluginID S_my_id = 0;

static AEGP_Command S_cmdToggle = 0;
static AEGP_Command S_cmdFoldAll = 0;

static DWORD S_uiThreadId = 0;
static HHOOK S_keyboardHook = nullptr;

static std::atomic<int> S_pendingOp{0};
static bool S_coreScriptLoaded = false;

// ============================================================================
// Logging (%TEMP%\precomp_unfold.log)
// ============================================================================

static void LogMsg(const char* fmt, ...) {
    wchar_t tempDir[MAX_PATH] = {0};
    DWORD n = GetTempPathW(MAX_PATH, tempDir);
    if (n == 0 || n >= MAX_PATH - 32) return;

    std::wstring logPath(tempDir);
    if (!logPath.empty() && logPath.back() != L'\\' && logPath.back() != L'/') {
        logPath.push_back(L'\\');
    }
    logPath += L"precomp_unfold.log";

    FILE* f = _wfopen(logPath.c_str(), L"a");
    if (!f) return;

    va_list ap;
    va_start(ap, fmt);
    vfprintf(f, fmt, ap);
    va_end(ap);
    fprintf(f, "\n");
    fclose(f);
}

// ============================================================================
// ExtendScript Execution & Embedded Core Loader
// ============================================================================

static std::string RunExtendScript(const char* codeUtf8) {
    if (!sP || !codeUtf8 || codeUtf8[0] == '\0') return "";
    try {
        AEGP_SuiteHandler suites(sP);
        AEGP_MemHandle outResultH = nullptr;
        AEGP_MemHandle outErrorH = nullptr;
        A_Err err = suites.UtilitySuite6()->AEGP_ExecuteScript(
            S_my_id, codeUtf8, FALSE, &outResultH, &outErrorH);

        std::string result;
        if (outResultH) {
            A_char* ptr = nullptr;
            if (suites.MemorySuite1()->AEGP_LockMemHandle(outResultH, reinterpret_cast<void**>(&ptr)) == A_Err_NONE && ptr) {
                result = ptr;
                suites.MemorySuite1()->AEGP_UnlockMemHandle(outResultH);
            }
            suites.MemorySuite1()->AEGP_FreeMemHandle(outResultH);
        }
        if (outErrorH) {
            A_char* errPtr = nullptr;
            if (suites.MemorySuite1()->AEGP_LockMemHandle(outErrorH, reinterpret_cast<void**>(&errPtr)) == A_Err_NONE && errPtr) {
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
        LogMsg("[ScriptErr] Caught exception in RunExtendScript");
        return "";
    }
}

static bool LoadExternalScriptOverride(std::string& outCode) {
    if (!S_hModule) return false;
    wchar_t modPath[MAX_PATH] = {0};
    DWORD len = GetModuleFileNameW(S_hModule, modPath, MAX_PATH);
    if (len == 0 || len >= MAX_PATH) return false;

    std::wstring path(modPath, len);
    size_t slash = path.find_last_of(L"\\/");
    if (slash == std::wstring::npos) return false;
    std::wstring jsxPath = path.substr(0, slash + 1) + L"precomp_unfold_core.jsx";

    FILE* f = _wfopen(jsxPath.c_str(), L"rb");
    if (!f) return false;

    fseek(f, 0, SEEK_END);
    long sz = ftell(f);
    fseek(f, 0, SEEK_SET);
    if (sz <= 0 || sz > 4 * 1024 * 1024) {
        fclose(f);
        return false;
    }
    outCode.resize(static_cast<size_t>(sz));
    size_t got = fread(&outCode[0], 1, static_cast<size_t>(sz), f);
    fclose(f);
    outCode.resize(got);
    return !outCode.empty();
}

static void EnsureCoreScriptLoaded() {
    if (S_coreScriptLoaded) {
        std::string check = RunExtendScript("(typeof __PU_toggleSelected === 'function') ? '1' : '0';");
        if (check == "1") return;
        S_coreScriptLoaded = false;
    }

    std::string externalCode;
    if (LoadExternalScriptOverride(externalCode)) {
        LogMsg("[Core] Loading external precomp_unfold_core.jsx (%zu bytes)", externalCode.size());
        RunExtendScript(externalCode.c_str());
    } else {
        LogMsg("[Core] Loading embedded precomp_unfold_core.jsx (%zu bytes)", kPrecompUnfoldCoreJsxSize);
        RunExtendScript(kPrecompUnfoldCoreJsx);
    }
    S_coreScriptLoaded = true;
}

// ============================================================================
// Queued Action Execution (runs safely on AE's main UI thread in IdleHook)
// ============================================================================

static void ScheduleAction(PendingOp op) {
    S_pendingOp.store(static_cast<int>(op), std::memory_order_release);
    if (S_uiThreadId != 0) {
        PostThreadMessageW(S_uiThreadId, WM_NULL, 0, 0);
    }
}

static void ProcessPendingAction() {
    int raw = S_pendingOp.exchange(static_cast<int>(PendingOp::None), std::memory_order_acq_rel);
    PendingOp op = static_cast<PendingOp>(raw);
    if (op == PendingOp::None || !sP) return;

    EnsureCoreScriptLoaded();

    std::string res;
    if (op == PendingOp::ToggleSelected) {
        res = RunExtendScript("__PU_toggleSelected();");
    } else if (op == PendingOp::FoldAll) {
        res = RunExtendScript("__PU_foldAll();");
    }
    LogMsg("[Action] op=%d -> %s", raw, res.c_str());
}

// ============================================================================
// Thread-Local Win32 Hotkey Hook (Alt+E / Alt+Shift+E)
// ============================================================================

static bool ContainsCaseInsensitive(const wchar_t* haystack, const wchar_t* needle) {
    if (!haystack || !needle || needle[0] == L'\0') return false;
    size_t nlen = wcslen(needle);
    for (const wchar_t* p = haystack; *p != L'\0'; ++p) {
        size_t i = 0;
        while (i < nlen && p[i] != L'\0') {
            wchar_t a = p[i];
            wchar_t b = needle[i];
            if (a >= L'A' && a <= L'Z') a = static_cast<wchar_t>(a - L'A' + L'a');
            if (b >= L'A' && b <= L'Z') b = static_cast<wchar_t>(b - L'A' + L'a');
            if (a != b) break;
            ++i;
        }
        if (i == nlen) return true;
    }
    return false;
}

static bool IsUserTypingInTextControl() {
    HWND focus = GetFocus();
    if (!focus) return false;
    wchar_t cls[128] = {0};
    if (GetClassNameW(focus, cls, 127) <= 0) return false;
    if (ContainsCaseInsensitive(cls, L"edit")) return true;
    if (ContainsCaseInsensitive(cls, L"scintilla")) return true;
    if (ContainsCaseInsensitive(cls, L"textbox")) return true;
    if (ContainsCaseInsensitive(cls, L"combobox")) return true;
    return false;
}

static LRESULT CALLBACK KeyboardHookProc(int code, WPARAM wParam, LPARAM lParam) {
    if (code == HC_ACTION) {
        const bool isKeyUp   = (lParam & (static_cast<LPARAM>(1) << 31)) != 0;
        const bool isRepeat  = (lParam & (static_cast<LPARAM>(1) << 30)) != 0;
        const bool isAltDown = (lParam & (static_cast<LPARAM>(1) << 29)) != 0;

        // Physical/virtual key 'E' (0x45) works across EN, RU, and other layouts
        if (!isKeyUp && !isRepeat && isAltDown && wParam == 'E') {
            const bool ctrlDown = (GetKeyState(VK_CONTROL) & 0x8000) != 0; // Exclude AltGr (Ctrl+Alt)
            const bool winDown  = ((GetKeyState(VK_LWIN) & 0x8000) != 0) ||
                                  ((GetKeyState(VK_RWIN) & 0x8000) != 0);
            const bool shiftDown = (GetKeyState(VK_SHIFT) & 0x8000) != 0;

            if (!ctrlDown && !winDown && !IsUserTypingInTextControl()) {
                // Cancel native menu-bar mnemonic activation for Alt+E
                HWND focus = GetFocus();
                if (focus) {
                    HWND root = GetAncestor(focus, GA_ROOT);
                    if (root) {
                        PostMessageW(root, WM_CANCELMODE, 0, 0);
                    }
                }
                ScheduleAction(shiftDown ? PendingOp::FoldAll : PendingOp::ToggleSelected);
                return 1; // Swallow so AE's Edit menu does not open
            }
        }
    }
    return CallNextHookEx(S_keyboardHook, code, wParam, lParam);
}

// ============================================================================
// AEGP Hooks
// ============================================================================

static A_Err IdleHook(
    AEGP_GlobalRefcon plugin_refconP,
    AEGP_IdleRefcon refconP,
    A_long* max_sleepPL)
{
    (void)plugin_refconP;
    (void)refconP;
    try {
        if (S_pendingOp.load(std::memory_order_acquire) != static_cast<int>(PendingOp::None)) {
            ProcessPendingAction();
            if (max_sleepPL) *max_sleepPL = 1;
        }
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
    (void)plugin_refconP;
    (void)refconP;
    (void)hook_priority;
    (void)already_handledB;

    if (command == S_cmdToggle) {
        ScheduleAction(PendingOp::ToggleSelected);
        if (handledPB) *handledPB = TRUE;
        return A_Err_NONE;
    }
    if (command == S_cmdFoldAll) {
        ScheduleAction(PendingOp::FoldAll);
        if (handledPB) *handledPB = TRUE;
        return A_Err_NONE;
    }
    return A_Err_NONE;
}

static A_Err UpdateMenuHook(
    AEGP_GlobalRefcon plugin_refconP,
    AEGP_UpdateMenuRefcon refconP,
    AEGP_WindowType active_window)
{
    (void)plugin_refconP;
    (void)refconP;
    (void)active_window;
    if (!sP) return A_Err_NONE;
    try {
        AEGP_SuiteHandler suites(sP);
        suites.CommandSuite1()->AEGP_EnableCommand(S_cmdToggle);
        suites.CommandSuite1()->AEGP_EnableCommand(S_cmdFoldAll);
    } catch (...) {}
    return A_Err_NONE;
}

static A_Err DeathHook(
    AEGP_GlobalRefcon plugin_refconP,
    AEGP_DeathRefcon refconP)
{
    (void)plugin_refconP;
    (void)refconP;
    if (S_keyboardHook) {
        UnhookWindowsHookEx(S_keyboardHook);
        S_keyboardHook = nullptr;
    }
    S_coreScriptLoaded = false;
    LogMsg("=== PrecompUnfold Shutdown ===");
    return A_Err_NONE;
}

// ============================================================================
// DLL Entry & Official AEGP EntryPointFunc
// ============================================================================

BOOL WINAPI DllMain(HINSTANCE hinstDLL, DWORD fdwReason, LPVOID lpvReserved) {
    (void)lpvReserved;
    if (fdwReason == DLL_PROCESS_ATTACH) {
        S_hModule = hinstDLL;
        DisableThreadLibraryCalls(hinstDLL);
    }
    return TRUE;
}

extern "C" DllExport A_Err EntryPointFunc(
    struct SPBasicSuite* pica_basicP,
    A_long major_versionL,
    A_long minor_versionL,
    AEGP_PluginID aegp_plugin_id,
    AEGP_GlobalRefcon* global_refconP)
{
    (void)major_versionL;
    (void)minor_versionL;
    if (global_refconP) *global_refconP = nullptr;

    A_Err err = A_Err_NONE;
    sP = pica_basicP;
    S_my_id = aegp_plugin_id;
    S_uiThreadId = GetCurrentThreadId();

    LogMsg("=== PrecompUnfold Win64 Init (pluginId=%d, uiThread=%lu) ===",
           static_cast<int>(S_my_id), static_cast<unsigned long>(S_uiThreadId));

    try {
        AEGP_SuiteHandler suites(pica_basicP);

        ERR(suites.CommandSuite1()->AEGP_GetUniqueCommand(&S_cmdToggle));
        ERR(suites.CommandSuite1()->AEGP_GetUniqueCommand(&S_cmdFoldAll));

        if (!err) {
            suites.CommandSuite1()->AEGP_InsertMenuCommand(
                S_cmdToggle,
                "PrecompUnfold: Toggle Precomp Inline (Alt+E)",
                AEGP_Menu_LAYER,
                AEGP_MENU_INSERT_AT_BOTTOM);
            suites.CommandSuite1()->AEGP_InsertMenuCommand(
                S_cmdFoldAll,
                "PrecompUnfold: Fold All Precomps (Alt+Shift+E)",
                AEGP_Menu_LAYER,
                AEGP_MENU_INSERT_AT_BOTTOM);
        }

        ERR(suites.RegisterSuite5()->AEGP_RegisterCommandHook(
            S_my_id, AEGP_HP_BeforeAE, AEGP_Command_ALL, CommandHook, nullptr));
        ERR(suites.RegisterSuite5()->AEGP_RegisterUpdateMenuHook(S_my_id, UpdateMenuHook, nullptr));
        ERR(suites.RegisterSuite5()->AEGP_RegisterIdleHook(S_my_id, IdleHook, nullptr));
        ERR(suites.RegisterSuite5()->AEGP_RegisterDeathHook(S_my_id, DeathHook, nullptr));

        if (!err && S_keyboardHook == nullptr) {
            S_keyboardHook = SetWindowsHookExW(WH_KEYBOARD, KeyboardHookProc, nullptr, S_uiThreadId);
            LogMsg("[Hook] WH_KEYBOARD installed=%d", S_keyboardHook != nullptr ? 1 : 0);
        }
    } catch (A_Err& thrownErr) {
        err = thrownErr;
        LogMsg("[Init] Caught AE error %d", static_cast<int>(err));
    } catch (...) {
        err = A_Err_GENERIC;
        LogMsg("[Init] Caught unknown exception");
    }

    return err;
}
