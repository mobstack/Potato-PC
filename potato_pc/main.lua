--[[
  Potato PC - makes the game lighter for slow computers.

  * Fog and floor overlays are switched off in resources/fxlayers.xml.
  * Gibs, sparks, dust, embers and tiny bugs are thinned out, not removed.
  * Rubble left on the floor has a limit. Over the limit the oldest goes first.
  * If the game still runs slowly, small effects are thinned out more until it recovers.

  Never touched: blood, enemies, shots, creep, explosions, pickups, or anything that can hurt you.
]]

local mod = RegisterMod("Potato PC", 1)
local json = require("json")

--------------------------------------------------------------------------------
-- What each level keeps (1 = everything, 0.5 = every second one, 0 = nothing)
--------------------------------------------------------------------------------

local LEVELS = {
  { name = "Light", rubble = 0.75, sparks = 0.75, ambient = 0.6, leftovers = 80 },
  { name = "Balanced", rubble = 0.5, sparks = 0.5, ambient = 0.35, leftovers = 45 },
  { name = "Potato", rubble = 0.25, sparks = 0.2, ambient = 0.1, leftovers = 20 },
}

local E = EffectVariant
local GROUPS = {
  -- Pieces that fly out and stay on the floor
  rubble = {
    E.BLOOD_PARTICLE, -- the meaty gibs; blood splats and puddles are other effects
    E.ROCK_PARTICLE, E.WOOD_PARTICLE, E.TOOTH_PARTICLE, E.POOP_PARTICLE, E.BAR_PARTICLE,
    E.DIAMOND_PARTICLE, E.NAIL_PARTICLE, E.GOLD_PARTICLE, E.COIN_PARTICLE, E.CHAIN_GIB,
  },
  -- Short puffs and sparks
  sparks = { E.EMBER_PARTICLE, E.DUST_CLOUD, E.DARK_BALL_SMOKE_PARTICLE, E.WATER_DROPLET },
  -- Background life and weather
  ambient = {
    E.TINY_BUG, E.TINY_FLY, E.WALL_BUG, E.WORM, E.BEETLE, E.BUTTERFLY, E.WISP, E.TADPOLE,
    E.FALLING_EMBER, E.RAIN_DROP, E.WATER_RIPPLE,
  },
}

--------------------------------------------------------------------------------
-- Settings
--------------------------------------------------------------------------------

local DEFAULTS = { Enabled = true, Level = 2, Auto = true, ShowFPS = false, LowRes = false, OldScale = 0 }
local settings = {}
for key, value in pairs(DEFAULTS) do settings[key] = value end

local function save() mod:SaveData(json.encode(settings)) end

