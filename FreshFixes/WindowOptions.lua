local _, FF = ...
local UI, C = FF.UI, FF.C

-- "Options" in the foot of the settings window: the window's font, size and
-- text outline. The same for every character and profile (FF.core._font,
-- _scale and _outline).
local POP_W, ROW_H, PAD = 290, 36, 8
local OUTLINES = { { "shadow", "Shadow" }, { "outline", "Outline" }, { "thick", "Thick" }, { "none", "None" } }

local function scaleNow()
    return FF.core._scale or 100
end

-- The size slider ------------------------------------------------------------
local MIN, MAX = 70, 150
local PRESETS = { 90, 100, 110, 125 }
local pop

local function buildScalePop(win)
    local W, IN, TRACK = 264, 16, 232
    local p = CreateFrame("Frame", nil, UIParent)
    p.ffBig = true -- larger fonts, like the window
    p:SetFrameStrata("FULLSCREEN_DIALOG")
    p:SetSize(W, 118)
    p:EnableMouse(true)
    p:EnableMouseWheel(true)
    p:SetClampedToScreen(true)
    p:Hide()
    FF.Skin(p, "card")
    local label = FF.Text(p)
    label:SetPoint("TOPLEFT", IN, -14)
    label:SetText("Scale")
    label:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    local value = FF.Text(p)
    local texts = { label, value }
    value:SetPoint("TOPRIGHT", -IN, -14)

    local hit = CreateFrame("Frame", nil, p)
    hit:SetPoint("TOPLEFT", IN, -38)
    hit:SetSize(TRACK, 24)
    hit:EnableMouse(true)
    local track = hit:CreateTexture(nil, "ARTWORK")
    track:SetPoint("LEFT")
    track:SetPoint("RIGHT")
    track:SetHeight(4)
    track:SetColorTexture(C.border[1], C.border[2], C.border[3], 1)
    local fill = hit:CreateTexture(nil, "ARTWORK", nil, 1)
    fill:SetPoint("LEFT")
    fill:SetHeight(4)
    fill:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 1)
    local tick = hit:CreateTexture(nil, "ARTWORK") -- where 100% is
    tick:SetSize(1, 5)
    tick:SetPoint("TOP", hit, "TOPLEFT", TRACK * (100 - MIN) / (MAX - MIN), -18)
    tick:SetColorTexture(C.muted[1], C.muted[2], C.muted[3], 1)
    local knob = hit:CreateTexture(nil, "OVERLAY", nil, 1)
    knob:SetTexture(FF.MEDIA .. "disc")
    knob:SetSize(16, 16)
    local halo = hit:CreateTexture(nil, "OVERLAY", nil, 0)
    halo:SetTexture(FF.MEDIA .. "disc")
    halo:SetSize(26, 26)
    halo:SetPoint("CENTER", knob)
    halo:SetVertexColor(C.accent[1], C.accent[2], C.accent[3], 0.2)

    local chips = {}
    local function show(v)
        p.cur = math.floor(v + 0.5)
        local x = TRACK * (v - MIN) / (MAX - MIN)
        fill:SetWidth(math.max(1, x))
        knob:ClearAllPoints()
        knob:SetPoint("CENTER", hit, "LEFT", x, 0)
        value:SetText(p.cur .. "%")
        for _, c in ipairs(chips) do
            c:Paint()
        end
    end
    local function snap(v)
        return math.max(MIN, math.min(MAX, math.floor(v + 0.5)))
    end
    local function underMouse()
        local x = GetCursorPosition() / hit:GetEffectiveScale()
        return MIN + math.max(0, math.min(1, (x - hit:GetLeft()) / TRACK)) * (MAX - MIN)
    end
    -- Opens under its row, then holds still: the same place and size on screen
    -- until it closes, whatever the window does behind it.
    local function place()
        p:SetScale(UI.BaseScale() / UIParent:GetEffectiveScale())
        p:ClearAllPoints()
        p:SetPoint("TOPRIGHT", p.owner, "BOTTOMRIGHT", 0, -4)
        local l, t = p:GetLeft(), p:GetTop()
        if l and t then
            p:ClearAllPoints()
            p:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", l, t)
        end
        -- its own fonts, as the window's change size with it
        local file, _, flags = FF.FontsFor(p).normal:GetFont()
        if file then
            for _, fs in ipairs(texts) do
                fs:SetFont(file, 14, flags)
            end
        end
    end
    -- The window glides to the new size; fonts and the saved size follow once
    -- it gets there.
    local function finish()
        local v = snap(p.goal)
        p.goal, p.live = nil, nil
        FF.core._scale = v ~= 100 and v or nil
        UI.ApplyScale()
        show(v)
        p.changed()
    end
    local function glide(v)
        p.live = p.live or scaleNow()
        p.goal = v
    end
    local function to(v)
        v = snap(v)
        show(v)
        glide(v)
    end
    p:SetScript("OnUpdate", function(self, dt)
        if not self.owner:IsVisible() then
            self:Hide()
            return
        end
        if self.drag then
            local v = underMouse()
            show(v)
            glide(v)
        end
        if self.goal then
            local v = self.live + (self.goal - self.live) * math.min(1, dt * 14)
            if math.abs(self.goal - v) < 0.03 then
                v = self.goal
            end
            self.live = v
            FF.core._scale = v
            UI.ApplyScale(true)
            if v == self.goal and not self.drag then
                finish()
            end
        end
    end)
    hit:SetScript("OnMouseDown", function()
        p.drag = true
    end)
    hit:SetScript("OnMouseUp", function()
        if p.drag then
            p.drag = nil
            to(underMouse())
        end
    end)
    p:SetScript("OnMouseWheel", function(_, d)
        to((p.goal or scaleNow()) + d)
    end)

    local gap = 6
    local w = (TRACK - gap * (#PRESETS - 1)) / #PRESETS
    for i, v in ipairs(PRESETS) do
        local c = CreateFrame("Button", nil, p)
        c:SetSize(w, 26)
        c:SetPoint("TOPLEFT", IN + (i - 1) * (w + gap), -76)
        FF.Skin(c, "row")
        c.text = FF.Text(c)
        c.text:SetPoint("CENTER")
        c.text:SetText(v)
        texts[#texts + 1] = c.text
        function c:Paint(hover)
            local on, a = p.cur == v, C.accent
            FF.SetBg(self, on and { a[1] * 0.6, a[2] * 0.6, a[3] * 0.6, 1 } or hover and C.hover or C.row)
            FF.SetBorder(self, (on or hover) and a or C.border)
        end
        c:SetScript("OnEnter", function(self) self:Paint(true) end)
        c:SetScript("OnLeave", function(self) self:Paint() end)
        c:SetScript("OnClick", function() to(v) end)
        chips[i] = c
    end

    -- the window goes a little darker meanwhile
    local dim = CreateFrame("Frame", nil, win)
    dim:SetFrameStrata("FULLSCREEN")
    dim:SetAllPoints(win)
    dim:EnableMouse(false)
    local dark = dim:CreateTexture(nil, "BACKGROUND")
    dark:SetAllPoints()
    dark:SetColorTexture(0, 0, 0, 0.35)
    dim:Hide()
    p:SetScript("OnShow", function(self)
        self:RegisterEvent("GLOBAL_MOUSE_DOWN")
        dim:Show()
    end)
    p:SetScript("OnHide", function(self)
        self:UnregisterEvent("GLOBAL_MOUSE_DOWN")
        dim:Hide()
        self.drag = nil
        if self.goal then -- closed on the way: land on it now
            finish()
        end
    end)
    p:SetScript("OnEvent", function(self)
        if not self:IsMouseOver() and not self.owner:IsMouseOver() then
            self:Hide()
        end
    end)
    function p:Open(owner, changed)
        self.owner, self.changed = owner, changed
        self:Show()
        place()
        show(scaleNow())
    end
    return p
end

local function toggleScale(win, owner, changed)
    pop = pop or buildScalePop(win)
    if pop:IsShown() then
        pop:Hide()
    else
        pop:Open(owner, changed)
    end
end

-- The Options pop-over ---------------------------------------------------------
local function buildPop(win, foot, button)
    -- the page dims behind it; a click there closes it
    local scrim = CreateFrame("Frame", nil, win)
    scrim:SetPoint("TOPLEFT", 1, -(win.titleH + 1))
    scrim:SetPoint("BOTTOMRIGHT", -1, 41)
    scrim:SetFrameLevel(win:GetFrameLevel() + 150)
    scrim:EnableMouse(true)
    scrim:EnableMouseWheel(true)
    scrim:SetScript("OnMouseWheel", function() end) -- the page behind stays put
    scrim:SetScript("OnHide", function(self) self:Hide() end) -- gone when the window reopens
    scrim:Hide()
    local dark = scrim:CreateTexture(nil, "BACKGROUND")
    dark:SetAllPoints()
    dark:SetColorTexture(0, 0, 0, 0.5)
    scrim:SetScript("OnMouseDown", function(self) self:Hide() end)

    local o = CreateFrame("Frame", nil, scrim)
    o:SetFrameLevel(scrim:GetFrameLevel() + 10)
    o:EnableMouse(true)
    o:SetPoint("BOTTOMLEFT", foot, "TOPLEFT", 8, 8)
    FF.Skin(o, "card")
    local cap = FF.Text(o, "small")
    cap:SetPoint("TOPLEFT", PAD + 8, -14)
    cap:SetText("OPTIONS")
    cap:SetTextColor(C.accent[1], C.accent[2], C.accent[3])

    local y, refresh = 36, nil
    local function row(text, tip, onClick)
        local r = CreateFrame("Button", nil, o)
        r:SetSize(POP_W - 2 * PAD, ROW_H)
        r:SetPoint("TOPLEFT", PAD, -y)
        y = y + ROW_H
        FF.Skin(r, "card", false)
        local fs = FF.Text(r)
        fs:SetPoint("LEFT", 8, 0)
        fs:SetText(text)
        local caret = r:CreateTexture(nil, "OVERLAY")
        caret:SetSize(14, 14)
        caret:SetPoint("RIGHT", -6, 0)
        caret:SetTexture(FF.MEDIA .. "caret", nil, nil, "TRILINEAR")
        caret:SetRotation(math.pi / 2) -- pointing right
        caret:SetVertexColor(C.muted[1], C.muted[2], C.muted[3])
        r.value = FF.Text(r)
        r.value:SetPoint("RIGHT", caret, "LEFT", -4, 0)
        r.value:SetPoint("LEFT", fs, "RIGHT", 12, 0)
        r.value:SetJustifyH("RIGHT")
        r.value:SetWordWrap(false)
        r.value:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
        r:SetScript("OnEnter", function(self)
            FF.SetBg(self, C.hover)
            FF.Tip(self, tip)
        end)
        r:SetScript("OnLeave", function(self)
            FF.SetBg(self, C.card)
            FF.HideTip()
        end)
        r:SetScript("OnClick", function(self)
            FF.HideTip()
            onClick(self)
        end)
        return r
    end

    local font = row("Font", "The font of Fresh Fixes' text. Bars and icons on screen change after a reload.", function(self)
        UI.OpenMenu(self, FF.FontChoices(), function(v)
            FF.core._font = v or nil
            FF.ApplyFonts()
            refresh()
        end)
    end)
    local scale = row("Scale", "The size of this window.", function(self)
        toggleScale(win, self, refresh)
    end)
    local outline = row("Outline", "The edge around the text. Click to change.", function()
        local cur, nxt = FF.core._outline or "outline", 1
        for i, x in ipairs(OUTLINES) do
            if x[1] == cur then
                nxt = i % #OUTLINES + 1
            end
        end
        FF.core._outline = OUTLINES[nxt][1]
        FF.ApplyFonts()
        refresh()
    end)
    o:SetSize(POP_W, y + PAD)

    function refresh()
        local pick = FF.core._font or false
        font.value:SetText(tostring(pick))
        for _, f in ipairs(FF.FontChoices()) do
            if f[1] == pick then
                font.value:SetText(f[2])
            end
        end
        scale.value:SetText(math.floor(scaleNow() + 0.5) .. "%")
        for _, x in ipairs(OUTLINES) do
            if x[1] == (FF.core._outline or "outline") then
                outline.value:SetText(x[2])
            end
        end
    end
    scrim:SetScript("OnShow", function()
        refresh()
        button:Paint()
    end)
    scrim:HookScript("OnHide", function()
        button:Paint()
        if pop then
            pop:Hide()
        end
    end)
    -- fades in
    scrim:HookScript("OnShow", function(self)
        self.at = 0
        self:SetAlpha(0)
    end)
    scrim:SetScript("OnUpdate", function(self, dt)
        if self.at < 1 then
            self.at = math.min(1, self.at + dt / 0.18)
            self:SetAlpha(1 - (1 - self.at) ^ 3)
        end
    end)
    return scrim
end

-- The button in the foot that opens it
function FF.AddWindowOptions(win, foot)
    local b = CreateFrame("Button", nil, foot)
    local text = FF.Text(b)
    text:SetPoint("LEFT")
    text:SetText("Options")
    b:SetPoint("LEFT", 16, 0)
    b:SetSize(math.max(60, math.ceil(text:GetStringWidth() or 0) + 4), 30)
    local line = b:CreateTexture(nil, "ARTWORK")
    line:SetPoint("TOPLEFT", text, "BOTTOMLEFT", 0, -3)
    line:SetPoint("TOPRIGHT", text, "BOTTOMRIGHT", 0, -3)
    line:SetHeight(1)
    line:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 1)
    local o
    function b:Paint(hover)
        local open = o and o:IsShown()
        local c = (open or hover) and C.accent or C.text
        text:SetTextColor(c[1], c[2], c[3])
        line:SetShown(open and true or false)
    end
    b:SetScript("OnEnter", function(self) self:Paint(true) end)
    b:SetScript("OnLeave", function(self) self:Paint() end)
    b:SetScript("OnClick", function()
        o = o or buildPop(win, foot, b)
        o:SetShown(not o:IsShown())
    end)
    b:Paint()
end
