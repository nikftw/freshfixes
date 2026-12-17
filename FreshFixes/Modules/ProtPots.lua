local _, FF = ...
local M = FF.Module("ProtPots")

-- Protection Potions: a click-to-use bar of protection potions (after Nova
-- Consumes Helper's protection bar). One button per potion you carry: count,
-- cooldown swipe, and while its shield is up a glow in the school's colour
-- with the absorb left (when the client lets us read it; in combat it can be
-- secret, and secret numbers are only ever handed to SetText).
-- Buttons are secure (work in combat); which ones show only changes out of
-- combat. Item IDs checked on wowhead.com/forever (Dec 2026).
FF.Init("ProtPots", function()
    local readable = FF.readable
    local db = FF.DB("protpots", {
        locked = true, size = 36, spacing = 2, grow = "RIGHT", alpha = 100,
        hideMissing = true, showCount = true, showAbsorb = true, colorSchool = true,
    })
    -- where the bar doesn't show (FF.ShowsHere); new: raid instances only
    db.where = db.where or { solo = true, party = true, world = true, dungeon = true, pvp = true }

    -- { itemID, name, school, on by default }
    local POTS = {
        { 13457, "Greater Fire Protection Potion", "fire", true },
        { 13456, "Greater Frost Protection Potion", "frost", true },
        { 13458, "Greater Nature Protection Potion", "nature", true },
        { 13459, "Greater Shadow Protection Potion", "shadow", true },
        { 13461, "Greater Arcane Protection Potion", "arcane", true },
        { 13460, "Greater Holy Protection Potion", "holy", true },
        { 22682, "Frozen Rune", "fire", true },
        { 6049, "Fire Protection Potion", "fire", false },
        { 6050, "Frost Protection Potion", "frost", false },
        { 6052, "Nature Protection Potion", "nature", false },
        { 6048, "Shadow Protection Potion", "shadow", false },
        { 6051, "Holy Protection Potion", "holy", false },
    }
    local SCHOOL = {
        fire = { 1, 0.5, 0.1 }, frost = { 0.4, 0.8, 1 }, nature = { 0.3, 1, 0.3 },
        shadow = { 0.65, 0.35, 1 }, arcane = { 1, 0.5, 1 }, holy = { 1, 0.9, 0.5 },
    }
    db.items = db.items or {}
    for _, p in ipairs(POTS) do
        if db.items[p[1]] == nil then
            db.items[p[1]] = p[4]
        end
    end

    local getCount = (C_Item and C_Item.GetItemCount) or GetItemCount
    local getItemCd = (C_Container and C_Container.GetItemCooldown) or GetItemCooldown
    local getItemSpell = (C_Item and C_Item.GetItemSpell) or GetItemSpell
    local function count(id)
        local ok, n = pcall(getCount, id, false, false)
        return ok and readable(n) and n or 0
    end
    local spellOf = {} -- [itemID] = buff spell ID (read out of combat)
    local function buffSpell(id)
        if spellOf[id] == nil then
            local ok, _, sid = pcall(getItemSpell, id)
            spellOf[id] = ok and readable(sid) and sid or false
        end
        return spellOf[id] or nil
    end

    local bar, preview
    local function shown()
        return preview or not db.locked or FF.ShowsHere(db.where)
    end

    local function makeButton(i)
        local b = CreateFrame("Button", nil, bar, "SecureActionButtonTemplate")
        b:RegisterForClicks("AnyUp", "AnyDown")
        FF.Skin(b, "row")
        b.tex = b:CreateTexture(nil, "ARTWORK")
        b.tex:SetPoint("TOPLEFT", 1, -1)
        b.tex:SetPoint("BOTTOMRIGHT", -1, 1)
        b.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        b.cd = CreateFrame("Cooldown", nil, b, "CooldownFrameTemplate")
        b.cd:SetAllPoints(b.tex)
        b.cd:SetDrawEdge(false)
        b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
        b.count:SetPoint("BOTTOMRIGHT", -2, 2)
        b.absorb = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
        b.absorb:SetPoint("TOP", b, "BOTTOM", 0, -2)
        b.glow = b:CreateTexture(nil, "OVERLAY")
        b.glow:SetPoint("TOPLEFT", -3, 3)
        b.glow:SetPoint("BOTTOMRIGHT", 3, -3)
        b.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
        b.glow:SetBlendMode("ADD")
        b.glow:SetTexCoord(0.2, 0.8, 0.2, 0.8)
        b.glow:Hide()
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetItemByID(self.itemID)
            GameTooltip:AddLine(preview and "Preview - clicking does nothing"
                or ("%d in bags - click to use"):format(count(self.itemID)), 0.4, 0.8, 1)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function(self)
            if GameTooltip:IsOwned(self) then
                GameTooltip:Hide()
            end
        end)
        bar.buttons[i] = b
        return b
    end

    -- Live bits (any time, also in combat): counts, cooldowns, shields up
    local function update()
        if not (bar and bar:IsShown()) then
            return
        end
        for _, b in ipairs(bar.buttons) do
            if b:IsShown() and b.itemID then
                local id, n = b.itemID, preview and 3 or count(b.itemID)
                b.count:SetText(db.showCount and n or "")
                b.tex:SetDesaturated(n == 0)
                b.tex:SetAlpha(n == 0 and 0.45 or 1)
                local ok, start, dur = pcall(getItemCd, id)
                if ok and readable(start) and readable(dur) and start and dur and dur > 1.5 then
                    b.cd:SetCooldown(start, dur)
                elseif ok and readable(start) then
                    b.cd:Clear()
                end
                -- the shield: glow, and the absorb left when we may read it
                local up, points = false, nil
                local sid = buffSpell(id)
                if sid and not preview then
                    local okA, a = pcall(C_UnitAuras.GetPlayerAuraBySpellID, sid)
                    if okA and readable(a) and a then
                        up = true
                        if readable(a.points) and type(a.points) == "table" then
                            points = a.points[1]
                        end
                    end
                end
                local c = SCHOOL[b.school] or FF.C.good
                b.glow:SetVertexColor(c[1], c[2], c[3], 1)
                b.glow:SetShown(up)
                if up and db.showAbsorb and points ~= nil then
                    b.absorb:SetText(points) -- may be secret: SetText takes it
                    if db.colorSchool then
                        b.absorb:SetTextColor(c[1], c[2], c[3])
                    else
                        b.absorb:SetTextColor(1, 1, 1)
                    end
                    b.absorb:Show()
                else
                    b.absorb:Hide()
                end
            end
        end
    end

    -- Which buttons, where (out of combat only: secure buttons)
    local function layout()
        if InCombatLockdown() then
            return
        end
        if not bar then
            bar = CreateFrame("Frame", "FreshFixesProtBar", UIParent)
            bar:SetSize(10, 10)
            FF.RestorePosition(bar, "ProtBar", "CENTER", 0, 210)
            bar:SetMovable(true)
            bar:SetClampedToScreen(true)
            local mover = CreateFrame("Frame", nil, bar)
            mover:SetAllPoints()
            mover:SetFrameLevel(bar:GetFrameLevel() + 10)
            mover:EnableMouse(true)
            mover:RegisterForDrag("LeftButton")
            mover:SetScript("OnDragStart", function() bar:StartMoving() end)
            mover:SetScript("OnDragStop", function()
                bar:StopMovingOrSizing()
                FF.SavePosition(bar, "ProtBar")
            end)
            local shade = mover:CreateTexture(nil, "BACKGROUND")
            shade:SetAllPoints()
            shade:SetColorTexture(FF.C.accent[1], FF.C.accent[2], FF.C.accent[3], 0.25)
            local label = FF.Text(mover, "small")
            label:SetPoint("BOTTOM", mover, "TOP", 0, 2)
            label:SetText("Protection Potions - drag me")
            mover:Hide()
            bar.mover = mover
            bar.buttons = {}
        end
        if not shown() then
            bar:Hide()
            return
        end
        local n, size, gap = 0, db.size, db.spacing
        for _, p in ipairs(POTS) do
            local id = p[1]
            if db.items[id] and (preview or not db.hideMissing or count(id) > 0) then
                n = n + 1
                local b = bar.buttons[n] or makeButton(n)
                b.itemID, b.school = id, p[3]
                b:SetAttribute("type", not preview and "item" or nil)
                b:SetAttribute("item", "item:" .. id)
                b:SetAttribute("unit", "player")
                b.tex:SetTexture(C_Item.GetItemIconByID(id) or 134400)
                b:SetSize(size, size)
                b:SetAlpha((db.alpha or 100) / 100)
                b:ClearAllPoints()
                local o = (n - 1) * (size + gap)
                local g = db.grow
                b:SetPoint(g == "LEFT" and "RIGHT" or g == "UP" and "BOTTOM" or g == "DOWN" and "TOP" or "LEFT",
                    g == "LEFT" and -o or g == "RIGHT" and o or 0, g == "UP" and o or g == "DOWN" and -o or 0)
                b:Show()
            end
        end
        for i = n + 1, #bar.buttons do
            bar.buttons[i]:Hide()
            bar.buttons[i].itemID = nil
        end
        local slots = math.max(n, db.locked and 0 or 4)
        local long = math.max(10, slots * size + math.max(0, slots - 1) * gap)
        local vertical = db.grow == "UP" or db.grow == "DOWN"
        bar:SetSize(vertical and size or long, vertical and long or size)
        bar.mover:SetShown(not db.locked)
        bar:SetShown(n > 0 or not db.locked)
        update()
    end
    M.Layout = layout

    -- bag changes can add or remove a button: out of combat only
    local pending
    local function soon()
        if pending then
            return
        end
        pending = true
        C_Timer.After(0.3, function()
            pending = false
            layout()
        end)
    end
    FF.On("FF_READY", soon)
    FF.On("FF_ZONE", soon)
    FF.On("GROUP_ROSTER_UPDATE", soon)
    FF.On("PLAYER_REGEN_ENABLED", soon)
    FF.On("BAG_UPDATE_DELAYED", function()
        if InCombatLockdown() then
            update()
        else
            soon()
        end
    end)
    FF.On("BAG_UPDATE_COOLDOWN", update)
    local auras = CreateFrame("Frame") -- only my own auras
    auras:RegisterUnitEvent("UNIT_AURA", "player")
    auras:SetScript("OnEvent", update)

    function M.Preview()
        if InCombatLockdown() then
            return
        end
        if preview then
            preview:Cancel()
            preview = nil
            layout()
            return
        end
        preview = C_Timer.NewTimer(30, function()
            preview = nil
            layout()
        end)
        layout()
        FF.print("Protection Potions preview for 30s (every potion you ticked, nothing is used); press Preview again to hide.")
    end

    FF.Command("prot", function()
        db.locked = not db.locked
        layout()
    end, "unlock / lock the Protection Potions bar")

    FF.Settings("ProtPots", function(L)
        local redraw = function() layout() end
        L:Header("Protection Potions bar")
        L:Desc("A button for each protection potion you carry: click to drink (works in combat). While a shield is up the button glows in its school's colour and shows the absorb left when the game lets add-ons read it.")
        L:Buttons({ { "Unlock / lock", function() db.locked = not db.locked; layout() end,
            "Shows the bar so you can drag it where you want it. Its buttons can't be used while unlocked." } })
        L:Where("Where to show", db.where, { width = 220, onChange = redraw,
            tip = "Tick where the bar may show. Your group and the place both have to be ticked." })

        L:Header("Potions")
        for _, p in ipairs(POTS) do
            L:Toggle(p[2], db.items, p[1], { onChange = redraw })
        end

        L:Header("Look")
        L:Toggle("Hide potions you don't carry", db, "hideMissing", { onChange = redraw })
        L:Toggle("Show how many you carry", db, "showCount", { onChange = redraw })
        L:Toggle("Show the absorb left", db, "showAbsorb", { onChange = redraw })
        L:Toggle("Colour the absorb by school", db, "colorSchool", { onChange = redraw,
            dep = function() return db.showAbsorb end })
        L:Slider("Button size", db, "size", 20, 64, 1, { onChange = redraw })
        L:Slider("Spacing", db, "spacing", 0, 20, 1, { onChange = redraw })
        L:Slider("Opacity", db, "alpha", 10, 100, 5, { onChange = redraw })
        L:Select("Grow", db, "grow", { { "RIGHT", "Right" }, { "LEFT", "Left" }, { "DOWN", "Down" }, { "UP", "Up" } },
            { onChange = redraw })
    end)
end)
