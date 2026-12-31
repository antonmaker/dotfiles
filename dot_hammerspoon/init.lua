local hyper = {"cmd", "alt", "ctrl", "shift"}

local function launch(app)
  return function() hs.application.launchOrFocus(app) end
end

local function withWin(fn)
  return function()
    local win = hs.window.focusedWindow()
    if win then fn(win) end
  end
end

-- Apps
hs.hotkey.bind(hyper, "C", launch("Google Chrome"))
hs.hotkey.bind(hyper, "A", launch("Arc"))
hs.hotkey.bind(hyper, "T", launch("kitty"))
hs.hotkey.bind(hyper, "V", launch("Visual Studio Code"))

-- Windows. Same column = same direction: J/M ←, L/N/H ↕, U/E ↑, Y/I →.
-- Home row moves focus, the row above changes size; L/H stack top/bottom.
-- Not Hyper+. or Hyper+,: macOS keeps those chords for its diagnostics (Hyper+. runs sysdiagnose).

-- Focus the nearest window that way, across screens too; (nil, true) skips fully covered ones.
hs.hotkey.bind(hyper, "M", withWin(function(win) win:focusWindowWest(nil, true) end))
hs.hotkey.bind(hyper, "N", withWin(function(win) win:focusWindowSouth(nil, true) end))
hs.hotkey.bind(hyper, "E", withWin(function(win) win:focusWindowNorth(nil, true) end))
hs.hotkey.bind(hyper, "I", withWin(function(win) win:focusWindowEast(nil, true) end))

