local _, FF = ...

-- Shared move mode (/ff move): every frame that restores its position through
-- FF.RestorePosition gets a drag handle, with a screen grid, snapping, arrow-key
-- nudges and exact placement. Positions save through FF.SavePosition.
-- Handles are plain frames over the real ones; a hidden frame is shown only as
-- a stand-in box (never Show()n). Nothing is moved in combat: entering combat
-- ends move mode (every change is already saved).

local UI, C = FF.UI, FF.C
local frames = setmetatable({}, { __mode = "v" }) -- id -> frame
local skipped = setmetatable({}, { __mode = "v" }) -- dialogs: closed, not moved
local SKIP = { Options = true, TextBox = true }
local defaults, order, handles = {}, {}, {}
local SNAP = 8
local ANCHORS = { "TOPLEFT", "TOP", "TOPRIGHT", "LEFT", "CENTER", "RIGHT", "BOTTOMLEFT", "BOTTOM", "BOTTOMRIGHT" }
local HX = { TOPLEFT = 0, LEFT = 0, BOTTOMLEFT = 0, TOP = 0.5, CENTER = 0.5, BOTTOM = 0.5, TOPRIGHT = 1, RIGHT = 1, BOTTOMRIGHT = 1 }
local HY = { TOPLEFT = 1, TOP = 1, TOPRIGHT = 1, LEFT = 0.5, CENTER = 0.5, RIGHT = 0.5, BOTTOMLEFT = 0, BOTTOM = 0, BOTTOMRIGHT = 0 }
local GRIDS = { { 0, "Grid off" }, { 8, "Grid 8 px" }, { 16, "Grid 16 px" }, { 32, "Grid 32 px" } }

local active, selected, grid, panel, kb
local refreshPanel, makeHandle

-- Physical pixels per UIParent unit, and a frame's scale relative to UIParent.
local function ppu()
    return UIParent:GetEffectiveScale() / PixelUtil.GetPixelToUIUnitFactor()
end
local function ratio(f)
    return f:GetEffectiveScale() / UIParent:GetEffectiveScale()
end

