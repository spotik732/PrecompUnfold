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
  <a href="#частые-вопросы-faq">FAQ</a> ·
  <a href="#english-overview">English</a>
</p>

<p align="center">
  <a href="https://github.com/spotik732/PrecompUnfold/releases/latest"><img src="https://img.shields.io/github/v/release/spotik732/PrecompUnfold?include_prereleases&label=Download&color=6C63FF" alt="Download" /></a>
  <a href="src/PrecompUnfold.mm"><img src="https://img.shields.io/badge/core-Objective--C%2B%2B%20AEGP-9999FF" alt="Objective-C++ AEGP" /></a>
  <a href="scripts/precomp_unfold_core.jsx"><img src="https://img.shields.io/badge/engine-ExtendScript-F6C945" alt="ExtendScript" /></a>
  <a href="#установка-из-готового-релиза-рекомендуется"><img src="https://img.shields.io/badge/After%20Effects-2025%20(25.1)-00005B?logo=adobeaftereffects&logoColor=9999FF" alt="After Effects 2025" /></a>
  <a href="#установка-из-готового-релиза-рекомендуется"><img src="https://img.shields.io/badge/platform-macOS%20Apple%20Silicon%20(arm64)-lightgrey?logo=apple" alt="macOS arm64" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-brightgreen.svg" alt="License: MIT" /></a>
</p>

Нативный **AEGP-плагин** для **Adobe After Effects 2025** на macOS (Apple Silicon `arm64`), который превращает обычные прекомпозы в **раскрывающиеся папки прямо внутри родного таймлайна** — в стиле **Group Therapy**, но без создания искусственных папок, без отдельных док-панелей и без потери совместимости проектов.

<p align="center">
  <img src="assets/preview.png" alt="PrecompUnfold в таймлайне Adobe After Effects 2025: вложенные развёрнутые прекомпозы с иконками папок, отступами и тонкими 1px-рамками" width="100%" />
</p>

---

## Возможности

- **Нативный визуал прямо в Timeline After Effects (без внешних панелей):**
  - Векторные **иконки папок** у каждого прекомпоза (закрытая у свёрнутого, открытая с наклонной створкой у развёрнутого) в тон его Label-цвета;
  - **Реальные пиксельные отступы** (`+14 px` на каждый уровень вложенности) без изменения имён слоёв — поле переименования по `Enter` тоже сдвигается ровно по отступу;
  - **Тонкие цветные рамки (`1 физ. пиксель` на Retina)** и мягкая полупрозрачная заливка по точному Label-цвету из настроек AE — не перекрывают правые свитчи, поддерживают многоуровневую вложенность и аккуратно обрезаются при скролле.
- **Живое редактирование в контексте основной композиции (`Unfold / Fold`):**
  - При разворачивании внутренние слои прекомпоза вставляются прямо под его заголовком с точным сохранением порядка, `startTime` (включая все ключевые кадры и маркеры), внутреннего `parenting`, **Track Matte** (включая произвольные слои AE 2023+), **выражений (`expressions`)**, статуса `locked` и пользовательских комментариев;
  - **Движение открытой папки целиком:** заголовок прекомпоза остаётся видимым (`enabled = true`) с живой рамкой трансформации, хэндлами и якорем во вьюпорте, а двойной рендер подавляется временным служебным эффектом `[PU] Group Proxy` (`Shift Channels` -> RGBA `Full Off`), который автоматически удаляется при сворачивании;
  - **Поддержка многоуровневой вложенности:** можно разворачивать прекомпоз внутри уже развёрнутого прекомпоза на любую глубину; сворачивание внешнего прекомпоза автоматически и рекурсивно собирает все внутренние;
  - **Новые слои внутри открытой папки:** созданный или продублированный внутри развёрнутого блока слой сразу получает отступ и рамку группы, а при сворачивании переводится в локальные координаты прекомпоза и запаковывается внутрь.
- **Надёжность, Undo и переносимость проектов:**
  - Каждая операция (`Unfold`, `Fold`, `Fold All`) выполняется в едином **`UndoGroup`** — `Cmd + Z` / `Cmd + Shift + Z` откатывает всё за один шаг;
  - Развёрнутое состояние хранится в компактных метаданных комментариев (`[[PU:...]]`) и полностью переживает сохранение, закрытие и повторное открытие `.aep`;
  - После сворачивания проект остаётся **100% стандартным `.aep`** без сторонних зависимостей — можно спокойно отдавать на рендер-ферму или коллегам без плагина;
  - **Самопроверка при старте:** перед перехватом виртуальных таблиц `CTLLayer` и `CTLOutlinePano` проверяются якоря символов, в `DeathHook` таблицы полностью восстанавливаются; при несовпадении версии AE нативная отрисовка безопасно отключается, а хоткеи и меню продолжают работать.

