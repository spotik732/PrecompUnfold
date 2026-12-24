<p align="center">
  <img src="assets/icon.png" width="128" alt="PrecompUnfold — нативный плагин для разворачивания прекомпозов в таймлайне After Effects как папок" />
</p>

<h1 align="center">PrecompUnfold</h1>

<p align="center"><strong>Разворачивай прекомпозы прямо в таймлайне After Effects · Inline precomp folders for Adobe After Effects</strong></p>

<p align="center">
  <a href="#возможности">Возможности</a> ·
  <a href="#как-это-работает">Как это работает</a> ·
  <a href="#установка-из-готового-релиза-рекомендуется">Установка</a> ·
  <a href="#управление">Управление</a> ·
  <a href="#поддержка-платформ">Платформы</a> ·
  <a href="#частые-вопросы-faq">FAQ</a> ·
  <a href="#english-overview">English</a>
</p>

<p align="center">
  <a href="https://github.com/spotik732/PrecompUnfold/releases/latest"><img src="https://img.shields.io/github/v/release/spotik732/PrecompUnfold?include_prereleases&label=Download&color=6C63FF" alt="Download" /></a>
  <a href="src/PrecompUnfold.mm"><img src="https://img.shields.io/badge/core-C%2B%2B%20%2F%20Obj--C%2B%2B%20AEGP-9999FF" alt="C++ / Objective-C++ AEGP" /></a>
  <a href="scripts/precomp_unfold_core.jsx"><img src="https://img.shields.io/badge/engine-ExtendScript-F6C945" alt="ExtendScript" /></a>
  <a href="#установка-из-готового-релиза-рекомендуется"><img src="https://img.shields.io/badge/After%20Effects-2025-00005B?logo=adobeaftereffects&logoColor=9999FF" alt="After Effects 2025" /></a>
  <a href="#macos-apple-silicon-arm64"><img src="https://img.shields.io/badge/macOS-arm64-lightgrey?logo=apple" alt="macOS arm64" /></a>
  <a href="#windows-x64"><img src="https://img.shields.io/badge/Windows-x64-0078D6?logo=windows" alt="Windows x64" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-brightgreen.svg" alt="License: MIT" /></a>
</p>

Нативный **AEGP-плагин** для **Adobe After Effects** (macOS Apple Silicon `arm64` и Windows `x64`), который превращает обычные прекомпозы в **раскрывающиеся папки прямо внутри родного таймлайна** — без создания искусственных слоёв-папок, без отдельных док-панелей и без потери совместимости проектов.

<p align="center">
  <img src="assets/preview.png" alt="PrecompUnfold в таймлайне Adobe After Effects 2025: вложенные развёрнутые прекомпозы с иконками папок, отступами и тонкими 1px-рамками" width="100%" />
</p>

---

## Возможности

- **Живое редактирование прекомпозов прямо в основной композиции (`Unfold / Fold`) — macOS и Windows:**
  - При разворачивании внутренние слои прекомпоза вставляются прямо под его заголовком с точным сохранением порядка, `startTime` (включая все ключевые кадры и маркеры), внутреннего `parenting`, **Track Matte** (включая произвольные слои AE 2023+), **выражений (`expressions`)**, статуса `locked` и пользовательских комментариев;
  - **Движение открытой папки целиком:** заголовок прекомпоза остаётся видимым (`enabled = true`) с живой рамкой трансформации, хэндлами и якорем во вьюпорте, а двойной рендер подавляется временным служебным эффектом `[PU] Group Proxy` (`Shift Channels` -> RGBA `Full Off`), который автоматически удаляется при сворачивании;
  - **Поддержка многоуровневой вложенности:** можно разворачивать прекомпоз внутри уже развёрнутого прекомпоза на любую глубину; сворачивание внешнего прекомпоза автоматически и рекурсивно собирает все внутренние;
  - **Собрать выделенные в открытую папку (`Option + G` / `Alt + G`):** одним хоткеем создаёт прекомпоз из выделенных слоёв и сразу оставляет его развёрнутым в таймлайне за один шаг `Undo` (поддерживает создание вложенных папок прямо внутри уже открытой папки);
  - **Новые и перетаскиваемые слои внутри открытой папки:** созданный, продублированный или перетащенный внутрь открытой папки слой сразу закрепляется за ней — слои внутри можно свободно менять местами в любом порядке, а при сворачивании всё переводится в локальные координаты прекомпоза и запаковывается внутрь.
