local _, FF = ...
local M = FF.Module("DebuffTracker")

-- Target debuff tracker: grey missing, red weak/low-rank, green when the
-- preferred debuff of a slot is up at full rank (and full stacks where that
-- matters). Forever spell IDs.
--
-- In combat Forever hands addons no readable aura data for the target, so the
-- icons are drawn by the client's own aura container (CustomAuraContainerTemplate):
-- each icon gets aura slots that list spell IDs, and the client fills a slot
-- with icon, stacks and time left while a matching debuff is on the target.
-- Good/weak is decided by which slot lights up (best rank vs lower ranks); the
-- addon itself never reads the auras. Matching by spell ID only works for
-- harmful auras on enemies. The slot frames may not be touched while auras are
-- secret, so their creation and restyling wait for the end of combat.
FF.Init("DebuffTracker", function()
    local C, UI = FF.C, FF.UI
    local readable = FF.readable

    -- families[] of a slot; each family's ids[] are best rank first. The best
    -- rank of a family is "good" unless the family is weak; stacks = the
    -- applications the best rank needs to count as good.
    local BUILTIN = {
        {
            key = "expose", label = "Sunder / Expose Armor",
            icon = "Interface\\Icons\\Ability_Warrior_Sunder",
            families = {
                { ids = { 11597, 11596, 8380, 7405, 7386 }, stacks = 5 }, -- Sunder Armor
                { ids = { 11198, 11197, 8650, 8649, 8647 } }, -- Expose Armor (Forever: equal to 5 Sunders)
            },
        },
        {
            -- one armor slot on Forever: Faerie Fire and Curse of Recklessness
            -- are the same effect. (Forever has no Faerie Fire (Feral) spell.)
            key = "ff", label = "Faerie Fire / Recklessness",
            icon = "Interface\\Icons\\Spell_Nature_FaerieFire",
            families = {
                { ids = { 9907, 9749, 778, 770 } }, -- Faerie Fire
                { ids = { 11717, 7659, 7658, 704 } }, -- Curse of Recklessness
            },
        },
        {
            key = "coe", label = "Curse of the Elements",
            icon = "Interface\\Icons\\Spell_Shadow_ChillTouch",
            families = {
                { ids = { 1311680, 1311677, 1311676, 440892 } }, -- Forever ranks 4..1 (all magic schools)
            },
        },
        {
            key = "demo", label = "Demo Shout / Roar",
            icon = "Interface\\Icons\\Ability_Warrior_WarCry",
            families = {
                { ids = { 11556, 11555, 11554, 6190, 1160 } }, -- Demoralizing Shout
                { ids = { 9898, 9747, 9490, 1735, 99 } }, -- Demoralizing Roar
                { ids = { 440667 }, weak = true }, -- Vindication (Forever)
            },
        },
        {
            key = "tc", label = "Thunder Clap",
            icon = "Interface\\Icons\\Spell_Nature_ThunderClap",
            families = {
                { ids = { 11581, 11580, 8205, 8204, 8198, 6343 } },
            },
        },
        {
            key = "jow", label = "Judgement of Wisdom",
            icon = "Interface\\Icons\\Spell_Holy_RighteousnessAura",
            families = {
                { ids = { 20355, 20354, 20186 } },
            },
        },
        {
            key = "jol", label = "Judgement of Light",
            icon = "Interface\\Icons\\Spell_Holy_HealingAura",
            families = {
                { ids = { 20346, 20345, 20344, 20185 } },
            },
        },
        {
            key = "joc", label = "Judgement of the Crusader",
            icon = "Interface\\Icons\\Spell_Holy_HolySmite",
            families = {
                { ids = { 20303, 20302, 20301, 20300, 20188, 21183 } },
            },
        },
        {
            key = "hm", label = "Hunter's Mark",
            icon = "Interface\\Icons\\Ability_Hunter_SniperShot",
            families = {
                { ids = { 14325, 14324, 14323, 1130 } },
            },
        },
        {
            key = "nightfall", label = "Spell Vulnerability (Nightfall)",
            icon = "Interface\\Icons\\Spell_Holy_ElunesGrace",
            families = {
                { ids = { 23605 } },
            },
        },
        {
            key = "is", label = "Insect Swarm",
            icon = "Interface\\Icons\\Spell_Nature_InsectSwarm",
            families = {
                { ids = { 24977, 24976, 24975, 24974, 5570 } },
            },
        },
        {
            key = "ms", label = "Mortal Strike",
            icon = "Interface\\Icons\\Ability_Warrior_SavageBlow",
            families = {
                { ids = { 21553, 21552, 21551, 12294 } },
            },
        },
        {
            key = "castslow", label = "Mind-numbing / Tongues",
            icon = "Interface\\Icons\\Spell_Nature_NullifyDisease",
            families = {
                { ids = { 11398, 8692, 25810, 5760 } }, -- Mind-numbing Poison
                { ids = { 11719, 1714 } }, -- Curse of Tongues
            },
        },
    }

    local OFF_BY_DEFAULT = { jol = true, joc = true, hm = true, nightfall = true, is = true, ms = true, castslow = true }
    local db = FF.DB("debufftracker", {
        locked = true,
        showDuration = true,
        iconSize = 26,
        alwaysShow = false, -- off: only in combat with a target
        textSize = 12,
        grow = "right", -- right, left, down, up or grid
        spacing = 0, -- px between icons
        gridCols = 4, -- grid: icons per row
        gridV = "down", -- grid: new rows go down or up
        gridH = "right", -- grid: each row fills from the left ("right") or the right ("left")
        border = 0, -- px round each icon; 0 = none
        borderStyle = "solid",
    })
    db.show = db.show or {}
    db.custom = db.custom or {} -- { { id = number, show = true }, ... }
    db.where = db.where or {} -- unticked "Where to show" choices; empty = everywhere
    if db.goodTint == false then -- the old "Green tint" switch, off: no tint on good ones
        db.colGood = { r = 0.15, g = 0.9, b = 0.2, a = 0 }
    end
    db.goodTint = nil
    for _, slot in ipairs(BUILTIN) do
        if db.show[slot.key] == nil then
            db.show[slot.key] = not OFF_BY_DEFAULT[slot.key]
        end
    end

    local ZOOM = 0.1 -- 20% zoom → crop 10% each side
    -- Where icon i of n goes: column and row, and how many of each
    local function place(i, n)
        local grow = db.grow
        if grow == "left" then
            return n - i, 0, n, 1
        elseif grow == "down" then
            return 0, i - 1, 1, n
        elseif grow == "up" then
            return 0, n - i, 1, n
        elseif grow == "grid" then
            local per = math.max(1, math.min(n, math.floor(tonumber(db.gridCols) or 4)))
            local rows = math.ceil(n / per)
            local c, r = (i - 1) % per, math.floor((i - 1) / per)
            if db.gridH == "left" then
                c = per - 1 - c
            end
            if db.gridV == "up" then
                r = rows - 1 - r
            end
            return c, r, per, rows
        end
        return i - 1, 0, n, 1
    end
    local win, icons, ticker
    local container -- the client's aura container; nil → read auras ourselves (out of combat only)
    local auraSlots = {} -- [auraSlotKey] = slot frame, or false where the client refused one
    local slotOn = {} -- [auraSlotKey] = true while enabled
    local styled = {} -- [slot frame] = style signature last applied
    local pending = false -- slot work that has to wait for the end of combat
    local pendingCustom = { id = "" }

    local function iconPath(file)
        if type(file) == "number" then
            return file -- texture file ID from C_Spell.GetSpellTexture
        end
        if type(file) ~= "string" or file == "" then
            return "Interface\\Icons\\INV_Misc_QuestionMark"
        end
        if file:find("\\") or file:find("/") then
            return file
        end
        return "Interface\\Icons\\" .. file
    end

    local function spellIcon(spellID)
        if not spellID then
            return nil
        end
        local ok, info = pcall(C_Spell.GetSpellTexture, spellID)
        if ok and info and readable(info) then
            return info
        end
        return nil
    end

    local function spellName(spellID)
        local ok, name = pcall(C_Spell.GetSpellName, spellID)
        if ok and readable(name) and type(name) == "string" and name ~= "" then
            return name
        end
        return nil
    end

    -- Slot frames of the aura container deny addon access while auras are secret.
    local function restricted()
        if InCombatLockdown() then
            return true
        end
        if not (C_Secrets and C_Secrets.ShouldAurasBeSecret) then
            return false
        end
        local ok, secret = pcall(C_Secrets.ShouldAurasBeSecret)
        return ok and secret == true
    end

    -- Build lookup for the fallback scan: spellID -> { key, family, rank, best, stacks }
    local idMap = {}
    local function rebuildMap()
        wipe(idMap)
        for _, slot in ipairs(BUILTIN) do
            for fi, fam in ipairs(slot.families) do
                for ri, id in ipairs(fam.ids) do
                    local best = ri == 1 and not fam.weak
                    idMap[id] = { key = slot.key, family = fi, rank = ri, best = best, stacks = best and fam.stacks or nil }
                end
            end
        end
        for _, c in ipairs(db.custom) do
            local id = tonumber(c.id)
            if id then
                idMap[id] = { key = "c:" .. id, family = 1, rank = 1, best = true }
            end
        end
    end
    rebuildMap()

    local function activeSlots()
        local list = {}
        for _, slot in ipairs(BUILTIN) do
            if db.show[slot.key] then
                list[#list + 1] = slot
            end
        end
        local seen = {}
        for _, c in ipairs(db.custom) do
            local id = tonumber(c.id)
            if c.show ~= false and id and not seen[id] then
                seen[id] = true
                list[#list + 1] = {
                    key = "c:" .. id,
                    label = spellName(id) or tostring(id),
                    icon = spellIcon(id) or "Interface\\Icons\\INV_Misc_QuestionMark",
                    families = { { ids = { id } } },
                    custom = true,
                }
            end
        end
        return list
    end

    -- Aura container layers of a slot, drawn bottom → top: weak ranks, best rank
    -- still short of its stacks, good. A higher layer covers a lower one.
    local function layersOf(slot)
        if slot.layers then
            return slot.layers
        end
        local good, weak, stack, stacks = {}, {}, {}, nil
        for _, fam in ipairs(slot.families) do
            for ri, id in ipairs(fam.ids) do
                if ri == 1 and not fam.weak then
                    if fam.stacks then
                        stack[id] = true
                        stacks = fam.stacks
                    else
                        good[id] = true
                    end
                else
                    weak[id] = true
                end
            end
        end
        local list = {}
        if next(weak) then
            list[#list + 1] = { suffix = "w", ids = weak, kind = "weak", level = 1 }
        end
        if next(stack) then
            list[#list + 1] = { suffix = "s", ids = stack, kind = "stack", stacks = stacks, level = 5 }
        end
        if next(good) then
            list[#list + 1] = { suffix = "g", ids = good, kind = "good", level = 9 }
        end
        slot.layers = list
        return list
    end

    local function scanTarget()
        local found = {} -- [slotKey] = { spellId, expires, icon, best, family, rank, stacks }
        if not UnitExists("target") then
            return found
        end
        for i = 1, 40 do
            local a = C_UnitAuras.GetAuraDataByIndex("target", i, "HARMFUL")
            if not a then
                break
            end
            local spellId = a.spellId
            local meta = readable(spellId) and spellId and idMap[spellId]
            if meta then
                local stacks = readable(a.applications) and a.applications or 0
                local best = meta.best and (not meta.stacks or stacks >= meta.stacks)
                local cur = found[meta.key]
                -- Prefer good over weak, then stronger family, then better rank.
                if not cur or (best and not cur.best)
                    or (best == cur.best and (meta.family < cur.family or (meta.family == cur.family and meta.rank < cur.rank))) then
                    found[meta.key] = {
                        spellId = spellId,
                        expires = readable(a.expirationTime) and a.expirationTime or nil,
                        icon = readable(a.icon) and a.icon or nil,
                        best = best,
                        family = meta.family,
                        rank = meta.rank,
                        stacks = stacks,
                    }
                end
            end
        end
        return found
    end

    local function durText(expires)
        if not expires or not readable(expires) then
            return ""
        end
        local left = expires - GetTime()
        if left <= 0 then
            return ""
        end
        if left >= 60 then
            return ("%dm"):format(math.floor(left / 60 + 0.5))
        end
        return tostring(math.floor(left + 0.5))
    end

    local function durSize()
        return math.max(8, math.min(28, math.floor(tonumber(db.textSize) or 12)))
    end

    local function applyDurFont(fs, size)
        size = size or durSize()
        if not pcall(fs.SetFont, fs, FF.FONT, size, "OUTLINE") then
            pcall(fs.SetFont, fs, "Fonts\\FRIZQT__.TTF", size, "OUTLINE")
        end
        fs:SetJustifyH("CENTER")
        fs:SetJustifyV("MIDDLE")
    end

    -- Remaining time format the client writes into a slot: seconds, then minutes.
    local durationFormatter
    local function getDurationFormatter()
        if durationFormatter == nil then
            durationFormatter = false
            pcall(function()
                local f = C_StringUtil.CreateNumericRuleFormatter()
                local down = Enum.NumericRuleFormatRounding.Down
                f:SetBreakpoints({
                    { threshold = 0, step = 1, format = "%d", rounding = down },
                    { threshold = 60, format = "%dm", components = { { div = 60, step = 1, rounding = down } } },
                })
                durationFormatter = f
            end)
        end
        return durationFormatter or nil
    end

    -- Border: bw px round each icon, drawn above the client's slot frames
    local WHITE = "Interface\\Buttons\\WHITE8X8"
    local function borderSize()
        return math.max(0, math.min(16, math.floor(tonumber(db.border) or 0)))
    end

    local function inset(t, bw)
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", bw, -bw)
        t:SetPoint("BOTTOMRIGHT", -bw, bw)
    end

    local function applyBorder(b)
        local bw = borderSize()
        if bw == 0 then
            if b.edge then
                b.edge:Hide()
            end
            return
        end
        local c = db.borderColor
        local r, g, bl, a
        if c then
            r, g, bl, a = c.r, c.g, c.b, c.a or 1
        else
            local d = FF.C.border
            r, g, bl, a = d[1], d[2], d[3], d[4] or 1
        end
        b.edge = b.edge or CreateFrame("Frame", nil, b, "BackdropTemplate")
        b.edge:SetAllPoints()
        b.edge:SetFrameLevel((container and container:GetFrameLevel() or b:GetFrameLevel()) + 20)
        b.edge:SetBackdrop({ edgeFile = FF.BorderPath(db.borderStyle) or WHITE, edgeSize = bw })
        b.edge:SetBackdropBorderColor(r, g, bl, a)
        b.edge:Show()
    end

    -- State colours, picked in the options: missing (grey), weak (red), good (green)
    local COLORS = {
        missing = { key = "colMissing", r = 0.55, g = 0.55, b = 0.55, a = 1 },
        weak = { key = "colWeak", r = 0.9, g = 0.15, b = 0.1, a = 0.3 },
        good = { key = "colGood", r = 0.15, g = 0.9, b = 0.2, a = 0.35 },
    }
    local function col(kind)
        local d = COLORS[kind]
        local c = db[d.key]
        if c then
            return c.r or d.r, c.g or d.g, c.b or d.b, c.a or d.a
        end
        return d.r, d.g, d.b, d.a
    end
    local function colSig()
        local s = ""
        for _, kind in ipairs({ "missing", "weak", "good" }) do
            s = s .. ("%.3f,%.3f,%.3f,%.3f;"):format(col(kind))
        end
        return s
    end
    -- A weak icon is shifted toward its colour: brightest channel 1, none under 0.35
    local function weakShade()
        local r, g, b = col("weak")
        local m = math.max(r, g, b, 0.001)
        return math.max(0.35, r / m), math.max(0.35, g / m), math.max(0.35, b / m)
    end
    local function paintSlot(f)
        if f.ffGood then
            f.Icon:SetVertexColor(1, 1, 1, 1)
            f.tint:SetColorTexture(col("good"))
        else
            local r, g, b = weakShade()
            f.Icon:SetVertexColor(r, g, b, 1)
            f.tint:SetColorTexture(col("weak"))
        end
        if f.ffBar then
            f.ffBar.tint:SetColorTexture(col("good"))
        end
    end

    local function ensureWin()
        if win then
            return win
        end
        win = CreateFrame("Frame", "FreshFixesDebuffTracker", UIParent)
        win:SetSize(200, 40)
        win:SetClampedToScreen(true)
        win:SetMovable(true)
        win:EnableMouse(false)
        FF.RestorePosition(win, "DebuffTracker", "CENTER", UIParent, "CENTER", 319, -116)

        win.title = CreateFrame("Frame", nil, win)
        win.title:SetPoint("BOTTOMLEFT", win, "TOPLEFT", 0, 2)
        win.title:SetPoint("BOTTOMRIGHT", win, "TOPRIGHT", 0, 2)
        win.title:SetHeight(UI.TITLE_H or 18)
        FF.Skin(win.title, "panel", false)
        win.title.text = FF.Text(win.title, "small")
        win.title.text:SetPoint("LEFT", 6, 0)
        win.title.text:SetText("Debuff Tracker - drag me")
        win.title:EnableMouse(true)
        win.title:RegisterForDrag("LeftButton")
        win.title:SetScript("OnDragStart", function()
            if not db.locked then
                win:StartMoving()
            end
        end)
        win.title:SetScript("OnDragStop", function()
            win:StopMovingOrSizing()
            FF.SavePosition(win, "DebuffTracker")
        end)
        win.title:Hide()

        icons = {}

        local ok, c = pcall(CreateFrame, "AuraContainer", nil, win, "CustomAuraContainerTemplate")
        if ok and c and c.AddAuraSlot and pcall(c.SetUnit, c, "target") then
            container = c
            c:SetAllPoints(win)
            c:SetFrameLevel(win:GetFrameLevel() + 5)
            pcall(c.SetEnabled, c, true)
        end
        return win
    end

    local function iconBtn(key)
        local b = icons[key]
        if b then
            return b
        end
        b = CreateFrame("Frame", nil, win)
        b:SetSize(db.iconSize or 28, db.iconSize or 28)
        FF.Skin(b, "row")
        for _, e in ipairs(b.ffEdges or {}) do
            e:Hide()
        end
        if b.ffBg then
            b.ffBg:Hide()
        end
        b.tex = b:CreateTexture(nil, "ARTWORK")
        b.tex:SetAllPoints()
        b.tex:SetTexCoord(ZOOM, 1 - ZOOM, ZOOM, 1 - ZOOM)
        b.overlay = b:CreateTexture(nil, "OVERLAY")
        b.overlay:SetAllPoints()
        b.overlay:SetColorTexture(0, 1, 0, 0.35)
        b.overlay:Hide()
        b.dur = b:CreateFontString(nil, "OVERLAY")
        b.dur:SetPoint("TOPLEFT", 0, 0)
        b.dur:SetPoint("BOTTOMRIGHT", 0, 0)
        applyDurFont(b.dur)
        b:EnableMouse(false)
        icons[key] = b
        return b
    end

    -- Fonts, borders, colours and duration visibility of a slot frame
    local function dress(f, size)
        local bw = borderSize()
        applyDurFont(f.Count, math.max(8, math.floor(size * 0.38)))
        applyDurFont(f.Timer)
        inset(f.Icon, bw)
        inset(f.tint, bw)
        if f.ffBar then
            inset(f.ffBar.icon, bw)
            inset(f.ffBar.tint, bw)
        end
        f.Timer:SetShown(db.showDuration and true or false)
        paintSlot(f)
    end

    -- One-time setup of a client slot frame, run by the client when it makes it.
    local function initSlot(f, layer, b, iconFile)
        f:ClearAllPoints()
        f:SetAllPoints(b)
        f:SetFrameLevel(container:GetFrameLevel() + layer.level)
        f.Icon = f:CreateTexture(nil, "ARTWORK")
        f.Icon:SetAllPoints()
        f.Icon:SetTexCoord(ZOOM, 1 - ZOOM, ZOOM, 1 - ZOOM)
        f.tint = f:CreateTexture(nil, "OVERLAY")
        f.tint:SetAllPoints()
        f.ffGood = layer.kind == "good" -- tinted with the Good colour
        pcall(f.SetIcon, f, f.Icon)
        if layer.kind == "stack" then
            -- The client shows this bar only at full stacks: a green copy of the
            -- icon over the red one. Its fill is never drawn.
            local bar = CreateFrame("StatusBar", nil, f)
            bar:SetAllPoints()
            bar:SetFrameLevel(f:GetFrameLevel() + 1)
            bar.icon = bar:CreateTexture(nil, "ARTWORK")
            bar.icon:SetAllPoints()
            bar.icon:SetTexture(iconFile)
            bar.icon:SetTexCoord(ZOOM, 1 - ZOOM, ZOOM, 1 - ZOOM)
            bar.tint = bar:CreateTexture(nil, "OVERLAY")
            bar.tint:SetAllPoints()
            f.ffBar = bar
            bar:Hide()
            pcall(f.SetApplicationBar, f, bar, { minApplications = layer.stacks, maxApplications = layer.stacks })
        end
        local text = CreateFrame("Frame", nil, f)
        text:SetAllPoints()
        text:SetFrameLevel(f:GetFrameLevel() + 2)
        f.Count = text:CreateFontString(nil, "OVERLAY")
        f.Count:SetPoint("BOTTOMRIGHT", -1, 1)
        applyDurFont(f.Count, 10)
        pcall(f.SetApplicationCount, f, f.Count, {})
        f.Timer = text:CreateFontString(nil, "OVERLAY")
        f.Timer:SetPoint("TOPLEFT", 0, 0)
        f.Timer:SetPoint("BOTTOMRIGHT", 0, 0)
        applyDurFont(f.Timer)
        local fmt = getDurationFormatter()
        pcall(f.SetDurationText, f, f.Timer, fmt and { textFormatter = fmt } or {})
        pcall(f.EnableMouse, f, false)
        dress(f, db.iconSize or 28) -- in combat the frame can't be touched after this
    end

    -- The client slot frame for one layer of a slot. Also tried in combat (a
    -- /reload mid-fight); if the game refuses, again when it's over.
    local function auraSlot(akey, layer, b, slot)
        local f = auraSlots[akey]
        if f ~= nil then
            return f or nil
        end
        local iconFile = iconPath(slot.icon)
        local ok, frame = pcall(container.AddAuraSlot, container, akey, "HARMFUL", {
            initializeFrame = function(fr)
                pcall(initSlot, fr, layer, b, iconFile)
            end,
            candidateFilters = { includeSpellIDs = layer.ids },
        })
        if ok and frame then
            auraSlots[akey] = frame
            return frame
        elseif restricted() then
            pending = true
        else
            auraSlots[akey] = false
        end
    end

    local function setSlotOn(akey, on)
        if (slotOn[akey] or false) ~= on and pcall(container.SetAuraSlotEnabled, container, akey, on) then
            slotOn[akey] = on or nil
        end
    end

    -- Fonts and duration visibility of a slot frame; waits for the end of combat.
    local function styleSlot(f, size)
        local bw = borderSize()
        local sig = size .. ":" .. durSize() .. ":" .. tostring(db.showDuration) .. ":" .. ":" .. bw .. ":" .. colSig()
        if styled[f] == sig then
            return
        end
        if restricted() then
            pending = true
            return
        end
        if pcall(dress, f, size) then
            styled[f] = sig
        end
    end

    local function showMissing(b, slot)
        b.state = nil
        b.tex:SetTexture(iconPath(slot.icon))
        b.tex:SetDesaturated(true)
        local r, g, bl = col("missing")
        b.tex:SetVertexColor(r, g, bl, 1)
        b.overlay:Hide()
        b.dur:SetText("")
    end

    -- A debuff that is up: green tint at full strength, red when weak.
    local function showFound(b, slot, st)
        b.state = st
        b.tex:SetTexture(st.icon or iconPath(slot.icon))
        b.tex:SetDesaturated(false)
        if st.best then
            b.tex:SetVertexColor(1, 1, 1, 1)
            b.overlay:SetColorTexture(col("good"))
        else
            local r, g, bl = weakShade()
            b.tex:SetVertexColor(r, g, bl, 1)
            b.overlay:SetColorTexture(col("weak"))
        end
        b.overlay:Show()
        b.dur:SetText(db.showDuration and durText(st.expires) or "")
    end

    -- Shown where "Where to show" allows: in combat with a target, or always with
    -- "Always show"; also while unlocked or previewing. Alpha, not Hide: the game's aura container
    -- inside this frame can't be shown or hidden in combat.
    local fighting = UnitAffectingCombat("player") and true or false
    local function applyVisibility()
        if not win then
            return
        end
        local on = not db.locked or M.previewing
            or (FF.ShowsHere(db.where) and (db.alwaysShow or (fighting and UnitExists("target"))))
        win:SetAlpha(on and 1 or 0)
    end
    M.ApplyVisibility = applyVisibility

    local function applyLock()
        ensureWin()
        applyVisibility()
        win.title:SetShown(not db.locked)
        win:EnableMouse(not db.locked)
        if db.locked then
            win:RegisterForDrag()
        else
            win:RegisterForDrag("LeftButton")
            win:SetScript("OnDragStart", win.StartMoving)
            win:SetScript("OnDragStop", function(self)
                self:StopMovingOrSizing()
                FF.SavePosition(self, "DebuffTracker")
            end)
        end
    end

    function M.Refresh()
        ensureWin()
        pending = false
        local slots = activeSlots()
        local size = db.iconSize or 28
        local n = #slots
        local used, usedAura = {}, {}
        local gap = math.max(0, math.floor(tonumber(db.spacing) or 0))
        local step = size + gap
        if n > 0 then
            local _, _, cols, rows = place(1, n)
            win:SetSize(cols * step - gap, rows * step - gap)
            win:Show()
        else
            win:Hide()
        end
        applyVisibility()
        local found = not container and scanTarget() or nil

        for i, slot in ipairs(slots) do
            local b = iconBtn(slot.key)
            used[slot.key] = true
            b:ClearAllPoints()
            local c, r = place(i, n)
            b:SetPoint("TOPLEFT", c * step, -r * step)
            b:SetSize(size, size)
            b:Show()
            b.slot = slot
            b.tex:SetTexCoord(ZOOM, 1 - ZOOM, ZOOM, 1 - ZOOM)
            inset(b.tex, borderSize())
            inset(b.overlay, borderSize())
            applyBorder(b)
            applyDurFont(b.dur)
            if container then
                -- Our own icon only ever says "missing"; a lit client slot covers it.
                showMissing(b, slot)
                for _, layer in ipairs(layersOf(slot)) do
                    local akey = slot.key .. ":" .. layer.suffix
                    local f = auraSlot(akey, layer, b, slot)
                    if f then
                        usedAura[akey] = true
                        setSlotOn(akey, true)
                        styleSlot(f, size)
                    end
                end
            else
                local st = found[slot.key]
                if not st then
                    showMissing(b, slot)
                else
                    showFound(b, slot, st)
                end
            end
        end
        for key, b in pairs(icons) do
            if not used[key] then
                b.slot, b.state = nil, nil
                b:Hide()
            end
        end
        if container then
            for akey in pairs(slotOn) do
                if not usedAura[akey] then
                    setSlotOn(akey, false)
                end
            end
        end
    end

    local function tickDurations()
        if not (win and win:IsShown() and db.showDuration and icons) then
            return
        end
        for _, b in pairs(icons) do
            if b:IsShown() and b.state then
                b.dur:SetText(durText(b.state.expires))
            end
        end
    end

    local function startTicker()
        if ticker then
            return
        end
        ticker = C_Timer.NewTicker(0.2, tickDurations)
    end

    local function stopTicker()
        if ticker then
            ticker:Cancel()
            ticker = nil
        end
    end

    function M.Apply()
        rebuildMap()
        ensureWin()
        applyLock()
        M.Refresh()
        -- The client counts down its own slots; only the fallback needs a ticker.
        if db.showDuration and not container then
            startTicker()
        else
            stopTicker()
        end
    end

    -- the game sends this frame only the target's aura changes
    local events = CreateFrame("Frame")
    events:SetScript("OnEvent", function(_, event)
        if event == "PLAYER_TARGET_CHANGED" and container then
            -- Same unit token, new mob: the client needs a full refresh.
            pcall(container.UpdateAllAuras, container)
            applyVisibility()
            if pending then
                M.Refresh()
            end
        else
            M.Refresh()
        end
    end)
    FF.On("FF_READY", function()
        M.Apply()
        events:RegisterEvent("PLAYER_TARGET_CHANGED")
        if not container then
            events:RegisterUnitEvent("UNIT_AURA", "target")
        end
    end)
    FF.On("FF_ZONE", M.Apply)
    FF.On("GROUP_ROSTER_UPDATE", applyVisibility)
    FF.On("PLAYER_REGEN_ENABLED", function()
        fighting = false
        applyVisibility()
        if pending then
            M.Refresh()
        end
    end)
    -- died during the fight: combat ended for you before the boss did
    FF.On("ENCOUNTER_END", function()
        C_Timer.After(1, function()
            if pending then
                M.Refresh()
            end
        end)
    end)
    FF.On("PLAYER_REGEN_DISABLED", function()
        fighting = true
        applyVisibility()
    end)

    -- Preview (settings page button): sample states drawn on our own icons with
    -- the current settings. The client slots sit above them, so they are switched
    -- off meanwhile; M.Refresh puts the real state back.
    do
        local timer -- set while the preview is shown
        local SAMPLE = { 12, 65, 24, 8, 30, 17, 100, 5 } -- seconds left
        local realRefresh = M.Refresh

        local function draw()
            if container then
                for akey in pairs(slotOn) do
                    setSlotOn(akey, false)
                end
            end
            local size = db.iconSize or 28
            for i, slot in ipairs(activeSlots()) do
                local b = icons[slot.key]
                local kind = i % 3 -- 1 full strength, 2 weak, 0 missing
                if b and kind ~= 0 then
                    local stacks
                    for _, fam in ipairs(slot.families) do
                        stacks = stacks or fam.stacks
                    end
                    showFound(b, slot, {
                        best = kind == 1,
                        expires = GetTime() + SAMPLE[(i - 1) % #SAMPLE + 1],
                    })
                    if stacks then
                        b.pvCount = b.pvCount or b:CreateFontString(nil, "OVERLAY")
                        b.pvCount:SetPoint("BOTTOMRIGHT", -1, 1)
                        applyDurFont(b.pvCount, math.max(8, math.floor(size * 0.38)))
                        b.pvCount:SetText(kind == 1 and stacks or math.max(1, stacks - 2))
                        b.pvCount:Show()
                    end
                end
            end
        end

        function M.Refresh()
            realRefresh()
            for _, b in pairs(icons) do
                if b.pvCount then
                    b.pvCount:Hide()
                end
            end
            if timer then
                draw()
            end
        end

        local function stop()
            if not timer then
                return
            end
            timer:Cancel()
            timer = nil
            M.previewing = false
            M.Refresh()
            if container and restricted() then
                pending = true -- slots that could not be switched back on
            end
            FF.print("Debuff Tracker preview cleared")
        end

        function M.Preview()
            if timer then
                stop()
                return
            end
            if container and InCombatLockdown() then
                FF.print("Debuff Tracker preview needs you out of combat")
                return
            end
            if #activeSlots() == 0 then
                FF.print("Debuff Tracker: nothing to preview - turn on a debuff under Built-in debuffs or add a custom one")
                return
            end
            timer = C_Timer.NewTimer(30, stop)
            M.previewing = true
            M.Refresh()
            FF.print("Debuff Tracker preview for 30s, press Preview again to hide")
        end

        -- Slots may only be switched back on before combat lockdown starts.
        FF.On("PLAYER_REGEN_DISABLED", stop)
    end

    FF.Command("debuffs", function(arg)
        arg = (arg or ""):lower()
        if arg == "lock" or arg == "unlock" or arg == "toggle" then
            db.locked = not db.locked
            if arg == "lock" then
                db.locked = true
            elseif arg == "unlock" then
                db.locked = false
            end
            applyLock()
            FF.print(db.locked and "Debuff Tracker locked" or "Debuff Tracker unlocked — drag the title")
        else
            FF.print("debuffs lock | unlock | toggle")
        end
    end, "lock/unlock the debuff tracker")

    FF.Settings("DebuffTracker", function(L)
        local unlock = {
            "Unlock / lock frame",
            function()
                db.locked = not db.locked
                applyLock()
                FF.print(db.locked and "Debuff Tracker locked" or "Debuff Tracker unlocked — drag the title")
            end,
        }
        L:Half(1)
        L:Header("Frame")
        L:Columns(1)
        L:Toggle("Always show", db, "alwaysShow", {
            tip = "Off: the icons only show in combat while you have a target (and while the frame is unlocked or previewing). Either way only where \"Where to show\" allows.",
            onChange = applyVisibility,
        })
        L:Where("Where to show", db.where, { width = 220, onChange = applyVisibility,
            tip = "Your group and the place both have to be ticked. Always show and combat only work inside this." })
        local isGrid = function()
            return db.grow == "grid", "Pick Grid under Grow first."
        end
        L:Select("Grow", db, "grow", {
            { "right", "Right" }, { "left", "Left" }, { "down", "Down" }, { "up", "Up" }, { "grid", "Grid" },
        }, { width = 140, onChange = function() M.Refresh() L:Refresh() end,
            tip = "Which way the icons line up from the first one. Grid wraps them into rows." })
        L:Slider("Spacing", db, "spacing", 0, 20, 1, {
            onChange = M.Refresh,
            fmt = function(v) return v .. " px" end,
            tip = "Room between the icons. 0 = they touch.",
        })
        L:Slider("Icons per row", db, "gridCols", 1, 14, 1, {
            onChange = M.Refresh,
            fmt = function(v) return tostring(v) end,
            dep = isGrid,
        })
        L:Select("New rows go", db, "gridV", { { "down", "Down" }, { "up", "Up" } },
            { width = 140, dep = isGrid, onChange = M.Refresh })
        L:Select("Rows fill from", db, "gridH", { { "right", "Left" }, { "left", "Right" } },
            { width = 140, dep = isGrid, onChange = M.Refresh,
            tip = "Left: each row starts at the left. Right: it starts at the right." })

        L:Columns()
        L:Buttons({ unlock }, { center = true, bottom = true })
        L:Half(2)
        L:Header("Look", "Grey = Missing\nRed = Lower rank / Not max stacks\nGreen = Good")
        L:Slider("Icon size", db, "iconSize", 16, 64, 1, {
            onChange = M.Refresh,
            fmt = function(v) return tostring(v) end,
        })
        L:Slider("Border size", db, "border", 0, 16, 1, {
            onChange = function() M.Refresh() L:Refresh() end, -- style and colour wake up past 0
            fmt = function(v) return v .. " px" end,
            tip = "How thick the border around each icon is. 0 = no border.",
        })
        local hasBorder = function()
            return borderSize() > 0, "Set Border size above 0 px first."
        end
        L:Select("Border style", db, "borderStyle", FF.BorderChoices, { width = 220, dep = hasBorder, onChange = M.Refresh,
            tip = "Solid is a plain edge. The others are border textures, as in ForeverAuras (which isn't needed). Textured ones look best with a bigger border size." })
        local BC = FF.C.border
        L:Color("Border color", db, "borderColor", { r = BC[1], g = BC[2], b = BC[3], a = BC[4] or 1 }, {
            dep = hasBorder, onChange = M.Refresh, alpha = true, reset = true,
            tip = "The colour of the border. Textured borders are tinted with it." })
        L:Toggle("Show duration text", db, "showDuration", {
            onChange = function()
                M.Apply()
            end,
        })
        L:Slider("Duration text size", db, "textSize", 8, 28, 1, {
            onChange = M.Refresh,
            fmt = function(v) return tostring(v) end,
            dep = function() return db.showDuration end,
        })

        local function swatch(text, kind, tip, o2)
            local d = COLORS[kind]
            o2 = o2 or {}
            o2.onChange, o2.alpha, o2.reset, o2.tip = M.Apply, kind ~= "missing", true, tip
            L:Color(text, db, d.key, { r = d.r, g = d.g, b = d.b, a = d.a }, o2)
        end
        swatch("Missing", "missing", "Shade of a debuff that isn't on the target. The icon is greyed, then tinted with this.")
        swatch("Lower rank / Not max stacks", "weak", "Tint over a debuff that is up but weak. Alpha sets how strong the tint is.")
        swatch("Good", "good", "Tint over a full-strength debuff. Alpha sets how strong the tint is; 0 shows the icon in its own colours.")


        L:Header("Built-in debuffs")
        L:Columns(2)
        for _, slot in ipairs(BUILTIN) do
            L:Toggle(slot.label, db.show, slot.key, {
                icon = slot.icon,
                onChange = function()
                    M.Apply()
                end,
            })
        end

        L:Header("Custom debuffs")
        L:Desc("Add a harmful spell by Forever spell ID (every rank you want lit needs its own ID).")
        L:Columns(2)
        L:Input("Spell ID", pendingCustom, "id", { width = 120 })
        L:Buttons({
            {
                "Add custom debuff",
                function()
                    local id = tonumber(pendingCustom.id)
                    if not id then
                        FF.print("Enter a numeric spell ID")
                        return
                    end
                    id = math.floor(id)
                    if not spellName(id) then
                        FF.print("No spell with ID " .. id .. " in this client")
                        return
                    end
                    for _, c in ipairs(db.custom) do
                        if tonumber(c.id) == id then
                            FF.print("Spell " .. id .. " is already in the list")
                            return
                        end
                    end
                    db.custom[#db.custom + 1] = { id = id, show = true }
                    pendingCustom.id = ""
                    M.Apply()
                    FF.print("Added custom debuff " .. (spellName(id) or id))
                    FF.RebuildSettings("DebuffTracker")
                end,
            },
        })
        for i, c in ipairs(db.custom) do
            local idx = i
            local id = tonumber(c.id) or 0
            L:Toggle(("%s (%d)"):format(spellName(id) or "Spell", id), c, "show", {
                onChange = M.Apply,
                indent = 12,
            })
            L:Buttons({
                {
                    "Remove #" .. idx,
                    function()
                        table.remove(db.custom, idx)
                        M.Apply()
                        FF.RebuildSettings("DebuffTracker")
                    end,
                },
            }, { indent = 12 })
        end
    end)
end)
