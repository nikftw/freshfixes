local _, FF = ...
local M = FF.Module("ShoutTracker")

-- Battle Shout Tracker (ported from the "(Raid) Battleshout Tracker"
-- ForeverAuras group). For Warriors: a box with a cell per group member who
-- counts; only the names of whoever is missing your Battle Shout show, in
-- combat too. The game hides Battle Shout from addons in combat, so nothing
-- here reads it: an invisible client aura slot for Battle Shout sits at each
-- cell's left edge, the game gives it the cell's width only while that player
-- has the shout, and the name's clip window hangs from its right edge, so the
-- name vanishes whenever they have it.
-- Close gaps: each cell after the first in a line hangs from a second slot on
-- the cell before it, one cell long while that player is missing the shout and
-- none while they have it, so the names move together.
-- Cells (and their slots) are built out of combat, one per unit token; which
-- name is in which cell is worked out out of combat and kept until it ends.
-- Plus the Duration Reminder: a glowing Battle Shout icon, a sound and/or
-- speech before your own shout runs out, timed from your own cast.

FF.Init("ShoutTracker", function()
    local issecret = issecretvalue or function() return false end
    local function Clean(v)
        if v == nil or issecret(v) then
            return nil
        end
        return v
    end

    local db = FF.DB("shouttracker", {
        locked = true,
        combatOnly = false,
        idleAlpha = 100,
        showSelf = true,
        showWarriors = true, showRogues = true, showPaladins = true,
        showHunters = true, showShamans = true, showDruids = true,
        ignore = "",
        rangeCheck = true,
        rangeAlpha = 20,
        growth = "GRID",
        gridDir = "DOWN_LEFT",
        perLine = 5,
        scale = 150,
        cellW = 80,
        cellH = 14,
        closeGaps = true,
        sortBy = "GROUP",
        pad = 1,
        radius = 8,
        strata = "MEDIUM",
        font = false,
        outline = "slug",
        nameSize = 12,
        nameMax = 8,
        nameIcon = "BEFORE",
        classColors = true,
        iconW = 16,
        iconH = 16,
        iconBorder = 0,
        -- Duration Reminder
        reminder = true,
        alertTime = 15,
        alertIcon = true,
        alertSize = 49,
        glow = true,
        glowStyle = "pixel",
        soundAlert = false,
        sound = "None",
        tts = false,
        ttsText = "Battle Shout",
        ttsVoice = 0, -- 0 = the game's own voice
    })
    db.where = db.where or {} -- unticked "Where to show" choices; empty = everywhere
    local function Col(key, r, g, b, a)
        local c = db[key]
        if type(c) == "table" then
            return c.r or r, c.g or g, c.b or b, c.a or a
        end
        return r, g, b, a
    end

    local SHOUT_IDS = { 6673, 5242, 6192, 11549, 11550, 11551, 25289, 2048, 47436 }
    local SHOUT_ICON = 132333
    local BATTLE = 6673
    local GAP_X, GAP_Y = 4, 1
    local CLIP_MARGIN = 40
    local CIRCLE_MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
    local NOLAYOUT = "DisableUntrustedLayoutScriptsTemplate"

    local PARTY = { "player", "party1", "party2", "party3", "party4" }
    local RAID = {}
    for i = 1, 40 do
        RAID[i] = "raid" .. i
    end

    local function Preview()
        return M.previewing or not db.locked
    end

    local function IsWarrior()
        local _, class = UnitClass("player")
        return class == "WARRIOR"
    end

    local function LoadHere()
        return FF.ShowsHere(db.where)
    end

    local function Frame(kind, parent, template)
        local ok, f = pcall(CreateFrame, kind, nil, parent, template)
        if ok and f then
            return f
        end
        return CreateFrame(kind == "AuraContainer" and "Frame" or kind, nil, parent)
    end

    -- Font and outline as picked; Slug where EllesmereUI offers it
    local function SetFont(fs, size)
        local ol = db.outline
        local plain = (ol == "thick" or ol == "thickslug") and "THICKOUTLINE"
            or (ol == "outline" or ol == "slug") and "OUTLINE" or ""
        local flags = plain
        if ol == "slug" or ol == "thickslug" then
            flags = plain .. ", SLUG"
            local E = EllesmereUI
            if E and type(E.SlugFlag) == "function" then
                local found, flag = pcall(E.SlugFlag, flags)
                flags = found and type(flag) == "string" and flag or flags
            end
        end
        local path = FF.FontPath(db.font)
        local ok, set = pcall(fs.SetFont, fs, path, size, flags)
        if not ok or set == false then
            ok, set = pcall(fs.SetFont, fs, path, size, plain)
        end
        if not ok or set == false then
            fs:SetFont(FF.FONT, size, plain)
        end
        fs:SetShadowColor(0, 0, 0, 1)
        fs:SetShadowOffset(ol == "shadow" and 1 or 0, ol == "shadow" and -1 or 0)
    end

    -- ================= Who counts =================
    local ALWAYS = { DEATHKNIGHT = true, MONK = true }
    local OPTIONAL = { WARRIOR = "showWarriors", ROGUE = "showRogues", PALADIN = "showPaladins",
        HUNTER = "showHunters", SHAMAN = "showShamans", DRUID = "showDruids" }
    local function ClassCounts(class)
        if ALWAYS[class] then
            return true
        end
        local key = OPTIONAL[class]
        return key and db[key] and true or false
    end

    local function Ignored(name)
        if not name or issecret(name) then
            return false
        end
        name = name:lower()
        for n in (db.ignore or ""):gmatch("[^%s,]+") do
            if n:lower() == name then
                return true
            end
        end
        return false
    end

    -- ================= The box =================
    -- The background: a rounded rectangle in non-overlapping pieces (a middle
    -- column, two side strips, four masked quarter circles), so a see-through
    -- colour has no darker seams.
    local CORNERS = { "TOPLEFT", "TOPRIGHT", "BOTTOMLEFT", "BOTTOMRIGHT" }
    local function NewBackground(f)
        local bg = { f = f, corners = {}, masks = {} }
        local function Tex()
            return f:CreateTexture(nil, "BACKGROUND", nil, -8)
        end
        bg.mid, bg.left, bg.right = Tex(), Tex(), Tex()
        for i, c in ipairs(CORNERS) do
            local t = Tex()
            local m = f:CreateMaskTexture()
            m:SetTexture(CIRCLE_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
            m:SetPoint(c, f, c, 0, 0)
            t:SetPoint(c, f, c, 0, 0)
            t:AddMaskTexture(m)
            bg.corners[i], bg.masks[i] = t, m
        end
        return bg
    end

    local function SetBackground(bg, w, h)
        local r = math.floor(math.max(0, math.min(db.radius or 0, (w or 0) / 2, (h or 0) / 2)))
        local cr, cg, cb, ca = Col("bg", 0, 0, 0, 0)
        local f = bg.f
        bg.mid:ClearAllPoints()
        bg.mid:SetPoint("TOPLEFT", f, "TOPLEFT", r, 0)
        bg.mid:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -r, 0)
        bg.mid:SetColorTexture(cr, cg, cb, ca)
        local round = r > 0
        for _, t in ipairs({ bg.left, bg.right }) do
            t:ClearAllPoints()
            t:SetShown(round)
            t:SetColorTexture(cr, cg, cb, ca)
        end
        if round then
            bg.left:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -r)
            bg.left:SetPoint("BOTTOMRIGHT", f, "BOTTOMLEFT", r, r)
            bg.right:SetPoint("TOPLEFT", f, "TOPRIGHT", -r, -r)
            bg.right:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, r)
        end
        for i, t in ipairs(bg.corners) do
            t:SetShown(round)
            t:SetSize(math.max(1, r), math.max(1, r))
            t:SetColorTexture(cr, cg, cb, ca)
            bg.masks[i]:SetSize(math.max(1, r * 2), math.max(1, r * 2))
        end
    end

    -- The holder (moved like any FF frame; its size is the scaled box) and the
    -- scaled box in it.
    local holder = CreateFrame("Frame", "FreshFixesShoutTracker", UIParent)
    holder:SetClampedToScreen(true)
    holder:SetMovable(true)
    holder:SetSize(100, 40)
    holder:Hide()
    FF.RestorePosition(holder, "ShoutTracker", "CENTER", UIParent, "CENTER", -232, 69)
    local box = CreateFrame("Frame", nil, holder)
    box:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
    box.back = Frame("Frame", box, NOLAYOUT)
    box.back:SetAllPoints(box)
    box.bg = NewBackground(box.back)
    box.grid = CreateFrame("Frame", nil, box)
    box.grid:SetFrameLevel(box.back:GetFrameLevel() + 2)
    box.ending = Frame("Frame", box, NOLAYOUT)

    -- Unlocked: a title bar to drag it by
    local function DragBar(f, text, id)
        local bar = CreateFrame("Frame", nil, f)
        bar:SetPoint("BOTTOMLEFT", f, "TOPLEFT", 0, 2)
        bar:SetPoint("BOTTOMRIGHT", f, "TOPRIGHT", 0, 2)
        bar:SetHeight(FF.UI.TITLE_H or 18)
        FF.Skin(bar, "panel", false)
        bar.text = FF.Text(bar, "small")
        bar.text:SetPoint("LEFT", 6, 0)
        bar.text:SetText(text)
        bar:EnableMouse(true)
        bar:RegisterForDrag("LeftButton")
        bar:SetScript("OnDragStart", function()
            if not db.locked then
                f:StartMoving()
            end
        end)
        bar:SetScript("OnDragStop", function()
            f:StopMovingOrSizing()
            FF.SavePosition(f, id)
        end)
        bar:Hide()
        return bar
    end
    holder.bar = DragBar(holder, "Battle Shout - drag me", "ShoutTracker")

    -- ================= Cells =================
    -- The game sizes its aura slots only when they're made, so each cell size has
    -- its own set of cells (a new Cell width / height builds a new set, out of combat).
    local sets = {}
    local set, cells
    local CELL_W, CELL_H
    local known, shown = {}, {}
    local sampled = false

    local function UseSet()
        CELL_W, CELL_H = math.floor(db.cellW or 80), math.floor(db.cellH or 14)
        local key = CELL_W .. "x" .. CELL_H
        if set and set.key == key then
            return
        end
        if InCombatLockdown() and set then
            return -- keeps the old size until combat ends
        end
        sets[key] = sets[key] or { key = key, cells = {} }
        for k, other in pairs(sets) do
            if k ~= key then
                for _, c in pairs(other.cells) do
                    c:Hide()
                end
            end
        end
        set = sets[key]
        cells = set.cells
    end

    local function Presence(button)
        button:SetSize(CELL_W + 1, CELL_H)
        button:EnableMouse(false)
        if button.SetMouseClickEnabled then
            button:SetMouseClickEnabled(false)
        end
        if button.SetMouseMotionEnabled then
            button:SetMouseMotionEnabled(false)
        end
        button:SetAlpha(0)
    end

    local function Step(button)
        button:SetSize(CELL_W + GAP_X + 1, CELL_H + GAP_Y + 1)
        button:EnableMouse(false)
        if button.SetMouseClickEnabled then
            button:SetMouseClickEnabled(false)
        end
        if button.SetMouseMotionEnabled then
            button:SetMouseMotionEnabled(false)
        end
        button:SetAlpha(0)
    end

    -- The clip: the full cell for the preview, else from the aura slot's right edge.
    local function AnchorClip(c, open)
        if c.clipOpen == open then
            return
        end
        c.clipOpen = open
        c.clip:ClearAllPoints()
        if open or not c.container then
            c.clip:SetPoint("TOPLEFT", c, "TOPLEFT", 0, CLIP_MARGIN)
        else
            c.clip:SetPoint("TOPLEFT", c.container, "TOPRIGHT", -1, CLIP_MARGIN)
        end
        c.clip:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT", 0, -CLIP_MARGIN)
    end

    local function StepCorner(F)
        return (F.up and "TOP" or "BOTTOM") .. (F.left and "LEFT" or "RIGHT")
    end
    local function PlaceStep(c, corner)
        if not c.step or c.stepCorner == corner then
            return
        end
        c.stepCorner = corner
        c.step:ClearAllPoints()
        c.step:SetPoint(corner, c, corner, 0, 0)
        local setAnchor = c.step.SetFlowLayoutAnchorPoint or c.step.SetAuraLayoutAnchorPoint
        if setAnchor then
            setAnchor(c.step, corner)
        end
    end

    local function AuraSlot(c, unit, ids, group, init, w, h)
        local ok, ac = pcall(CreateFrame, "AuraContainer", nil, c, "CustomAuraContainerTemplate")
        if not (ok and ac and ac.AddAuraGroup) then
            return nil
        end
        ac:SetFrameLevel(c:GetFrameLevel() + 5)
        if not pcall(ac.AddAuraGroup, ac, group, "HELPFUL", {
            maxFrameCount = 1,
            candidateFilters = { includeSpellIDs = ids },
            initializeFrame = init,
            layout = { elementSpacing = 0, elementWidth = w, elementHeight = h },
        }) then
            return nil
        end
        pcall(ac.SetUnit, ac, unit)
        pcall(ac.UpdateAllAuras, ac)
        return ac
    end

    local function MakeCell(unit, ids)
        local c = Frame("Frame", box.grid, NOLAYOUT)
        c:SetSize(CELL_W, CELL_H)
        c.clip = Frame("Frame", c, NOLAYOUT)
        c.clip:SetClipsChildren(true)
        if c.clip.SetRoundLayoutToNearestPixel then
            c.clip:SetRoundLayoutToNearestPixel(true)
        end
        c.clip:EnableMouse(false)
        c.clip:SetFrameLevel(c:GetFrameLevel() + 1)
        c.nameHost = CreateFrame("Frame", nil, c.clip)
        c.nameHost:SetAllPoints(c)
        c.nameHost:EnableMouse(false)
        c.nameHost:SetFrameLevel(c:GetFrameLevel() + 1)
        c.name = c.nameHost:CreateFontString(nil, "OVERLAY")
        c.name:SetJustifyH("LEFT")
        c.name:SetWordWrap(false)
        c.icon = c.nameHost:CreateTexture(nil, "OVERLAY", nil, 1)
        c.icon:SetTexture(SHOUT_ICON)
        c.icon.border = c.nameHost:CreateTexture(nil, "OVERLAY", nil, -1)
        local ac = AuraSlot(c, unit, ids, "shout", Presence, CELL_W + 1, CELL_H)
        if ac then
            ac:SetPoint("TOPLEFT", c, "TOPLEFT", 0, 0)
            local setAnchor = ac.SetFlowLayoutAnchorPoint or ac.SetAuraLayoutAnchorPoint
            if setAnchor then
                setAnchor(ac, "TOPLEFT")
            end
            c.container = ac
        end
        local st = AuraSlot(c, unit, ids, "step", Step, CELL_W + GAP_X + 1, CELL_H + GAP_Y + 1)
        if st then
            c.step = st
            PlaceStep(c, "BOTTOMRIGHT")
        end
        AnchorClip(c, false)
        c:Hide()
        cells[unit] = c
    end

    -- Party cells always; raid cells once in a raid (or previewing). Out of combat only.
    local function Build(raid)
        if set.builtParty and (set.builtRaid or not raid) then
            return true
        end
        if InCombatLockdown() then
            return false
        end
        local ids = {}
        for _, id in ipairs(SHOUT_IDS) do
            ids[id] = true
        end
        if not set.builtParty then
            for _, u in ipairs(PARTY) do
                MakeCell(u, ids)
            end
            set.builtParty = true
        end
        if raid and not set.builtRaid then
            for _, u in ipairs(RAID) do
                MakeCell(u, ids)
            end
            set.builtRaid = true
        end
        return true
    end

    -- ================= Who sits where =================
    local function ReadGroup()
        wipe(known)
        if IsInRaid() then
            for i, unit in ipairs(RAID) do
                if UnitExists(unit) then
                    local name, _, group, _, _, class = GetRaidRosterInfo(i)
                    name, group, class = Clean(name), Clean(group), Clean(class)
                    if name then
                        if Ambiguate then
                            name = Ambiguate(name, "short")
                        end
                        local me = UnitIsUnit(unit, "player")
                        known[unit] = { name = name, class = class, group = group or 9, order = i,
                            me = (not issecret(me)) and me or false }
                    end
                end
            end
        else
            for i, unit in ipairs(PARTY) do
                if UnitExists(unit) then
                    local name = Clean(UnitName(unit))
                    local _, class = UnitClass(unit)
                    class = Clean(class)
                    if name then
                        known[unit] = { name = name, class = class, group = 1, order = i, me = unit == "player" }
                    end
                end
            end
        end
    end

    local function Counts(k)
        if not k then
            return false
        end
        if k.me and not (db.showSelf or not IsInGroup()) then
            return false
        end
        return k.class ~= nil and (k.me or ClassCounts(k.class)) and not Ignored(k.name)
    end

    -- The preview's raid: 40 FakeFresh members in 8 groups, new ones each time
    local sample
    local function Sample()
        if not sample then
            sample = {}
            for i, m in ipairs(FF.FakeRaid(40)) do
                sample[i] = { name = m.name, class = m.class, group = math.floor((i - 1) / 5) + 1 }
            end
        end
        return sample
    end

    local function SortEntries(list)
        local by = db.sortBy
        table.sort(list, function(a, b)
            if by == "CLASS" and (a.class or "") ~= (b.class or "") then
                return (a.class or "") < (b.class or "")
            end
            if by == "NAME" and a.name:lower() ~= b.name:lower() then
                return a.name:lower() < b.name:lower()
            end
            if a.group ~= b.group then
                return a.group < b.group
            end
            return a.order < b.order
        end)
    end

    local function Order(preview)
        wipe(shown)
        sampled = false
        local list = {}
        if preview and not IsInRaid() then
            sampled = true
            wipe(known)
            for i, s in ipairs(Sample()) do
                local unit = RAID[i]
                known[unit] = { name = s.name, class = s.class, group = s.group, order = i }
                if Counts(known[unit]) then
                    list[#list + 1] = { unit = unit, name = s.name, class = s.class, group = s.group, order = i }
                end
            end
        else
            for unit, k in pairs(known) do
                if Counts(k) then
                    list[#list + 1] = { unit = unit, name = k.name, class = k.class, group = k.group, order = k.order }
                end
            end
        end
        SortEntries(list)
        for i, e in ipairs(list) do
            shown[i] = e.unit
        end
    end

    -- ================= Drawing =================
    local function Shorten(name, n)
        if not n or n <= 0 or type(name) ~= "string" then
            return name
        end
        local out, count = {}, 0
        for ch in name:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
            count = count + 1
            if count > n then
                break
            end
            out[count] = ch
        end
        return table.concat(out)
    end

    -- A name in its cell with Battle Shout's icon before or after it.
    local function PlaceName(c, text)
        local fs, icon, cw, ch = c.name, c.icon, CELL_W, CELL_H
        local where = db.nameIcon
        local auto = math.max(6, ch - 4)
        local iw = (db.iconW or 0) > 0 and db.iconW or auto
        local ih = (db.iconH or 0) > 0 and db.iconH or auto
        local b = math.max(0, db.iconBorder or 0)
        local span = iw + 2 * b + 3
        local room = cw - 6 - ((where ~= "NONE") and span or 0)
        local nx = 3 + ((where == "BEFORE") and span or 0)
        fs:ClearAllPoints()
        fs:SetPoint("LEFT", c, "LEFT", nx, 0)
        fs:SetWidth(math.max(1, room))
        fs:SetText(text)
        if where == "NONE" then
            icon:Hide()
            icon.border:Hide()
            return
        end
        local ix = 3 + b
        if where == "AFTER" then
            local w = fs:GetStringWidth()
            w = (type(w) == "number" and not issecret(w)) and math.min(w, room) or room
            ix = nx + w + 3 + b
        end
        local u0, u1, v0, v1 = 0.08, 0.92, 0.08, 0.92
        if iw > ih then
            local cut = 0.84 * (1 - ih / iw) / 2
            v0, v1 = v0 + cut, v1 - cut
        elseif ih > iw then
            local cut = 0.84 * (1 - iw / ih) / 2
            u0, u1 = u0 + cut, u1 - cut
        end
        icon:SetTexCoord(u0, u1, v0, v1)
        icon:SetSize(iw, ih)
        icon:ClearAllPoints()
        icon:SetPoint("LEFT", c, "LEFT", ix, 0)
        icon:Show()
        local bd = icon.border
        bd:ClearAllPoints()
        bd:SetPoint("TOPLEFT", icon, "TOPLEFT", -b, b)
        bd:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", b, -b)
        bd:SetColorTexture(Col("iconBorderColor", 0, 0, 0, 1))
        bd:SetShown(b > 0)
    end

    -- Grow: one line Down / Up / Right / Left, or Grid: Names per line in the
    -- first direction of Grid direction, then a new line in the second.
    local function Flow()
        local F = { perLine = 40 }
        if db.growth == "GRID" then
            local a, b = (db.gridDir or "DOWN_RIGHT"):match("^(%u+)_(%u+)$")
            F.rows = a == "RIGHT" or a == "LEFT"
            F.perLine = math.max(1, db.perLine or 5)
            local v, h = a, b
            if F.rows then
                v, h = b, a
            end
            F.up, F.left = v == "UP", h == "LEFT"
        else
            F.rows = db.growth == "RIGHT" or db.growth == "LEFT"
            F.up, F.left = db.growth == "UP", db.growth == "LEFT"
        end
        return F
    end

    local function GridDims(n, F)
        local lines = math.max(1, math.ceil(n / F.perLine))
        local along = math.min(F.perLine, math.max(1, n))
        if F.rows then
            return along, lines, lines
        end
        return lines, along, lines
    end

    local function CellPos(line, pos, cols, rows, F)
        local col, row = line, pos
        if F.rows then
            col, row = pos, line
        end
        if F.up then
            row = rows - 1 - row
        end
        if F.left then
            col = cols - 1 - col
        end
        return col * (CELL_W + GAP_X), -row * (CELL_H + GAP_Y)
    end

    local function GrowCorner(F)
        return (F.up and "BOTTOM" or "TOP") .. (F.left and "RIGHT" or "LEFT")
    end

    -- Resizes the holder around its growth corner, so the box grows away from it
    local function Resize(w, h, corner)
        local l, t, r, b = holder:GetLeft(), holder:GetTop(), holder:GetRight(), holder:GetBottom()
        if l and t and r and b and not issecret(l) then
            local s = holder:GetEffectiveScale() / UIParent:GetEffectiveScale()
            local x = (corner:find("LEFT") and l or r) * s
            local y = (corner:find("TOP") and t or b) * s
            holder:ClearAllPoints()
            holder:SetPoint(corner, UIParent, "BOTTOMLEFT", x, y)
        end
        holder:SetSize(w, h)
    end

    -- Saved by the corner it grows from: the next login starts from a small box
    function holder:ffSavePos(p, rp, x, y)
        if not p then
            return -- back to the default place
        end
        if not InCombatLockdown() then
            Resize(self:GetWidth(), self:GetHeight(), GrowCorner(Flow()))
            p, _, rp, x, y = self:GetPoint()
        end
        FF.core.pos = FF.core.pos or {}
        FF.core.pos.ShoutTracker = { p, rp, x, y }
    end

    local function Layout(preview)
        local n = #shown
        local F = Flow()
        local cols, rows, lines = GridDims(n, F)
        local pad = db.pad or 1
        local nsz = math.max(6, db.nameSize or 12)
        for _, c in pairs(cells) do
            c:Hide()
        end
        local chain = db.closeGaps and not preview
        local corner = StepCorner(F)
        local last = {}
        local nr, ng, nb = Col("nameColor", 1, 1, 1, 1)
        for k, unit in ipairs(shown) do
            local c, info = cells[unit], known[unit]
            local line, pos = math.floor((k - 1) / F.perLine), (k - 1) % F.perLine
            local prev = chain and last[line]
            PlaceStep(c, corner)
            c:ClearAllPoints()
            if prev and prev.step then
                local p, x, y
                if F.rows then
                    p = (F.up and "TOP" or "BOTTOM") .. (F.left and "RIGHT" or "LEFT")
                    x, y = F.left and (-1 - GAP_X) or (1 + GAP_X), 0
                else
                    p = (F.up and "BOTTOM" or "TOP") .. (F.left and "LEFT" or "RIGHT")
                    x, y = 0, F.up and (1 + GAP_Y) or (-1 - GAP_Y)
                end
                c:SetPoint(p, prev.step, p, x, y)
            else
                c:SetPoint("TOPLEFT", box.grid, "TOPLEFT", CellPos(line, pos, cols, rows, F))
            end
            last[line] = c
            SetFont(c.name, nsz)
            PlaceName(c, Shorten(info.name, db.nameMax or 8))
            local cc = db.classColors and info.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[info.class]
            if cc then
                c.name:SetTextColor(cc.r, cc.g, cc.b)
            else
                c.name:SetTextColor(nr, ng, nb)
            end
            c:Show()
        end
        local gw = cols * CELL_W + (cols - 1) * GAP_X
        local gh = rows * CELL_H + (rows - 1) * GAP_Y
        box.grid:ClearAllPoints()
        box.grid:SetPoint("TOPLEFT", box, "TOPLEFT", pad, -pad)
        box.grid:SetSize(gw, gh)
        local w, h = gw + 2 * pad, gh + 2 * pad
        local scale = (db.scale or 150) / 100
        box:SetSize(w, h)
        box:SetScale(scale)
        SetBackground(box.bg, w, h)
        -- One line with Close gaps: the background ends at the last name.
        local tail = chain and lines == 1 and last[0]
        box.back:ClearAllPoints()
        if tail and tail.step then
            local st = tail.step
            local hs, vs = F.left and "LEFT" or "RIGHT", F.up and "TOP" or "BOTTOM"
            box.ending:ClearAllPoints()
            if not F.rows then
                box.ending:SetSize(w, 1)
                local dx = F.left and -pad or pad
                if F.up then
                    box.ending:SetPoint("BOTTOM" .. hs, st, "BOTTOM" .. hs, dx, 1 + pad)
                    box.back:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 0, 0)
                    box.back:SetPoint("TOPRIGHT", box.ending, "BOTTOMRIGHT", 0, 0)
                else
                    box.ending:SetPoint("TOP" .. hs, st, "TOP" .. hs, dx, -1 - pad)
                    box.back:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
                    box.back:SetPoint("BOTTOMRIGHT", box.ending, "TOPRIGHT", 0, 0)
                end
            else
                box.ending:SetSize(1, h)
                local dy = F.up and pad or -pad
                if F.left then
                    box.ending:SetPoint(vs .. "RIGHT", st, vs .. "RIGHT", -1 - pad, dy)
                    box.back:SetPoint("TOPRIGHT", box, "TOPRIGHT", 0, 0)
                    box.back:SetPoint("BOTTOMLEFT", box.ending, "BOTTOMRIGHT", 0, 0)
                else
                    box.ending:SetPoint(vs .. "LEFT", st, vs .. "LEFT", 1 + pad, dy)
                    box.back:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
                    box.back:SetPoint("BOTTOMRIGHT", box.ending, "BOTTOMLEFT", 0, 0)
                end
            end
        else
            box.back:SetAllPoints(box)
        end
        Resize(math.max(1, w * scale), math.max(1, h * scale), GrowCorner(F))
        local saved = FF.core.pos and FF.core.pos.ShoutTracker
        if saved and saved[1] ~= GrowCorner(F) then
            FF.SavePosition(holder, "ShoutTracker") -- the grow direction changed
        end
    end

    -- Range (out of combat): Mistletoe reaches 20 yards, the same as Battle
    -- Shout. The game blocks this check on friendly players in combat.
    local RANGE_ITEM = 21519
    if C_Item and C_Item.RequestLoadItemDataByID then
        C_Item.RequestLoadItemDataByID(RANGE_ITEM)
    end
    local function OutOfRange(unit)
        if not db.rangeCheck or InCombatLockdown() then
            return false
        end
        if unit == "player" then
            return false
        end
        local me = UnitIsUnit(unit, "player")
        if not issecret(me) and me then
            return false
        end
        if not (C_Item and C_Item.IsItemInRange) then
            return false
        end
        local r = C_Item.IsItemInRange(RANGE_ITEM, unit)
        if issecret(r) then
            return false
        end
        if r == nil then
            -- too far for the game to check (another zone, out of sight)
            local vis = UnitIsVisible(unit)
            if vis == nil or issecret(vis) then
                return true
            end
            return not vis
        end
        return r == false
    end

    local function Assistable(unit)
        local can = UnitCanAssist("player", unit)
        return not (not issecret(can) and can == false)
    end

    local function UpdateList()
        UseSet()
        local preview = Preview()
        local raid = IsInRaid()
        local combat = UnitAffectingCombat("player")
        if issecret(combat) then
            combat = InCombatLockdown()
        end
        local want = preview or (IsWarrior() and LoadHere()
            and not UnitIsDeadOrGhost("player") and (not db.combatOnly or combat))
        if not want or not Build(raid or preview) then
            holder:Hide()
            return
        end
        if not InCombatLockdown() then
            ReadGroup()
            Order(preview)
            Layout(preview)
        elseif sampled and not preview then
            holder:Hide()
            return
        end
        if #shown == 0 then
            holder:Hide()
            return
        end
        for _, unit in ipairs(shown) do
            local c = cells[unit]
            AnchorClip(c, sampled)
            if sampled then
                c:SetAlpha(1)
            elseif not UnitExists(unit) or not Assistable(unit) then
                c:SetAlpha(0)
            else
                local dead = UnitIsDeadOrGhost(unit)
                local online = UnitIsConnected(unit)
                if issecret(dead) then
                    dead = false
                end
                if issecret(online) then
                    online = true
                end
                local al = (dead or not online) and 0.4 or 1
                if al == 1 and OutOfRange(unit) then
                    al = (db.rangeAlpha or 40) / 100
                end
                c:SetAlpha(al)
            end
        end
        holder:SetAlpha((combat or preview) and 1 or (db.idleAlpha or 100) / 100)
        holder:SetFrameStrata(db.strata or "MEDIUM")
        holder:Show()
    end

    -- ================= Duration Reminder =================
    -- When you shouted (the game still says so in combat), so when it runs out:
    -- 3 minutes, every rank (wowhead.com/forever; Booming Voice only adds area).
    -- Out of combat, your own buff's real end time when the game shows it.
    local SHOUT_TIME = 180
    local myEnd, alerted
    local castAt = 0

    local function ShoutName()
        return C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(BATTLE) or "Battle Shout"
    end
    local function ReadOwnShout()
        if not (C_UnitAuras and C_UnitAuras.GetAuraDataBySpellName) or GetTime() - castAt < 1 then
            return -- (just shouted: the old buff may still be listed)
        end
        if C_Secrets and C_Secrets.ShouldAurasBeSecret then
            local r = C_Secrets.ShouldAurasBeSecret()
            if issecret(r) or r then
                return
            end
        end
        local aura = C_UnitAuras.GetAuraDataBySpellName("player", ShoutName(), "HELPFUL")
        if issecret(aura) then
            return
        end
        if not aura then
            if myEnd and myEnd > GetTime() then -- lost early (died, clicked off)
                myEnd, alerted = GetTime(), false
            end
            return
        end
        local exp = aura.expirationTime
        if type(exp) == "number" and not issecret(exp) and exp > 0 then
            if not myEnd or math.abs(exp - myEnd) > 1 then
                alerted = false
            end
            myEnd = exp
        end
    end

    local function RebuffDue()
        return myEnd ~= nil and (myEnd - GetTime()) <= (db.alertTime or 15)
    end

    -- Time to warn: icon, sound and speech alike
    local function Due()
        local combat = UnitAffectingCombat("player")
        if issecret(combat) then
            combat = InCombatLockdown()
        end
        return IsWarrior() and LoadHere() and not UnitIsDeadOrGhost("player")
            and (not db.combatOnly or combat) and RebuffDue()
    end

    -- Buff Reminders: does this one warn before the shout runs out?
    function M.Reminds()
        return db.reminder and (db.alertIcon or db.soundAlert or db.tts) and not db.combatOnly and LoadHere()
    end

    local function LSM()
        return LibStub and LibStub("LibSharedMedia-3.0", true)
    end

    local function PlaySound()
        local s = db.sound
        if s == nil or s == "" or s == "None" then
            return
        end
        if s == "RAID_WARNING" then
            _G.PlaySound(SOUNDKIT.RAID_WARNING, "Master")
            return
        end
        if s:find("[\\/]") then
            PlaySoundFile(s, "Master")
            return
        end
        local lib = LSM()
        local path = lib and lib:Fetch("sound", s, true)
        if path then
            PlaySoundFile(path, "Master")
        end
    end

    -- Text to speech: the voice picked (0 = the game's own, from Options >
    -- Accessibility > Text to Speech), at the game's speech rate and volume.
    local function Voices()
        local v = C_VoiceChat and C_VoiceChat.GetTtsVoices and C_VoiceChat.GetTtsVoices()
        return type(v) == "table" and v or {}
    end
    local function VoiceID()
        for _, v in ipairs(Voices()) do
            if v.voiceID == db.ttsVoice and db.ttsVoice ~= 0 then
                return v.voiceID
            end
        end
        local own = TextToSpeech_GetSelectedVoice and Enum and Enum.TtsVoiceType
            and TextToSpeech_GetSelectedVoice(Enum.TtsVoiceType.Standard)
        return own and own.voiceID or 0
    end
    local function Say()
        local text = db.ttsText
        if type(text) ~= "string" or text == "" then
            text = "Battle Shout"
        end
        if not (C_VoiceChat and C_VoiceChat.SpeakText and C_TTSSettings) then
            return
        end
        pcall(C_VoiceChat.SpeakText, VoiceID(), text, C_TTSSettings.GetSpeechRate(), C_TTSSettings.GetSpeechVolume(), false)
    end

    local function CheckAlert()
        if not (IsWarrior() and LoadHere()) then
            return
        end
        if not InCombatLockdown() then
            ReadOwnShout()
        end
        if db.reminder and not alerted and Due() then
            alerted = true
            if db.soundAlert then
                PlaySound()
            end
            if db.tts then
                Say()
            end
        end
    end

    -- The icon, moved on its own
    local alert = CreateFrame("Frame", "FreshFixesShoutReminder", UIParent)
    alert:SetSize(db.alertSize, db.alertSize)
    alert:SetClampedToScreen(true)
    alert:SetMovable(true)
    alert:Hide()
    FF.RestorePosition(alert, "ShoutReminder", "CENTER", UIParent, "CENTER", -242, -105)
    alert.icon = alert:CreateTexture(nil, "ARTWORK")
    alert.icon:SetAllPoints(alert)
    alert.icon:SetTexture(SHOUT_ICON)
    alert.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    alert.glowHost = CreateFrame("Frame", nil, alert)
    alert.glowHost:SetAllPoints(alert)
    alert.glowHost:EnableMouse(false)
    alert.bar = DragBar(alert, "Shout reminder", "ShoutReminder")

    -- Our own glow when neither EllesmereUI nor LibCustomGlow is around: a
    -- pulsing gold edge
    local function OwnGlow(host)
        if host.ownGlow then
            return host.ownGlow
        end
        local g = CreateFrame("Frame", nil, host)
        g:SetPoint("TOPLEFT", -3, 3)
        g:SetPoint("BOTTOMRIGHT", 3, -3)
        g.edges = {}
        for i, side in ipairs({ { "TOPLEFT", "TOPRIGHT", nil, 2 }, { "BOTTOMLEFT", "BOTTOMRIGHT", nil, 2 },
            { "TOPLEFT", "BOTTOMLEFT", 2 }, { "TOPRIGHT", "BOTTOMRIGHT", 2 } }) do
            local t = g:CreateTexture(nil, "OVERLAY")
            t:SetPoint(side[1])
            t:SetPoint(side[2])
            if side[3] then
                t:SetWidth(side[3])
            else
                t:SetHeight(side[4])
            end
            g.edges[i] = t
        end
        local ag = g:CreateAnimationGroup()
        ag:SetLooping("BOUNCE")
        local a = ag:CreateAnimation("Alpha")
        a:SetFromAlpha(1)
        a:SetToAlpha(0.25)
        a:SetDuration(0.5)
        g.anim = ag
        host.ownGlow = g
        return g
    end

    local GLOW_STYLES = { pixel = 1, button = 2, autocast = 3 }
    local function SetGlow(host, on, w, h)
        local gr, gg, gb, ga = Col("glowColor", 1, 0.82, 0.2, 1)
        local style = GLOW_STYLES[db.glowStyle] or 1
        local key = on and table.concat({ style, math.floor(w), math.floor(h), gr, gg, gb }, ":") or nil
        if host.glowKey == key then
            return
        end
        local G = EllesmereUI and EllesmereUI.Glows
        local LCG = LibStub and LibStub("LibCustomGlow-1.0", true)
        if host.glowBy == "eui" and G then
            G.StopGlow(host)
        elseif host.glowBy == "lcg" and LCG then
            LCG.PixelGlow_Stop(host)
            LCG.ButtonGlow_Stop(host)
            LCG.AutoCastGlow_Stop(host)
        elseif host.glowBy == "own" then
            host.ownGlow.anim:Stop()
            host.ownGlow:Hide()
        end
        host.glowKey, host.glowBy = key, nil
        if not key then
            return
        end
        if G and G.StartGlow then
            G.StartGlow(host, style, w, gr, gg, gb, nil, h)
            host.glowBy = "eui"
        elseif LCG then
            local c = { gr, gg, gb, ga }
            if style == 2 then
                LCG.ButtonGlow_Start(host, c)
            elseif style == 3 then
                LCG.AutoCastGlow_Start(host, c)
            else
                LCG.PixelGlow_Start(host, c)
            end
            host.glowBy = "lcg"
        else
            local g = OwnGlow(host)
            for _, t in ipairs(g.edges) do
                t:SetColorTexture(gr, gg, gb, ga)
            end
            g:Show()
            g.anim:Play()
            host.glowBy = "own"
        end
    end

    local function UpdateAlert()
        local size = db.alertSize or 49
        alert:SetSize(size, size)
        if not (db.reminder and db.alertIcon and (Preview() or Due())) then
            SetGlow(alert.glowHost, false)
            alert:Hide()
            return
        end
        SetGlow(alert.glowHost, db.glow, size, size)
        alert:SetFrameStrata(db.strata or "MEDIUM")
        alert:Show()
    end

    -- ================= Updating =================
    function M.Update()
        UpdateList()
        CheckAlert()
        UpdateAlert()
    end

    -- Group changes come in bursts: one refresh per burst.
    local queued = false
    local function Queue()
        if queued then
            return
        end
        queued = true
        C_Timer.After(0.2, function()
            queued = false
            M.Update()
        end)
    end

    local function applyLock()
        holder:EnableMouse(not db.locked)
        holder.bar:SetShown(not db.locked)
        alert.bar:SetShown(not db.locked)
        M.Update()
    end
    M.ApplyLock = applyLock

    local ev = CreateFrame("Frame")
    for _, e in ipairs({ "GROUP_ROSTER_UPDATE", "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED",
        "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST", "LOADING_SCREEN_DISABLED" }) do
        ev:RegisterEvent(e)
    end
    ev:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
    ev:SetScript("OnEvent", function(_, event, _, _, id)
        if event == "UNIT_SPELLCAST_SUCCEEDED" then
            -- Your shout (any rank): a new end time, the alert re-armed.
            if issecret(id) then
                return
            end
            local name = C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(id)
            if name and not issecret(name) and name == ShoutName() then
                castAt = GetTime()
                myEnd, alerted = castAt + SHOUT_TIME, false
                M.Update()
            end
        elseif event == "PLAYER_REGEN_DISABLED" then
            M.Update()
        else
            Queue()
        end
    end)
    FF.On("FF_ZONE", Queue)
    FF.On("FF_READY", function()
        applyLock()
        -- The reminder time, deaths and range change without events.
        C_Timer.NewTicker(1, M.Update)
    end)

    -- Preview (settings page button): a raid of FakeFresh names with the
    -- current settings, plus the reminder icon, for 30 seconds.
    local timer
    local function stopPreview()
        if not timer then
            return
        end
        timer:Cancel()
        timer = nil
        M.previewing = false
        M.Update()
        FF.print("Battle Shout preview cleared")
    end
    function M.Preview()
        if timer then
            stopPreview()
            return
        end
        if InCombatLockdown() then
            FF.print("Battle Shout preview needs you out of combat")
            return
        end
        sample = nil -- new names each time
        timer = C_Timer.NewTimer(30, stopPreview)
        M.previewing = true
        M.Update()
        FF.print("Battle Shout preview for 30s, press Preview again to hide")
    end
    FF.On("PLAYER_REGEN_DISABLED", stopPreview)

    local function toggleLock()
        db.locked = not db.locked
        if not db.locked then
            sample = nil
        end
        applyLock()
        FF.print(db.locked and "Battle Shout Tracker locked" or "Battle Shout Tracker unlocked - drag the title bars")
    end
    FF.Command("shout", function(arg)
        arg = (arg or ""):lower()
        if arg == "lock" or arg == "unlock" or arg == "toggle" or arg == "" then
            if (arg == "lock" and db.locked) or (arg == "unlock" and not db.locked) then
                return
            end
            toggleLock()
        else
            FF.print("shout lock | unlock | toggle")
        end
    end, "lock/unlock the Battle Shout Tracker")

    -- ================= Settings =================
    local SOUNDS = function()
        local list = { { "None", "None" }, { "RAID_WARNING", "Raid warning" } }
        local lib = LSM()
        for _, name in ipairs(lib and lib:List("sound") or {}) do
            if name ~= "None" then
                list[#list + 1] = { name, name }
            end
        end
        return list
    end
    local VOICES = function()
        local list = { { 0, "Game voice" } }
        for i, v in ipairs(Voices()) do
            list[#list + 1] = { v.voiceID, type(v.name) == "string" and v.name or ("Voice " .. i) }
        end
        return list
    end
    local OUTLINES = { { "outline", "Outline" }, { "slug", "Outline (Slug)" }, { "thick", "Thick outline" },
        { "thickslug", "Thick outline (Slug)" }, { "shadow", "Shadow" }, { "none", "None" } }
    local STRATAS = { { "BACKGROUND", "Background" }, { "LOW", "Low" }, { "MEDIUM", "Medium" }, { "HIGH", "High" },
        { "DIALOG", "Dialog" } }
    local function px(v)
        return v .. " px"
    end
    local function pct(v)
        return v .. "%"
    end
    local function num(v)
        return tostring(v)
    end

    FF.Settings("ShoutTracker", function(L, tab)
        local redraw = M.Update
        if tab == 1 then
            L:Half(1)
            L:Header("Frame")
            L:Columns(1)
            L:Where("Where to show", db.where, { width = 220, onChange = redraw,
                tip = "Your group and the place both have to be ticked. Only for Warriors." })
            L:Toggle("Only in combat", db, "combatOnly", { onChange = redraw,
                tip = "Hides the list and the reminder out of combat." })
            L:Slider("Out of combat opacity", db, "idleAlpha", 0, 100, 5, { onChange = redraw, fmt = pct,
                tip = "How see-through the list is out of combat.",
                dep = function() return not db.combatOnly, "Turn off \"Only in combat\" first." end })
            L:Toggle("Range check", db, "rangeCheck", { onChange = redraw,
                tip = "Out of combat: dims the names of players more than 20 yards away (Battle Shout's reach without Booming Voice). The game blocks this check in combat." })
            L:Slider("Out of range opacity", db, "rangeAlpha", 0, 100, 5, { onChange = redraw, fmt = pct,
                dep = function() return db.rangeCheck end })
            L:Select("Strata", db, "strata", STRATAS, { width = 140, onChange = redraw })
            L:Columns()
            L:Buttons({ { "Unlock / lock frame", toggleLock } }, { center = true, bottom = true })
            L:Half(2)
            L:Header("Who counts")
            L:Columns(1)
            L:Toggle("Show yourself", db, "showSelf", { onChange = redraw,
                tip = "Your own name in the list while you're in a group." })
            for _, c in ipairs({ { "Warriors", "showWarriors" }, { "Rogues", "showRogues" }, { "Paladins", "showPaladins" },
                { "Hunters", "showHunters" }, { "Shamans", "showShamans" }, { "Druids", "showDruids" } }) do
                L:Toggle(c[1], db, c[2], { onChange = redraw })
            end
            L:Input("Ignore", db, "ignore", { width = 180, onChange = redraw,
                tip = "Names that never show, separated by spaces." })

            L:Half(1)
            L:Header("Layout")
            local isGrid = function()
                return db.growth == "GRID", "Pick Grid under Grow first."
            end
            L:Select("Grow", db, "growth", { { "DOWN", "Down" }, { "UP", "Up" }, { "RIGHT", "Right" }, { "LEFT", "Left" },
                { "GRID", "Grid" } }, { width = 140, onChange = redraw })
            L:Select("Grid direction", db, "gridDir", {
                { "DOWN_RIGHT", "Down, then right" }, { "DOWN_LEFT", "Down, then left" },
                { "UP_RIGHT", "Up, then right" }, { "UP_LEFT", "Up, then left" },
                { "RIGHT_DOWN", "Right, then down" }, { "RIGHT_UP", "Right, then up" },
                { "LEFT_DOWN", "Left, then down" }, { "LEFT_UP", "Left, then up" },
            }, { width = 170, dep = isGrid, onChange = redraw,
                tip = "Names run the first way, new lines go the second." })
            L:Slider("Names per line", db, "perLine", 1, 40, 1, { dep = isGrid, onChange = redraw, fmt = num })
            L:Select("Sort by", db, "sortBy", { { "GROUP", "Group" }, { "CLASS", "Class" }, { "NAME", "Name" } },
                { width = 140, onChange = redraw })
            L:Toggle("Close gaps", db, "closeGaps", { onChange = redraw,
                tip = "Names slide together when someone in the line has the shout." })
            L:Slider("Scale", db, "scale", 50, 400, 5, { onChange = redraw, fmt = pct })
            L:Slider("Cell width", db, "cellW", 30, 250, 1, { onChange = redraw, fmt = px,
                tip = "Changes wait until you're out of combat." })
            L:Slider("Cell height", db, "cellH", 10, 40, 1, { onChange = redraw, fmt = px,
                tip = "Changes wait until you're out of combat." })
            L:Slider("Padding", db, "pad", 0, 20, 1, { onChange = redraw, fmt = px })
            L:Slider("Corner radius", db, "radius", 0, 20, 1, { onChange = redraw, fmt = px })
            L:Color("Background", db, "bg", { r = 0, g = 0, b = 0, a = 0 }, { alpha = true, reset = true, onChange = redraw })
            L:Half(2)
            L:Header("Names")
            L:Select("Font", db, "font", FF.FontChoices, { width = 180, onChange = redraw })
            L:Select("Outline", db, "outline", OUTLINES, { width = 180, onChange = redraw })
            L:Slider("Name size", db, "nameSize", 6, 30, 1, { onChange = redraw, fmt = num })
            L:Slider("Max letters", db, "nameMax", 0, 20, 1, { onChange = redraw,
                fmt = function(v) return v == 0 and "No limit" or tostring(v) end,
                tip = "Cuts long names. 0 = no limit." })
            L:Toggle("Class colours", db, "classColors", { onChange = redraw })
            L:Color("Name colour", db, "nameColor", { r = 1, g = 1, b = 1, a = 1 }, { reset = true, onChange = redraw,
                dep = function() return not db.classColors, "Turn off \"Class colours\" first." end })
            L:Select("Shout icon", db, "nameIcon", { { "NONE", "None" }, { "BEFORE", "Before name" }, { "AFTER", "After name" } },
                { width = 140, onChange = redraw })
            local hasIcon = function()
                return db.nameIcon ~= "NONE", "Pick where the Shout icon goes first."
            end
            L:Slider("Icon width", db, "iconW", 0, 40, 1, { dep = hasIcon, onChange = redraw,
                fmt = function(v) return v == 0 and "Fits" or px(v) end, tip = "0 = fits the cell." })
            L:Slider("Icon height", db, "iconH", 0, 40, 1, { dep = hasIcon, onChange = redraw,
                fmt = function(v) return v == 0 and "Fits" or px(v) end, tip = "0 = fits the cell." })
            L:Slider("Icon border", db, "iconBorder", 0, 4, 1, { dep = hasIcon, fmt = px,
                onChange = function() redraw() L:Refresh() end })
            L:Color("Icon border colour", db, "iconBorderColor", { r = 0, g = 0, b = 0, a = 1 }, { alpha = true, reset = true,
                onChange = redraw, dep = function() return db.nameIcon ~= "NONE" and (db.iconBorder or 0) > 0,
                    "Set Icon border above 0 px first." end })
        else
            local on = function()
                return db.reminder
            end
            L:Half(1)
            L:Header("Duration reminder")
            L:Columns(1)
            L:Toggle("Duration reminder", db, "reminder", { onChange = redraw,
                tip = "Warns you before your own Battle Shout runs out." })
            L:Slider("Warn at", db, "alertTime", 0, 60, 1, { dep = on, onChange = redraw,
                fmt = function(v) return v .. " sec left" end })
            L:Toggle("Show icon", db, "alertIcon", { dep = on, onChange = redraw,
                tip = "A Battle Shout icon while it's time to shout again. Unlock the frame to move it." })
            L:Slider("Icon size", db, "alertSize", 20, 120, 1, { dep = on, onChange = redraw, fmt = px })
            L:Toggle("Glow", db, "glow", { dep = on, onChange = redraw })
            L:Select("Glow style", db, "glowStyle", { { "pixel", "Pixel glow" }, { "button", "Action button glow" },
                { "autocast", "Auto-cast shine" } }, { width = 180, onChange = redraw,
                dep = function() return db.reminder and db.glow end })
            L:Color("Glow colour", db, "glowColor", { r = 1, g = 0.82, b = 0.2, a = 1 }, { reset = true, onChange = redraw,
                dep = function() return db.reminder and db.glow end })
            L:Half(2)
            L:Header("Sound and speech")
            L:Columns(1)
            L:Toggle("Sound alert", db, "soundAlert", { dep = on,
                tip = "Plays the Sound picked below when it's time to shout again. None = silent." })
            L:Select("Sound", db, "sound", SOUNDS, { width = 180,
                dep = function() return db.reminder and db.soundAlert end })
            L:Toggle("Text to speech", db, "tts", { dep = on,
                tip = "Says the Speech text when it's time to shout again." })
            L:Input("Speech text", db, "ttsText", { width = 180,
                dep = function() return db.reminder and db.tts end })
            L:Select("Voice", db, "ttsVoice", VOICES, { width = 180,
                dep = function() return db.reminder and db.tts end,
                tip = "Game voice: the one in Options > Accessibility > Text to Speech." })
            L:Columns()
            L:Buttons({ { "Test sound", PlaySound }, { "Test speech", Say } }, { center = true, bottom = true })
        end
    end, { "Names list", "Reminder" })
end)
