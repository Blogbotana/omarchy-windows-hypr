-- Windows-familiar keyboard shortcuts for Omarchy (Hyprland).
-- Loaded before ~/.config/hypr/bindings.lua so your personal bindings can still override any key.

local winsnap = "~/.config/hypr/scripts/winsnap.sh "

-- Common Windows system shortcuts.
o.bind("SUPER + E", "File manager", { omarchy = "files" })
o.bind("CTRL + SHIFT + ESCAPE", "Task manager", { tui = "btop" })
o.rebind("SUPER + L", "Lock system", "omarchy-system-lock")
o.rebind("SUPER + SPACE", "Switch keyboard layout", "hyprctl switchxkblayout all next")
o.rebind("SUPER + CTRL + SPACE", "Omarchy menu", { menu = "root" })
o.bind("Super_L", "Omarchy menu", { menu = "root" }, { release = true })

-- Windows Snap: halves, quarters, full work-area expand, and minimize/restore.
o.rebind("SUPER + LEFT", "Snap window left", winsnap .. "left")
o.rebind("SUPER + RIGHT", "Snap window right", winsnap .. "right")
o.rebind("SUPER + UP", "Expand / snap window up", winsnap .. "up")
o.rebind("SUPER + DOWN", "Restore / snap down / minimize", winsnap .. "down")
o.rebind("SUPER + SHIFT + M", "Minimize window to the dock", "omarchy-hyprland-window-minimize")
o.rebind("SUPER + M", "Show or hide minimized windows", hl.dsp.workspace.toggle_special("minimized"))
o.rebind("SUPER + O", "Pop window out (quarter & pin)", "~/.config/hypr/scripts/winpop.sh")

-- Fullscreen modes (Ctrl+Super+F covers all windows and panels).
o.rebind("SUPER + F", "Tiled full screen", "omarchy-hyprland-window-tiled-fullscreen-toggle")
o.rebind("SUPER + CTRL + F", "Full screen", hl.dsp.window.fullscreen({ mode = "fullscreen" }))

-- Move windows between monitors with Super+Shift+Arrows.
o.rebind("SUPER + SHIFT + LEFT", "Move window to left monitor", winsnap .. "monleft")
o.rebind("SUPER + SHIFT + RIGHT", "Move window to right monitor", winsnap .. "monright")
o.rebind("SUPER + SHIFT + UP", "Move window to upper monitor", o.workspaces.move_window_to_monitor("u"))
o.rebind("SUPER + SHIFT + DOWN", "Move window to lower monitor", o.workspaces.move_window_to_monitor("d"))

-- Alt+Tab: focus next window AND bring it to the front of the window stack.
o.rebind("ALT + TAB", "Focus on next window", hl.dsp.window.cycle_next())
o.bind("ALT + TAB", "Reveal active window on top", hl.dsp.window.bring_to_top())

-- Switch virtual desktops (workspaces) with Ctrl+Super+Left/Right (like Windows 10/11).
local function switch_adjacent_workspace(direction)
  local workspace = hl.get_active_workspace()
  if not workspace or workspace.id < 1 or not workspace.monitor then
    return
  end

  local first_id = o.workspaces.workspace_id(workspace.monitor, 1)
  local target_slot = workspace.id - first_id + 1 + direction
  if target_slot >= 1 and target_slot <= o.workspaces.slots then
    o.workspaces.focus(target_slot)()
  end
end

o.rebind("SUPER + CTRL + LEFT", "Switch to workspace on the left", function() switch_adjacent_workspace(-1) end)
o.rebind("SUPER + CTRL + RIGHT", "Switch to workspace on the right", function() switch_adjacent_workspace(1) end)

-- Match numpad physical number keys independently of Num Lock.
local keypad_workspace_keycodes = { 87, 88, 89, 83, 84, 85, 79, 80, 81, 90 }
for workspace, keycode in ipairs(keypad_workspace_keycodes) do
  o.bind("SUPER + code:" .. keycode, "Switch to workspace " .. workspace .. " (keypad)", o.workspaces.focus(workspace))
  o.bind("SUPER + SHIFT + code:" .. keycode, "Move window to workspace " .. workspace .. " (keypad)", o.workspaces.move_window(workspace))
end

-- Universal Super+C / Super+V copy & paste across GUI apps and terminals (works on non-Latin layouts too).
local function clipboard_shortcut(app_key, foot_mods)
  return function()
    local window = hl.get_active_window()
    local mods, key = "CTRL", app_key
    for _, tag in ipairs(window and window.tags or {}) do
      if tag:gsub("%*$", "") == "terminal" then
        if window.initial_title == "foot" or window.class == "foot"
            or window.class == "org.codeberg.dnkl.foot" or window.class == "org.omarchy.agent" then
          mods, key = foot_mods, "Insert"
        else
          mods = "CTRL SHIFT"
        end
        break
      end
    end

    hl.dispatch(hl.dsp.send_key_state({ mods = mods, key = key, state = "down" }))
    hl.timer(function()
      hl.dispatch(hl.dsp.send_key_state({ mods = mods, key = key, state = "up" }))
    end, { timeout = 50, type = "oneshot" })
  end
end

o.rebind("SUPER + C", "Universal copy", clipboard_shortcut("C", "CTRL"))
o.rebind("SUPER + V", "Universal paste", clipboard_shortcut("code:55", "SHIFT"))

-- Unbind tiling-only and window-grouping shortcuts that conflict with floating desktop habits.
hl.unbind("SUPER + J")
hl.unbind("SUPER + P")
hl.unbind("SUPER + T")
hl.unbind("SUPER + ALT + L")
hl.unbind("SUPER + CTRL + ALT + F")
hl.unbind("SUPER + SHIFT + TAB")
hl.unbind("SUPER + CTRL + TAB")

hl.unbind("SUPER + G")
hl.unbind("SUPER + ALT + G")
hl.unbind("SUPER + ALT + LEFT")
hl.unbind("SUPER + ALT + RIGHT")
hl.unbind("SUPER + ALT + UP")
hl.unbind("SUPER + ALT + DOWN")
hl.unbind("SUPER + ALT + TAB")
hl.unbind("SUPER + ALT + SHIFT + TAB")
hl.unbind("SUPER + ALT + mouse_down")
hl.unbind("SUPER + ALT + mouse_up")
for keycode = 10, 14 do
  hl.unbind("SUPER + ALT + code:" .. keycode)
end