---

## Как это работает

```mermaid
flowchart LR
    UI["Native AE Timeline (CTLLayer / CTLOutlinePano)"] -->|"Клик по папке / Opt+2×клик / Opt+E"| AEGP["PrecompUnfold.plugin (Obj-C++ AEGP)"]
    AEGP -->|"O(1) кэш слоёв по AEGP_LayerH (IdleHook + fingerprint)"| DRAW["Native Drawbot Hook (Отступы + Папки + 1px рамки)"]
    AEGP -->|"Async main queue (без реэнтерабельности)"| CORE["precomp_unfold_core.jsx (Single UndoGroup)"]
    CORE -->|"Unfold: setParentWithJump + dt + [PU] Group Proxy"| COMP["Активный Comp (живые слои + живая рамка папки)"]
    CORE -->|"Fold: рекурсивная сборка -> destComp + очистка Proxy"| PRECOMP["Исходный Precomp (бит-в-бит чистый .aep)"]
```

1. **Перехват отрисовки и кликов (`src/PrecompUnfold.mm`):** при загрузке AEGP-плагин проверяет якоря в `_ZTV8CTLLayer` и `_ZTV14CTLOutlinePano` и мягко подменяет слоты виртуальных таблиц (без патчинга машинного кода).
2. **Нулевая нагрузка при скролле и проигрывании:** `IdleHook` считает лёгкий 64-битный fingerprint активной композиции через нативный `AEGP_LayerSuite9` (`< 0.05 мс`). Иерархия перечитывается только при реальном изменении структуры слоёв, а во время отрисовки делается `O(1)`-поиск по `AEGP_LayerH`.
3. **Разворачивание (`Unfold`):** слои исходного прекомпоза безопасно копируются под строку заголовка, смещаются по `startTime`, верхние слои привязываются к заголовку через `setParentWithJump` (локальные ключи и координаты сохраняются 1:1), восстанавливаются внутренние связи `parent` и `Track Matte`, а на сам заголовок вешается временный `[PU] Group Proxy`, чтобы он не двоил картинку, но оставался с включённым глазком и живыми хэндлами во вьюпорте.
4. **Сворачивание (`Fold`):** сначала рекурсивно сворачиваются вложенные открытые прекомпозы, затем все слои блока (включая новые) переносятся обратно в исходный `CompItem` с обратным сдвигом `startTime` и восстановлением связей, временные копии и `[PU] Group Proxy` удаляются.

---

## Установка из готового релиза (рекомендуется)

Готовая собранная и подписанная версия для **macOS Apple Silicon (`arm64`)** доступна в релизах — **ставить Xcode и Adobe After Effects SDK не нужно**.

