-- "What's new" window: opens the first time the world map is opened after the addon updates.
-- Add the newest version at the top of CHANGELOG (keep it in step with the release's CURSEFORGE.md).
local ADDON, ns = ...

local CHANGELOG = {
    { version = "0.7.2", items = {
        "Using OpenMap? Set OpenMap's Colour matching to 95% (anything under 100%). At 100% OpenMap draws "
            .. "its own copy of Blizzard's zone art at middle zoom levels, so the style showed only in patches. "
            .. "The settings page now says so in its OpenMap section.",
    } },
    { version = "0.7.1", items = {
        "Continent and world maps: Kalimdor, Eastern Kingdoms and the Azeroth world map now have HD and "
            .. "Fantasy art too, matching the game's current coastlines. Update the HD and Fantasy style "
            .. "packs to 0.7.1 to see them.",
        "Fog of war is now one simple switch, off by default: the whole map is revealed on every "
            .. "style, Blizzard's Original map included. Turn it on in /ahd (or /ahd fog on) and pick a "
            .. "fog style: Hidden (like Blizzard's map), Grey fog or Coloured fog.",
        "Minimap button: left-click for settings, right-click for the next style, drag to move. "
            .. "Hide it in /ahd or with /ahd minimap.",
        "\"Explored x/y\" moved to the top right of the map, under the Style button, so it no longer "
            .. "covers the map pin buttons.",
        "This window: shows what changed after each update. Turn it off in /ahd, or open it again "
            .. "with /ahd changelog.",
    } },
    { version = "0.6.1", items = {
        "Fixed: on non-English clients most zones showed the original map. Every client language now "
            .. "gets the HD and Fantasy art.",
        "New \"Report a problem\" button on the settings page (also /ahd report).",
        "The settings page always shows the right version number after an update.",
        "Diagnostic log (can be turned off in settings): maps you opened and errors from this addon, "
            .. "kept on your computer unless you send a report.",
    } },
    { version = "0.6.0", items = {
        "OpenMap support: HD and Fantasy art on OpenMap's world map.",
        "With OpenMap, redrawn styles fade as you zoom in close.",
        "The settings page scrolls, so nothing runs off the bottom.",
    } },
}

-- "0.10.2" > "0.9.9": compare numerically, part by part
local function newer(a, b)
    local pa, pb = {}, {}
    for n in tostring(a):gmatch("%d+") do pa[#pa + 1] = tonumber(n) end
    for n in tostring(b):gmatch("%d+") do pb[#pb + 1] = tonumber(n) end
    for i = 1, math.max(#pa, #pb) do
        local x, y = pa[i] or 0, pb[i] or 0
        if x ~= y then return x > y end
    end
    return false
end

-- Versions to show: those newer than `seen` (after an update), else all of them.
local function Entries(seen)
    local list = {}
    if seen then
        for _, e in ipairs(CHANGELOG) do
            if newer(e.version, seen) then list[#list + 1] = e end
        end
    end
    if #list == 0 then list = CHANGELOG end
    return list
end
ns.ChangelogEntries = Entries   -- (for tests)

local win

local function build(entries)
    local ok, f = pcall(CreateFrame, "Frame", "AzerothHDMapChangelog", UIParent, "BasicFrameTemplateWithInset")
    if not ok then
        f = CreateFrame("Frame", "AzerothHDMapChangelog", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
        if f.SetBackdrop then
            f:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
                edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", tile = true, tileSize = 32, edgeSize = 32,
                insets = { left = 8, right = 8, top = 8, bottom = 8 } })
        end
    end
    win = f
    f:SetSize(520, 420)
    f:SetPoint("CENTER", 0, 40)
    f:SetFrameStrata("FULLSCREEN_DIALOG")      -- above the world map
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)

    local title = f:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    title:SetPoint("TOP", 0, -5)
    title:SetText("Azeroth HD Map - What's new")

    local logo = f:CreateTexture(nil, "ARTWORK")
    logo:SetTexture("Interface\\AddOns\\AzerothHDMap\\Media\\logo")
    logo:SetSize(40, 40)
    logo:SetPoint("TOPLEFT", 16, -32)

    local scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", logo, "TOPRIGHT", 10, 0)
    scroll:SetPoint("BOTTOMRIGHT", -34, 72)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(400, 10)
    scroll:SetScrollChild(content)
    f.scroll, f.content, f.lines = scroll, content, {}

    local check = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
    check:SetSize(24, 24)
    check:SetPoint("BOTTOMLEFT", 16, 40)
    local cl = f:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    cl:SetPoint("LEFT", check, "RIGHT", 4, 0)
    cl:SetText("Show this window when the addon updates")
    check:SetScript("OnClick", function(self)
        if AzerothHDMapDB then AzerothHDMapDB.showChangelog = self:GetChecked() and true or false end
        if ns.OnSettingsChanged then ns.OnSettingsChanged() end
    end)
    f.check = check

    local close = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    close:SetSize(110, 24)
    close:SetPoint("BOTTOM", 0, 12)
    close:SetText("Close")
    close:SetScript("OnClick", function() f:Hide() end)

    -- real height once drawn, so the scroll bar matches the text
    f:SetScript("OnShow", function()
        if not (C_Timer and C_Timer.After) then return end
        C_Timer.After(0, function()
            local top, bottom = content:GetTop(), f.last and f.last:GetBottom()
            if top and bottom then content:SetHeight(top - bottom + 10) end
        end)
    end)
    f:Hide()
end

-- (Re)write the text. Each line is anchored under the one before: string heights are 0
-- until the window has been drawn, so measuring them would stack the lines on each other.
local function fill(entries)
    local content, lines, n = win.content, win.lines, 0
    local function line(font, text, indent, gap, r, g, b)
        n = n + 1
        local fs = lines[n]
        if not fs then fs = content:CreateFontString(nil, "ARTWORK"); lines[n] = fs end
        fs:SetFontObject(font)
        fs:SetTextColor(r, g, b)
        fs:SetJustifyH("LEFT")
        fs:SetWidth(390 - indent)
        fs:SetText(text)
        fs:ClearAllPoints()
        if n == 1 then fs:SetPoint("TOPLEFT", indent, 0)
        else fs:SetPoint("TOPLEFT", lines[n - 1], "BOTTOMLEFT", indent - (lines[n - 1].indent or 0), -gap) end
        fs.indent = indent
        fs:Show()
        return fs
    end
    for _, e in ipairs(entries) do
        line("GameFontNormalLarge", "Version " .. e.version, 0, n == 0 and 0 or 16, 1, 0.82, 0)
        for _, item in ipairs(e.items) do
            line("GameFontHighlight", "|cffffd100-|r  " .. item, 8, 8, 0.95, 0.95, 0.95)
        end
    end
    for i = n + 1, #lines do lines[i]:Hide() end
    win.last = lines[n]
    content:SetHeight(600)
    win.scroll:SetVerticalScroll(0)
end

-- `seen`: the version the player last saw (show only what's newer), nil = everything.
function ns.ShowChangelog(seen)
    if not win then
        local ok, err = pcall(build)
        if not ok then
            win = nil
            if ns.print then ns.print("changelog: " .. tostring(err)) end
            return
        end
    end
    fill(Entries(seen))
    win.check:SetChecked(not AzerothHDMapDB or AzerothHDMapDB.showChangelog ~= false)
    win:Show()
    win:Raise()
    if AzerothHDMapDB then AzerothHDMapDB.changelogSeen = ns.VERSION end
end

-- Called when the world map opens. Once per new version; a brand-new player has nothing to
-- compare with, so the window only shows from their next update on.
function ns.MaybeShowChangelog()
    local db = AzerothHDMapDB
    if not db or ns.changelogChecked then return end
    ns.changelogChecked = true
    if db.changelogSeen == ns.VERSION then return end
    local seen = db.changelogSeen
    if ns.newInstall or db.showChangelog == false then
        db.changelogSeen = ns.VERSION
        return
    end
    -- a moment later, so the map has finished opening underneath
    if C_Timer and C_Timer.After then C_Timer.After(0.3, function() ns.ShowChangelog(seen) end)
    else ns.ShowChangelog(seen) end
end