-- Each press moves to the next size in the list; a window that matches none starts at the first.
local function nextUnit(units, f, s)
  for i, u in ipairs(units) do
    -- 40pt slack: terminals shrink to their character grid
    if math.abs(f.x - (s.x + s.w * u[1])) < 40 and math.abs(f.y - (s.y + s.h * u[2])) < 40
      and math.abs(f.w - s.w * u[3]) < 40 and math.abs(f.h - s.h * u[4]) < 40 then
      return units[i % #units + 1]
    end
  end
  return units[1]
end
local bigScreenWidth = 1800 -- built-in MacBook panels are at most 1728pt wide
-- laptopUnits, when given, replaces units on screens narrower than bigScreenWidth
local function cycle(units, laptopUnits)
  return withWin(function(win)
    local s = win:screen():frame()
    local us = (laptopUnits and s.w < bigScreenWidth) and laptopUnits or units
    win:moveToUnit(nextUnit(us, win:frame(), s))
  end)
end
local function centered(w, h) return {(1 - w) / 2, (1 - h) / 2, w, h} end

hs.hotkey.bind(hyper, "J", cycle({{0, 0, 0.42, 1}, {0, 0, 0.5, 1}, {0, 0, 0.33, 1}}))
hs.hotkey.bind(hyper, "Y", cycle({{0.42, 0, 0.58, 1}, {0.5, 0, 0.5, 1}, {0.33, 0, 0.67, 1}}))
-- Sizes go round 70% → 85% → 55% → full → 70%. Big screens start at 70%, laptops at full.
local c70, c85, c55, full = centered(0.7, 0.85), centered(0.85, 0.92), centered(0.55, 0.75), {0, 0, 1, 1}
hs.hotkey.bind(hyper, "U", cycle({c70, c85, c55, full}, {full, c70, c85, c55}))

-- L/H: stack at the top/bottom, keeping the window's column (x and width); each press steps the height.
-- Same press count on both keys gives heights that fill the column together, like J/Y.
local function stack(heights, bottom)
  return withWin(function(win)
    local s, f = win:screen():frame(), win:frame()
    local x, w, units = (f.x - s.x) / s.w, f.w / s.w, {}
    for i, h in ipairs(heights) do units[i] = {x, bottom and 1 - h or 0, w, h} end
    win:moveToUnit(nextUnit(units, f, s))
  end)
end
hs.hotkey.bind(hyper, "L", stack({0.5, 0.67, 0.33}))
hs.hotkey.bind(hyper, "H", stack({0.5, 0.33, 0.67}, true))
hs.hotkey.bind(hyper, "O", withWin(function(win) win:moveToScreen(win:screen():next()) end))

-- System
hs.hotkey.bind(hyper, "K", function() hs.caffeinate.lockScreen() end)
hs.hotkey.bind(hyper, "R", function() hs.reload() end)

-- Active window border, drawn inside the window so screen edges never clip it
local borderColor = "#8B5CF6"
local bw, flashBw = 2, 3 -- resting width; width for 0.2s after focus changes
local defaultRadius = 17
local radii = {} -- per-app window corner radius where the default looks off, e.g. ["Finder"] = 26
local radius = defaultRadius
local border = hs.canvas.new({x = 0, y = 0, w = 0, h = 0})
border:level(hs.canvas.windowLevels.overlay)
border:behavior({"canJoinAllSpaces", "stationary"})

local function styleBorder(width, alpha)
  local r = radius - width / 2 -- the stroke is centred on its path
  border[1] = {
    type = "rectangle", action = "stroke", strokeWidth = width, padding = width / 2,
    strokeColor = {hex = borderColor, alpha = alpha},
    roundedRectRadii = {xRadius = r, yRadius = r},
  }
end
local flashTimer = hs.timer.delayed.new(0.2, function() styleBorder(bw, 0.7) end)

local winFilter = hs.window.filter.new():setCurrentSpace(true)

local function updateBorder()
  local win = hs.window.focusedWindow()
  if not (win and win:isStandard() and not win:isFullScreen()) then return border:hide() end
  -- A lone window on a single screen needs no marker
  if #hs.screen.allScreens() == 1 and #winFilter:getWindows() <= 1 then return border:hide() end
  border:frame(win:frame()):show()
end

-- Move events lag behind the window, so hide while it moves and redraw once it settles
local settleTimer = hs.timer.delayed.new(0.1, updateBorder)
local function onMove()
  border:hide()
  settleTimer:start()
end

-- Watch the focused window directly: the filter's windowMoved is debounced by 0.5s
local moveWatcher, lastId
local function watchFocused()
  if moveWatcher then moveWatcher:stop() end
  local win = hs.window.focusedWindow()
  moveWatcher = win and win:newWatcher(onMove):start({
    hs.uielement.watcher.windowMoved, hs.uielement.watcher.windowResized,
  })
  local id = win and win:id()
  if id and id ~= lastId then
    radius = radii[win:application():name()] or defaultRadius
    styleBorder(flashBw, 1)
    flashTimer:start()
  end
  lastId = id
  updateBorder()
end

-- Allowed/Rejected cover windows opening, closing, minimizing, hiding and changing Space
winFilter:subscribe({
  hs.window.filter.windowFocused, hs.window.filter.windowUnfocused,
  hs.window.filter.windowAllowed, hs.window.filter.windowRejected,
}, watchFocused)
watchFocused()

-- Big volume HUD
local hud = hs.canvas.new({x = 0, y = 0, w = 480, h = 300})
hud:level(hs.canvas.windowLevels.overlay)
hud:behavior({"canJoinAllSpaces", "stationary"})
hud[1] = {type = "rectangle", fillColor = {white = 0, alpha = 0.75}, roundedRectRadii = {xRadius = 30, yRadius = 30}}
hud[2] = {type = "text", frame = {x = 0, y = 20, w = 480, h = 200}, textSize = 140, textColor = {white = 1}, textAlignment = "center"}
hud[3] = {type = "rectangle", frame = {x = 40, y = 240, w = 400, h = 20}, fillColor = {white = 1, alpha = 0.25}, roundedRectRadii = {xRadius = 10, yRadius = 10}}
hud[4] = {type = "rectangle", frame = {x = 40, y = 240, w = 0, h = 20}, fillColor = {white = 1}, roundedRectRadii = {xRadius = 10, yRadius = 10}}
local hudTimer = hs.timer.delayed.new(1.5, function() hud:hide(0.3) end)

local function showVolume()
  local dev = hs.audiodevice.defaultOutputDevice()
  local v = dev and dev:outputVolume()
  if not v then return end -- device without software volume (e.g. some HDMI)
  local muted = dev:outputMuted()
  hud[2].text = muted and "🔇" or string.format("%d%%", math.floor(v + 0.5))
  hud[4].frame = {x = 40, y = 240, w = muted and 0 or 400 * v / 100, h = 20}
  local s = hs.screen.mainScreen():frame()
  hud:topLeft({x = s.x + (s.w - 480) / 2, y = s.y + (s.h - 300) / 2}):show()
  hudTimer:start()
end

-- Re-attach to whichever device is the current output (headphones, AirPods, etc.)
local outDev
local function watchOutput()
  if outDev then outDev:watcherStop() end
  outDev = hs.audiodevice.defaultOutputDevice()
  if not outDev then return end
  outDev:watcherCallback(function(_, event, scope)
    if scope == "outp" and (event == "vmvc" or event == "volm" or event == "mute") then showVolume() end
  end):watcherStart()
end
hs.audiodevice.watcher.setCallback(function(event) if event == "dOut" then watchOutput() end end)
hs.audiodevice.watcher.start()
watchOutput()

hs.alert.show("Config loaded")