local function label(id, f)
    local t = type(f.title) == "table" and f.title.GetText and f.title:GetText()
    if type(t) == "string" and t ~= "" then
        return (t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
    end
    return (id:gsub("(%l)(%u)", "%1 %2"):gsub("(%u)(%u%l)", "%1 %2"))
end

-- Called by FF.RestorePosition: remember the frame and its default point.
function FF.RegisterMover(f, id, ...)
    if SKIP[id] then
        skipped[id] = f
        return
    end
    if not defaults[id] then
        order[#order + 1] = id
    end
    frames[id] = f
    defaults[id] = { ... }
    if active and not InCombatLockdown() then
        makeHandle(id)
    end
end

local function savedAnchor(id)
    local pos = FF.core.pos and FF.core.pos[id]
    if pos and HX[pos[1]] and pos[1] == pos[2] then
        return pos[1]
    end
    local d = defaults[id]
    return d and HX[d[1]] and d[1] or "CENTER"
end

-- Handle position: anchor point + offset in whole screen pixels from the same
-- point of UIParent. l, b = bottom-left corner in UIParent units.
local function setFromRect(h, l, b)
    local a, k = h.anchor, ppu()
    local W, H = UIParent:GetSize()
    h.x = math.floor((l + h.w * HX[a] - W * HX[a]) * k + 0.5)
    h.y = math.floor((b + h.h * HY[a] - H * HY[a]) * k + 0.5)
end

local function placeHandle(h)
    local k = ppu()
    h:ClearAllPoints()
    h:SetPoint(h.anchor, UIParent, h.anchor, h.x / k, h.y / k)
end

local function moveFrame(h)
    local f = frames[h.id]
    if not f or InCombatLockdown() then
        return
    end
    local k, r = ppu(), ratio(f)
    f:ClearAllPoints()
    f:SetPoint(h.anchor, UIParent, h.anchor, h.x / k / r, h.y / k / r)
end

-- Apply and save. Saving only reads the frame's point, so it is safe even when
-- combat has just started (the frame then stays where it was last placed).
local function commit(h)
    if not InCombatLockdown() then
        placeHandle(h)
        moveFrame(h)
    end
    local f = frames[h.id]
    if f then
        FF.SavePosition(f, h.id)
    end
    refreshPanel()
end

-- Read the real frame's size and position into its handle.
local function sync(h)
    local f = frames[h.id]
    local r = ratio(f)
    local w, ht = f:GetSize()
    w, ht = (tonumber(w) or 0) * r, (tonumber(ht) or 0) * r
    h.w, h.h = w >= 4 and w or 120, ht >= 4 and ht or 24
    h:SetSize(h.w, h.h)
    h.anchor = h.anchor or savedAnchor(h.id)
    local l, b = f:GetLeft(), f:GetBottom()
    if l and b then
        l, b = l * r, b * r
    else
        -- not laid out yet: put the handle at the frame's own point
        local p, _, rp, x, y = f:GetPoint(1)
        h:ClearAllPoints()
        h:SetPoint(p or "CENTER", UIParent, rp or p or "CENTER", (x or 0) * r, (y or 0) * r)
        l, b = h:GetLeft(), h:GetBottom()
    end
    setFromRect(h, l or 0, b or 0)
    placeHandle(h)
end

local function setSelected(h)
    if selected then
        FF.SetBorder(selected, C.accent)
        selected:SetFrameLevel(50)
    end
    selected = h
    if h then
        FF.SetBorder(h, C.warn)
        h:SetFrameLevel(60)
    end
    refreshPanel()
end

-- Snapping -------------------------------------------------------------------
-- v = low edge, size = length; tests low / middle / high edge against targets
-- and the grid (drawn outward from the screen centre). Returns the new low edge.
local function snapAxis(v, size, targets, step, centre)
    local best, bestD
    for i = 0, 2 do
        local e = v + size * i / 2
        for _, t in ipairs(targets) do
            local d = math.abs(t - e)
            if d <= SNAP and (not bestD or d < bestD) then
                best, bestD = t - e, d
            end
        end
        if step then
            local g = centre + math.floor((e - centre) / step + 0.5) * step
            local d = math.abs(g - e)
            if d <= SNAP and (not bestD or d < bestD) then
                best, bestD = g - e, d
            end
        end
    end
    return best and v + best or v
end

local function gridStep()
    local g = tonumber(FF.core.moveGrid or 16) or 0
    return g > 0 and g / ppu() or nil
end

local function cursor()
    local x, y = GetCursorPosition()
    local s = UIParent:GetEffectiveScale()
    return x / s, y / s
end

local function dragUpdate(h)
    if InCombatLockdown() then
        h:SetScript("OnUpdate", nil)
        return
    end
    local cx, cy = cursor()
    local l, b = cx - h.dx, cy - h.dy
    if not IsShiftKeyDown() then
        local W, H = UIParent:GetSize()
        local step = gridStep()
        l = snapAxis(l, h.w, h.tx, step, W / 2)
        b = snapAxis(b, h.h, h.ty, step, H / 2)
    end
    local ox, oy = h.x, h.y
    setFromRect(h, l, b)
    if h.x ~= ox or h.y ~= oy then
        placeHandle(h)
        moveFrame(h)
        refreshPanel()
    end
end

local function onMouseDown(h, button)
    if button ~= "LeftButton" or InCombatLockdown() then
        return
    end
    setSelected(h)
    local cx, cy = cursor()
    h.dx, h.dy = cx - (h:GetLeft() or cx), cy - (h:GetBottom() or cy)
    local W, H = UIParent:GetSize()
    h.tx, h.ty = { 0, W / 2, W }, { 0, H / 2, H }
    for _, o in pairs(handles) do
        if o ~= h and o:IsShown() and o:GetLeft() then
            local l, b, w, ht = o:GetRect()
            h.tx[#h.tx + 1], h.tx[#h.tx + 2], h.tx[#h.tx + 3] = l, l + w / 2, l + w
            h.ty[#h.ty + 1], h.ty[#h.ty + 2], h.ty[#h.ty + 3] = b, b + ht / 2, b + ht
        end
    end
    h.dragging = true
    h:SetScript("OnUpdate", dragUpdate)
end

local function onMouseUp(h)
    h:SetScript("OnUpdate", nil)
    if h.dragging then
        h.dragging = nil
        commit(h)
    end
end

function makeHandle(id)
    local f = frames[id]
    local h = handles[id]
    if not h then
        h = CreateFrame("Frame", nil, UIParent)
        h.id = id
        h:SetFrameStrata("DIALOG")
        h:SetFrameLevel(50)
        h:EnableMouse(true)
        FF.Skin(h, "bg", C.accent)
        h.text = FF.Text(h, "small")
        h.text:SetPoint("CENTER")
        h:SetScript("OnMouseDown", onMouseDown)
        h:SetScript("OnMouseUp", onMouseUp)
        handles[id] = h
    end
    if not f then
        h:Hide()
        return
    end
    local shown = f:IsShown()
    local c = shown and C.accent or C.muted
    FF.SetBg(h, { c[1], c[2], c[3], shown and 0.3 or 0.2 })
    h.text:SetText(label(id, f) .. (shown and "" or "\n" .. FF.Hex(C.muted) .. "(hidden)|r"))
    h.anchor = nil
    sync(h)
    h:Show()
end

-- Grid -----------------------------------------------------------------------
local function drawGrid()
    if not grid then
        grid = CreateFrame("Frame", nil, UIParent)
        grid:SetAllPoints(UIParent)
        grid:SetFrameStrata("BACKGROUND")
        grid.shade = grid:CreateTexture(nil, "BACKGROUND", nil, -8)
        grid.shade:SetAllPoints()
        grid.shade:SetColorTexture(0, 0, 0, 0.25)
        grid.lines = {}
    end
    local n = 0
    local function line(vertical, off, centre)
        n = n + 1
        local t = grid.lines[n] or grid:CreateTexture(nil, "BACKGROUND")
        grid.lines[n] = t
        t:ClearAllPoints()
        local c = centre and C.accent or C.text
        t:SetColorTexture(c[1], c[2], c[3], centre and 0.8 or 0.12)
        if vertical then
            t:SetPoint("TOP", grid, "TOP", off, 0)
            t:SetPoint("BOTTOM", grid, "BOTTOM", off, 0)
            PixelUtil.SetWidth(t, 1, 1)
        else
            t:SetPoint("LEFT", grid, "LEFT", 0, off)
            t:SetPoint("RIGHT", grid, "RIGHT", 0, off)
            PixelUtil.SetHeight(t, 1, 1)
        end
        t:Show()
    end
    local W, H = UIParent:GetSize()
    local step = gridStep()
    if step then
        for i = step, W / 2, step do
            line(true, i)
            line(true, -i)
        end
        for i = step, H / 2, step do
            line(false, i)
            line(false, -i)
        end
    end
    line(true, 0, true)
    line(false, 0, true)
    for i = n + 1, #grid.lines do
        grid.lines[i]:Hide()
    end
end

-- Panel ----------------------------------------------------------------------
local function buildPanel()
    panel = CreateFrame("Frame", nil, UIParent)
    panel:SetFrameStrata("DIALOG")
    panel:SetFrameLevel(100)
    panel:SetSize(420, 86)
    panel:SetPoint("TOP", 0, -80)
    panel:SetClampedToScreen(true)
    FF.Skin(panel, "panel", C.accent)
    panel:EnableMouse(true)
    panel:SetMovable(true)
    panel:RegisterForDrag("LeftButton")
    panel:SetScript("OnDragStart", panel.StartMoving)
    panel:SetScript("OnDragStop", panel.StopMovingOrSizing)

    panel.title = FF.Text(panel, "header")
    panel.title:SetPoint("TOPLEFT", 10, -8)
    panel.title:SetPoint("RIGHT", -10, 0)
    panel.title:SetJustifyH("LEFT")
    local hint = FF.Text(panel, "small")
    hint:SetPoint("BOTTOMLEFT", 10, 8)
    hint:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    hint:SetText("Drag to move (Shift: no snapping). Arrows nudge 1 px, Shift 10 px. Esc: done.")

    local anchorOpts = {}
    for i, a in ipairs(ANCHORS) do
        anchorOpts[i] = { a, a }
    end
    panel.anchor = UI.Dropdown(panel, 110, anchorOpts, function()
        return selected and selected.anchor or "CENTER"
    end, function(a)
        local h = selected
        if h and HX[a] and h:GetLeft() then
            local l, b = h:GetLeft(), h:GetBottom()
            h.anchor = a
            setFromRect(h, l, b)
            commit(h)
        end
    end)
    panel.anchor:SetPoint("TOPLEFT", 10, -30)

    local function coord(key, text, x)
        local lbl = FF.Text(panel, "small")
        lbl:SetPoint("TOPLEFT", x, -34)
        lbl:SetText(text)
        local box = UI.Input(panel, 56, 20, function()
            return selected and selected[key] or ""
        end, function(v)
            local n = tonumber(v)
            if selected and n then
                selected[key] = math.floor(n + 0.5)
                commit(selected)
            end
        end)
        box:SetPoint("LEFT", lbl, "RIGHT", 4, 0)
        return box, lbl
    end
    panel.x, panel.xl = coord("x", "X", 130)
    panel.y, panel.yl = coord("y", "Y", 210)

    panel.done = UI.Button(panel, "Done", 60, 20, function()
        FF.MoveMode(false)
    end)
    panel.done:SetPoint("TOPRIGHT", -10, -30)
    panel.reset = UI.Button(panel, "Reset", 60, 20, function()
        local h = selected
        local f = h and frames[h.id]
        if not f or InCombatLockdown() then
            return
        end
        local d = defaults[h.id]
        f:ClearAllPoints()
        if d and d[1] then
            f:SetPoint(unpack(d))
        else
            f:SetPoint("CENTER")
        end
        if FF.core.pos then
            FF.core.pos[h.id] = nil
        end
        if f.ffSavePos then
            f:ffSavePos()
        end
        h.anchor = nil
        sync(h)
        refreshPanel()
    end, "Back to this frame's default position")
    panel.reset:SetPoint("RIGHT", panel.done, "LEFT", -6, 0)
    panel.grid = UI.Dropdown(panel, 90, GRIDS, function()
        return tonumber(FF.core.moveGrid or 16) or 0
    end, function(v)
        FF.core.moveGrid = v
        drawGrid()
    end)
    panel.grid:SetPoint("TOPRIGHT", -10, -8)
end

function refreshPanel()
    if not panel then
        return
    end
    local h = selected
    local f = h and frames[h.id]
    panel.title:SetText(f and label(h.id, f) or (FF.Hex(C.muted) .. "Click a frame to select it|r"))
    for _, w in ipairs({ panel.anchor, panel.x, panel.xl, panel.y, panel.yl, panel.reset }) do
        w:SetShown(f ~= nil)
    end
    if f then
        panel.anchor:Refresh()
        panel.x:Refresh()
        panel.y:Refresh()
    end
end

-- Keyboard: only arrows (with a selection) and Esc are taken; all other keys
-- pass through to the game.
local NUDGE = { LEFT = { -1, 0 }, RIGHT = { 1, 0 }, UP = { 0, 1 }, DOWN = { 0, -1 } }
local function onKey(self, key)
    if InCombatLockdown() then
        return
    end
    local n = NUDGE[key]
    if key == "ESCAPE" then
        self:SetPropagateKeyboardInput(false)
        FF.MoveMode(false)
    elseif n and selected then
        self:SetPropagateKeyboardInput(false)
        local d = IsShiftKeyDown() and 10 or 1
        selected.x, selected.y = selected.x + n[1] * d, selected.y + n[2] * d
        commit(selected)
    else
        self:SetPropagateKeyboardInput(true)
    end
end

local function onCombat()
    if active then
        FF.MoveMode(false)
        FF.print("Move mode ended for combat. Positions are saved.")
    end
end

function FF.MoveMode(on)
    if on == nil then
        on = not active
    end
    on = on and true or false
    if on == (active or false) then
        return
    end
    if on and InCombatLockdown() then
        FF.print("Move mode is not available in combat.")
        return
    end
    active = on
    if on then
        for _, f in pairs(skipped) do
            if f:IsShown() then
                f:Hide()
            end
        end
        if not kb then
            kb = CreateFrame("Frame", nil, UIParent)
            kb:EnableKeyboard(true)
            kb:SetScript("OnKeyDown", onKey)
            buildPanel()
        end
        drawGrid()
        grid:Show()
        for _, id in ipairs(order) do
            makeHandle(id)
        end
        kb:SetPropagateKeyboardInput(true)
        kb:Show()
        panel:Show()
        setSelected(nil)
    else
        for _, h in pairs(handles) do
            if h.dragging then
                onMouseUp(h)
            end
            h:SetScript("OnUpdate", nil)
            h:Hide()
        end
        setSelected(nil)
        -- hiding is enough to stop key capture (EnableKeyboard is protected in combat)
        kb:Hide()
        panel:Hide()
        grid:Hide()
    end
    FF.Listen("PLAYER_REGEN_DISABLED", onCombat, on)
end

FF.Command("move", function()
    FF.MoveMode()
end, "drag, snap and nudge every Fresh Fixes frame (Esc or Done to finish)")