- **Нативный визуал и интерактив прямо в Timeline After Effects (macOS `arm64`):**
  - Векторные **иконки папок** у каждого прекомпоза (закрытая у свёрнутого, открытая с наклонной створкой у развёрнутого) в тон его Label-цвета;
  - **Реальные пиксельные отступы** (`+14 px` на каждый уровень вложенности) без изменения имён слоёв — поле переименования по `Enter` тоже сдвигается ровно по отступу;
  - **Тонкие цветные рамки (`1 физ. пиксель` на Retina)** и мягкая полупрозрачная заливка по точному Label-цвету из настроек AE — не перекрывают правые свитчи, поддерживают многоуровневую вложенность и аккуратно обрезаются при скролле;
  - **Drag & Drop на закрытую папку:** перетащи один или несколько слоёв прямо на центр строки закрытого прекомпоза — папка подсветится и визуально приоткроется, а при отпускании слои сразу перенесутся внутрь неё с точной компенсацией позиции, времени (`startTime`), `parenting` и `Track Matte` (с защитой от циклических ссылок и одним шагом `Undo`);
  - **Hover-превью закрытой папки (`Option + наведение` на иконку папки):** мгновенно показывает нативную миниатюру текущего кадра прекомпоза с названием, разрешением, числом слоёв и таймкодом через нативный `AEGP_RenderSuite5` (с LRU-кэшированием кадров и прозрачной шахматкой).
- **Надёжность, Undo и переносимость проектов:**
  - Каждая операция (`Unfold`, `Fold`, `Fold All`) выполняется в едином **`UndoGroup`** — `Cmd + Z` / `Ctrl + Z` откатывает всё за один шаг;
  - Развёрнутое состояние хранится в компактных метаданных комментариев (`[[PU:...]]`) и полностью переживает сохранение, закрытие и повторное открытие `.aep`;
  - После сворачивания проект остаётся **100% стандартным `.aep`** без сторонних зависимостей — можно спокойно отдавать на рендер-ферму или коллегам без плагина;
  - **Самопроверка при старте:** на macOS перед перехватом виртуальных таблиц `CTLLayer` и `CTLOutlinePano` проверяются якоря символов, а в `DeathHook` таблицы полностью восстанавливаются; при несовпадении версии AE нативная отрисовка безопасно отключается, а хоткеи и меню продолжают работать.

---

## Поддержка платформ

| Возможность | macOS Apple Silicon (`arm64`) | Windows (`x64`) |
| --- | :---: | :---: |
| Inline `Unfold` / `Fold` / `Fold All` + вложенные прекомпозы | ✅ | ✅ |
| Собрать выделенные слои в открытую папку (`Option + G` / `Alt + G`) | ✅ | ✅ |
| Живое движение открытой папки во вьюпорте (`[PU] Group Proxy`) | ✅ | ✅ |
| Единый шаг `Undo`, Track Matte, parenting, expressions, сохранение `.aep` | ✅ | ✅ |
| Хоткеи (`Option + E` / `Alt + E`, `Option + G` / `Alt + G`, EN/RU раскладки) | ✅ | ✅ |
| Пункты в меню `Layer → PrecompUnfold` | ✅ | ✅ |
| Самодостаточный бинарник (без сторонних DLL и без SDK) | ✅ `.plugin` | ✅ `.aex` |
| Нативная отрисовка папок, отступов `+14 px` и 1px-рамок в Timeline | ✅ *(AE 2025 25.1)* | ⏳ *(в планах)* |
| Drag & Drop слоёв на закрытую папку + `Option + Hover` превью кадра | ✅ *(AE 2025 25.1)* | ⏳ *(в планах)* |

> На Windows `x64` плагин работает как полностью автономный `PrecompUnfold.aex` со встроенным движком, меню и хоткеями `Alt + E` / `Alt + Shift + E`. Нативные хуки отрисовки таймлайна пока доступны только на macOS `arm64`, так как для Windows требуется сверка MSVC vtable-смещений по бинарнику Windows `AfterFXLib.dll`.

---

## Как это работает

```mermaid
flowchart LR
    UI["AE Timeline (Клик по папке / Хоткей / Меню Layer)"] --> AEGP["PrecompUnfold (.plugin / .aex AEGP)"]
    AEGP -->|"macOS: O(1) кэш слоёв по AEGP_LayerH"| DRAW["Native Drawbot Hook (Отступы + Папки + 1px рамки)"]
    AEGP -->|"Безопасная очередь на UI-потоке"| CORE["precomp_unfold_core.jsx (Single UndoGroup)"]
    CORE -->|"Unfold: setParentWithJump + dt + [PU] Group Proxy"| COMP["Активный Comp (живые слои + живая рамка папки)"]
    CORE -->|"Fold: рекурсивная сборка -> destComp + очистка Proxy"| PRECOMP["Исходный Precomp (бит-в-бит чистый .aep)"]
```

