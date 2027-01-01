local ADDON, ns = ...   -- ns is shared with Options.lua
local PACK_PATH = "Interface\\AddOns\\AzerothHDMap\\Packs\\"
-- The version, in code: the game reads the .toc only when it starts, so after an update and a
-- /reload GetAddOnMetadata still says the old one. Kept equal to the .toc by tools/make_release.py.
ns.VERSION = "0.8.0"

local defaults = {
    style    = "hd",   -- active style pack (folder in Packs\), "original" = Blizzard art
    language = "auto", -- map language: "auto" (the client's), "enUS" (the packs' own art) or a locale like "frFR"
    lastStyle = "hd",  -- remembered for /ahd hd toggle
    scale    = 1.0,    -- map window scale
    width    = nil,    -- custom map size (nil = Blizzard default)
    height   = nil,
    crisp    = true,   -- pixel-snap tiles for sharper edges
    clamp    = true,
    maxZoom  = 4,      -- how far the mouse wheel can zoom into the map
    zoomSteps = 6,     -- wheel clicks from fully out to fully in
    fog      = false,  -- fog of war: false = whole map revealed (every style, Original too)
    fogStyle = "hidden", -- with fog: "hidden" (like Blizzard's map), "grey" or "tint" (see-through fog)
    fogBrightness = 0.55, -- how bright grey/tint fog is (0.25 dark .. 0.9 light)
    showMinimap = true,  -- button on the minimap (Minimap.lua)
    minimapAngle = 200,  -- its place around the minimap, in degrees
    showProgress = true,  -- "Explored 10/14" label on the map
    announceExplored = true, -- message + sound when you finish exploring a zone
    showStyleButton = true,
    openMapFade = 0.5,
    showChangelog = true, -- "What's new" window the first time the map opens after an update (Changelog.lua)
    keepLog = true,     -- diagnostic log for "Report a problem" (Log.lua; stays on this computer)  -- OpenMap, zoomed in close: opacity of redrawn styles (1 = no fade)
}
ns.defaults = defaults

local function print_(msg) print("|cff33ccffAzerothHDMap|r: " .. msg) end

---------------------------------------------------------------------------
-- 1. HD tile substitution
-- Blizzard's map canvas asks C_Map.GetMapArtLayerTextures for the tile list
-- of each layer. We wrap it and return our own paths when a pack exists.
---------------------------------------------------------------------------
local origGetTextures

---------------------------------------------------------------------------
-- Map language
-- Place names are drawn into the map art. A language pack is a style pack
-- that also declares itself in AHD_LANG:
--   AHD_LANG["HD_FR"] = { base = "hd", locale = "frFR", label = "Français" }
-- It is not listed as a style of its own: it replaces its base style when the
-- map language is that locale, and the base style fills in zones it lacks.
---------------------------------------------------------------------------
AHD_LANG = AHD_LANG or {}
AHD_LANG_SUPPORT = 1          -- lets language packs know this core handles AHD_LANG

-- Locales that have at least one language pack installed, sorted.
local function LanguageList()
    local seen, list = {}, {}
    for _, info in pairs(AHD_LANG) do
        if info.locale and not seen[info.locale] then
            seen[info.locale] = true
            list[#list + 1] = info.locale
        end
    end
    table.sort(list)
    return list
end

local LANG_NAMES = { enUS = "English", frFR = "Français", deDE = "Deutsch", esES = "Español",
    esMX = "Español (AL)", itIT = "Italiano", ptBR = "Português", ruRU = "Русский",
    koKR = "한국어", zhCN = "简体中文", zhTW = "繁體中文" }
local function LanguageName(locale)
    if locale == "auto" then
        local client = GetLocale and GetLocale() or "enUS"
        return "Auto (" .. (LANG_NAMES[client] or client) .. ")"
    end
    for _, info in pairs(AHD_LANG) do
        if info.locale == locale and info.label then return info.label end
    end
    return LANG_NAMES[locale] or locale
end

-- The locale the maps should be in right now.
local function MapLanguage()
    local lang = AzerothHDMapDB and AzerothHDMapDB.language or "auto"
    if lang == "auto" then lang = GetLocale and GetLocale() or "enUS" end
    return lang
end

-- Before 0.8.0 a language pack was a style of its own ("HD FR"). Someone who had picked it keeps
-- the same maps: its base style, in its language. Run once every pack has loaded (PLAYER_LOGIN).
local function MigrateLanguageStyle()
    local db = AzerothHDMapDB
    local info = AHD_LANG[db.style]
    if info and info.base then
        db.style = info.base
        if db.language == "auto" and info.locale and MapLanguage() ~= info.locale then db.language = info.locale end
    end
    local last = AHD_LANG[db.lastStyle]
    if last and last.base then db.lastStyle = last.base end
end

-- The language pack to draw `style` with, or nil to use the style itself.
local function LanguageVariant(style)
    local lang = MapLanguage()
    for variant, info in pairs(AHD_LANG) do
        if info.base == style and info.locale == lang and AHD_MANIFEST and AHD_MANIFEST[variant] then
            return variant
        end
    end
end

-- Sorted list of styles: "original" first, then every pack in the manifest
-- (language packs are not styles of their own, see above).
local function StyleList()
    local list = {}
    for name in pairs(AHD_MANIFEST or {}) do
        if not AHD_LANG[name] then list[#list + 1] = name end
    end
    table.sort(list, function(a, b)
        if a == "hd" then return true elseif b == "hd" then return false end
        return a < b
    end)
    table.insert(list, 1, "original")
    return list
end

local function PrettyName(style)
    if style == "hd" then return "HD" end
    return (style:gsub("_", " "):gsub("^%l", string.upper))
end

-- Packs are keyed by uiMapID or by zone-name slug ("Un'Goro Crater" -> "ungorocrater"),
-- so new zones work without knowing their uiMapID.
local slugCache = {}
local function MapSlug(mapID)
    local s = slugCache[mapID]
    if s == nil then
        local info = C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
        s = info and info.name and info.name:lower():gsub("[^%w]", "") or false
        slugCache[mapID] = s
    end
    return s or nil
end

-- Fallback for maps whose uiMapID we don't know: the pack's wow.export area ID, turned into
-- the area's name in the client's language, compared with the map's own name.
local areaByName
local function AreaKey(mapID)
    if not (AHD_AREA_KEY and C_Map.GetAreaInfo) then return end
    if not areaByName then
        areaByName = {}
        for areaID, key in pairs(AHD_AREA_KEY) do
            local name = C_Map.GetAreaInfo(areaID)
            if type(name) == "string" and name ~= "" then areaByName[name:lower()] = key end
        end
    end
    local info = C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
    return info and info.name and areaByName[info.name:lower()]
end

-- Does `style` have a pack for this map layer? Returns tile count and the file key.
local function PackCount(style, mapID, layerIndex)
    local s = AHD_MANIFEST and AHD_MANIFEST[style]
    if not s then return end
    local m, key = s[mapID], mapID
    if not m and AHD_MAP_KEY and AHD_MAP_KEY[mapID] then    -- any client language
        key = AHD_MAP_KEY[mapID]
        m = s[key]
    end
    if not m then                                           -- by name: English clients
        key = MapSlug(mapID)
        m = key and s[key]
    end
    if not m then                                           -- by area name, any language
        key = AreaKey(mapID)
        m = key and s[key]
    end
    if m and m[layerIndex] then return m[layerIndex], key end
end

-- Which pack draws this map layer right now? Returns a function i -> tile path, the tile
-- count, and (if the pack has them) a function i -> "unexplored" tile path: the pack's
-- version of the map before any sub-zone is discovered, used by the hidden fog.
-- Packs announce those with AHD_UNEXPLORED[style] = true; tiles are <key>_<layer>_u<n>.
-- Tries the chosen style in the map language, the style itself, then plain HD (in the
-- map language, then as is) when the chosen style has no art for this zone.
local function ResolvePack(mapID, layerIndex)
    local style = AzerothHDMapDB.style
    if style == "original" or not mapID or not origGetTextures then return end
    local count, key
    local tries = { LanguageVariant(style) or false, style }
    if style ~= "hd" then tries[3] = LanguageVariant("hd") or false; tries[4] = "hd" end
    for _, s in ipairs(tries) do
        if s then
            count, key = PackCount(s, mapID, layerIndex)
            if count then style = s; break end
        end
    end
    if not count then return end
    local orig = origGetTextures(mapID, layerIndex)
    if not orig or #orig ~= count then return end             -- only use complete packs
    -- Style packs can live in their own addon (AzerothHDMap_Fantasy, ...), which sets
    -- AHD_PACK_ROOT[style]; otherwise they're in this addon's Packs folder.
    local root = (AHD_PACK_ROOT and AHD_PACK_ROOT[style]) or PACK_PATH
    local base = root .. style .. "\\" .. key .. "_" .. layerIndex .. "_"
    local ext = "." .. (AHD_EXT and AHD_EXT[style] or "tga")
    local unexplored = AHD_UNEXPLORED and AHD_UNEXPLORED[style]
        and function(i) return base .. "u" .. i .. ext end or nil
    return function(i) return base .. i .. ext end, count, unexplored
end

local FogHidesBase   -- (mapID) -> true: keep Blizzard's base tiles (set in the fog section)

local function InstallTileHook()
    if origGetTextures or not C_Map or not C_Map.GetMapArtLayerTextures then return end
    origGetTextures = C_Map.GetMapArtLayerTextures
    C_Map.GetMapArtLayerTextures = function(mapID, layerIndex)
        local path, count, unexplored = ResolvePack(mapID, layerIndex)
        if not path then return origGetTextures(mapID, layerIndex) end
        if FogHidesBase and FogHidesBase(mapID) then
            -- hidden fog: the pack's own unexplored art if it has some (same detail as the
            -- explored areas painted on top), else the game's tiles. OpenMap draws the game's
            -- overlays itself, so it always gets the game's tiles.
            if not unexplored or ns.openMap then return origGetTextures(mapID, layerIndex) end
            path = unexplored
        end
        local out = {}
        for i = 1, count do out[i] = path(i) end
        return out
    end
end

---------------------------------------------------------------------------
-- 2. Map window: size, scale, ctrl+wheel zoom, crisp rendering
---------------------------------------------------------------------------
local function ApplyWindow()
    local f = WorldMapFrame
    if not f or ns.openMap then return end   -- OpenMap sizes its own window
    local db = AzerothHDMapDB
    f:SetScale(db.scale)
    if db.width and db.height and not InCombatLockdown() then
        f:SetSize(db.width, db.height)
    end
    f:SetClampedToScreen(db.clamp)
end

local function ApplyCrisp()
    local sc = WorldMapFrame and WorldMapFrame.ScrollContainer
    local canvas = sc and (sc.Child or sc)
    if not canvas then return end
    -- Snap detail-layer textures to pixels so upscaled tiles don't shimmer.
    for _, layer in pairs({ canvas:GetChildren() }) do
        if layer.GetRegions then
            for _, r in pairs({ layer:GetRegions() }) do
                if r.SetSnapToPixelGrid then
                    r:SetSnapToPixelGrid(AzerothHDMapDB.crisp)
                    r:SetTexelSnappingBias(AzerothHDMapDB.crisp and 0 or 1)
                end
            end
        end
    end
end

---------------------------------------------------------------------------
-- Map zoom: Classic gives each map a single zoom level. We rebuild the zoom
-- table (same math as Blizzard's CreateZoomLevels) with a higher max, so the
-- mouse wheel zooms into the HD tiles and left-drag pans.
---------------------------------------------------------------------------
local function CreateZoomLevels(self)
    local layers = C_Map.GetMapArtLayers(self.mapID)
    if not layers or not layers[1] then return end
    local maxZoom = AzerothHDMapDB.maxZoom
    self.baseScale = math.min(self:GetWidth() / layers[1].layerWidth,
                              self:GetHeight() / layers[1].layerHeight)
    self.zoomLevels = {}
    local current = 0
    for layerIndex, l in ipairs(layers) do
        local minS = l.minScale or 1
        local maxS = math.max(l.maxScale or 1, maxZoom)
        local steps = math.max(1, AzerothHDMapDB.zoomSteps)
        local per = (maxS - minS) / steps
        for i = 0, steps do
            current = math.max(minS + per * i, current + 0.01)
            table.insert(self.zoomLevels, { scale = current * self.baseScale, layerIndex = layerIndex })
        end
    end
end

local function InstallZoom()
    local sc = WorldMapFrame and WorldMapFrame.ScrollContainer
    if not sc or sc.AHDZoom or not sc.CreateZoomLevels then return end
    sc.AHDZoom = true
    sc.CreateZoomLevels = CreateZoomLevels
    -- If this client has no wheel handler on the canvas, add one.
    if not sc:GetScript("OnMouseWheel") and sc.ZoomIn then
        sc:EnableMouseWheel(true)
        sc:SetScript("OnMouseWheel", function(self, delta)
            if delta > 0 then self:ZoomIn() else self:ZoomOut() end
        end)
    end
    if sc.mapID then pcall(sc.CreateZoomLevels, sc) end
end

---------------------------------------------------------------------------
-- Style switching
---------------------------------------------------------------------------
local styleButton

---------------------------------------------------------------------------
-- Exploration overlays + fog of war
--
-- Classic draws the map in two parts: base tiles (without the explored
-- sub-zones) and, on top, one "overlay" texture per sub-zone the character has
-- explored. Our packs contain the complete map, so on a styled map we:
--   * hide Blizzard's overlay textures (they would paint old art over ours)
--   * fog ON : repaint each explored overlay with OUR art, masked by the
--              overlay's own alpha shape, so explored areas appear in full
--              colour exactly where Blizzard would have revealed them. Under it:
--       hidden (fogStyle, default): Blizzard's own base tiles, so unexplored
--              areas show no detail, like the original map. The tile hook
--              gives the game its own tiles until the zone is fully explored.
--       grey / tint: our base tiles, greyed or tinted, darkened.
--   * fog OFF: just show our full-colour base tiles everywhere. On maps we
--              don't draw (Original style, zones without a pack) the game's
--              exploration pin gets every overlay (RevealAll), explored or not.
---------------------------------------------------------------------------
local function FogColor()
    local b = AzerothHDMapDB.fogBrightness or 0.55
    return b, b * 0.95, b * 0.84               -- slightly warm, like old paper
end

-- The game's own list of explored overlays (never the revealed one, see RevealAll).
local origExplored
local function Explored(mapID)
    local fn = origExplored or C_MapExplorationInfo.GetExploredMapTextures
    return fn(mapID)
end

-- Explored / total explorable areas of a map (total 0 = nothing to explore, e.g. cities).
local function ExploreProgress(mapID)
    if not (mapID and AHD_OVERLAY_TOTAL and next(AHD_OVERLAY_TOTAL) and C_Map.GetMapArtID
            and C_MapExplorationInfo) then return end
    local total = AHD_OVERLAY_TOTAL[C_Map.GetMapArtID(mapID)] or 0
    local explored = Explored(mapID)
    return math.min(explored and #explored or 0, total), total
end
ns.ExploreProgress = ExploreProgress

-- Fog only while the zone still has unexplored areas. Total overlay counts per
-- map art come from the game data (Packs/Overlays.lua, made by tools/overlay_counts.py).
local function FullyExplored(mapID)
    if not (AHD_OVERLAY_TOTAL and next(AHD_OVERLAY_TOTAL) and C_Map.GetMapArtID and C_MapExplorationInfo) then
        return false                                  -- no game data: keep fog as configured
    end
    -- Maps with no explorable overlays (cities, battlegrounds) count as fully explored,
    -- so they look like Blizzard's: no fog at all.
    local total = AHD_OVERLAY_TOTAL[C_Map.GetMapArtID(mapID)] or 0
    if total == 0 then return true end
    local explored = Explored(mapID)
    return explored ~= nil and #explored >= total
end

local function FogOn(mapID)
    return AzerothHDMapDB.fog and not FullyExplored(mapID)
end

FogHidesBase = function(mapID)
    return AzerothHDMapDB and AzerothHDMapDB.fogStyle == "hidden" and FogOn(mapID)
end

-- Fog OFF on maps the game draws itself (Original style, zones without a pack): the game only
-- draws explored overlays, so we hand its exploration pin every overlay of the map (Packs/Reveal.lua,
-- made by tools/reveal_data.py). Not with OpenMap: it has its own "reveal" and reads this API
-- to count exploration.
local revealCache = {}
local function RevealList(art)
    local list = revealCache[art]
    if list == nil then
        list = false
        local data = AHD_REVEAL and AHD_REVEAL[art]
        if data then
            list = {}
            for i, d in ipairs(data) do
                local ids = {}
                for k = 9, #d do ids[#ids + 1] = d[k] end
                list[i] = {
                    textureWidth = d[1], textureHeight = d[2], offsetX = d[3], offsetY = d[4],
                    hitRect = { top = d[5], bottom = d[6], left = d[7], right = d[8] },
                    isShownByMouseOver = false, isDrawOnTopLayer = false,
                    fileDataIDs = ids,
                }
            end
        end
        revealCache[art] = list
    end
    return list
end

local function InstallReveal()
    if origExplored or not (C_MapExplorationInfo and C_MapExplorationInfo.GetExploredMapTextures) then return end
    origExplored = C_MapExplorationInfo.GetExploredMapTextures
    local isSecret = issecretvalue or function() return false end
    C_MapExplorationInfo.GetExploredMapTextures = function(mapID, ...)
        local explored = origExplored(mapID, ...)
        local db = AzerothHDMapDB
        if not db or db.fog or ns.openMap or OpenMapAPI or not mapID or isSecret(mapID) then return explored end
        local ok, all = pcall(function() return RevealList(C_Map.GetMapArtID(mapID)) end)
        if not ok or not all then return explored end
        local out, have = {}, {}
        for i, info in ipairs(explored or {}) do
            out[i] = info
            local id = info.fileDataIDs and info.fileDataIDs[1]
            if id and not isSecret(id) then have[id] = true end
        end
        for _, info in ipairs(all) do
            if not have[info.fileDataIDs[1]] then out[#out + 1] = info end
        end
        return out
    end
end
local baseDirty = false   -- the base tiles must be rebuilt: a zone got fully explored, or a setting changed with the map closed

local function CurrentLayer(f)
    local sc = f.ScrollContainer
    return (sc and sc.GetCurrentLayerIndex and sc:GetCurrentLayerIndex()) or 1
end

-- Base tiles: tint for fog, or restore.
local function ApplyBaseLook()
    local f = WorldMapFrame
    if not f or not f.detailLayerPool then return end
    local styled = ResolvePack(f:GetMapID(), CurrentLayer(f)) ~= nil
    local fog = styled and FogOn(f:GetMapID()) and AzerothHDMapDB.fogStyle ~= "hidden"   -- hidden: Blizzard's tiles, untouched
    for layer in f.detailLayerPool:EnumerateActive() do
        for _, r in pairs({ layer:GetRegions() }) do
            if r.SetDesaturated then
                r:SetDesaturated(fog and AzerothHDMapDB.fogStyle == "grey")
                if fog then r:SetVertexColor(FogColor()) else r:SetVertexColor(1, 1, 1) end
            end
        end
    end
end

-- Repaint one exploration pin. Runs after every Blizzard RefreshOverlays.
-- Blizzard's overlay textures on a pin (pool if present, else any texture that isn't ours).
local function OverlayTextures(pin)
    local list = {}
    if pin.overlayTexturePool and pin.overlayTexturePool.EnumerateActive then
        for tex in pin.overlayTexturePool:EnumerateActive() do list[#list + 1] = tex end
    else
        for _, r in pairs({ pin:GetRegions() }) do
            if r.GetObjectType and r:GetObjectType() == "Texture" and not r.AHDOwn then list[#list + 1] = r end
        end
    end
    return list
end

local function PaintOverlays(pin)
    local f = WorldMapFrame
    if not f then return end
    pin.AHDArt = pin.AHDArt or {}
    pin.AHDMasks = pin.AHDMasks or {}
    for _, t in ipairs(pin.AHDArt) do
        if t.AHDMask then t:RemoveMaskTexture(t.AHDMask); t.AHDMask = nil end
        t:Hide()
    end
    for _, m in ipairs(pin.AHDMasks) do m:Hide() end

    local mapID, layerIndex = f:GetMapID(), pin.layerIndex or CurrentLayer(f)
    local path = ResolvePack(mapID, layerIndex)
    local textures = OverlayTextures(pin)
    if not path then                                  -- not styled: give Blizzard's overlays back
        for _, tex in ipairs(textures) do
            if tex.AHDHidden then tex.AHDHidden = nil; tex:Show() end
        end
        return
    end

    local info = C_Map.GetMapArtLayers(mapID)
    info = info and info[layerIndex]
    if not info then return end
    local TW, TH = info.tileWidth, info.tileHeight
    local fogOn = FogOn(mapID)
    local cols = math.ceil(info.layerWidth / TW)
    local nArt, nMask = 0, 0

    for _, tex in ipairs(textures) do
        -- "visible" = shown by Blizzard (or hidden only by us); alpha 0 = hover-only highlight
        local shown = (tex:IsShown() or tex.AHDHidden) and tex:GetAlpha() > 0
        tex:Hide(); tex.AHDHidden = true                     -- never let old art show through
        if shown and fogOn then
            local _, _, _, ox, oy = tex:GetPoint(1)
            local file = tex:GetTexture()
            local w, h = tex:GetWidth(), tex:GetHeight()
            local _, _, _, _, urx, _, _, lry = tex:GetTexCoord()
            if ox and file and w > 0 and h > 0 and urx and urx > 0 and lry > 0 then
                local x0, y0 = ox, -oy
                local x1, y1 = x0 + w, y0 + h
                -- Mask = the overlay texture itself at its full file size (its alpha = explored shape).
                nMask = nMask + 1
                local mask = pin.AHDMasks[nMask]
                if not mask then mask = pin:CreateMaskTexture(); mask.AHDOwn = true; pin.AHDMasks[nMask] = mask end
                mask:SetTexture(file, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
                mask:ClearAllPoints()
                mask:SetPoint("TOPLEFT", pin, "TOPLEFT", x0, -y0)
                mask:SetSize(w / urx, h / lry)
                mask:Show()
                -- Our art for that rectangle, cut from every pack tile it touches.
                for r = math.floor(y0 / TH), math.floor((y1 - 0.001) / TH) do
                    for c = math.floor(x0 / TW), math.floor((x1 - 0.001) / TW) do
                        local tx0, ty0 = math.max(x0, c * TW), math.max(y0, r * TH)
                        local tx1, ty1 = math.min(x1, (c + 1) * TW), math.min(y1, (r + 1) * TH)
                        if tx1 > tx0 and ty1 > ty0 and c < cols then
                            nArt = nArt + 1
                            local t = pin.AHDArt[nArt]
                            if not t then
                                t = pin:CreateTexture(nil, "ARTWORK", nil, 7)
                                t.AHDOwn = true
                                pin.AHDArt[nArt] = t
                            end
                            t:SetTexture(path(r * cols + c + 1))
                            t:SetTexCoord((tx0 - c * TW) / TW, (tx1 - c * TW) / TW,
                                          (ty0 - r * TH) / TH, (ty1 - r * TH) / TH)
                            t:ClearAllPoints()
                            t:SetPoint("TOPLEFT", pin, "TOPLEFT", tx0, -ty0)
                            t:SetSize(tx1 - tx0, ty1 - ty0)
                            t:AddMaskTexture(mask)
                            t.AHDMask = mask
                            t:Show()
                        end
                    end
                end
            end
        end
    end
end

-- Hook a method once per object (instances copy mixin methods, so hook both).
local function HookOnce(obj, method, fn)
    if obj and type(obj[method]) == "function" then
        obj.AHDHooks = obj.AHDHooks or {}
        if not obj.AHDHooks[method] then
            obj.AHDHooks[method] = true
            hooksecurefunc(obj, method, fn)
        end
    end
end

-- Hover highlight. Blizzard lights up the area under the cursor by adding its own overlay
-- art on top (MapHighlightPinTemplate, alphaMode ADD). On a styled map that shows the
-- original map, labels included, through ours. Draw the same highlight with our art instead:
-- the overlay file is only used as a mask for its shape.
local function PaintHighlight(pin)
    local tex = pin.HighlightTexture
    if not tex then return end
    pin.AHDHi = pin.AHDHi or {}
    for _, t in ipairs(pin.AHDHi) do t:Hide() end
    local f = WorldMapFrame
    local mapID = f and f:GetMapID()
    local layerIndex = f and CurrentLayer(f)
    local path = mapID and ResolvePack(mapID, layerIndex)
    local file = tex:IsShown() and tex:GetTexture()
    -- Continents and the world map highlight a zone with a plain glow image (no art, no alpha):
    -- Blizzard's own is right there, and it couldn't be used as a mask anyway.
    local mi = mapID and C_Map.GetMapInfo(mapID)
    local zone = mi and mi.mapType and mi.mapType >= 3
    local atlas = tex.GetAtlas and tex:GetAtlas()
    if not path or not file or not zone or (atlas and atlas ~= "") then
        tex:SetAlpha(1)                                  -- not styled (or an atlas): Blizzard's own
        return
    end
    tex:SetAlpha(0)
    local info = C_Map.GetMapArtLayers(mapID)
    info = info and info[layerIndex]
    local _, _, _, ox, oy = tex:GetPoint(1)
    local _, _, _, _, urx, _, _, lry = tex:GetTexCoord()
    local w, h = tex:GetWidth(), tex:GetHeight()
    local pw, ph = pin:GetWidth(), pin:GetHeight()
    if not info or not ox or not urx or urx <= 0 or lry <= 0 or w <= 0 or h <= 0 or pw <= 0 or ph <= 0 then return end
    local TW, TH = info.tileWidth, info.tileHeight
    local cols = math.ceil(info.layerWidth / TW)
    local sx, sy = info.layerWidth / pw, info.layerHeight / ph   -- pin units -> art pixels
    local mask = pin.AHDHiMask
    if not mask then mask = pin:CreateMaskTexture(); mask.AHDOwn = true; pin.AHDHiMask = mask end
    mask:SetTexture(file, "CLAMP", "CLAMP")
    mask:ClearAllPoints()
    mask:SetPoint("TOPLEFT", pin, "TOPLEFT", ox, oy)
    mask:SetSize(w / urx, h / lry)
    mask:Show()
    local x0, y0 = ox * sx, -oy * sy
    local x1, y1 = x0 + w * sx, y0 + h * sy
    local n = 0
    for r = math.floor(y0 / TH), math.floor((y1 - 0.001) / TH) do
        for c = math.floor(x0 / TW), math.floor((x1 - 0.001) / TW) do
            local tx0, ty0 = math.max(x0, c * TW), math.max(y0, r * TH)
            local tx1, ty1 = math.min(x1, (c + 1) * TW), math.min(y1, (r + 1) * TH)
            if tx1 > tx0 and ty1 > ty0 and c < cols and r >= 0 and c >= 0 then
                n = n + 1
                local t = pin.AHDHi[n]
                if not t then
                    t = pin:CreateTexture(nil, "ARTWORK", nil, 7)
                    t.AHDOwn = true
                    t:SetBlendMode("ADD")
                    -- pieces meet on tile edges: snapped one by one, they part by a pixel there
                    if t.SetSnapToPixelGrid then t:SetSnapToPixelGrid(false) end
                    if t.SetTexelSnappingBias then t:SetTexelSnappingBias(0) end
                    t:AddMaskTexture(mask)
                    pin.AHDHi[n] = t
                end
                t:SetTexture(path(r * cols + c + 1))
                t:SetTexCoord((tx0 - c * TW) / TW, (tx1 - c * TW) / TW,
                              (ty0 - r * TH) / TH, (ty1 - r * TH) / TH)
                t:ClearAllPoints()
                t:SetPoint("TOPLEFT", pin, "TOPLEFT", tx0 / sx, -ty0 / sy)
                t:SetSize((tx1 - tx0) / sx, (ty1 - ty0) / sy)
                t:Show()
            end
        end
    end
end

-- Some sub-zones are only drawn while the cursor is over them (isShownByMouseOver): the
-- exploration pin's OnUpdate shows Blizzard's texture for the hovered one, which shows the old
-- art (labels included) through ours. Our art already covers the area: keep them hidden.
local function HideMouseOverOverlays(pin)
    if not pin.AHDArt then return end                 -- PaintOverlays never ran: not styled
    for _, tex in ipairs(OverlayTextures(pin)) do
        if tex.AHDHidden and tex:IsShown() then tex:Hide() end
    end
end

-- Spoken Places' "Area Highlight" lights the hovered area by adding Blizzard's overlay file on
-- top of the map, which shows the old art (labels included) through ours. On a styled map, turn
-- each of its tiles into a plain glow cut to the file's shape, the way it does on OpenMap's map,
-- with its own edge mask so the overlay's rectangle doesn't show. Its frame is a child of the
-- canvas: tiles are ADD textures that carry a .mask; it calls SetShown after each repaint.
local SPOKEN_EDGE = [[Interface\AddOns\Spoken_Places\Textures\Art\HighlightEdge]]
local SPOKEN_GLOW = { 1, 0.82, 0.25 }

local function SpokenTiles(frame)
    local tiles = {}
    for _, r in ipairs({ frame:GetRegions() }) do
        if r.mask and r.GetBlendMode and r:GetBlendMode() == "ADD" then tiles[#tiles + 1] = r end
    end
    return tiles
end

local function FixSpokenGlow(frame, shown)
    if not shown then return end
    local f = WorldMapFrame
    local mapID = f and f:GetMapID()
    local styled = mapID and ResolvePack(mapID, CurrentLayer(f)) and true
    local edge = frame.AHDEdge
    local x0, y0, x1, y1
    for _, t in ipairs(SpokenTiles(frame)) do
        local file = t:GetTexture()
        local fresh = type(file) == "number" and file > 0 and not t.masked   -- Spoken just painted it
        if fresh then t.AHDFile = nil end
        if styled and t:IsShown() and (fresh or t.AHDFile) then
            if fresh then
                local _, _, _, _, right, _, _, bottom = t:GetTexCoord()
                t.AHDFile, t.AHDRight, t.AHDBottom = file, right, bottom
                t:SetColorTexture(SPOKEN_GLOW[1], SPOKEN_GLOW[2], SPOKEN_GLOW[3], 1)
                t.mask:SetTexture(file, "CLAMP", "CLAMP", "TRILINEAR")
                t.mask:SetTexCoord(0, right, 0, bottom)
                if not edge then
                    edge = frame:CreateMaskTexture()
                    edge:SetTexture(SPOKEN_EDGE, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
                    frame.AHDEdge = edge
                end
                if not t.AHDMasked then
                    t:AddMaskTexture(t.mask); t:AddMaskTexture(edge); t.AHDMasked = true
                end
            end
            local _, _, _, ox, oy = t:GetPoint(1)
            if ox then
                local w, h = t:GetWidth(), t:GetHeight()
                x0, y0 = math.min(x0 or ox, ox), math.min(y0 or -oy, -oy)
                x1, y1 = math.max(x1 or ox + w, ox + w), math.max(y1 or -oy + h, -oy + h)
            end
        elseif t.AHDFile or t.AHDMasked then              -- not styled (any more): Spoken's own look
            if t.AHDMasked then
                t:RemoveMaskTexture(t.mask); if edge then t:RemoveMaskTexture(edge) end
                t.AHDMasked = nil
            end
            if t.AHDFile then
                t:SetTexture(t.AHDFile, nil, nil, "TRILINEAR")
                t:SetTexCoord(0, t.AHDRight, 0, t.AHDBottom)
                t.AHDFile = nil
            end
        end
    end
    if edge and x0 then                                   -- the whole overlay, for the edge fade
        edge:ClearAllPoints()
        edge:SetPoint("TOPLEFT", frame, "TOPLEFT", x0, -y0)
        edge:SetSize(x1 - x0, y1 - y0)
    end
end

local function HookSpokenGlow(f)
    local canvas = f and f.GetCanvas and f:GetCanvas()
    if not canvas or not (C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded)("Spoken_Places") then return end
    for _, c in ipairs({ canvas:GetChildren() }) do
        -- Spoken's frame is a plain frame (not a pin) with no tiles until it first lights:
        -- hook every plain child; FixSpokenGlow only ever touches ADD textures with a .mask.
        if not c.AHDSpoken and not c.AHDOwn and not c.pinTemplate and not c:IsMouseEnabled() then
            do
                c.AHDSpoken = true
                hooksecurefunc(c, "SetShown", FixSpokenGlow)
                hooksecurefunc(c, "Show", function(self) FixSpokenGlow(self, true) end)
                FixSpokenGlow(c, c:IsShown())
            end
        end
    end
end
ns.HookSpokenGlow = HookSpokenGlow

local function HighlightPins(f)
    local pins = {}
    for template, pool in pairs(f.pinPools or {}) do
        if type(template) == "string" and template:find("Highlight") and pool.EnumerateActive then
            for pin in pool:EnumerateActive() do pins[#pins + 1] = pin end
        end
    end
    return pins
end

local function ExplorationPins(f)
    local pins = {}
    for template, pool in pairs(f.pinPools or {}) do
        if type(template) == "string" and template:find("Exploration") and pool.EnumerateActive then
            for pin in pool:EnumerateActive() do pins[#pins + 1] = pin end
        end
    end
    return pins
end

-- Re-run everything that depends on the style. `rebuild` = also reload the tiles.
local function RefreshMap(rebuild)
    local f = WorldMapFrame
    if not f or not f:IsShown() then
        if rebuild then baseDirty = true end     -- map closed: reload the tiles when it opens
        return
    end
    if baseDirty then rebuild, baseDirty = true, false end
    if rebuild and f.detailLayerPool then
        -- Blizzard skips the redraw when the map didn't change: forget each layer's
        -- map so SetMapAndLayer thinks it's new, then let Blizzard rebuild normally.
        for layer in f.detailLayerPool:EnumerateActive() do
            layer.mapID, layer.mapArtID = nil, nil
        end
        f.areDetailLayersDirty = true
        if f.RefreshDetailLayers then
            local ok, err = pcall(f.RefreshDetailLayers, f)
            if not ok then print_("map refresh failed: " .. tostring(err)) end
        end
        for layer in f.detailLayerPool:EnumerateActive() do
            HookOnce(layer, "RefreshDetailTiles", ApplyBaseLook)
        end
    end
    ApplyBaseLook()
    ApplyCrisp()
    for _, pin in ipairs(HighlightPins(f)) do
        HookOnce(pin, "Refresh", PaintHighlight)
        PaintHighlight(pin)
    end
    HookSpokenGlow(f)
    for _, pin in ipairs(ExplorationPins(f)) do
        HookOnce(pin, "RefreshOverlays", PaintOverlays)
        HookOnce(pin, "RefreshMouseOverOverlays", HideMouseOverOverlays)
        if rebuild and pin.RefreshOverlays then
            pin:RefreshOverlays(true)        -- our hook repaints right after
        else
            PaintOverlays(pin)
        end
    end
end

---------------------------------------------------------------------------
-- Exploration progress label on the map
---------------------------------------------------------------------------
local progress

local function UpdateProgress()
    if not progress then return end
    local f = WorldMapFrame
    local done, total = ExploreProgress(f and f:GetMapID())
    if not AzerothHDMapDB.showProgress or not total or total == 0 then progress:Hide(); return end
    local pct = math.floor(done / total * 100 + 0.5)
    local color = (done >= total) and "|cff33ff66" or "|cffffd100"
    progress.text:SetText(("%sExplored %d/%d|r  |cffbbbbbb(%d%%)|r"):format(color, done, total, pct))
    progress:SetWidth(progress.text:GetStringWidth() + 16)
    -- top right, under the Style button (top left holds the game's map pin buttons)
    local parent = progress:GetParent()
    progress:ClearAllPoints()
    if styleButton and styleButton:IsShown() then
        progress:SetPoint("TOPRIGHT", styleButton, "BOTTOMRIGHT", 0, -4)
    else
        progress:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -8, -8)
    end
    progress:Show()
end

local function CreateProgressLabel(f)
    local parent = f.ScrollContainer or f
    local box = CreateFrame("Frame", nil, parent)
    box:SetSize(150, 22)
    box:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -8, -34)
    box:SetFrameLevel(parent:GetFrameLevel() + 50)
    local bg = box:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(); bg:SetColorTexture(0, 0, 0, 0.55)
    box.text = box:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    box.text:SetPoint("CENTER")
    box:Hide()
    return box
end

-- Announce when the zone you are in becomes fully explored (only on the change, not at login).
local lastDone = {}
local function CheckZoneCompleted()
    if not C_Map.GetBestMapForUnit then return end
    local mapID = C_Map.GetBestMapForUnit("player")
    local done, total = ExploreProgress(mapID)
    if not total or total == 0 then return end
    local before = lastDone[mapID]
    lastDone[mapID] = done
    if before and before < total and done >= total and AzerothHDMapDB.fog and AzerothHDMapDB.fogStyle == "hidden" then
        baseDirty = true                     -- swap Blizzard's base tiles for ours, now or on next open
        RefreshMap(true)
    end
    if AzerothHDMapDB.announceExplored and before and before < total and done >= total then
        local info = C_Map.GetMapInfo(mapID)
        local msg = ("%s fully explored!"):format(info and info.name or "Zone")
        if UIErrorsFrame then UIErrorsFrame:AddMessage(msg, 1, 0.82, 0) end
        print_(msg)
        if PlaySound and SOUNDKIT then
            pcall(PlaySound, SOUNDKIT.UI_QUEST_ROLLING_FORWARD_01 or SOUNDKIT.READY_CHECK or 8960)
        end
    end
end

local function RefreshSoon()
    if ns.LogMap and WorldMapFrame and WorldMapFrame:IsShown() then pcall(ns.LogMap, WorldMapFrame:GetMapID()) end
    RefreshMap(false)
    UpdateProgress()
    if C_Timer then C_Timer.After(0, function() RefreshMap(false); UpdateProgress() end) end
end

-- OpenMap builds its map once, so a new style shows there only after a reload: ask.
-- (One popup for both the map's Style button and the settings page.)
if StaticPopupDialogs then
    StaticPopupDialogs["AZEROTHHDMAP_RELOAD"] = {
        text = "|cff33ccffAzeroth HD Map|r\n\nOpenMap draws its map once, when the game loads.\n"
            .. "Reload the interface to see the new style there.",
        button1 = "Reload now",
        button2 = "Later",
        OnAccept = function() ReloadUI() end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
end
function ns.AskReload()
    if StaticPopup_Show and StaticPopupDialogs and StaticPopupDialogs.AZEROTHHDMAP_RELOAD then
        StaticPopup_Show("AZEROTHHDMAP_RELOAD")
    else
        print_("OpenMap draws its map once: type /reload to see the new style there.")
    end
end

local function SetStyle(style)
    local db = AzerothHDMapDB
    db.style = style
    if style ~= "original" then db.lastStyle = style end
    if ns.LogStyle then ns.LogStyle(style) end
    if styleButton then styleButton:Update() end
    RefreshMap(true)
    if ns.openMap then
        -- only when it differs from what OpenMap was built with (back to that one: nothing to do)
        if style ~= ns.loadedStyle then ns.AskReload()
        elseif StaticPopup_Hide then StaticPopup_Hide("AZEROTHHDMAP_RELOAD") end
    end
    if ns.OnSettingsChanged then ns.OnSettingsChanged() end
end

local function SetLanguage(lang)
    AzerothHDMapDB.language = lang
    RefreshMap(true)
    if ns.openMap and ns.AskReload then ns.AskReload() end
    if ns.OnSettingsChanged then ns.OnSettingsChanged() end
end

local function CycleStyle(step)
    local list, cur = StyleList(), 1
    for i, s in ipairs(list) do if s == AzerothHDMapDB.style then cur = i end end
    SetStyle(list[(cur - 1 + step) % #list + 1])
end

local function CreateStyleButton(f)
    local parent = f.ScrollContainer or f
    local b = CreateFrame("Button", "AzerothHDMapStyleButton", parent, "UIPanelButtonTemplate")
    b:SetSize(130, 22)
    b:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -8, -8)
    b:SetFrameLevel(parent:GetFrameLevel() + 50)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    function b:Update()
        self:SetText("Style: " .. PrettyName(AzerothHDMapDB.style))
    end
    b:SetScript("OnClick", function(_, button) CycleStyle(button == "RightButton" and -1 or 1) end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
        GameTooltip:AddLine("Azeroth HD Map styles")
        local mapID = f.GetMapID and f:GetMapID()
        for _, s in ipairs(StyleList()) do
            local have = s == "original" or (mapID and (PackCount(s, mapID, 1)
                or (LanguageVariant(s) and PackCount(LanguageVariant(s), mapID, 1))))
            local mark = (s == AzerothHDMapDB.style) and "|cff33ff33> |r" or "   "
            GameTooltip:AddLine(mark .. PrettyName(s) .. (have and "" or " |cff888888(not for this zone)|r"),
                                1, 1, 1)
        end
        if #LanguageList() > 0 then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Map language: " .. LanguageName(AzerothHDMapDB.language), 0.9, 0.9, 0.6)
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Left-click: next   Right-click: previous", 0.6, 0.8, 1)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", GameTooltip_Hide)
    b:Update()
    return b
end

---------------------------------------------------------------------------
-- OpenMap compatibility
--
-- OpenMap stitches every zone into one world map. It reads each zone's base
-- tiles through C_Map.GetMapArtLayerTextures (so it gets our pack art from
-- InstallTileHook), but draws the exploration overlays itself, straight from
-- the game's overlay files, on top: old art over ours. With OpenMap we blank
-- those overlay textures (only for zones that have a pack; masks are left
-- alone, so OpenMap's own unexplored shading keeps working) and leave zoom and
-- the window to OpenMap. OpenMap builds its map once, so a new style needs /reload.
---------------------------------------------------------------------------
local function AddOnLoaded(name)
    local f = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
    return f and f(name) and true or false
end

local artToMap
local function MapOfArt(artID)
    if not artToMap then
        artToMap = {}
        for _, root in ipairs({ 946, 947 }) do
            for _, info in ipairs(C_Map.GetMapChildrenInfo(root, nil, true) or {}) do
                local a = C_Map.GetMapArtID(info.mapID)
                if a and not artToMap[a] then artToMap[a] = info.mapID end
            end
        end
    end
    return artToMap[artID]
end

-- Zoomed in close, OpenMap mixes the minimap's terrain over the map art. The game's art is
-- plain colour there and blends in; a redrawn style (Fantasy) has dark outlines and big
-- lettering that show through. So with OpenMap, redrawn styles fade as you zoom in, down to
-- db.openMapFade. Done with the vertex colour's alpha (OpenMap uses the texture alpha itself
-- for its load fade-in), put back whenever OpenMap sets the colour again.
local omTex = setmetatable({}, { __mode = "k" })   -- our pack textures inside OpenMap
local omAlpha, omRel = 1, nil                      -- current fade; zoom relative to the zone
local zoneWidth = {}                               -- uiMapID -> its width on OpenMap's world (u)
local FADE_FROM, FADE_TO = 1.5, 4                  -- zone widths across the screen: start / full fade

local function FadedStyle()
    local st = AzerothHDMapDB and AzerothHDMapDB.style
    return st and st ~= "original" and st ~= "hd"
end

local function OpenMapRel(u, v, zoom)
    local api = OpenMapAPI
    if not (api and u and zoom) then return end
    local mapID = api.MapAt and api.MapAt(u, v)
    if not mapID then return end
    local w = zoneWidth[mapID]
    if w == nil then
        local u0 = api.WorldFromMap(mapID, 0, 0.5)
        local u1 = api.WorldFromMap(mapID, 1, 0.5)
        w = (u0 and u1) and math.abs(u1 - u0) or false
        zoneWidth[mapID] = w
    end
    if not w or w <= 0 then return end
    return zoom * w                                  -- 1: the zone just fills the view's width
end

local function SetOMAlpha(tex, r, g, b)
    tex.AHDSetting = true
    tex:SetVertexColor(r or 1, g or 1, b or 1, omAlpha)
    tex.AHDSetting = nil
end

local function UpdateOpenMapFade(u, v, zoom)
    local target = 1
    omRel = OpenMapRel(u, v, zoom) or omRel
    local minA = AzerothHDMapDB.openMapFade or 1
    if FadedStyle() and omRel and minA < 1 then
        local t = (math.log(omRel) - math.log(FADE_FROM)) / (math.log(FADE_TO) - math.log(FADE_FROM))
        t = math.max(0, math.min(1, t))
        target = 1 - (1 - minA) * t
    end
    if math.abs(target - omAlpha) < 0.01 then return end
    omAlpha = target
    for tex in pairs(omTex) do
        local r, g, b = tex:GetVertexColor()
        SetOMAlpha(tex, r, g, b)
    end
end
ns.UpdateOpenMapFade = function()
    local api = OpenMapAPI
    if api and api.GetView then UpdateOpenMapFade(api.GetView()) end
end

local function InstallOpenMapCompat()
    if ns.openMap or not AddOnLoaded("OpenMap") then return end
    ns.openMap = true
    ns.loadedStyle = AzerothHDMapDB.style      -- the style OpenMap's map gets built with
    local probe = UIParent:CreateTexture()
    local methods = getmetatable(probe).__index
    probe:Hide()
    if OpenMapAPI and OpenMapAPI.RegisterCallback then
        OpenMapAPI.RegisterCallback(ns, "OpenMap_ViewChanged", function(_, u, v, zoom) UpdateOpenMapFade(u, v, zoom) end)
    end
    -- OpenMap resets the colour of its zone textures (its colour grading): keep our alpha on ours
    hooksecurefunc(methods, "SetVertexColor", function(tex, r, g, b)
        if omTex[tex] and not tex.AHDSetting and omAlpha < 1 then SetOMAlpha(tex, r, g, b) end
    end)
    -- This hook sees every texture in the UI. Some Blizzard frames (damage meter, ...) pass
    -- "secret" values that addons may not read or use as table keys: skip those first.
    local isSecret = issecretvalue or function() return false end
    hooksecurefunc(methods, "SetTexture", function(tex, file)
        if isSecret(file) then return end
        if omTex[tex] then omTex[tex] = nil end          -- (re-added below if it's still ours)
        if type(file) == "string" then
            -- one of our tiles, put on the map by OpenMap (Blizzard's own map has its own textures)
            if file:find("AzerothHDMap", 1, true) and not tex.AHDOwn and FadedStyle()
                and tex:GetObjectType() == "Texture"
                and not (tex:GetParent() and tex:GetParent().RefreshDetailTiles) then   -- not Blizzard's map
                omTex[tex] = true
                if omAlpha < 1 then SetOMAlpha(tex, tex:GetVertexColor()) end
            end
            return
        end
        if type(file) ~= "number" or not AHD_OVERLAY_FILE then return end
        if not AHD_OVERLAY_FILE[file] or tex.AHDOwn then return end
        if tex:GetObjectType() ~= "Texture" then return end
        local p = tex:GetParent()
        if p and p.pinTemplate then return end      -- Blizzard's own map: PaintOverlays handles it
        local mapID = MapOfArt(AHD_OVERLAY_FILE[file])
        -- hidden fog: OpenMap got Blizzard's base tiles, so its overlays must stay (explored areas)
        if mapID and ResolvePack(mapID, 1) and not FogHidesBase(mapID) then tex:SetColorTexture(0, 0, 0, 0) end
    end)
end

-- Run once every addon has loaded (PLAYER_LOGIN): only then do we know if OpenMap is there.
local function SetupInput()
    if ns.inputDone then return end
    ns.inputDone = true
    InstallOpenMapCompat()
    local f = WorldMapFrame
    if ns.openMap or not f then return end       -- OpenMap has its own zoom and window
    local ok, err = pcall(InstallZoom)
    if not ok then print_("zoom not available on this client: " .. tostring(err)) end
    f:EnableMouseWheel(true)
    f:HookScript("OnMouseWheel", function(self, delta)
        if not IsControlKeyDown() then return end
        local s = math.min(2.0, math.max(0.5, AzerothHDMapDB.scale + delta * 0.05))
        AzerothHDMapDB.scale = s
        self:SetScale(s)
    end)
    ApplyWindow()
end

local function HookMap()
    local f = WorldMapFrame
    if not f or f.AHDHooked then return end
    f.AHDHooked = true

    styleButton = CreateStyleButton(f)
    styleButton:SetShown(AzerothHDMapDB.showStyleButton)
    progress = CreateProgressLabel(f)
    -- Hook the mixins too, so pins/layers created later are covered from their first draw.
    if MapExplorationPinMixin then HookOnce(MapExplorationPinMixin, "RefreshOverlays", PaintOverlays) end
    if MapHighlightPinMixin then HookOnce(MapHighlightPinMixin, "Refresh", PaintHighlight) end
    if MapExplorationPinMixin then HookOnce(MapExplorationPinMixin, "RefreshMouseOverOverlays", HideMouseOverOverlays) end
    if MapCanvasDetailLayerMixin then HookOnce(MapCanvasDetailLayerMixin, "RefreshDetailTiles", ApplyBaseLook) end
    f:HookScript("OnShow", function()
        ApplyWindow(); RefreshSoon(); styleButton:Update()
        if ns.MaybeShowChangelog then ns.MaybeShowChangelog() end
    end)
    if type(f.OnMapChanged) == "function" then
        hooksecurefunc(f, "OnMapChanged", RefreshSoon)
    end
    ApplyWindow(); ApplyCrisp(); UpdateProgress()
end

---------------------------------------------------------------------------
-- API for Options.lua
---------------------------------------------------------------------------
ns.StyleList, ns.PrettyName, ns.PackCount = StyleList, PrettyName, PackCount
ns.CycleStyle = CycleStyle
ns.FOG_STYLES = { "hidden", "grey", "tint" }
local FOG_NAMES = { hidden = "Hidden (like Blizzard's map)", grey = "Grey fog", tint = "Coloured fog" }
function ns.FogStyleName(s) return FOG_NAMES[s] or tostring(s) end
ns.SetStyle = SetStyle
ns.SetLanguage, ns.LanguageList, ns.LanguageName = SetLanguage, LanguageList, LanguageName
ns.print = print_
function ns.Apply(what)            -- re-apply after a setting changed
    if what == "window" then ApplyWindow()
    elseif what == "zoom" then
        if ns.openMap then return end
        local sc = WorldMapFrame and WorldMapFrame.ScrollContainer
        if sc and sc.mapID and sc.CreateZoomLevels then
            pcall(sc.CreateZoomLevels, sc)
            if sc.ResetZoom then pcall(sc.ResetZoom, sc) end
        end
    elseif what == "button" then
        if styleButton then styleButton:SetShown(AzerothHDMapDB.showStyleButton) end
        UpdateProgress()
    elseif what == "progress" then UpdateProgress()
    elseif what == "minimap" then if ns.UpdateMinimapButton then ns.UpdateMinimapButton() end
    elseif what == "openmap" then if ns.UpdateOpenMapFade then ns.UpdateOpenMapFade() end
    else RefreshMap(true); UpdateProgress() end   -- fog, crisp, style
end

---------------------------------------------------------------------------
-- 3. Boot + slash commands
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:RegisterEvent("ZONE_CHANGED_NEW_AREA")
pcall(ev.RegisterEvent, ev, "MAP_EXPLORATION_UPDATED")   -- not on every client
ev:RegisterEvent("UI_INFO_MESSAGE")                        -- "Discovered: ..." fallback
ev:SetScript("OnEvent", function(_, event, name)
    if event == "PLAYER_LOGIN" then
        if AzerothHDMapDB then MigrateLanguageStyle() end
        if AzerothHDMapDB and WorldMapFrame then HookMap(); SetupInput() end
        return
    end
    if event ~= "ADDON_LOADED" then
        if AzerothHDMapDB then
            -- exploration data updates a moment after the discovery message
            if C_Timer then C_Timer.After(0.5, CheckZoneCompleted) else CheckZoneCompleted() end
            if WorldMapFrame and WorldMapFrame:IsShown() then RefreshSoon() end
        end
        return
    end
    if name == ADDON then
        ns.newInstall = AzerothHDMapDB == nil          -- nothing saved yet: first time ever
        AzerothHDMapDB = AzerothHDMapDB or {}
        for k, v in pairs(defaults) do
            if AzerothHDMapDB[k] == nil then AzerothHDMapDB[k] = v end
        end
        AzerothHDMapDB.useHD = nil         -- replaced by `style` in 0.2
        AzerothHDMapDB.hideOverlays = nil  -- replaced by `fog` in 0.3
        if not AzerothHDMapDB.fogV2 then   -- 0.7: one fog switch (off for everyone) + fogStyle
            local old = AzerothHDMapDB
            if old.fogHide == false then old.fogStyle = (old.fogDesaturate == false) and "tint" or "grey" end
            old.fog, old.fogV2 = false, true
            old.fogHide, old.fogDesaturate = nil, nil
        end
        InstallReveal()
        InstallTileHook()
    end
    if name == "Blizzard_WorldMap" or (name == ADDON and WorldMapFrame) then
        HookMap()
        if IsLoggedIn and IsLoggedIn() then SetupInput() end   -- map loaded on demand after login
    end
end)

SLASH_AZEROTHHDMAP1, SLASH_AZEROTHHDMAP2 = "/ahd", "/hdmap"
SlashCmdList.AZEROTHHDMAP = function(msg)
    local cmd, arg = msg:match("^(%S*)%s*(.-)$")
    local db = AzerothHDMapDB
    cmd = cmd:lower()
    if cmd == "" or cmd == "config" or cmd == "options" then
        if ns.OpenOptions then ns.OpenOptions() end
    elseif cmd == "hd" then   -- quick compare: toggle between Blizzard art and your style
        SetStyle(db.style == "original" and (db.lastStyle or "hd") or "original")
        print_("style: " .. PrettyName(db.style))
    elseif cmd == "style" then
        local want = arg:lower()
        local list = StyleList()
        for _, s in ipairs(list) do
            if s == want then SetStyle(s); print_("style: " .. PrettyName(s)); return end
        end
        local names = {}
        for _, s in ipairs(list) do names[#names + 1] = (s == db.style and "*" or "") .. s end
        print_("styles: " .. table.concat(names, ", ") .. "   (/ahd style <name>)")
    elseif cmd == "lang" or cmd == "language" then
        local want = arg ~= "" and arg or nil
        local valid = { auto = "auto", enus = "enUS" }
        for _, l in ipairs(LanguageList()) do valid[l:lower()] = l end
        if want and valid[want:lower()] then
            SetLanguage(valid[want:lower()])
            print_("map language: " .. LanguageName(db.language))
        else
            local names = { "auto", "enUS" }
            for _, l in ipairs(LanguageList()) do names[#names + 1] = l end
            print_("map language: " .. LanguageName(db.language) .. "   (/ahd lang " .. table.concat(names, "|") .. ")")
        end
    elseif cmd == "scale" then
        local s = tonumber(arg)
        if s then db.scale = math.min(2, math.max(0.5, s)); ApplyWindow() end
        print_("scale = " .. db.scale)
    elseif cmd == "size" then
        local w, h = arg:match("(%d+)%s+(%d+)")
        if w then db.width, db.height = tonumber(w), tonumber(h); ApplyWindow()
        else db.width, db.height = nil, nil; print_("size reset; /reload to restore default") end
    elseif cmd == "zoom" then
        local z = tonumber(arg)
        if z then db.maxZoom = math.min(8, math.max(1, z)) end
        print_("max zoom = " .. db.maxZoom .. "x (change zone or reopen map to apply)")
    elseif cmd == "fog" then
        local want = arg:lower()
        if want == "hidden" or want == "grey" or want == "tint" then db.fog, db.fogStyle = true, want
        elseif want == "on" then db.fog = true
        elseif want == "off" then db.fog = false
        else db.fog = not db.fog end
        RefreshMap(true); UpdateProgress()
        if ns.OnSettingsChanged then ns.OnSettingsChanged() end
        print_("fog of war " .. (not db.fog and "OFF (whole map revealed)"
            or ("ON, style: " .. (ns.FogStyleName(db.fogStyle))))
            .. "   (/ahd fog on | off | hidden | grey | tint)")
    elseif cmd == "crisp" then
        db.crisp = not db.crisp; ApplyCrisp(); print_("crisp " .. tostring(db.crisp))
    elseif cmd == "status" then
        print_(("style=%s scale=%.2f crisp=%s maxZoom=%d, packs: %s"):format(
            db.style, db.scale, tostring(db.crisp), db.maxZoom, table.concat(StyleList(), ", ")))
        if ns.openMap then print_("OpenMap detected: zoom and window size are OpenMap's; overlays of styled zones are hidden there.") end
    elseif cmd == "minimap" then
        if ns.ToggleMinimapButton then ns.ToggleMinimapButton() end
    elseif cmd == "changelog" or cmd == "news" then
        if ns.ShowChangelog then ns.ShowChangelog() end
    elseif cmd == "report" then
        if ns.OpenReport then ns.OpenReport() end
    elseif cmd == "info" then
        -- Shows what the slicing script needs: map ID + tile grid of each layer.
        local mapID = tonumber(arg)
            or (WorldMapFrame and WorldMapFrame:IsShown() and WorldMapFrame:GetMapID())
            or C_Map.GetBestMapForUnit("player")
        if not mapID then print_("no map"); return end
        local info = C_Map.GetMapInfo(mapID)
        print_(("map %d = %s (pack name: %s)"):format(mapID, info and info.name or "?", MapSlug(mapID) or "?"))
        for i, l in ipairs(C_Map.GetMapArtLayers(mapID) or {}) do
            local cols = math.ceil(l.layerWidth / l.tileWidth)
            local rows = math.ceil(l.layerHeight / l.tileHeight)
            local tex = origGetTextures and origGetTextures(mapID, i) or {}
            local have = {}
            for _, s in ipairs(StyleList()) do
                local n = PackCount(s, mapID, i)
                if n then have[#have + 1] = s .. "=" .. n end
            end
            print_(("  layer %d: %dx%d, tile %dx%d -> %d cols x %d rows = %d tiles (game has %d; packs: %s)")
                :format(i, l.layerWidth, l.layerHeight, l.tileWidth, l.tileHeight,
                        cols, rows, cols * rows, #tex, #have > 0 and table.concat(have, ", ") or "none"))
        end
    else
        print_("/ahd (options) | style [name] | lang [locale] | hd | scale <0.5-2> | size <w> <h> | zoom <1-8> | fog [on|off|hidden|grey|tint] | minimap | crisp | status | info [mapID] | report | changelog   (Ctrl+mouse wheel on map = zoom window)")
    end
end
