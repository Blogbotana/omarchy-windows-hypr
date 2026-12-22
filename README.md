# omarchy-windows-hypr

**Windows 11 & KDE Plasma window management for [Omarchy](https://omarchy.org/) (Hyprland)** — built for engineers, designers, and mouse-first users who love Omarchy's speed and aesthetics without wanting to fight tiling window manager quirks.

[Русская версия ниже ↓](#-русская-версия)

---

## ✨ What It Fixes & Adds

Stock Hyprland (even in floating mode) has several rough edges for users coming from Windows or KDE Plasma. This package solves all of them cleanly without modifying `/usr/share/omarchy` (fully safe across `omarchy update`):

1. **KDE Plasma / Windows 11 Mouse Edge & Corner Snap (with Live Preview)**
   - Drag any window to the **left/right edge** → snaps to **1/2 screen**.
   - Drag into **any of the 4 corners** → snaps to **1/4 screen**.
   - Drag to the **top edge** → expands to **full work area**.
   - Renders a **translucent rounded preview zone** in your active Omarchy theme accent color before you release the mouse button.
   - Multi-monitor aware: wider trigger on outer screen edges (`16 px`), tighter trigger on shared inter-monitor seams (`7 px`) so moving windows across monitors feels effortless.
2. **Drag-Off to Restore Previous Size**
   - Grab the titlebar (or `Super + Left Click`, or CSD header in Chrome/Notion) of a maximized/snapped window and pull it away — it smoothly shrinks back to its pre-snap size **right under your cursor** in one continuous motion.
3. **Unified Window Z-Order Layer**
   - In stock Hyprland, `maximized` (`fullscreen = 1`) windows sit on a background layer *underneath* floating windows, so focusing a maximized window never covers a small floating window.
   - Here, `Win + ↑`, the titlebar `□` button, double-clicking the titlebar, and top-edge drag all expand windows on the **same unified floating stack** (and focus + raise the window immediately). Whichever window you click or `Alt + Tab` to comes to the front; only true fullscreen (`Ctrl + Super + F`) covers everything including the top bar.
4. **True Single-Axis Border Resize**
   - Fixes Hyprland's `resize_on_border` behavior where dragging the middle of a straight left, right, or bottom border resizes *both* width and height at once.
   - Dragging a **left/right edge** changes **only width**; dragging a **top/bottom edge** changes **only height**; dragging a **corner** changes **both width and height**.
5. **Clean Windows-Style Titlebar (`−` `□` `×`)**
   - Hides the accidental tiling button (`◫`) next to `×` so windows never drop onto the background tiling layer without a titlebar.
6. **Quarter PiP & Always-on-Top (`Win + O`)**
   - Stock Omarchy's `Super + O` uses `float(toggle)`, which accidentally turns already-floating windows into full-screen tiles.
   - `winpop.sh` guarantees `float(on)`, shrinks large windows into a clean **1/4-screen corner** (or keeps your current size/corner if already compact), and pins them **always-on-top** across workspaces while remaining freely resizable with the mouse and `Win + Arrows`. Pressing `Win + O` again unpins and restores the previous size.
7. **Familiar Keyboard Shortcuts (`Win + Arrows`, `Alt + Tab`, `Super + E`, etc.)**
   - Full Windows Snap state machine via `Win + ← / → / ↑ / ↓` (pixel-synced with mouse snapping and the `□` button via `hyprctl wininsets`, with exact geometry preservation across dock minimize/restore!), `Alt + Tab` that raises the focused window to the top, `Ctrl + Shift + Esc` for task manager (`btop`), `Super + E` for file manager, `Ctrl + Super + ← / →` for virtual desktops, and universal `Super + C` / `Super + V` copy/paste across GUI apps and terminals.
8. **Auto-Rebuild on Hyprland Updates**
   - Automatically recompiles the native C++ plugin on startup whenever `omarchy update` upgrades Hyprland.

---

## 🚀 Quick Install

Requires **Omarchy** (Hyprland with Lua config in `~/.config/hypr/hyprland.lua`) and `base-devel` (`g++`, `pkg-config`), `jq`, `python3`.

```bash
git clone https://github.com/Blogbotana/omarchy-windows-hypr.git
cd omarchy-windows-hypr
chmod +x install.sh uninstall.sh
./install.sh
```

> **Safe & non-destructive:** `install.sh` creates a timestamped backup (`~/.config/hypr.backup-*`) and leaves your personal `input.lua` (keyboard layouts), `monitors.lua`, `bindings.lua`, `looknfeel.lua`, and `autostart.lua` intact. Your own overrides in `bindings.lua` and `looknfeel.lua` continue to take precedence.

### Uninstall

```bash
./uninstall.sh
```

---

## ⌨️ Keyboard & Mouse Reference

| Action | Shortcut / Gesture |
|---|---|
| **Snap Left / Right Half** | `Win + ←` / `Win + →` or drag window to left/right screen edge |
| **Snap Quarter (1/4)** | `Win + ← / →` then `Win + ↑ / ↓` or drag window into any screen corner |
| **Maximize (Unified Layer)** | `Win + ↑`, click `□`, double-click titlebar, or drag window to top edge |
| **Restore / Minimize** | `Win + ↓` (restores if maximized, minimizes if normal) or drag maximized titlebar down |
| **Minimize to Dock** | `Win + Shift + M` |
| **Show / Hide Minimized** | `Win + M` |
| **Quarter PiP & Always-on-Top** | `Win + O` (pins in 1/4 corner or keeps compact size; freely resizable; `Win + O` again restores) |
| **True Fullscreen (Over Bar)** | `Ctrl + Win + F` |
| **Switch & Raise Window** | `Alt + Tab` |
| **Move Window to Another Monitor** | `Win + Shift + ← / → / ↑ / ↓` |
| **Switch Virtual Desktop** | `Ctrl + Win + ← / →` or `Win + 1..9` (Numpad supported too) |
| **File Manager** | `Win + E` |
| **Task Manager (`btop`)** | `Ctrl + Shift + Esc` |
| **Start / Omarchy Menu** | Tap `Win` or `Ctrl + Win + Space` |
| **Switch Keyboard Layout** | `Win + Space` |
| **Universal Copy / Paste** | `Win + C` / `Win + V` (works in both GUI apps and terminals) |
| **Lock Screen** | `Win + L` |

---

# 🇷🇺 Русская версия

Конфигурация и нативный C++-плагин **Hyprland для [Omarchy](https://omarchy.org/)**, которые делают управление окнами таким же удобным и предсказуемым, как в **Windows 11 и KDE Plasma** — без форка самой Omarchy и без ломки системных обновлений `omarchy update`.

Идеально подходит инженерам и всем, кто активно работает мышкой в нескольких плавающих окнах и не хочет переучиваться на тайлинговый режим.

### Что входит

- **Примагничивание окон мышкой к краям и в углы (как в KDE Plasma / Windows 11)** с плавной полупрозрачной подсветкой зоны в цвете вашей темы Omarchy:
  - к левому/правому краю — на **1/2 экрана**;
  - в любой из 4 углов — на **1/4 экрана**;
  - к верхнему краю — **на всю рабочую область**.
- **Отрыв развёрнутого окна мышкой:** потяните развёрнутое окно за заголовок — оно прямо на лету вернётся к своему прежнему размеру под курсором без отпускания кнопки мыши.
- **Единый слой окон (без «проваливания» `maximized` на фон):** развёрнутые через `□`, двойной клик, `Win + ↑` или перетаскивание вверх окна живут в одном общем стеке с остальными окнами — любое окно в фокусе (кликом или `Alt + Tab`) всегда перекрывает неактивные окна. Поверх вообще всего (включая верхний бар) работает только настоящий полноэкранный режим `Ctrl + Win + F`.
- **Раздельный ресайз за границы и углы:** исправляет особенность Hyprland, из-за которой перетаскивание за середину левой, правой или нижней грани меняло сразу и ширину, и высоту. Теперь за грань меняется **только одна ось** (ширина или высота), а за уголок — **обе оси**.
- **Чистый заголовок окна (`−` `□` `×`):** скрыта кнопка тайлинга `◫` рядом с крестиком, чтобы окна случайно не проваливались в фоновый тайлинговый слой без заголовка.
- **Окно в четверть экрана поверх всех окон (`Win + O`):** сжимает большое окно в аккуратную четверть экрана (или сохраняет текущий размер, если окно уже компактное) и закрепляет поверх всех окон с возможностью свободно менять размер мышью и перекидывать по углам через `Win + стрелки`. Повторное `Win + O` снимает закрепление и возвращает прежний размер.
- **Привычные горячие клавиши Windows:** `Win + стрелки` (пиксель-в-пиксель синхронизированы с мышкой и кнопкой `□`, без сдвига верхней границы при сворачивании в док и обратно), `Alt + Tab` с поднятием окна на передний план, `Win + E` (файлы), `Ctrl + Shift + Esc` (`btop`), `Win + L` (блокировка), `Ctrl + Win + ← / →` (соседние рабочие столы), универсальные `Win + C / V` (работают и в браузере, и в терминалах на любой раскладке).
- **Автопересборка при обновлениях:** если `omarchy update` обновит версию Hyprland, скрипт `ensure.sh` автоматически пересоберёт `.so`-плагин при старте сессии.

### Установка

```bash
git clone https://github.com/Blogbotana/omarchy-windows-hypr.git
cd omarchy-windows-hypr
chmod +x install.sh uninstall.sh
./install.sh
```

Скрипт сохраняет полную резервную копию вашего текущего `~/.config/hypr` в `~/.config/hypr.backup-*` и **не затирает** ваши личные `input.lua` (раскладки клавиатуры), `monitors.lua` (настройки экранов), `looknfeel.lua` (темы/Lacquer) и собственные хоткеи в `bindings.lua`.

### Удаление

```bash
./uninstall.sh
```

---

## License

[MIT](LICENSE)