1. **Нативная оболочка AEGP (`src/PrecompUnfold.mm` / `src/PrecompUnfold_Win.cpp`):** регистрирует пункты в меню `Layer`, перехватывает хоткеи `Option + E` / `Alt + E` (независимо от раскладки EN/RU) и безопасно ставит операции в очередь на основном UI-потоке AE.
2. **Отрисовка и клики на macOS (`CTLLayer` / `CTLOutlinePano`):** `IdleHook` считает лёгкий 64-битный fingerprint активной композиции через нативный `AEGP_LayerSuite9` (`< 0.05 мс`). Иерархия перечитывается только при реальном изменении структуры слоёв, а при отрисовке делается `O(1)`-поиск по `AEGP_LayerH`.
3. **Разворачивание (`Unfold`):** слои исходного прекомпоза безопасно копируются под строку заголовка, смещаются по `startTime`, верхние слои привязываются к заголовку через `setParentWithJump` (локальные ключи и координаты сохраняются 1:1), восстанавливаются внутренние связи `parent` и `Track Matte`, а на сам заголовок вешается временный `[PU] Group Proxy`, чтобы он не двоил картинку, но оставался с включённым глазком и живыми хэндлами во вьюпорте.
4. **Сворачивание (`Fold`):** сначала рекурсивно сворачиваются вложенные открытые прекомпозы, затем все слои блока (включая новые) переносятся обратно в исходный `CompItem` с обратным сдвигом `startTime` и восстановлением связей, временные копии и `[PU] Group Proxy` удаляются.

---

## Установка из готового релиза (рекомендуется)

Готовые собранные версии для **macOS (`arm64`)** и **Windows (`x64`)** доступны в релизах — **ставить Xcode, Visual Studio и Adobe After Effects SDK не нужно**.

