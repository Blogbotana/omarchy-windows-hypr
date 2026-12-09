-- Windows & KDE Plasma window management behavior for Omarchy (Hyprland).
local M = {}

local home = os.getenv("HOME")
local winsnap_toggle = home .. "/.config/hypr/scripts/winsnap.sh toggle %WINDOW%"
local plugin_dir = home .. "/.config/hypr/plugins/border-axis-resize"
local plugin_so = plugin_dir .. "/border-axis-resize.so"
local plugin_ensure = plugin_dir .. "/ensure.sh"

-- Loaded right after default.hypr.omarchy (before user bindings.lua / looknfeel.lua,
-- so personal overrides in ~/.config/hypr/bindings.lua and looknfeel.lua still win).
function M.defaults()
  require("hypr.winmode-bindings")

  hl.config({
    misc = {
      -- Allow focused windows (e.g. via Alt+Tab) to come forward over fullscreen windows.
      on_focus_under_fullscreen = 1,
    },
    cursor = {
      no_warps = true,
      warp_on_change_workspace = 0,
    },
    decoration = {
      rounding = 12,
      rounding_power = 2,
      shadow = {
        enabled = true,
        range = 8,
        sharp = false,
      },
    },
    general = {
      border_size = 2,
      resize_on_border = true,
      extend_border_grab_area = 8,
      hover_icon_on_border = true,
    },
  })
end

-- Must run right BEFORE require("default.hypr.toggles"), which configures hyprbars buttons.
function M.pre_toggles()
  local titlebars_so = "/usr/lib/omarchy-hyprland-titlebars/titlebars.so"
  local f = io.open(titlebars_so, "r")
  if not f then
    return
  end
  f:close()

  hl.plugin.load(titlebars_so)
  if hl.plugin.hyprbars and type(hl.plugin.hyprbars.add_button) == "function" then
    _G._orig_hyprbars_add_button = _G._orig_hyprbars_add_button or hl.plugin.hyprbars.add_button
    hl.plugin.hyprbars.add_button = function(btn)
      if type(btn) == "table" then
        -- Hide the tiling button (◫) next to close (×) so windows stay in the unified floating stack.
        if btn.shape == "tile" then
          return
        elseif btn.shape == "maximize" then
          btn.action = winsnap_toggle
        end
      end
      return _G._orig_hyprbars_add_button(btn)
    end
  end
end

-- Must run right AFTER require("default.hypr.toggles").
function M.post_toggles()
  if hl.plugin and hl.plugin.hyprbars then
    hl.config({ plugin = { hyprbars = { on_double_click = winsnap_toggle } } })
  end

  -- Keep windows independent instead of auto-grouping into tab stacks.
  hl.config({ group = { auto_group = false, drag_into_group = 0, group_on_movetoworkspace = false } })
  o.window(".*", { group = "override deny barred" })

  -- Load native plugin: KDE/Windows mouse edge & corner snap with preview,
  -- drag-off to restore previous size, and single-axis edge / dual-axis corner resize.
  local f = io.open(plugin_so, "r")
  if f then
    f:close()
    pcall(function() hl.plugin.load(plugin_so) end)
  end

  -- Automatically recompile the plugin if a system update upgrades Hyprland.
  hl.on("hyprland.start", function()
    hl.exec_cmd(plugin_ensure)
  end)
end

return M