local function load()
  if not mod:HasData() then return end
  local ok, data = pcall(json.decode, mod:LoadData())
  if not ok or type(data) ~= "table" then return end
  for key, value in pairs(DEFAULTS) do
    if type(data[key]) == type(value) then settings[key] = data[key] end
  end
  settings.Level = math.max(1, math.min(#LEVELS, math.floor(settings.Level)))
end
load()

-- Draws the picture at a lower resolution. Off unless the player asks for it,
-- because it changes a real game option. Turning it off puts the old value back.
local function setLowRes(on)
  if on and not settings.LowRes then
    settings.OldScale = Options.MaxRenderScale
    Options.MaxRenderScale = 1
  elseif not on and settings.LowRes and settings.OldScale >= 1 then
    Options.MaxRenderScale = math.floor(settings.OldScale)
  end
  settings.LowRes = on
end

--------------------------------------------------------------------------------
-- Thinning out effects
--------------------------------------------------------------------------------

local struggling = false -- true while the game runs slowly

local function level()
  local number = settings.Level
  if settings.Auto and struggling then number = #LEVELS end
  return LEVELS[number]
end

local budget = { rubble = 0, sparks = 0, ambient = 0 }
local leftovers = {} -- rubble in this room, oldest first

for group, variants in pairs(GROUPS) do
  local function thinOut(_, effect)
    if not settings.Enabled then return end
    -- Counting instead of rolling dice: the kept ones are spread evenly
    budget[group] = budget[group] + level()[group]
    if budget[group] < 1 then
      effect:Remove()
      return
    end
    budget[group] = budget[group] - 1
    if group == "rubble" then leftovers[#leftovers + 1] = EntityPtr(effect) end
  end
  for _, variant in ipairs(variants) do
    mod:AddCallback(ModCallbacks.MC_POST_EFFECT_INIT, thinOut, variant)
  end
end

-- Mist is fog too, so it goes completely
mod:AddCallback(ModCallbacks.MC_POST_EFFECT_INIT, function(_, effect)
  if settings.Enabled then effect:Remove() end
end, E.MIST)

local function tidyLeftovers()
  local alive = {}
  for _, pointer in ipairs(leftovers) do
    if pointer.Ref and pointer.Ref:Exists() then alive[#alive + 1] = pointer end
  end
  leftovers = alive
  -- At most a few at a time, so it never looks like the floor was wiped
  local extra = math.min(#alive - level().leftovers, 6)
  for i = 1, extra do alive[i].Ref:Remove() end
end

local updates = 0
mod:AddCallback(ModCallbacks.MC_POST_UPDATE, function()
  updates = updates + 1
  if settings.Enabled and updates % 15 == 0 then tidyLeftovers() end
end)

mod:AddCallback(ModCallbacks.MC_POST_NEW_ROOM, function() leftovers = {} end)

--------------------------------------------------------------------------------
-- Watching the speed. Isaac draws 60 pictures a second when it runs well.
--------------------------------------------------------------------------------

local SLOW, GOOD, GOOD_SECONDS = 50, 57, 10
local fps = 60
local frames, since, last, goodFor = 0, nil, nil, 0

local function measure()
  local now = Isaac.GetTime()
  -- A long gap is a loading screen or a minimized window, not a slow game
  if not last or now - last > 500 or Game():IsPaused() then
    frames, since, last = 0, now, now
    return
  end
  last = now
  frames = frames + 1
  if now - since < 1000 then return end
  fps = math.floor(frames * 1000 / (now - since) + 0.5)
  frames, since = 0, now
  if fps < SLOW then
    struggling, goodFor = true, 0
  elseif fps >= GOOD then
    goodFor = goodFor + 1
    if goodFor >= GOOD_SECONDS then struggling = false end
  else
    goodFor = 0
  end
end

mod:AddCallback(ModCallbacks.MC_POST_RENDER, function()
  if not (settings.Auto or settings.ShowFPS) then return end
  measure()
  if settings.ShowFPS then
    Isaac.RenderText("FPS " .. fps, Isaac.GetScreenWidth() - 48, Isaac.GetScreenHeight() - 14, 1, 1, 1, 0.8)
  end
end)

--------------------------------------------------------------------------------
-- Mod Config Menu (optional)
--------------------------------------------------------------------------------

local menuAdded = false
local function addSettingsMenu()
  if menuAdded or not ModConfigMenu or not ModConfigMenu.AddSetting then return end
  menuAdded = true

  local function addSwitch(key, label, info, apply)
    ModConfigMenu.AddSetting("Potato PC", nil, {
      Type = ModConfigMenu.OptionType.BOOLEAN,
      CurrentSetting = function() return settings[key] end,
      Display = function() return label .. ": " .. (settings[key] and "on" or "off") end,
      OnChange = function(value)
        if apply then apply(value) else settings[key] = value end
        save()
      end,
      Info = info,
    })
  end

  addSwitch("Enabled", "Fewer effects", { "Fog and overlays stay off until", "you disable the whole mod" })
  ModConfigMenu.AddSetting("Potato PC", nil, {
    Type = ModConfigMenu.OptionType.NUMBER,
    CurrentSetting = function() return settings.Level end,
    Minimum = 1,
    Maximum = #LEVELS,
    Display = function() return "Level: " .. LEVELS[settings.Level].name end,
    OnChange = function(value)
      settings.Level = value
      save()
    end,
    Info = { "Light keeps the most effects,", "Potato keeps the fewest" },
  })
  addSwitch("Auto", "Help when slow", { "Uses the Potato level by itself", "while the game runs slowly" })
  addSwitch("ShowFPS", "Show FPS", { "60 is perfect" })
  addSwitch("LowRes", "Lower picture quality", { "For stutter in fullscreen.", "Restart the game after changing it" }, setLowRes)
end

mod:AddCallback(ModCallbacks.MC_POST_GAME_STARTED, function()
  leftovers = {}
  local ok, message = pcall(addSettingsMenu)
  if not ok then Isaac.DebugString("[Potato PC] Settings menu not added: " .. tostring(message)) end
end)
