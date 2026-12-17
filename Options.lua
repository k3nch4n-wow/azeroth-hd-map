-- Settings page: Esc > Options > AddOns > Azeroth HD Map   (or /ahd)
-- Widgets are built by hand (no Blizzard templates except the plain button and
-- checkbox) so the page works on every client version.
local ADDON, ns = ...

local panel = CreateFrame("Frame")
panel.name = "Azeroth HD Map"
panel:Hide()

local widgets = {}          -- every control has :Refresh() to re-read the saved value
local content               -- the scrolling page every widget sits on (MakeScroll)
local resetButton           -- last widget: its bottom is the page's height
local function DB() return AzerothHDMapDB end

---------------------------------------------------------------------------
-- small widget helpers
---------------------------------------------------------------------------
local function Header(text, anchor, y)
    local fs = content:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    fs:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, y or -18)
    fs:SetText(text)
    return fs
end

local function Note(text, anchor, y)
    local fs = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    fs:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, y or -4)
    fs:SetWidth(560); fs:SetJustifyH("LEFT")
    fs:SetText(text)
    return fs
end

local function Check(label, tip, key, anchor, apply, y)
    local cb = CreateFrame("CheckButton", nil, content, "UICheckButtonTemplate")
    cb:SetSize(26, 26)
    cb:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", -2, y or -6)
    local fs = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    fs:SetPoint("LEFT", cb, "RIGHT", 4, 1)
    fs:SetText(label)
    cb:SetHitRectInsets(0, -fs:GetStringWidth() - 8, 0, 0)
    cb:SetScript("OnClick", function(self)
        DB()[key] = self:GetChecked() and true or false
        ns.Apply(apply)
        for _, w in ipairs(widgets) do w:Refresh() end
    end)
    cb:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(label, 1, 1, 1)
        GameTooltip:AddLine(tip, nil, nil, nil, true)
        GameTooltip:Show()
    end)
    cb:SetScript("OnLeave", GameTooltip_Hide)
    function cb:Refresh() self:SetChecked(DB()[key]) end
    widgets[#widgets + 1] = cb
    return cb
end

local function Slider(label, key, minV, maxV, step, fmt, anchor, apply, y, enabledIf)
    local box = CreateFrame("Frame", nil, content)
    box:SetSize(300, 44)
    box:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 2, y or -10)
    local value = box:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    value:SetPoint("TOPRIGHT")
    value:SetWidth(48); value:SetJustifyH("RIGHT")
    local title = box:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    title:SetPoint("TOPLEFT")
    title:SetPoint("TOPRIGHT", value, "TOPLEFT", -8, 0)   -- never runs into the number
    title:SetJustifyH("LEFT")
    if title.SetWordWrap then title:SetWordWrap(false) end
    title:SetText(label)

    local s = CreateFrame("Slider", nil, box)
    s:SetOrientation("HORIZONTAL")
    s:SetSize(300, 16)
    s:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
    s:SetMinMaxValues(minV, maxV)
    s:SetValueStep(step)
    if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end
    local track = s:CreateTexture(nil, "BACKGROUND")
    track:SetColorTexture(0.15, 0.15, 0.15, 0.9)
    track:SetPoint("LEFT"); track:SetPoint("RIGHT"); track:SetHeight(6)
    s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
    local lo = box:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    lo:SetPoint("TOPLEFT", s, "BOTTOMLEFT", 0, -1); lo:SetText(fmt:format(minV))
    local hi = box:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    hi:SetPoint("TOPRIGHT", s, "BOTTOMRIGHT", 0, -1); hi:SetText(fmt:format(maxV))

    local updating = false
    s:SetScript("OnValueChanged", function(_, v)
        v = math.floor(v / step + 0.5) * step
        value:SetText(fmt:format(v))
        if updating then return end
        DB()[key] = v
        ns.Apply(apply)
    end)
    s:EnableMouseWheel(true)
    s:SetScript("OnMouseWheel", function(self, d) self:SetValue(self:GetValue() + d * step) end)
    function box:Refresh()
        updating = true
        s:SetValue(DB()[key]); value:SetText(fmt:format(DB()[key]))
        updating = false
        local on = not enabledIf or enabledIf()
        s:EnableMouse(on); s:SetAlpha(on and 1 or 0.4); title:SetAlpha(on and 1 or 0.4)
    end
    widgets[#widgets + 1] = box
    return box
end

-- A row of buttons, one per value; the chosen one is marked. Greyed out unless enabledIf().
-- `apply` is an ns.Apply() target, or a function(value) that saves and applies the value itself.
-- Buttons wrap to a new row every 3, so they stay on the page.
local function Choice(key, values, nameOf, tip, anchor, apply, y, enabledIf)
    local PER_ROW = 3
    local box = CreateFrame("Frame", nil, content)
    box:SetSize(560, math.ceil(#values / PER_ROW) * 30 - 6)
    box:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 2, y or -8)
    local buttons = {}
    for i, v in ipairs(values) do
        local b = CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
        b:SetSize(180, 24)
        b:SetPoint("TOPLEFT", ((i - 1) % PER_ROW) * 186, -math.floor((i - 1) / PER_ROW) * 30)
        b.value = v
        b:SetScript("OnClick", function()
            if type(apply) == "function" then
                apply(v)
            else
                DB()[key] = v
                ns.Apply(apply)
            end
            for _, w in ipairs(widgets) do w:Refresh() end
        end)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(nameOf(v), 1, 1, 1)
            GameTooltip:AddLine(tip[v], nil, nil, nil, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", GameTooltip_Hide)
        buttons[#buttons + 1] = b
    end
    function box:Refresh()
        local on = not enabledIf or enabledIf()
        for _, b in ipairs(buttons) do
            local cur = DB()[key] == b.value
            b:SetText(cur and ("> " .. nameOf(b.value) .. " <") or nameOf(b.value))
            b:SetEnabled(on and not cur)
            b:SetAlpha(on and 1 or 0.5)
        end
    end
    widgets[#widgets + 1] = box
    return box
end

---------------------------------------------------------------------------
-- page layout (built the first time it is shown, when saved vars exist)
---------------------------------------------------------------------------
local built = false
local styleButtons = {}

local function RefreshStyleButtons()
    for _, b in ipairs(styleButtons) do
        local on = DB().style == b.style
        b:SetText(on and ("> " .. ns.PrettyName(b.style) .. " <") or ns.PrettyName(b.style))
        b:SetEnabled(not on)
    end
end

-- The options window is shorter than the page on small screens / big UI scale: scroll it.
local function MakeScroll()
    local ok, sf = pcall(CreateFrame, "ScrollFrame", nil, panel, "UIPanelScrollFrameTemplate")
    if not ok or not sf then sf = CreateFrame("ScrollFrame", nil, panel) end
    sf:SetPoint("TOPLEFT", 0, -4)
    sf:SetPoint("BOTTOMRIGHT", -28, 4)            -- room for the template's scroll bar
    content = CreateFrame("Frame", nil, sf)
    content:SetSize(600, 800)
    sf:SetScrollChild(content)
    sf:EnableMouseWheel(true)
    sf:SetScript("OnMouseWheel", function(self, d)
        local range = self:GetVerticalScrollRange() or 0
        self:SetVerticalScroll(math.max(0, math.min(range, self:GetVerticalScroll() - d * 40)))
    end)
    sf:SetScript("OnSizeChanged", function(self, w) if w and w > 0 then content:SetWidth(w) end end)
    panel.scroll = sf
end

-- content height = from its top to below the last widget (only measurable once laid out)
local function FitContent()
    if not (content and resetButton) then return end
    local top, bottom = content:GetTop(), resetButton:GetBottom()
    if top and bottom then content:SetHeight(top - bottom + 24) end
    local sf = panel.scroll
    local w = sf and sf:GetWidth()
    if w and w > 0 then content:SetWidth(w) end
    if sf and sf.UpdateScrollChildRect then sf:UpdateScrollChildRect() end
end

local function Build()
    built = true
    MakeScroll()
    local logo = content:CreateTexture(nil, "ARTWORK")
    logo:SetTexture("Interface\\AddOns\\AzerothHDMap\\Media\\logo")
    logo:SetSize(72, 72)
    logo:SetPoint("TOPLEFT", 12, -10)
    local title = content:CreateFontString(nil, "ARTWORK", "GameFontNormalHuge")
    title:SetPoint("TOPLEFT", logo, "TOPRIGHT", 10, -12)
    title:SetText("Azeroth HD Map")
    local getMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    local version = ns.VERSION or (getMeta and getMeta(ADDON, "Version"))
    local ver = content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    ver:SetPoint("BOTTOMLEFT", title, "BOTTOMRIGHT", 8, 2)
    ver:SetText(version and ("v" .. version) or "")
    local tagline = Note("HD and redrawn world maps, fog of war and exploration tracking.  Type /ahd to open this page.", title, -6)
    tagline:SetWidth(480)
    local sub = content:CreateFontString(nil, "ARTWORK")   -- sections start below the logo
    sub:SetPoint("TOPLEFT", logo, "BOTTOMLEFT", 4, 0)

    -- Style ------------------------------------------------------------------
    local h1 = Header("Map style", sub, -20)
    local prev
    for i, style in ipairs(ns.StyleList()) do
        local b = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
        b:SetSize(130, 24)
        if i == 1 then b:SetPoint("TOPLEFT", h1, "BOTTOMLEFT", 0, -8)
        else b:SetPoint("LEFT", prev, "RIGHT", 6, 0) end
        b.style = style
        b:SetScript("OnClick", function() ns.SetStyle(style); RefreshStyleButtons() end)
        styleButtons[#styleButtons + 1] = b
        prev = b
    end
    local styleNote = Note("Original = Blizzard's map.  HD = the same map, AI-upscaled 4x.  "
        .. "Other styles fall back to HD in zones they don't cover.", styleButtons[1], -8)
    -- Map language: only when a language pack is installed (place names are part of the art)
    local langAnchor = styleNote
    if #ns.LanguageList() > 0 then
        local langs = { "auto", "enUS" }
        local tips = {
            auto = "Your game's language when a pack for it is installed, English otherwise.",
            enUS = "The packs' own art, with English place names.",
        }
        for _, l in ipairs(ns.LanguageList()) do
            langs[#langs + 1] = l
            tips[l] = "Maps with place names in " .. ns.LanguageName(l) .. " where the language pack has them."
        end
        local hl = Header("Map language", styleNote, -16)
        -- through ns.SetLanguage, like /ahd lang: it also asks for a reload with OpenMap
        langAnchor = Choice("language", langs, ns.LanguageName, tips, hl, ns.SetLanguage, -8)
    end
    local cbButton = Check("Show the Style button on the map",
        "Left-click the button on the map for the next style, right-click for the previous one.",
        "showStyleButton", langAnchor, "button", -8)
    local cbMini = Check("Show the minimap button",
        "Left-click: this page.  Right-click: next style.  Drag it around the minimap.  "
        .. "Also /ahd minimap.",
        "showMinimap", cbButton, "minimap", -2)

    -- Fog ----------------------------------------------------------------------
    local h2 = Header("Fog of war", cbMini, -18)
    local cbFog = Check("Fog of war",
        "On: only the areas you have discovered are shown, on every map and every style. "
        .. "Fog lifts once a zone is fully explored, and cities never have fog.\n"
        .. "Off: the whole map is revealed, Original style included.",
        "fog", h2, "map", -6)
    local fogStyle = Choice("fogStyle", ns.FOG_STYLES, ns.FogStyleName, {
        hidden = "Unexplored areas look like Blizzard's own map: no terrain detail until you discover them. "
            .. "Style packs with unexplored art show it in HD.",
        grey = "Unexplored areas show the map under a grey fog. HD and Fantasy styles only.",
        tint = "Unexplored areas show the map faded and darkened, keeping some colour. HD and Fantasy styles only.",
    }, cbFog, "map", -6, function() return DB().fog end)
    local slFog = Slider("Fog brightness (grey and coloured fog)", "fogBrightness", 0.25, 0.9, 0.05, "%.2f",
        fogStyle, "map", -12, function() return DB().fog and DB().fogStyle ~= "hidden" end)

    -- Exploration ----------------------------------------------------------------
    local h3 = Header("Exploration", slFog, -16)
    local cbProg = Check("Show \"Explored x/y\" on the map",
        "How many areas of the zone you have discovered. Hidden on maps with nothing to explore.",
        "showProgress", h3, "progress", -6)
    local cbAnn = Check("Announce when a zone is fully explored",
        "Message and sound the moment you discover the last area of the zone you're in.",
        "announceExplored", cbProg, nil, -2)

    -- Zoom & window ----------------------------------------------------------------
    local h4 = Header("Zoom & window", cbAnn, -16)
    local slZoom = Slider("Max zoom", "maxZoom", 1, 8, 1, "%dx", h4, "zoom", -10)
    local zoomNote = Note("Mouse wheel on the map zooms in.  HD and Fantasy tiles are 4x detail, "
        .. "so zooming past 4x shows no extra detail.", slZoom, -2)
    local slScale = Slider("Map window scale", "scale", 0.5, 2, 0.05, "%.2f", zoomNote, "window", -12)
    local scaleNote = Note("Tip: Ctrl + mouse wheel on the map changes this too.", slScale, -2)
    local cbCrisp = Check("Crisp tiles (snap to screen pixels)",
        "Keeps tile edges sharp. Turn off only if you see shimmering lines between tiles.",
        "crisp", scaleNote, "map", -6)

    -- OpenMap ------------------------------------------------------------------------
    local h5 = Header("OpenMap", cbCrisp, -18)
    local slOM = Slider("Fantasy opacity, zoomed in", "openMapFade", 0.2, 1, 0.05, "%.2f", h5, "openmap", -10)
    local omNote = Note("With OpenMap, redrawn styles fade as you zoom in so its minimap detail reads "
        .. "cleanly. 1.00 = no fade.  HD never fades.", slOM, -2)
    local omTip = Note("|cffff4040Important:|r |cffffd100set OpenMap's |cffffffffColour matching|r|cffffd100 to "
        .. "|cffffffff95%|r|cffffd100 (anything under 100%). At 100% OpenMap draws its own copy of Blizzard's zone art "
        .. "at middle zoom levels, so this style shows only in patches until you zoom in close.|r", omNote, -8)
    -- Help --------------------------------------------------------------------------
    local h6 = Header("Help", omTip, -18)
    local cbLog = Check("Keep a diagnostic log",
        "Remembers which maps you opened, whether style art was found for them, and errors from this addon "
        .. "(last 5 sessions). Nothing about your character, and it never leaves your computer: it is only "
        .. "added to the text when you use Report a problem.",
        "keepLog", h6, nil, -6)
    local cbNews = Check("Show what's new after an update",
        "Opens a short list of changes the first time you open the map after the addon updates.",
        "showChangelog", cbLog, nil, -2)
    local reset = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
    resetButton = reset
    reset:SetSize(150, 24)
    reset:SetPoint("TOPLEFT", cbNews, "BOTTOMLEFT", 2, -14)
    reset:SetText("Reset to defaults")
    reset:SetScript("OnClick", function()
        for k, v in pairs(ns.defaults) do AzerothHDMapDB[k] = v end
        AzerothHDMapDB.width, AzerothHDMapDB.height = nil, nil
        ns.Apply("window"); ns.Apply("zoom"); ns.Apply("button"); ns.Apply("minimap"); ns.SetStyle(AzerothHDMapDB.style)
        for _, w in ipairs(widgets) do w:Refresh() end
        RefreshStyleButtons()
        ns.print("settings reset to defaults")
    end)

    local report = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
    report:SetSize(150, 24)
    report:SetPoint("LEFT", reset, "RIGHT", 8, 0)
    report:SetText("Report a problem")
    report:SetScript("OnClick", function() if ns.OpenReport then ns.OpenReport() end end)

    local news = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
    news:SetSize(150, 24)
    news:SetPoint("LEFT", report, "RIGHT", 8, 0)
    news:SetText("What's new")
    news:SetScript("OnClick", function() if ns.ShowChangelog then ns.ShowChangelog() end end)
end

local function RefreshAll()
    if not built then return end
    for _, w in ipairs(widgets) do w:Refresh() end
    RefreshStyleButtons()
end

panel:SetScript("OnShow", function()
    if not built then Build() end
    RefreshAll()
    FitContent()
    if C_Timer then C_Timer.After(0, FitContent) end   -- sizes are final a frame later
end)
ns.OnSettingsChanged = function() if panel:IsShown() then RefreshAll() end end

---------------------------------------------------------------------------
-- register with the game's options window (new Settings API, or the old one)
---------------------------------------------------------------------------
local category
if Settings and Settings.RegisterCanvasLayoutCategory then
    category = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
    Settings.RegisterAddOnCategory(category)
elseif InterfaceOptions_AddCategory then
    InterfaceOptions_AddCategory(panel)
end

function ns.OpenOptions()
    if category and Settings and Settings.OpenToCategory then
        Settings.OpenToCategory(category:GetID())
    elseif InterfaceOptionsFrame_OpenToCategory then
        InterfaceOptionsFrame_OpenToCategory(panel)   -- called twice: old Blizzard bug
        InterfaceOptionsFrame_OpenToCategory(panel)
    end
end