👉 **[Скачать последний релиз на GitHub Releases](https://github.com/spotik732/PrecompUnfold/releases/latest)**

1. Скачайте и распакуйте **`PrecompUnfold-macos-arm64.zip`**.
2. Откройте Терминал в распакованной папке и запустите установщик:
   ```bash
   chmod +x ./install.sh
   ./install.sh
   ```
   *(Установщик скопирует `PrecompUnfold.plugin` в `/Library/Application Support/Adobe/Common/Plug-ins/7.0/MediaCore/` и снимет карантин macOS `xattr -cr`.)*
3. Полностью перезапустите **Adobe After Effects 2025**.

Удаление плагина:
```bash
./install.sh --uninstall
```

---

## Сборка из исходников

### Требования

- **macOS** (Apple Silicon `arm64`)
- **Xcode Command Line Tools** (`clang++`, `/usr/bin/Rez`, `codesign`)
- **[Adobe After Effects SDK](https://developer.adobe.com/after-effects/)** (по умолчанию ищется в `~/Developer/AfterEffectsSDK/Examples`, либо передайте путь через `AE_SDK_DIR`)
- **Adobe After Effects 2025 (`25.1`)**

### Команды сборки

```bash
git clone https://github.com/spotik732/PrecompUnfold.git
cd PrecompUnfold

# Сборка, ad-hoc подпись и установка в MediaCore:
./build.sh

# Или с кастомным путём к AE SDK:
AE_SDK_DIR=/path/to/AfterEffectsSDK/Examples ./build.sh
```

---

## Управление

| Действие | Результат |
| --- | --- |
| **Одиночный клик по иконке папки** | Развернуть / свернуть прекомпоз прямо в таймлайне (если выделено несколько прекомпозов — переключает сразу все выделенные) |
| **`Option + двойной клик`** по строке прекомпоза | Развернуть / свернуть прекомпоз inline |
| **Обычный двойной клик** по прекомпозу | Стандартное поведение AE — открыть прекомпоз в отдельной вкладке |
| **`Option + E`** *(работает на любой раскладке EN / RU)* | Развернуть / свернуть выделенный прекомпоз (или свернуть родительский, если выделен вложенный слой) |
| **`Option + Shift + E`** | Свернуть все развёрнутые прекомпозы в активной композиции (`Fold All`) |
| **`Layer → PrecompUnfold: Toggle Precomp Inline`** | Развернуть / свернуть выделенный прекомпоз из меню |
| **`Layer → PrecompUnfold: Fold All Precomps`** | Свернуть все открытые прекомпозы в активной композиции |
| **`Layer → PrecompUnfold: Native Timeline Visuals`** | Включить / выключить нативную отрисовку иконок, отступов и рамок в таймлайне |

---

## Структура проекта

```text
PrecompUnfold/
├── assets/
│   ├── icon.png                    # Иконка проекта
│   └── preview.png                 # Скриншот работы в таймлайне AE 2025
├── scripts/
│   ├── precomp_unfold_core.jsx     # Движок Unfold / Fold / Fold All (встраивается в .plugin)
│   └── install.sh                  # Установщик / деинсталлятор для macOS
├── src/
│   ├── PrecompUnfold.mm            # Нативный Objective-C++ AEGP-плагин (хуки, Drawbot, клики, хоткеи)
│   ├── PrecompUnfold_PiPL.r        # PiPL-ресурс плагина
│   └── Info.plist                  # Метаданные бандла PrecompUnfold.plugin
├── build.sh                        # Сборка, подпись и установка в MediaCore
├── LICENSE                         # MIT License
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
  Развёрнутое состояние спокойно переживает сохранение и повторное открытие `.aep`. Перед передачей проекта на рендер-ферму или на компьютер без плагина достаточно нажать `Option + Shift + E` (`Fold All`) — все слои упакуются обратно в обычные прекомпозы, и проект станет 100% ванильным AE.
- **Что будет после обновления After Effects?**
  При запуске плагин сверяет якоря в виртуальной таблице `CTLLayer`. Если в новой версии AE раскладка изменится, хуки отрисовки просто не активируются (без крашей), а сам движок `Unfold / Fold` продолжит работать через `Option + E` и меню `Layer`.
- **Где смотреть диагностический лог, если что-то пошло не так?**
  Плагин пишет короткий лог инициализации и действий в `/tmp/precomp_unfold.log`.

---

## Ограничения

- Поддерживается только **macOS Apple Silicon (`arm64`)**; нативная отрисовка в таймлайне проверена на **Adobe After Effects 2025 (`25.1`)**.
- Пока прекомпоз находится в развёрнутом состоянии, эффекты, маски, непрозрачность (`Opacity < 100%`), обрезка по границам прекомпоза и `Time Remapping`, заданные на самом слое прекомпоза, временно не накладываются поверх распакованных слоёв и автоматически возобновляются при сворачивании.

---

## English Overview

**PrecompUnfold** is a native **Objective-C++ AEGP plugin** for **Adobe After Effects 2025 (macOS Apple Silicon `arm64`)** that turns standard precomps into collapsible inline folders directly inside AE's native Timeline panel — inspired by *Group Therapy*, without introducing custom folder layers or external dockable panels.

- **Native Timeline UI (`CTLLayer` / `CTLOutlinePano` vtable hooks):** Crisp open/closed vector folder icons, true horizontal pixel indentation (`+14 px` per nesting level) without altering layer names, and 1-physical-pixel Retina label-colored outlines & soft washes.
- **Lossless Inline Unfold & Fold:** Preserves layer order, `startTime` + keyframes, transform hierarchy via `setParentWithJump`, internal parenting, Track Mattes, expressions, locked flags, and user comments inside a single native Undo step (`Cmd + Z`).
- **Live Open-Folder Transforms:** Keeps the precomp header layer enabled (`enabled = true`) with live viewport bounding box & handles while open, suppressing double rendering via a temporary `[PU] Group Proxy` (`Shift Channels` RGBA `Full Off`) effect that is cleanly removed on Fold.
- **Controls:** Click the folder icon, `Option + Double-Click`, or press `Option + E` to toggle inline (`Option + Shift + E` to fold all; regular double-click still opens the precomp tab as usual).
- **Downloads:** [Latest Release (macOS arm64)](https://github.com/spotik732/PrecompUnfold/releases/latest)

---

## Лицензия

Проект распространяется под открытой лицензией **[MIT](LICENSE)** — код можно свободно использовать, изменять и распространять при сохранении уведомления о лицензии.
