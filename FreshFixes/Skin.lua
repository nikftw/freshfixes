local _, FF = ...

-- Flat UI kit: layered dark surfaces ("Ink", as in our Speedrun addon),
-- 1px borders, no Blizzard templates. Everything Fresh Fixes draws goes
-- through these helpers so the theme applies everywhere.

local UI = {}
FF.UI = UI

-- Theme --------------------------------------------------------------------
-- bg = page, panel = header / sidebar (darkest), card = raised section,
-- row = inputs and list rows, hover, border / cardBd = 1px lines
FF.C = {
    bg = { 0.078, 0.082, 0.094, 0.95 },
    panel = { 0.039, 0.043, 0.047, 1 },
    card = { 0.106, 0.110, 0.125, 1 },
    cardBd = { 0.149, 0.153, 0.173, 1 },
    row = { 0.125, 0.129, 0.149, 1 },
    hover = { 0.165, 0.169, 0.192, 1 },
    border = { 0.173, 0.176, 0.192, 1 },
    text = { 0.929, 0.929, 0.929, 1 },
    muted = { 0.608, 0.608, 0.608, 1 },
    accent = { 0.498, 0.698, 1.000, 1 },
    good = { 0.38, 0.82, 0.5, 1 },
    bad = { 0.94, 0.4, 0.4, 1 },
    warn = { 0.98, 0.76, 0.3, 1 },
}
local C = FF.C

function FF.Hex(c)
    return ("|cff%02x%02x%02x"):format(c[1] * 255, c[2] * 255, c[3] * 255)
end

-- Fonts --------------------------------------------------------------------
-- EllesmereUI's global font when it's installed (Arial Narrow otherwise).
-- All text gets the game's smooth outline (SLUG) where supported, and no drop
-- shadow, which smudges small text. Edit boxes ("input") can't use SLUG.
local ARIAL = "Fonts\\ARIALN.TTF"
FF.FONT = ARIAL
FF.MEDIA = "Interface\\AddOns\\FreshFixes\\Media\\"
local SIZES = { small = 11, normal = 12, header = 12, title = 15, outline = 12, input = 12 }
-- The settings windows are drawn larger (see UI.Big), in whole font sizes
local BIG_SIZES = { small = 13, normal = 14, header = 14, title = 17, outline = 14, input = 14 }
local SMOOTH = { small = true, normal = true, header = true, title = true }
FF.Fonts = {}
local bigFonts = {}
for name in pairs(SIZES) do
    for set, prefix in pairs({ [FF.Fonts] = "FreshFixesFont_", [bigFonts] = "FreshFixesBigFont_" }) do
        local f = CreateFont(prefix .. name)
        f:SetTextColor(C.text[1], C.text[2], C.text[3])
        set[name] = f
    end
end

local function globalFont()
    local E = EllesmereUI
    local ok, path = pcall(function() return E and E.GetFontPath and E.GetFontPath(nil) end)
    return ok and type(path) == "string" and path ~= "" and path or nil
end

local function sharedMedia()
    return LibStub and LibStub("LibSharedMedia-3.0", true)
end