👉 **[Скачать последний релиз на GitHub Releases](https://github.com/spotik732/PrecompUnfold/releases/latest)**

### macOS (Apple Silicon `arm64`)

1. Скачайте и распакуйте **`PrecompUnfold-macos-arm64.zip`**.
2. Откройте Терминал в распакованной папке и запустите установщик:
   ```bash
   chmod +x ./install.sh
   ./install.sh
   ```
   *(Установщик скопирует `PrecompUnfold.plugin` в `/Library/Application Support/Adobe/Common/Plug-ins/7.0/MediaCore/` и снимет карантин macOS `xattr -cr`.)*
3. Полностью перезапустите **Adobe After Effects**.

Удаление на macOS:
```bash
./install.sh --uninstall
```

### Windows (`x64`)

1. Скачайте и распакуйте **`PrecompUnfold-windows-x64.zip`**.
2. Скопируйте файл **`PrecompUnfold.aex`** в папку:
   ```text
   C:\Program Files\Adobe\Common\Plug-ins\7.0\MediaCore\
   ```
   **Либо** откройте PowerShell **от имени администратора** в распакованной папке и выполните:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\install.ps1
   ```
   *(Файл `PrecompUnfold.aex` полностью автономен — `precomp_unfold_core.jsx` уже встроен внутрь, дополнительные DLL не требуются.)*
3. Полностью перезапустите **Adobe After Effects**.

Удаление на Windows:
```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Uninstall
```

---

## Сборка из исходников

### macOS (`arm64`)

Требуются **Xcode Command Line Tools** и **[Adobe After Effects SDK](https://developer.adobe.com/after-effects/)** (по умолчанию ищется в `~/Developer/AfterEffectsSDK/Examples` или передаётся через `AE_SDK_DIR`):

```bash
git clone https://github.com/spotik732/PrecompUnfold.git
cd PrecompUnfold

# Сборка, ad-hoc подпись и установка в MediaCore:
./build.sh

# Или с кастомным путём к AE SDK:
AE_SDK_DIR=/path/to/AfterEffectsSDK/Examples ./build.sh
```

### Windows (`x64`) — нативно через Visual Studio (MSVC)

Откройте **x64 Native Tools Command Prompt for VS**, укажите `AE_SDK_DIR` и запустите `build_win.bat` (требуется Python 3):

```bat
set AE_SDK_DIR=C:\Path\To\AfterEffectsSDK\Examples
build_win.bat
```

Готовый файл появится в `build_win\PrecompUnfold.aex`.

### Windows (`x64`) — кросс-компиляция с macOS (`mingw-w64`)

```bash
brew install mingw-w64
AE_SDK_DIR=~/Developer/AfterEffectsSDK/Examples ./scripts/build_win_cross.sh
```

---

## Управление

| Действие | Платформа | Результат |
| --- | --- | --- |
| **Одиночный клик по иконке папки** | macOS | Развернуть / свернуть прекомпоз прямо в таймлайне (при мультивыделении переключает сразу все выделенные) |
| **Перетащить слой(и) на центр строки закрытой папки** | macOS | Перенести выделенные слои сразу внутрь закрытого прекомпоза с сохранением позиции и тайминга (края строки работают как обычная перестановка) |
| **`Option + наведение` на иконку закрытой папки** | macOS | Всплывающее живое превью текущего кадра прекомпоза (имя, размер, число слоёв, таймкод) |
| **`Option + двойной клик`** по строке прекомпоза | macOS | Развернуть / свернуть прекомпоз inline |
| **Обычный двойной клик** по прекомпозу | macOS / Win | Стандартное поведение AE — открыть прекомпоз в отдельной вкладке |
| **`Option + E`** *(macOS)* / **`Alt + E`** *(Windows)* — EN/RU | macOS / Win | Развернуть / свернуть выделенный прекомпоз (или свернуть родительский, если выделен вложенный слой) |
| **`Option + G`** *(macOS)* / **`Alt + G`** *(Windows)* — EN/RU | macOS / Win | Собрать выделенные слои в новый прекомпоз и сразу оставить его открытой папкой |
| **`Option + Shift + E`** *(macOS)* / **`Alt + Shift + E`** *(Windows)* | macOS / Win | Свернуть все развёрнутые прекомпозы в активной композиции (`Fold All`) |
| **`Layer → PrecompUnfold: Toggle Precomp Inline`** | macOS / Win | Развернуть / свернуть выделенный прекомпоз из меню |
| **`Layer → PrecompUnfold: Group Selected into Open Folder`** | macOS / Win | Собрать выделенные слои в открытую папку из меню |
| **`Layer → PrecompUnfold: Fold All Precomps`** | macOS / Win | Свернуть все открытые прекомпозы в активной композиции |
| **`Layer → PrecompUnfold: Native Timeline Visuals`** | macOS | Включить / выключить нативную отрисовку иконок, отступов, рамок, drag-drop и hover-превью |

---

## Структура проекта

```text
PrecompUnfold/
├── assets/
│   ├── icon.png                     # Иконка проекта
│   └── preview.png                  # Скриншот работы в таймлайне AE 2025
├── scripts/
│   ├── precomp_unfold_core.jsx      # Общий движок Unfold / Fold / Fold All (встраивается в .plugin и .aex)
│   ├── gen_win_assets.py            # Генератор Windows PiPL-ресурса и встроенного заголовка JSX
│   ├── build_win_cross.sh           # Кросс-сборка Windows x64 (.aex) через mingw-w64
│   ├── install.sh                   # Установщик / деинсталлятор для macOS
│   └── install.ps1                  # Установщик / деинсталлятор для Windows
├── src/
│   ├── PrecompUnfold.mm             # Нативный macOS Objective-C++ AEGP-плагин (хуки, Drawbot, клики, хоткеи)
│   ├── PrecompUnfold_Win.cpp        # Нативный Windows x64 C++ AEGP-плагин (меню, Alt+E, встроенный движок)
│   ├── PrecompUnfold_Win.def        # Таблица экспорта EntryPointFunc для Windows DLL
│   ├── PrecompUnfold_Win.rc         # Ресурсы Windows (PiPL 16000 + VERSIONINFO)
│   ├── PrecompUnfold_PiPL.r         # Кросс-платформенный PiPL-ресурс
│   └── Info.plist                   # Метаданные macOS бандла PrecompUnfold.plugin
├── build.sh                         # Сборка и установка для macOS (arm64)
├── build_win.bat                    # Нативная сборка для Windows (MSVC x64)
├── LICENSE                          # MIT License
└── README.md
```

---

## Частые вопросы (FAQ)

- **Можно ли двигать и масштабировать всю папку целиком, пока она открыта?**
  Да. Заголовок прекомпоза остаётся с включённым глазком (`enabled = true`) и живой рамкой трансформации во вьюпорте, а все верхние слои внутри привязаны к нему через `parent`. Изменение `Position`, `Scale`, `Rotation` или перетаскивание хэндлов заголовка сразу двигает всё содержимое папки.
- **Что происходит с эффектами, масками и кропом на самом слое прекомпоза?**
  Они полностью сохраняются на слое прекомпоза и не удаляются. Пока прекомпоз развёрнут, эффекты/маски/кроп заголовка временно не применяются поверх распакованных слоёв, но сразу возвращаются в исходном виде после сворачивания.
- **Что если один и тот же прекомпоз используется в проекте несколько раз?**
  При сворачивании изменения записываются в исходный `CompItem` — обновляются все его копии, как при обычном редактировании прекомпоза в AE. Если попытаться одновременно открыть две копии одного и того же прекомпоза в одной композиции, первая автоматически свернётся перед открытием второй, чтобы правки не перетёрли друг друга.
- **Безопасно ли сохранять `.aep` с открытыми папками и отдавать проект другому человеку?**
  Развёрнутое состояние спокойно переживает сохранение и повторное открытие `.aep`. Перед передачей проекта на рендер-ферму или на компьютер без плагина достаточно нажать `Option + Shift + E` / `Alt + Shift + E` (`Fold All`) — все слои упакуются обратно в обычные прекомпозы, и проект станет 100% ванильным AE.
- **Что будет после обновления After Effects?**
  На Windows плагин использует только публичные стабильные AEGP Suites, поэтому работает на широком диапазоне версий AE. На macOS при запуске сверяются якоря в виртуальной таблице `CTLLayer`: если в новой версии AE раскладка изменится, хуки отрисовки просто не активируются (без крашей), а сам движок `Unfold / Fold` продолжит работать через `Option + E` и меню `Layer`.
- **Где смотреть диагностический лог, если что-то пошло не так?**
  - macOS: `/tmp/precomp_unfold.log`
  - Windows: `%TEMP%\precomp_unfold.log`

---

## Ограничения

- Нативная отрисовка иконок папок, отступов и 1px-рамок в таймлайне сейчас реализована для **macOS Apple Silicon (`arm64`)** и проверена на **Adobe After Effects 2025 (`25.1`)**; Windows-версия (`x64`) предоставляет весь функционал `Unfold / Fold / Fold All`, хоткеи `Alt + E` / `Alt + Shift + E`, меню `Layer` и живые трансформации открытых папок без кастомной отрисовки таймлайна.
- Пока прекомпоз находится в развёрнутом состоянии, эффекты, маски, непрозрачность (`Opacity < 100%`), обрезка по границам прекомпоза и `Time Remapping`, заданные на самом слое прекомпоза, временно не накладываются поверх распакованных слоёв и автоматически возобновляются при сворачивании.

---

## English Overview

**PrecompUnfold** is a native **AEGP plugin** for **Adobe After Effects** (**macOS Apple Silicon `arm64`** & **Windows `x64`**) that turns standard precomps into collapsible inline folders directly inside AE's native Timeline panel — without introducing custom folder layers or external dockable panels.

- **Lossless Inline Unfold, Fold & Group-into-Open-Folder (macOS & Windows):** Unfold/fold precomps (`Opt+E` / `Alt+E`) or pre-compose selected layers straight into an already-open folder (`Opt+G` / `Alt+G`) while preserving layer order, `startTime` + keyframes, transform hierarchy via `setParentWithJump`, internal parenting, Track Mattes, expressions, locked flags, and user comments inside a single native Undo step.
- **Live Open-Folder Transforms:** Keeps the precomp header layer enabled (`enabled = true`) with live viewport bounding box & handles while open, suppressing double rendering via a temporary `[PU] Group Proxy` (`Shift Channels` RGBA `Full Off`) effect that is cleanly removed on Fold.
- **Native Timeline UI, Drag & Drop, and Hover Preview (macOS `arm64`, AE 2025):** Crisp open/closed vector folder icons, true horizontal pixel indentation (`+14 px` per nesting level), 1-physical-pixel Retina label-colored outlines, drag-and-drop layers directly onto closed precomp folders (with glowing spring-open target feedback and automatic coordinate/time compensation), and `Option + Hover` live frame preview popovers rendered natively via `AEGP_RenderSuite5`.
- **Standalone Windows `x64` `.aex`:** Self-contained PE32+ x64 plugin with embedded ExtendScript engine, native `Layer` menu commands, and layout-independent `Alt + E` / `Alt + Shift + E` hotkeys (no external DLLs required).
- **Downloads:** [Latest Release (macOS arm64 & Windows x64)](https://github.com/spotik732/PrecompUnfold/releases/latest)

---

## Лицензия

Проект распространяется под открытой лицензией **[MIT](LICENSE)** — код можно свободно использовать, изменять и распространять при сохранении уведомления о лицензии.