-- Fonts to pick from, for a menu. false = the default.
function FF.FontChoices()
    local list = { { false, globalFont() and "EllesmereUI font" or "Arial Narrow" }, { "game", "Game font" } }
    local lsm = sharedMedia()
    for _, name in ipairs(lsm and lsm:List("font") or {}) do
        list[#list + 1] = { name, name }
    end
    return list
end

-- The file for a FontChoices pick (false = FF's own font)
function FF.FontPath(choice)
    local lsm = choice and choice ~= "game" and sharedMedia()
    return choice == "game" and STANDARD_TEXT_FONT
        or lsm and lsm:Fetch("font", choice, true)
        or FF.FONT
end

-- Icon border styles (the ones ForeverAuras offers; the drop shadow ships
-- with FF, so it isn't needed), plus any other addon's shared borders
local BORDERS = {
    { "solid", "Solid" },
    { "Drop Shadow", "Drop Shadow", "Interface\\AddOns\\FreshFixes\\Media\\border_shadow" },
    { "Blizzard Tooltip", "Blizzard Tooltip", "Interface\\Tooltips\\UI-Tooltip-Border" },
    { "Blizzard Dialog", "Blizzard Dialog", "Interface\\DialogFrame\\UI-DialogBox-Border" },
    { "Blizzard Dialog Gold", "Blizzard Dialog Gold", "Interface\\DialogFrame\\UI-DialogBox-Gold-Border" },
    { "Blizzard Chat Bubble", "Blizzard Chat Bubble", "Interface\\Tooltips\\ChatBubble-Backdrop" },
    { "Blizzard Party", "Blizzard Party", "Interface\\CHARACTERFRAME\\UI-Party-Border" },
    { "Blizzard Achievement Wood", "Blizzard Achievement Wood", "Interface\\AchievementFrame\\UI-Achievement-WoodBorder" },
}
function FF.BorderChoices()
    local list, seen = {}, {}
    for _, b in ipairs(BORDERS) do
        list[#list + 1] = { b[1], b[2] }
        seen[b[1]:lower()], seen[b[2]:lower()] = true, true
    end
    local lsm = sharedMedia()
    for _, name in ipairs(lsm and lsm:List("border") or {}) do
        local key = type(name) == "string" and name:lower()
        if key and not seen[key] and key ~= "none" and key ~= "square full white" then
            seen[key] = true
            list[#list + 1] = { name, name }
        end
    end
    return list
end
-- The edge file for a style ("solid" = nil: plain colour)
function FF.BorderPath(style)
    for _, b in ipairs(BORDERS) do
        if b[1] == style then
            return b[3]
        end
    end
    local lsm = sharedMedia()
    return lsm and lsm:Fetch("border", style, true) or nil
end

-- The player's picks (WindowOptions.lua): FF.core._font, _outline and _scale
function FF.ApplyFonts()
    local E, core = EllesmereUI, FF.core or {}
    local lsm = core._font and core._font ~= "game" and sharedMedia()
    FF.FONT = core._font == "game" and STANDARD_TEXT_FONT
        or lsm and lsm:Fetch("font", core._font, true)
        or globalFont() or ARIAL
    local edge = core._outline or "outline"
    local shadow = edge == "shadow"
    edge = edge == "thick" and "THICKOUTLINE" or edge == "outline" and "OUTLINE" or ""
    local function apply(fonts, sizes, k)
        for name, f in pairs(fonts) do
            -- whole pixels at any scale, so the text stays sharp
            local size = k and math.max(1, math.floor(sizes[name] * k + 0.5)) / k or sizes[name]
            local plainFlags = name == "outline" and "OUTLINE" or edge
            local flags = plainFlags
            if SMOOTH[name] and edge ~= "" then
                flags = edge .. ", SLUG"
                if E and type(E.SlugFlag) == "function" then -- "Never Show Slug"
                    local found, flag = pcall(E.SlugFlag, flags)
                    flags = found and type(flag) == "string" and flag or flags
                end
            end
            local called, set = pcall(f.SetFont, f, FF.FONT, size, flags)
            if not called or set == false then
                pcall(f.SetFont, f, FF.FONT, size, plainFlags)
            end
            local drop = shadow and name ~= "outline"
            if drop then
                f:SetShadowColor(0, 0, 0, 0.5)
            end
            f:SetShadowOffset(0, drop and -1 or 0)
        end
    end
    apply(FF.Fonts, SIZES)
    local _, h = GetPhysicalScreenSize()
    local scale = core._scale and h and h > 0 and UI.BaseScale and UI.BaseScale() * core._scale / 100 * h / 768
    apply(bigFonts, BIG_SIZES, scale or nil)
end
FF.ApplyFonts()

-- Larger windows -------------------------------------------------------------
-- The settings windows (UI.Window's opts.big) are about 15% larger than
-- everything else. Rather than scaling the frame, which blurs text, their
-- fonts and sizes are larger: UI.Big(20) = 24, always an even pixel count.
function UI.Big(n)
    return 2 * math.floor(n * 1.15 / 2 + 0.5)
end
local Big = UI.Big

local function isBig(f)
    while f and not (f.IsForbidden and f:IsForbidden()) do
        if f.ffBig then
            return true
        end
        f = f.GetParent and f:GetParent()
    end
    return false
end

-- A size for something inside parent
local function fit(parent, n)
    return isBig(parent) and Big(n) or n
end

-- The fonts for text inside f
function FF.FontsFor(f)
    return isBig(f) and bigFonts or FF.Fonts
end

-- Surfaces -----------------------------------------------------------------
local function px(t, horizontal)
    if horizontal then
        PixelUtil.SetHeight(t, 1, 1)
    else
        PixelUtil.SetWidth(t, 1, 1)
    end
    t:SetSnapToPixelGrid(false)
    t:SetTexelSnappingBias(0)
end

-- bgKey: key into FF.C ("bg", "panel", "row") or a colour table. border=false: none.
function FF.Skin(f, bgKey, border)
    bgKey = bgKey or "bg"
    if not f.ffBg then
        f.ffBg = f:CreateTexture(nil, "BACKGROUND", nil, -8)
        f.ffBg:SetAllPoints()
    end
    local c = type(bgKey) == "table" and bgKey or C[bgKey]
    f.ffBg:SetColorTexture(c[1], c[2], c[3], c[4] or 1)
    if border ~= false then
        if not f.ffEdges then
            local e = {}
            for i = 1, 4 do
                e[i] = f:CreateTexture(nil, "BORDER", nil, 7)
            end
            e[1]:SetPoint("TOPLEFT")
            e[1]:SetPoint("TOPRIGHT")
            e[2]:SetPoint("BOTTOMLEFT")
            e[2]:SetPoint("BOTTOMRIGHT")
            e[3]:SetPoint("TOPLEFT")
            e[3]:SetPoint("BOTTOMLEFT")
            e[4]:SetPoint("TOPRIGHT")
            e[4]:SetPoint("BOTTOMRIGHT")
            px(e[1], true)
            px(e[2], true)
            px(e[3], false)
            px(e[4], false)
            f.ffEdges = e
        end
        FF.SetBorder(f, type(border) == "table" and border or C.border)
    end
    return f
end

function FF.SetBorder(f, c)
    if f.ffEdges then
        for i = 1, 4 do
            f.ffEdges[i]:SetColorTexture(c[1], c[2], c[3], c[4] or 1)
        end
    end
end

function FF.SetBg(f, c)
    if f.ffBg then
        f.ffBg:SetColorTexture(c[1], c[2], c[3], c[4] or 1)
    end
end

function FF.Text(parent, font, layer)
    local fs = parent:CreateFontString(nil, layer or "OVERLAY")
    fs:SetFontObject(FF.FontsFor(parent)[font or "normal"])
    return fs
end

-- Window scale ---------------------------------------------------------------
-- Pop-up windows ignore the player's UI scale, so they are the same size for
-- everyone on the same resolution: one unit is one screen pixel up to 1440p
-- (anything else blurs the text), and above that they keep the share of the
-- screen they have at 1440p.
local MIN_SCALE = 768 / 1440
local function windowScale()
    local _, h = GetPhysicalScreenSize()
    return h and h > 0 and math.max(768 / h, MIN_SCALE) or MIN_SCALE
end

UI.BaseScale = windowScale

-- The settings windows also follow the player's own scale, as far as they fit
local function scaleFor(f)
    local s = windowScale()
    if f.ffBig then
        s = s * (FF.core and FF.core._scale or 100) / 100
        local w, h = GetPhysicalScreenSize()
        if w and h and w > 0 and h > 0 then
            s = math.min(s, 768 / f.ffH, 768 * w / h / f.ffW)
        end
    end
    return s
end

local function fixScale(f)
    f.ffFixedScale = true
    f:SetIgnoreParentScale(true)
    f:SetScale(scaleFor(f))
end

-- The scale, resolution or game window size changed. live: it's still moving.
function UI.ApplyScale(live)
    for _, f in ipairs(UI.windows or {}) do
        if f.ffFixedScale then
            local old, new = f:GetScale(), scaleFor(f)
            local p, _, rp, x, y = f:GetPoint()
            f:SetScale(new)
            if old and p and old ~= new then -- stays where it is on screen
                f:ClearAllPoints()
                f:SetPoint(p, UIParent, rp or p, (x or 0) * old / new, (y or 0) * old / new)
            end
            if not live and FF.core and FF.core.pos and FF.core.pos[f.id] then
                FF.SavePosition(f, f.id)
            end
        end
    end
    if not live then
        FF.ApplyFonts()
    end
end

FF.On("DISPLAY_SIZE_CHANGED", function()
    for _, f in ipairs(UI.windows or {}) do
        if f.ffFixedScale then
            f:SetScale(scaleFor(f))
        end
    end
    FF.ApplyFonts()
end)

-- Tooltip --------------------------------------------------------------------
-- Our own flat tooltip (1px border, no Blizzard backdrop).
--   FF.Tip(owner, text [, title]) / FF.HideTip()
local tip
local function ensureTip()
    if tip then return tip end
    tip = CreateFrame("Frame", "FreshFixesTooltip", UIParent)
    tip:SetFrameStrata("TOOLTIP")
    tip:SetClampedToScreen(true)
    FF.Skin(tip, { 0.07, 0.07, 0.07, 0.97 })
    tip.title = FF.Text(tip, "header")
    tip.title:SetPoint("TOPLEFT", 8, -7)
    tip.title:SetJustifyH("LEFT")
    tip.body = FF.Text(tip)
    tip.body:SetJustifyH("LEFT")
    tip.body:SetWordWrap(true)
    tip.rows = {}
    return tip
end

-- Match the window the owner sits in; anything else follows the UI scale.
local function scaleTip(owner)
    local f = owner
    while f and not (f.IsForbidden and f:IsForbidden()) and not f.ffFixedScale do
        f = f:GetParent()
    end
    tip:SetScale(f and f.ffFixedScale and f:GetEffectiveScale() / UIParent:GetEffectiveScale() or 1)
    local fonts = FF.FontsFor(owner)
    tip.title:SetFontObject(fonts.header)
    tip.body:SetFontObject(fonts.normal)
end

local function hideTipRows()
    if not tip or not tip.rows then return end
    for _, row in ipairs(tip.rows) do
        row:Hide()
    end
end

function FF.Tip(owner, text, title)
    if not text or text == "" then
        return
    end
    ensureTip()
    scaleTip(owner)
    hideTipRows()
    tip.body:Show()
    tip.title:SetText(title or "")
    tip.title:SetShown(title ~= nil)
    tip.body:ClearAllPoints()
    if title then
        tip.body:SetPoint("TOPLEFT", tip.title, "BOTTOMLEFT", 0, -4)
    else
        tip.body:SetPoint("TOPLEFT", 8, -7)
    end
    tip.body:SetWidth(0)
    tip.body:SetText(text)
    local w = math.min(fit(owner, 280), math.max(tip.body:GetStringWidth(), title and tip.title:GetStringWidth() or 0))
    tip.body:SetWidth(w)
    tip:SetSize(w + 16, tip.body:GetStringHeight() + (title and tip.title:GetStringHeight() + 4 or 0) + 14)
    tip:ClearAllPoints()
    tip:SetPoint("BOTTOMLEFT", owner, "TOPRIGHT", 4, 2)
    tip:Show()
end

-- lines = { { text = "...", icon = texturePathOrFileID }, ... }
function FF.TipRich(owner, title, lines)
    if type(lines) ~= "table" or #lines == 0 then
        return
    end
    ensureTip()
    scaleTip(owner)
    tip.body:Hide()
    tip.title:SetText(title or "")
    tip.title:SetShown(title ~= nil)
    local ICON = 14
    local y = title and (tip.title:GetStringHeight() + 11) or 7
    local maxW = title and tip.title:GetStringWidth() or 0
    for i, line in ipairs(lines) do
        local row = tip.rows[i]
        if not row then
            row = CreateFrame("Frame", nil, tip)
            row:SetHeight(ICON + 2)
            row.icon = row:CreateTexture(nil, "ARTWORK")
            row.icon:SetSize(ICON, ICON)
            row.icon:SetPoint("LEFT", 0, 0)
            row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            row.text = FF.Text(row, "small")
            row.text:SetJustifyH("LEFT")
            tip.rows[i] = row
        end
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 8, -y)
        if line.icon then
            row.icon:SetTexture(line.icon)
            row.icon:Show()
            row.text:ClearAllPoints()
            row.text:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
        else
            row.icon:Hide()
            row.text:ClearAllPoints()
            row.text:SetPoint("LEFT", 0, 0)
        end
        row.text:SetText(line.text or "")
        local tw = (row.text:GetStringWidth() or 0) + (line.icon and (ICON + 4) or 0)
        row:SetWidth(math.max(tw, 40))
        maxW = math.max(maxW, tw)
        row:Show()
        y = y + ICON + 4
    end
    for i = #lines + 1, #tip.rows do
        tip.rows[i]:Hide()
    end
    tip:SetSize(maxW + 16, y + 6)
    tip:ClearAllPoints()
    tip:SetPoint("BOTTOMLEFT", owner, "TOPRIGHT", 4, 2)
    tip:Show()
end

function FF.HideTip()
    if tip then
        hideTipRows()
        tip:Hide()
    end
end

-- ffTip: text, or { spell = spellID } for the game's own spell tooltip
local function tipEnter(self)
    local t = self.ffTip
    if type(t) == "table" then
        if t.spell then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetSpellByID(t.spell)
            GameTooltip:Show()
        end
    elseif t then
        FF.Tip(self, t)
    end
end
local function tipLeave(self)
    FF.HideTip()
    if self and GameTooltip:IsOwned(self) then
        GameTooltip:Hide()
    end
end

-- Button ---------------------------------------------------------------------
function UI.Button(parent, text, w, h, onClick, tip)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(fit(parent, w or 100), fit(parent, h or 22))
    FF.Skin(b, "row")
    b.text = FF.Text(b)
    b.text:SetPoint("CENTER")
    b.text:SetText(text)
    b.ffTip = tip
    b:SetScript("OnEnter", function(self)
        FF.SetBg(self, C.hover)
        FF.SetBorder(self, C.accent)
        self.text:SetTextColor(1, 1, 1)
        tipEnter(self)
    end)
    b:SetScript("OnLeave", function(self)
        FF.SetBg(self, C.row)
        FF.SetBorder(self, C.border)
        self.text:SetTextColor(C.text[1], C.text[2], C.text[3])
        tipLeave()
    end)
    b:SetScript("OnClick", onClick)
    function b:SetLabel(t)
        self.text:SetText(t)
    end
    return b
end

-- Close "x" for windows
function UI.CloseButton(parent, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(fit(parent, 20), fit(parent, 20))
    b.text = FF.Text(b, "title")
    b.text:SetPoint("CENTER", 0, 1)
    b.text:SetText("×")
    b.text:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    b:SetScript("OnEnter", function(self)
        self.text:SetTextColor(C.bad[1], C.bad[2], C.bad[3])
    end)
    b:SetScript("OnLeave", function(self)
        self.text:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    end)
    b:SetScript("OnClick", onClick or function()
        parent:GetParent():Hide()
    end)
    return b
end

-- Toggle switch ----------------------------------------------------------------
function UI.Toggle(parent, get, set, tip)
    local t = CreateFrame("Button", nil, parent)
    t:SetSize(fit(parent, 30), fit(parent, 14))
    FF.Skin(t, "row")
    t.knob = t:CreateTexture(nil, "ARTWORK")
    t.knob:SetSize(fit(parent, 10), fit(parent, 10))
    t.ffTip = tip
    function t:Refresh()
        local on = get() and true or false
        self.knob:ClearAllPoints()
        if on then
            FF.SetBg(self, { C.accent[1] * 0.8, C.accent[2] * 0.8, C.accent[3] * 0.8, 1 })
            FF.SetBorder(self, C.accent)
            self.knob:SetPoint("RIGHT", -2, 0)
            self.knob:SetColorTexture(1, 1, 1, 1)
        else
            FF.SetBorder(self, C.border)
            FF.SetBg(self, C.row)
            self.knob:SetPoint("LEFT", 2, 0)
            self.knob:SetColorTexture(C.muted[1], C.muted[2], C.muted[3], 1)
        end
    end
    t:SetScript("OnClick", function(self)
        set(not get())
        self:Refresh()
    end)
    t:SetScript("OnEnter", function(self)
        FF.SetBorder(self, C.accent)
        tipEnter(self)
    end)
    t:SetScript("OnLeave", function(self)
        self:Refresh() -- restores the on/off border
        tipLeave(self)
    end)
    t:Refresh()
    return t
end

-- Slider -----------------------------------------------------------------------
function UI.Slider(parent, w, min, max, step, get, set, fmt)
    local s = CreateFrame("Slider", nil, parent)
    s:SetOrientation("HORIZONTAL")
    local big = isBig(parent)
    s:SetSize(fit(parent, w), big and 16 or 8)
    s:SetMinMaxValues(min, max)
    s:SetValueStep(step)
    if s.SetObeyStepOnDrag then
        s:SetObeyStepOnDrag(true)
    end
    if big then -- a thin line; the whole height still takes clicks
        local track = s:CreateTexture(nil, "BACKGROUND")
        track:SetPoint("LEFT")
        track:SetPoint("RIGHT")
        track:SetHeight(4)
        track:SetColorTexture(C.border[1], C.border[2], C.border[3], 1)
    else
        FF.Skin(s, "row")
    end
    local thumb = s:CreateTexture(nil, "OVERLAY")
    thumb:SetSize(big and 8 or 6, fit(parent, 14))
    thumb:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 1)
    s:SetThumbTexture(thumb)
    s.value = FF.Text(s, "small")
    s.value:SetPoint("LEFT", s, "RIGHT", 8, 0)
    -- Wheel scrolls the settings page. Drag the slider to change it.
    s:EnableMouseWheel(true)
    s:SetScript("OnMouseWheel", function(self, delta)
        local p = self:GetParent()
        while p and not p.GetVerticalScroll do
            p = p:GetParent()
        end
        local wheel = p and p:GetScript("OnMouseWheel")
        if wheel then
            wheel(p, delta)
        end
    end)
    local function show(v)
        if fmt then
            s.value:SetText(fmt(v))
        else
            s.value:SetText((step < 1) and ("%.2f"):format(v) or ("%d"):format(v))
        end
    end
    local quiet
    s:SetScript("OnValueChanged", function(self, v)
        v = math.floor(v / step + 0.5) * step
        show(v)
        if not quiet then
            set(v)
        end
    end)
    function s:Refresh()
        quiet = true
        local raw = get()
        local v = tonumber(raw) or min
        self:SetValue(v)
        show(v)
        if raw == nil and fmt then -- not set: say so ("game") if the page can
            local ok, text = pcall(fmt, nil)
            if ok and text then
                s.value:SetText(text)
            end
        end
        quiet = false
        thumb:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 1)
    end
    s:Refresh()
    return s
end

-- Dropdown ---------------------------------------------------------------------
local menu
local function closeMenu()
    if menu then
        menu:Hide()
    end
end

local MENU_ROWS = 24 -- longer menus scroll with the wheel
local function openMenu(owner, all, onPick, first)
    first = math.max(0, math.min(first or 0, #all - MENU_ROWS))
    local options = all
    if #all > MENU_ROWS then
        options = {}
        for i = 1, MENU_ROWS do
            options[i] = all[first + i]
        end
    end
    if not menu then
        menu = CreateFrame("Frame", nil, UIParent)
        menu:SetFrameStrata("FULLSCREEN_DIALOG")
        menu:SetFrameLevel(100)
        menu:SetClampedToScreen(true)
        menu:EnableMouse(true)
        -- A press anywhere else closes it, and still reaches the game
        menu:SetScript("OnShow", function(self)
            self:RegisterEvent("GLOBAL_MOUSE_DOWN")
        end)
        menu:SetScript("OnHide", function(self)
            self:UnregisterEvent("GLOBAL_MOUSE_DOWN")
        end)
        menu:SetScript("OnEvent", function(self)
            if not self:IsMouseOver() and not self.owner:IsMouseOver() then
                closeMenu()
            end
        end)
        -- so does whatever opened it going away
        menu:SetScript("OnUpdate", function(self)
            if not self.owner:IsVisible() then
                closeMenu()
            end
        end)
        menu:Hide()
        FF.Skin(menu, "panel")
        menu.items = {}
    end
    -- Size to the longest label (+ padding) so names aren't clipped at low UI scales.
    local rowH, font = fit(owner, 20), FF.FontsFor(owner).normal
    local needW = math.max(owner:GetWidth() or 0, 120, menu:IsShown() and menu.owner == owner and menu:GetWidth() or 0)
    for i, opt in ipairs(options) do
        local it = menu.items[i]
        if not it then
            it = CreateFrame("Button", nil, menu)
            it.text = FF.Text(it)
            it.text:SetJustifyH("LEFT")
            it.hl = it:CreateTexture(nil, "HIGHLIGHT")
            it.hl:SetAllPoints()
            it.hl:SetColorTexture(1, 1, 1, 0.08)
            it.box = it:CreateTexture(nil, "ARTWORK")
            it.box:SetColorTexture(C.border[1], C.border[2], C.border[3], 1)
            it.box:SetPoint("LEFT", 7, 0)
            it.check = it:CreateTexture(nil, "OVERLAY")
            it.check:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 1)
            it.check:SetPoint("CENTER", it.box)
            -- options may carry item = itemID: hovering shows the item tooltip
            it:SetScript("OnEnter", function(self)
                local id = self.opt and self.opt.item
                if id then
                    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                    GameTooltip:SetItemByID(id)
                    GameTooltip:Show()
                end
            end)
            it:SetScript("OnLeave", function()
                GameTooltip:Hide()
            end)
            menu.items[i] = it
        end
        it.opt = opt
        it:SetHeight(rowH)
        it.text:SetFontObject(font)
        it:SetPoint("TOPLEFT", 1, -1 - (i - 1) * rowH)
        it:SetPoint("RIGHT", -1, 0)
        it.text:ClearAllPoints()
        -- tick = function: a box to tick, and the menu stays open. head: a heading.
        local inset = opt.tick and rowH + 4 or 6
        it.box:SetSize(rowH - 9, rowH - 9)
        it.check:SetSize(rowH - 15, rowH - 15)
        it.box:SetShown(opt.tick and true or false)
        it.check:SetShown(opt.tick and opt.tick() and true or false)
        it:EnableMouse(not opt.head)
        it.text:SetPoint("LEFT", inset, 0)
        it.text:SetText(opt[2])
        needW = math.max(needW, (it.text:GetStringWidth() or 0) + inset + 14)
        it:SetScript("OnClick", function(self)
            if opt.tick then
                onPick(opt[1])
                self.check:SetShown(opt.tick() and true or false)
                return
            end
            closeMenu()
            onPick(opt[1])
        end)
        it:Show()
    end
    for i = #options + 1, #menu.items do
        menu.items[i]:Hide()
    end
    menu:SetSize(needW, #options * rowH + 2)
    for i = 1, #options do
        local it = menu.items[i]
        it.text:SetPoint("RIGHT", -6, 0)
    end
    menu.owner = owner
    -- the menu takes its button's own background (C.panel unless it set one)
    FF.SetBg(menu, owner.ffMenuBg or C.panel)
    menu:EnableMouseWheel(#all > MENU_ROWS)
    menu:SetScript("OnMouseWheel", function(_, delta)
        openMenu(owner, all, onPick, first - delta * 3)
    end)
    menu:ClearAllPoints()
    menu:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -1)
    menu:SetScale(owner:GetEffectiveScale() / UIParent:GetEffectiveScale())
    menu:Show()
end

-- options = { {value, label, item = itemID?}, ... }; onPick(value)
function UI.OpenMenu(owner, options, onPick)
    if menu and menu:IsShown() and menu.owner == owner then
        closeMenu() -- a second click on the same button
        return
    end
    openMenu(owner, options, onPick)
end

-- options = { {value, label}, ... }
function UI.Dropdown(parent, w, options, get, set)
    local d = CreateFrame("Button", nil, parent)
    d:SetSize(fit(parent, w), fit(parent, 20))
    FF.Skin(d, "row")
    d.text = FF.Text(d)
    d.text:SetPoint("LEFT", 6, 0)
    d.text:SetPoint("RIGHT", -22, 0)
    d.text:SetJustifyH("LEFT")
    d.arrow = d:CreateTexture(nil, "OVERLAY")
    d.arrow:SetSize(fit(parent, 12), fit(parent, 12))
    d.arrow:SetPoint("RIGHT", -6, 0)
    d.arrow:SetTexture(FF.MEDIA .. "caret", nil, nil, "TRILINEAR")
    d.arrow:SetVertexColor(C.muted[1], C.muted[2], C.muted[3])
    function d:Refresh()
        local v = get()
        local label = tostring(v)
        local opts = type(options) == "function" and options() or options
        for _, o in ipairs(opts) do
            if o[1] == v then
                label = o[2]
            end
        end
        self.text:SetText(label)
    end
    d:SetScript("OnClick", function(self)
        if menu and menu:IsShown() then
            closeMenu()
            return
        end
        openMenu(self, type(options) == "function" and options() or options, function(v)
            set(v)
            self:Refresh()
        end)
    end)
    d:SetScript("OnEnter", function(self)
        FF.SetBorder(self, C.accent)
        self.arrow:SetVertexColor(C.accent[1], C.accent[2], C.accent[3])
    end)
    d:SetScript("OnLeave", function(self)
        FF.SetBorder(self, C.border)
        self.arrow:SetVertexColor(C.muted[1], C.muted[2], C.muted[3])
    end)
    d:Refresh()
    return d
end

-- Edit box -------------------------------------------------------------------
function UI.Input(parent, w, h, get, set, multiline)
    local holder = CreateFrame("Frame", nil, parent)
    w, h = fit(parent, w), fit(parent, h or 20)
    holder:SetSize(w, h)
    FF.Skin(holder, "row")
    local e = CreateFrame("EditBox", nil, holder)
    e:SetFontObject(FF.FontsFor(holder).input)
    e:SetAutoFocus(false)
    e:SetTextInsets(5, 5, 2, 2)
    if multiline then
        local scroll = CreateFrame("ScrollFrame", nil, holder)
        scroll:SetPoint("TOPLEFT", 1, -3)
        scroll:SetPoint("BOTTOMRIGHT", -1, 3)
        e:SetMultiLine(true)
        e:SetWidth(w - 4)
        scroll:SetScrollChild(e)
        scroll:EnableMouseWheel(true)
        scroll:SetScript("OnMouseWheel", function(self, delta)
            local max = math.max(0, e:GetHeight() - self:GetHeight())
            self:SetVerticalScroll(math.max(0, math.min(max, self:GetVerticalScroll() - delta * 30)))
        end)
        holder:SetScript("OnMouseDown", function()
            e:SetFocus()
        end)
        e:SetScript("OnEscapePressed", e.ClearFocus)
        e:SetScript("OnEditFocusLost", function(self)
            if set then
                set(self:GetText())
            end
        end)
    else
        e:SetAllPoints()
        e:SetScript("OnEnterPressed", e.ClearFocus)
        -- save on any focus loss (Enter, clicking elsewhere), not only Enter
        e:SetScript("OnEditFocusLost", function(self)
            local v = self:GetText()
            if set and v ~= tostring(get and get() or "") then
                set(v)
            end
        end)
        e:SetScript("OnEscapePressed", function(self)
            self:SetText(get and tostring(get() or "") or "")
            self:ClearFocus()
        end)
    end
    e:SetScript("OnEditFocusGained", function()
        FF.SetBorder(holder, C.accent)
    end)
    local lost = e:GetScript("OnEditFocusLost")
    e:SetScript("OnEditFocusLost", function(self)
        FF.SetBorder(holder, C.border)
        if lost then
            lost(self)
        end
    end)
    holder.edit = e
    function holder:Refresh()
        if get and not e:HasFocus() then
            e:SetText(tostring(get() or ""))
            e:SetCursorPosition(0)
        end
    end
    holder:Refresh()
    return holder
end

-- Colour swatch ----------------------------------------------------------------
function UI.Color(parent, get, set)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(fit(parent, 36), fit(parent, 16))
    FF.Skin(b, "row")
    b.swatch = b:CreateTexture(nil, "ARTWORK")
    b.swatch:SetPoint("TOPLEFT", 2, -2)
    b.swatch:SetPoint("BOTTOMRIGHT", -2, 2)
    function b:Refresh()
        local c = get()
        self.swatch:SetColorTexture(c.r, c.g, c.b, 1)
    end
    b:SetScript("OnClick", function(self)
        local c = get()
        local old = { r = c.r, g = c.g, b = c.b, a = c.a }
        local function apply()
            local r, g, bl = ColorPickerFrame:GetColorRGB()
            local a
            if c.a then -- has an opacity
                if ColorPickerFrame.GetColorAlpha then
                    a = ColorPickerFrame:GetColorAlpha()
                else
                    a = OpacitySliderFrame and 1 - OpacitySliderFrame:GetValue() or c.a
                end
            end
            set({ r = r, g = g, b = bl, a = a })
            self:Refresh()
        end
        local function cancel()
            set(old)
            self:Refresh()
        end
        if ColorPickerFrame.SetupColorPickerAndShow then
            ColorPickerFrame:SetupColorPickerAndShow({
                r = c.r, g = c.g, b = c.b, hasOpacity = c.a ~= nil, opacity = c.a,
                swatchFunc = apply, opacityFunc = apply, cancelFunc = cancel,
            })
        else
            ColorPickerFrame.func, ColorPickerFrame.cancelFunc = apply, cancel
            ColorPickerFrame.hasOpacity = c.a ~= nil
            ColorPickerFrame.opacity, ColorPickerFrame.opacityFunc = 1 - (c.a or 1), apply
            ColorPickerFrame:SetColorRGB(c.r, c.g, c.b)
            ColorPickerFrame:Hide()
            ColorPickerFrame:Show()
        end
    end)
    b:SetScript("OnEnter", function(self)
        FF.SetBorder(self, C.accent)
    end)
    b:SetScript("OnLeave", function(self)
        FF.SetBorder(self, C.border)
    end)
    b:Refresh()
    return b
end

-- Scroll area: mouse wheel, plus a bar on the right whose thumb can be
-- dragged and whose track pages up / down when clicked.
function UI.Scroll(parent)
    local s = CreateFrame("ScrollFrame", nil, parent)
    local child = CreateFrame("Frame", nil, s)
    child:SetSize(1, 1)
    s:SetScrollChild(child)
    s.child = child

    local track = CreateFrame("Frame", nil, s)
    track:SetPoint("TOPRIGHT", s, "TOPRIGHT", 0, 0)
    track:SetPoint("BOTTOMRIGHT", s, "BOTTOMRIGHT", 0, 0)
    track:SetWidth(8)
    track:SetFrameLevel(s:GetFrameLevel() + 5)
    track:EnableMouse(true)
    local thumb = CreateFrame("Frame", nil, track)
    thumb:SetWidth(4)
    thumb:EnableMouse(true)
    local tex = thumb:CreateTexture(nil, "OVERLAY")
    tex:SetAllPoints()
    tex:SetColorTexture(C.muted[1], C.muted[2], C.muted[3], 0.6)
    s.bar = thumb

    local function maxScroll()
        return math.max(0, child:GetHeight() - s:GetHeight())
    end
    local function update()
        local max = maxScroll()
        if max <= 0 then
            track:Hide()
            s:SetVerticalScroll(0)
            return
        end
        local h = s:GetHeight()
        local size = math.max(20, h * h / child:GetHeight())
        thumb:SetHeight(size)
        thumb:ClearAllPoints()
        thumb:SetPoint("TOPRIGHT", track, "TOPRIGHT", -1, -(math.min(s:GetVerticalScroll(), max) / max) * (h - size))
        track:Show()
    end
    local function scrollTo(y)
        s:SetVerticalScroll(math.max(0, math.min(maxScroll(), y)))
        update()
    end

    s:EnableMouseWheel(true)
    s:SetScript("OnMouseWheel", function(self, delta)
        scrollTo(self:GetVerticalScroll() - delta * 40)
    end)
    track:EnableMouseWheel(true)
    track:SetScript("OnMouseWheel", function(_, delta)
        scrollTo(s:GetVerticalScroll() - delta * 40)
    end)
    -- Click above / below the thumb: a page up / down
    track:SetScript("OnMouseDown", function()
        local _, cy = GetCursorPosition()
        cy = cy / track:GetEffectiveScale()
        local top = thumb:GetTop() or 0
        local page = s:GetHeight() * 0.9
        scrollTo(s:GetVerticalScroll() + (cy > top and -page or page))
    end)
    -- Drag the thumb
    thumb:SetScript("OnMouseDown", function(self)
        local _, cy = GetCursorPosition()
        self.dragY, self.dragFrom = cy / self:GetEffectiveScale(), s:GetVerticalScroll()
        tex:SetAlpha(1)
        self:SetScript("OnUpdate", function()
            local _, y = GetCursorPosition()
            y = y / self:GetEffectiveScale()
            local room = s:GetHeight() - self:GetHeight()
            if room > 0 then
                scrollTo(self.dragFrom + (self.dragY - y) * maxScroll() / room)
            end
        end)
    end)
    thumb:SetScript("OnMouseUp", function(self)
        self:SetScript("OnUpdate", nil)
        tex:SetAlpha(0.6)
    end)
    thumb:SetScript("OnHide", function(self)
        self:SetScript("OnUpdate", nil)
    end)

    s:SetScript("OnSizeChanged", function(self, w)
        child:SetWidth(w)
        update()
    end)
    s:SetScript("OnScrollRangeChanged", update)
    s.Update = update
    return s
end

-- Window -------------------------------------------------------------------------
-- Every title bar: 18px, small font centred vertically, 1px line below it.
UI.TITLE_H = 18

-- opts.big: drawn larger (the settings windows)
-- opts.hud: an on-screen display, so it follows the UI scale like the rest of the HUD
function UI.Window(id, title, w, h, opts)
    opts = opts or {}
    local name = "FreshFixes" .. id .. "Window"
    local f = CreateFrame("Frame", name, UIParent)
    f.id, f.ffBig, f.ffW, f.ffH = id, opts.big, w, h
    if not opts.hud then
        fixScale(f) -- before anything is sized to whole pixels
    end
    f.titleH = fit(f, UI.TITLE_H)
    f:SetSize(w, h)
    f:SetFrameStrata(opts.strata or "MEDIUM")
    f:SetToplevel(true)
    -- only the top-left of the title bar has to stay on screen
    f:SetClampedToScreen(true)
    local function clampCorner()
        local cw, ch = f:GetSize()
        cw, ch = tonumber(cw) or w, tonumber(ch) or h
        f:SetClampRectInsets(0, -math.max(0, cw - 60), 0, math.max(0, ch - f.titleH))
    end
    clampCorner()
    f:HookScript("OnSizeChanged", clampCorner)
    f:SetMovable(true)
    f:EnableMouse(true)
    -- the settings window is solid, so nothing behind it looks like part of a page
    FF.Skin(f, opts.big and { C.bg[1], C.bg[2], C.bg[3], 1 } or "bg")
    local bar = CreateFrame("Frame", nil, f)
    bar:SetPoint("TOPLEFT", 1, -1)
    bar:SetPoint("TOPRIGHT", -1, -1)
    bar:SetHeight(f.titleH)
    FF.Skin(bar, "panel", false)
    bar:EnableMouse(true)
    bar:RegisterForDrag("LeftButton")
    bar:SetScript("OnDragStart", function()
        if not f.locked then
            f:StartMoving()
        end
    end)
    bar:SetScript("OnDragStop", function()
        f:StopMovingOrSizing()
        FF.SavePosition(f, id)
    end)
    local line = bar:CreateTexture(nil, "BORDER")
    line:SetPoint("BOTTOMLEFT")
    line:SetPoint("BOTTOMRIGHT")
    line:SetColorTexture(C.border[1], C.border[2], C.border[3], 1)
    px(line, true)
    f.titleBar = bar
    f.title = FF.Text(bar, "small")
    -- pinned left and right so the text never shifts when it changes
    f.title:SetPoint("LEFT", 5, 0)
    f.title:SetPoint("RIGHT", -(f.titleH + 2), 0)
    f.title:SetJustifyH("LEFT")
    f.title:SetWordWrap(false)
    f.title:SetText(title)
    f.close = UI.CloseButton(bar, function()
        f:Hide()
    end)
    f.close:SetSize(f.titleH, f.titleH)
    f.close.text:SetFontObject(FF.FontsFor(f).normal)
    f.close:SetPoint("RIGHT", 0, 0)
    if not opts.keepOpen then
        tinsert(UISpecialFrames, name)
    end
    FF.RestorePosition(f, id, "CENTER")
    UI.windows = UI.windows or {}
    UI.windows[#UI.windows + 1] = f
    f:Hide()
    return f
end

-- A small on-screen display frame (bars, frames):
-- flat background that can be faded, drag when unlocked.
function UI.Display(id, w, h, point)
    local f = CreateFrame("Frame", "FreshFixes" .. id .. "Display", UIParent)
    f.id = id
    f:SetSize(w, h)
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    FF.Skin(f, "bg")
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        FF.SavePosition(self, id)
    end)
    FF.RestorePosition(f, id, unpack(point or { "CENTER" }))
    function f:SetUnlocked(on)
        self:EnableMouse(on)
        FF.SetBorder(self, on and C.accent or C.border)
    end
    f:SetUnlocked(false)
    return f
end

---------------------------------------------------------------------------
-- Settings layout: modules describe settings, the options window draws them.
---------------------------------------------------------------------------
local Layout = {}
Layout.__index = Layout

-- in pixels of the (larger) settings window; widths that modules pass in are
-- enlarged by the widgets themselves
local ROW = 30
local PAD, COL_GAP = 14, 24 -- card edge to content; between columns

function UI.Layout(parent, width)
    return setmetatable({ parent = parent, width = width, y = 8, refreshers = {}, widgets = {}, toggles = {}, labels = {} }, Layout)
end

function Layout:Take(h)
    local y = self.y
    self.y = self.y + h
    return -y
end

-- dep: function returning enabled (optionally false, "reason"); why: reason text
function Layout:Track(w, dep, why)
    self.widgets[#self.widgets + 1] = { w = w, dep = dep, why = why, after = #self.toggles }
    if w.Refresh then
        self.refreshers[#self.refreshers + 1] = w
    end
    return w
end

-- Why a setting is greyed out: an explicit reason, or the nearest switch
-- above it that is available but turned off.
local function plain(text)
    return (text:gsub("|T.-|t", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):match("^%s*(.-)%s*$"))
end

function Layout:Reason(it, why)
    if it.why or why then
        return it.why or why
    end
    for i = it.after, 1, -1 do
        local t = self.toggles[i]
        if (not t.dep or t.dep()) and not t.get() then
            return ('Turn on "%s" first.'):format(plain(t.text))
        end
    end
    return "Not available with the current settings."
end

local function blockerEnter(self)
    FF.Tip(self, self.why, "Unavailable")
end

function Layout:Refresh()
    for _, w in ipairs(self.refreshers) do
        w:Refresh()
    end
    for _, it in ipairs(self.widgets) do
        if it.dep then
            local ok, why = it.dep()
            local on = ok and true or false
            it.w:SetAlpha(on and 1 or 0.18)
            if it.w.EnableMouse then
                it.w:EnableMouse(on)
            end
            if not on and not it.blocker then
                local b = CreateFrame("Frame", nil, self.parent)
                b:SetAllPoints(it.w)
                b:SetFrameLevel((it.w.GetFrameLevel and it.w:GetFrameLevel() or self.parent:GetFrameLevel()) + 5)
                b:EnableMouse(true)
                b:SetScript("OnEnter", blockerEnter)
                b:SetScript("OnLeave", tipLeave)
                it.blocker = b
            end
            if it.blocker then
                it.blocker.why = not on and self:Reason(it, type(why) == "string" and why or nil) or nil
                it.blocker:SetShown(not on)
            end
        end
    end
end

-- Lay the rows that follow out in n columns, left to right; Columns() ends it
-- (so do headers and descriptions).
function Layout:Columns(n)
    self.cols = n and { n = n, i = 0 } or nil
end

-- Taller rows for the rest of the page: hovering anywhere on one lights it up
-- and shows its tip, so the page itself needs no explanations
function Layout:Roomy()
    self.rowH = 36
end

-- Room for one row: its left edge, top and width. Rows that follow each other
-- are separated by a thin line.
function Layout:Row(h)
    local x, w, line = (self.ox or 0) + PAD, self.width - 2 * PAD, nil
    local cols = self.cols
    local c = cols and cols.i % cols.n or 0
    local y
    if c == 0 then
        line = self.rowEnd == self.y
        y = self:Take(math.max(h or ROW, self.rowH or 0))
        self.rowEnd = self.y
    end
    if cols then
        if c == 0 then
            cols.y, cols.line = y, line
        end
        y, line = cols.y, cols.line
        cols.i = cols.i + 1
        w = math.floor((w - COL_GAP * (cols.n - 1)) / cols.n)
        x = x + c * (w + COL_GAP)
    end
    if line then
        local t = self.parent:CreateTexture(nil, "BACKGROUND", nil, -6)
        t:SetPoint("TOPLEFT", x, y)
        t:SetSize(w, 1)
        t:SetColorTexture(C.cardBd[1], C.cardBd[2], C.cardBd[3], 1)
    end
    return x, y, w
end

-- A row with a label on the left; control(...) puts its widget on the right
local function label(self, text, o, h)
    local x, y, w = self:Row(h)
    self.labels[#self.labels + 1] = { text = text, y = -y, header = self.header }
    local right, indent = x + w, o.indent or 0
    local rowH = self.rowH or ROW
    local lit -- roomy rows: makes a widget light the row up too
    if self.rowH then
        local glow = self.parent:CreateTexture(nil, "BACKGROUND", nil, -5)
        glow:SetPoint("TOPLEFT", x - 7, y)
        glow:SetSize(w + 14, rowH)
        glow:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.12)
        glow:Hide()
        local row = CreateFrame("Frame", nil, self.parent)
        row:SetAllPoints(glow)
        row:EnableMouse(true)
        row.ffTip = o.tip
        function lit(f)
            f:HookScript("OnEnter", function()
                glow:Show()
                tipEnter(row)
            end)
            f:HookScript("OnLeave", function()
                glow:Hide()
                tipLeave(row)
            end)
        end
        lit(row)
    end
    if o.icon then
        local icon = self.parent:CreateTexture(nil, "ARTWORK")
        icon:SetSize(20, 20)
        icon:SetPoint("TOPLEFT", x + indent, y - (rowH - 20) / 2)
        icon:SetTexture(o.icon)
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        indent = indent + 28
        self:Track(icon, o.dep, o.why)
        o.iconTexture = icon
    end
    local fs = FF.Text(self.parent)
    fs:SetPoint("LEFT", self.parent, "TOPLEFT", x + indent, y - rowH / 2)
    fs:SetJustifyH("LEFT")
    fs:SetWordWrap(false)
    fs:SetText(text)
    if o.tip and not lit then
        local hit = CreateFrame("Frame", nil, self.parent)
        hit:SetAllPoints(fs)
        hit.ffTip = o.tip
        hit:SetScript("OnEnter", tipEnter)
        hit:SetScript("OnLeave", tipLeave)
    end
    -- extra: room to the right of the widget; shrink: it may get narrower to fit
    local function control(widget, extra, shrink)
        extra = extra or 0
        local room = w - indent - extra - 12
        if shrink then
            local most = room - math.ceil(fs:GetStringWidth() or 0)
            widget:SetWidth(math.max(60, math.min(widget:GetWidth(), most)))
        end
        local high = math.min(widget:GetHeight(), ROW - 6)
        widget:SetPoint("TOPRIGHT", self.parent, "TOPLEFT", right - extra, y - (rowH - high) / 2)
        if lit then
            widget:SetFrameLevel(self.parent:GetFrameLevel() + 3) -- above the row
            lit(widget)
            if widget.edit then
                lit(widget.edit)
            end
        end
        fs:SetWidth(math.max(40, room - widget:GetWidth()))
    end
    return fs, control
end

local function changed(o)
    if o and o.onChange then
        o.onChange()
    end
end

-- drawn as background textures on the page, so text and widgets sit on top
local function drawCard(p, x, top, w, h)
    local fill = p:CreateTexture(nil, "BACKGROUND", nil, -8)
    fill:SetPoint("TOPLEFT", x, -top)
    fill:SetSize(w, h)
    fill:SetColorTexture(C.card[1], C.card[2], C.card[3], C.card[4])
    for _, side in ipairs({ { 0, 0, w, 1 }, { 0, -(h - 1), w, 1 }, { 0, 0, 1, h }, { w - 1, 0, 1, h } }) do
        local t = p:CreateTexture(nil, "BACKGROUND", nil, -7)
        t:SetPoint("TOPLEFT", x + side[1], -top + side[2])
        t:SetSize(side[3], side[4])
        t:SetColorTexture(C.cardBd[1], C.cardBd[2], C.cardBd[3], 1)
    end
end

-- The open card of a pair: kept until both are done, to share one height
local function holdCard(self)
    local p = self.pair
    if self.cardTop then
        p.cards[#p.cards + 1] = { x = (self.ox or 0) + 6, top = self.cardTop, w = self.width - 12, bottom = self.y, pinned = self.pendingPins }
        self.cardTop = nil
    end
    p.bottom = math.max(p.bottom, self.y)
    self.cols, self.pendingPins = nil, nil
end

local function endPair(self)
    local p = self.pair
    holdCard(self)
    self.pair, self.ox, self.width = nil, nil, p.full
    for _, c in ipairs(p.cards) do
        drawCard(self.parent, c.x, c.top, c.w, p.bottom - p.top + 5)
        -- a bottom row (Buttons o.bottom) is centred between the row above it
        -- and the card's bottom edge
        for _, b in ipairs(c.pinned or {}) do
            local room = p.bottom + 5 - b.top
            b.btn:SetPoint("TOPLEFT", b.x, -(b.top + math.floor((room - 22) / 2)))
        end
    end
    self.y = p.bottom + 14
end

-- A raised card behind a section: from its header to the next one
function Layout:CloseCard()
    if self.pair then
        return endPair(self)
    end
    local top = self.cardTop
    if not top then
        return
    end
    self.cardTop = nil
    drawCard(self.parent, 6, top, self.width - 12, self.y - top + 5)
    self.y = self.y + 14
end

-- Two cards side by side, as tall as the taller one: Half(1) before the left
-- card's header, Half(2) before the right one's. The next full-width header,
-- Half() or Half(1) ends the pair.
function Layout:Half(i)
    if self.pair and i == 2 then
        holdCard(self)
        self.y = self.pair.top
        self.ox = self.pair.full - self.width
        return
    end
    self:CloseCard()
    if i == 1 then
        local full = self.width
        self.pair = { top = self.y, bottom = self.y, cards = {}, full = full }
        self.width = math.floor(full / 2) + 2 -- 8 px between the two cards
        self.ox = 0
    end
end

UI.HEADER_H = 36
-- tip: pops up under the heading when you hover it
function Layout:Header(text, tipText)
    self.cols = nil
    if not (self.pair and not self.cardTop) then -- the first header of a half keeps the pair
        self:CloseCard()
    end
    self.cardTop = self.y
    local y = self:Take(UI.HEADER_H)
    self.header = text
    self.labels[#self.labels + 1] = { text = text, y = -y, isHeader = true }
    local fs = FF.Text(self.parent, "small")
    fs:SetPoint("TOPLEFT", (self.ox or 0) + 14, y - 16)
    fs:SetText(text:upper())
    fs:SetTextColor(C.accent[1], C.accent[2], C.accent[3])
    if tipText then
        local hit = CreateFrame("Frame", nil, self.parent)
        hit:SetPoint("TOPLEFT", fs, -4, 6)
        hit:SetPoint("BOTTOMRIGHT", fs, 4, -6)
        hit:EnableMouse(true)
        hit:SetScript("OnEnter", function(f)
            fs:SetTextColor(C.text[1], C.text[2], C.text[3])
            FF.Tip(f, tipText)
            tip:ClearAllPoints()
            tip:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 0, 0)
        end)
        hit:SetScript("OnLeave", function()
            fs:SetTextColor(C.accent[1], C.accent[2], C.accent[3])
            FF.HideTip()
        end)
    end
    return fs
end

-- A button at the right end of the header just added
function Layout:HeaderButton(text, fn, tip, o)
    o = o or {}
    local top = self.cardTop or self.y
    local btn = UI.Button(self.parent, text, math.max(80, #text * 7 + 20), 22, fn, tip)
    btn:SetPoint("TOPRIGHT", self.parent, "TOPLEFT", (self.ox or 0) + self.width - PAD, -(top + 9))
    self.labels[#self.labels + 1] = { text = text, y = top, header = self.header }
    return self:Track(btn, o.dep, o.why)
end

function Layout:Desc(text)
    self.cols = nil
    local fs = FF.Text(self.parent, "small")
    fs:SetPoint("TOPLEFT", (self.ox or 0) + 14, -self.y - 2)
    fs:SetWidth(self.width - 28)
    fs:SetJustifyH("LEFT")
    fs:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    fs:SetText(text)
    self.y = self.y + math.ceil(fs:GetStringHeight()) + 10
    return fs
end

-- o = { tip, dep = function() return enabled end, onChange, indent, icon }
function Layout:Toggle(text, db, key, o)
    o = o or {}
    local fs, control = label(self, text, o)
    local t = UI.Toggle(self.parent, function()
        if o.invert then
            return not db[key]
        end
        return db[key]
    end, function(v)
        if o.invert then
            v = not v or nil
        end
        db[key] = v
        changed(o)
        self:Refresh()
    end, o.tip)
    control(t)
    if o.icon then -- greyed out while the switch is off
        local icon, refresh = o.iconTexture, t.Refresh
        function t:Refresh()
            refresh(self)
            local on = db[key] and true or false
            if o.invert then
                on = not on
            end
            local c = on and C.text or C.muted
            fs:SetTextColor(c[1], c[2], c[3])
            icon:SetDesaturated(not on)
            icon:SetVertexColor(on and 1 or 0.6, on and 1 or 0.6, on and 1 or 0.6)
        end
        t:Refresh()
    end
    self:Track(fs, o.dep, o.why)
    self:Track(t, o.dep, o.why)
    self.toggles[#self.toggles + 1] = { text = text, dep = o.dep, get = function()
        if o.invert then
            return not db[key]
        end
        return db[key]
    end }
    return t
end

function Layout:Slider(text, db, key, min, max, step, o)
    o = o or {}
    local fs, control = label(self, text, o)
    local s = UI.Slider(self.parent, o.width or 180, min, max, step, function()
        return db[key]
    end, function(v)
        db[key] = v
        changed(o)
    end, o.fmt)
    control(s, 52, true) -- room for the value
    self:Track(fs, o.dep, o.why)
    return self:Track(s, o.dep, o.why)
end

function Layout:Select(text, db, key, options, o)
    o = o or {}
    local fs, control = label(self, text, o)
    local d = UI.Dropdown(self.parent, o.width or 180, options, function()
        return db[key]
    end, function(v)
        db[key] = v
        changed(o)
        self:Refresh()
    end)
    control(d, 0, true)
    self:Track(fs, o.dep, o.why)
    return self:Track(d, o.dep, o.why)
end

-- A dropdown with boxes to tick for where something shows (see FF.WHERE;
-- o.sections: another list, such as FF.WHERE_PLACES)
function Layout:Where(text, off, o)
    o = o or {}
    local sections = o.sections or FF.WHERE
    local options = {}
    for _, section in ipairs(sections) do
        options[#options + 1] = { false, FF.Hex(C.muted) .. section.title .. "|r", head = true }
        for _, c in ipairs(section) do
            options[#options + 1] = { c[1], c[2], tick = function() return FF.WhereOn(off, c[1]) end }
        end
    end
    local fs, control = label(self, text, o)
    local d = UI.Dropdown(self.parent, o.width or 180, options, function()
        return FF.WhereText(off, sections)
    end, function(key)
        local turnOn = not FF.WhereOn(off, key)
        for _, k in ipairs(FF.WhereKeys(key)) do
            off[k] = (not turnOn) or nil
        end
        changed(o)
    end)
    d.text:SetWordWrap(false)
    control(d, 0, true)
    self:Track(fs, o.dep, o.why)
    return self:Track(d, o.dep, o.why)
end

function Layout:Input(text, db, key, o)
    o = o or {}
    local h = o.lines and (o.lines * 15 + 8) or 20
    local fs, control = label(self, text, o, math.max(ROW, Big(h) + 6))
    local box = UI.Input(self.parent, o.width or 220, h, function()
        if o.get then
            return o.get()
        end
        return db[key]
    end, function(v)
        if o.set then
            o.set(v)
        else
            db[key] = o.number and tonumber(v) or v
        end
        changed(o)
        self:Refresh()
    end, o.lines ~= nil)
    control(box, 0, not o.lines)
    self:Track(fs, o.dep, o.why)
    return self:Track(box, o.dep, o.why)
end

-- o.alpha: it has an opacity too. o.reset: a button that puts the default back.
function Layout:Color(text, db, key, default, o)
    o = o or {}
    local fs, control = label(self, text, o)
    local c = UI.Color(self.parent, function()
        local v = db[key] or default
        return { r = v.r, g = v.g, b = v.b, a = o.alpha and (v.a or default.a or 1) or nil }
    end, function(v)
        db[key] = v
        changed(o)
    end)
    local reset = o.reset and UI.Button(self.parent, "Reset", 50, 18, function()
        db[key] = { r = default.r, g = default.g, b = default.b, a = default.a }
        changed(o)
        self:Refresh()
    end)
    control(c, reset and reset:GetWidth() + 8 or 0)
    if reset then
        reset:SetPoint("LEFT", c, "RIGHT", 8, 0)
        self:Track(reset, o.dep, o.why)
    end
    self:Track(fs, o.dep, o.why)
    return self:Track(c, o.dep, o.why)
end

-- buttons = { { "Text", fn, tip }, ... }
function Layout:Buttons(buttons, o)
    o = o or {}
    local x, y, room
    if self.cols then
        x, y, room = self:Row()
        y = y + 2
    else
        x, y, room = (self.ox or 0) + PAD, self:Take(34), (self.width or 0) - 2 * PAD
    end
    -- a row that would run past the card shrinks its buttons to fit
    local widths, total = {}, 0
    for i, b in ipairs(buttons) do
        widths[i] = Big(math.max(80, #b[1] * 7 + 20))
        total = total + widths[i] + (i > 1 and 6 or 0)
    end
    local scale = (room > 0 and total > room) and (room - 6 * (#buttons - 1)) / (total - 6 * (#buttons - 1)) or 1
    if o.center then
        x = x + math.floor(math.max(0, room - total) / 2)
    elseif self.cols then -- right side of the column
        x = x + math.max(0, room - total)
    end
    local pinned -- o.bottom, in a card of a pair: centred in the room under it
    if o.bottom and self.pair and self.cardTop then
        pinned = {}
        self.pendingPins = pinned
    end
    for i, b in ipairs(buttons) do
        local w = math.max(40, math.floor(widths[i] * scale))
        local btn = UI.Button(self.parent, b[1], w, 22, b[2], b[3])
        btn:SetWidth(w) -- already enlarged
        btn:SetPoint("TOPLEFT", x, y - 4)
        if pinned then
            pinned[#pinned + 1] = { btn = btn, x = x, top = -y }
        end
        x = x + w + 6
        self.labels[#self.labels + 1] = { text = b[1], y = -y, header = self.header }
        self:Track(btn, o.dep, o.why)
    end
end

-- Free-form block: fn(frame, width) returns its height
function Layout:Custom(height, fn)
    self.cols = nil
    local y = self:Take(height)
    local f = CreateFrame("Frame", nil, self.parent)
    f:SetPoint("TOPLEFT", self.ox or 0, y)
    f:SetSize(self.width, height)
    fn(f, self.width)
    return f
end

-- "Show the title bar" for a list window. getWin returns the window (or nil).
function Layout:TitleToggle(db, getWin, o)
    o = o or {}
    return self:Toggle("Show the title bar", db, "showTitle", { dep = o.dep, indent = o.indent,
        tip = "Without it, drag the window by its rows", onChange = function()
            local w = getWin()
            if w then
                w:SetTitleShown(db.showTitle)
            end
        end })
end

function Layout:Space(h)
    self.y = self.y + (h or 8)
end

-- Border, zoom and count text of a click-to-use bar button (b.tex, b.count),
-- from settings named <prefix>Border, <prefix>BorderColor, <prefix>BorderStyle,
-- <prefix>Zoom, <prefix>Outline, <prefix>Font, <prefix>TextSize,
-- <prefix>TextColor, <prefix>TextAnchor, <prefix>TextX, <prefix>TextY.
-- The Consumes and Protection Potions bars share it.
function FF.StyleBarButton(b, o, p)
    -- border: bw px round the icon, plain colour or a border texture
    local bw = o[p .. "Border"]
    local bc = o[p .. "BorderColor"]
    bc = bc and { bc.r, bc.g, bc.b, bc.a or 1 } or FF.C.border
    for _, e in ipairs(b.ffEdges or {}) do
        e:Hide()
    end
    local file = bw > 0 and FF.BorderPath(o[p .. "BorderStyle"])
    FF.SetBg(b, bw > 0 and not file and bc or { 0, 0, 0, 0 })
    if file then
        b.edge = b.edge or CreateFrame("Frame", nil, b, "BackdropTemplate")
        b.edge:SetAllPoints()
        b.edge:SetFrameLevel(b:GetFrameLevel() + 2)
        b.edge:SetBackdrop({ edgeFile = file, edgeSize = bw })
        b.edge:SetBackdropBorderColor(bc[1], bc[2], bc[3], bc[4] or 1)
        b.edge:Show()
    elseif b.edge then
        b.edge:Hide()
    end
    b.tex:ClearAllPoints()
    b.tex:SetPoint("TOPLEFT", bw, -bw)
    b.tex:SetPoint("BOTTOMRIGHT", -bw, bw)
    local crop = 0.08 + (o[p .. "Zoom"] or 0) / 100 * 0.42 -- 0.08 hides the game's own frame
    b.tex:SetTexCoord(crop, 1 - crop, crop, 1 - crop)
    -- the count
    local ol = o[p .. "Outline"]
    b.count:ClearAllPoints()
    b.count:SetPoint(o[p .. "TextAnchor"], o[p .. "TextX"], o[p .. "TextY"])
    local plain = (ol == "thick" or ol == "thickslug") and "THICKOUTLINE"
        or (ol == "outline" or ol == "slug") and "OUTLINE" or ""
    local flags = plain
    if ol == "slug" or ol == "thickslug" then -- smooth outline
        flags = plain .. ", SLUG"
        local E = EllesmereUI
        if E and type(E.SlugFlag) == "function" then
            local found, flag = pcall(E.SlugFlag, flags)
            flags = found and type(flag) == "string" and flag or flags
        end
    end
    local path = FF.FontPath(o[p .. "Font"])
    local ok, set = pcall(b.count.SetFont, b.count, path, o[p .. "TextSize"], flags)
    if not ok or set == false then -- no slug here: the plain outline
        ok, set = pcall(b.count.SetFont, b.count, path, o[p .. "TextSize"], plain)
    end
    if not ok or set == false then -- a font that's gone: FF's own
        b.count:SetFont(FF.FONT, o[p .. "TextSize"], plain)
    end
    local tc = o[p .. "TextColor"] or { r = 1, g = 1, b = 1, a = 1 }
    b.count:SetTextColor(tc.r, tc.g, tc.b, tc.a or 1)
    b.count:SetShadowColor(0, 0, 0, 1)
    b.count:SetShadowOffset(ol == "shadow" and 1 or 0, ol == "shadow" and -1 or 0)
end
