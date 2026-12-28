local _, FF = ...
local M = FF.Module("CoTank")

-- A small clickable frame for the other tank: health, their target, and
-- their debuffs (game-rendered when available). Secure attributes and size
-- only change out of combat.
-- Game-rendered debuff row (Blizzard AuraContainer), growing left. Keeps
-- working in combat when aura data is secret. Returns a container or nil.
local function auraContainer(parent, unit, filter, max, size, exclude)
    if not C_AddOns.IsAddOnLoaded("Blizzard_AuraContainer") then
        pcall(C_AddOns.LoadAddOn, "Blizzard_AuraContainer")
    end
    local ok, c = pcall(CreateFrame, "AuraContainer", nil, parent, "CustomAuraContainerTemplate")
    if not ok or not c then
        return
    end
    local span = max * size -- icons touch, no spacing
    local good = pcall(function()
        c:SetSize(span, size)
        c:SetFlowLayoutAxis(AnchorUtil.FlowLayoutAxis.Horizontal)
        c:SetFlowLayoutAnchorPoint("RIGHT")
        c:SetFlowLayoutGrowthDirection(AnchorUtil.FlowDirection.Left, AnchorUtil.FlowDirection.Down)
        c:SetFlowLayoutMaximumLineSize(span)
        c:SetUnit(unit)
        -- a group, not a slot: a slot holds one aura and isn't laid out
        c:AddAuraGroup("ff", filter, {
            maxFrameCount = max,
            candidateFilters = exclude and next(exclude) and { excludeSpellIDs = exclude } or nil,
            layout = { elementWidth = size, elementHeight = size },
            initializeFrame = function(button)
                button:SetSize(size, size)
                local icon = button:CreateTexture(nil, "ARTWORK")
                icon:SetAllPoints()
                icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                button:SetIcon(icon)
                local stacks = button:CreateFontString(nil, "OVERLAY")
                stacks:SetFontObject(FF.Fonts.outline)
                stacks:SetPoint("BOTTOMRIGHT", 2, -2)
                pcall(button.SetApplicationCount, button, stacks, {})
                pcall(button.EnableMouse, button, false) -- clicks go to the frame
            end,
        })
    end)
    if not good then
        c:Hide()
        return
    end
    return c
end

FF.Init("CoTank", function()
    local readable = FF.readable
    local db = FF.DB("cotank", {
        onlyWhenTank = true, debuffs = true, width = 200, height = 50, scale = 1,
        showTarget = false, targetIcon = true, targetName = true, targetHP = true, targetSize = 12,
        showPct = true, colorBy = "class", debuffCount = 4, debuffSize = 16,
        showPower = true, powerHeight = 4,
        bgAlpha = 70, hideDebuffs = "", debuffPos = "overlay", border = 0, nicknames = true, debuffFilter = "HARMFUL",
        pick = "",
    })
    local MAX_AURAS = 8
    local btn, unit, pending, unlocked
    local sample -- Preview's made-up co-tank; while set, real updates leave the frame alone

    -- "12345, 67890" -> { [12345] = true, ... }
    local function hiddenSet()
        local set = {}
        for id in (db.hideDebuffs or ""):gmatch("%d+") do
            set[tonumber(id)] = true
        end
        return set
    end

    -- true only for a readable true (a hidden value can't be tested)
    local function yes(v)
        return readable(v) and v and true or false
    end

    local function roleTank(u)
        local role = UnitGroupRolesAssigned(u)
        return readable(role) and role == "TANK"
    end

    local function isTank(u)
        return roleTank(u) or yes(GetPartyAssignment("MAINTANK", u))
    end

    -- Pinned name first, then the raid's Main Tank, then anyone with the Tank role
    local function findCoTank()
        if not IsInGroup() then
            return
        end
        if db.pick and db.pick ~= "" then
            local u = FF.UnitByKey(db.pick)
            if u and not yes(UnitIsUnit(u, "player")) then
                return u
            end
        end
        local byRole
        for _, u in ipairs(FF.GroupUnits()) do
            if not yes(UnitIsUnit(u, "player")) then
                if yes(GetPartyAssignment("MAINTANK", u)) then
                    return u
                end
                if not byRole and roleTank(u) then
                    byRole = u
                end
            end
        end
        return byRole
    end

    -- Health colour: class, a single colour, or by HP value (red -> yellow -> green)
    local RED, YELLOW, GREEN = { 0.85, 0.2, 0.2 }, { 0.95, 0.78, 0.2 }, { 0.3, 0.8, 0.3 }
    local function gradient(p)
        local a, b = RED, YELLOW
        if p > 0.5 then
            a, b, p = YELLOW, GREEN, p - 0.5
        end
        p = p * 2
        return a[1] + (b[1] - a[1]) * p, a[2] + (b[2] - a[2]) * p, a[3] + (b[3] - a[3]) * p
    end

    -- When health is hidden from addons, the game evaluates this colour curve for us
    local curve
    local function colourCurve()
        if curve == nil then
            curve = false
            pcall(function()
                local c = C_CurveUtil.CreateColorCurve()
                c:SetType(Enum.LuaCurveType.Linear)
                c:AddPoint(0, CreateColor(RED[1], RED[2], RED[3]))
                c:AddPoint(0.5, CreateColor(YELLOW[1], YELLOW[2], YELLOW[3]))
                c:AddPoint(1, CreateColor(GREEN[1], GREEN[2], GREEN[3]))
                curve = c
            end)
        end
        return curve
    end

    local function fixedColour()
        local class = unit and select(2, UnitClass(unit))
        if not readable(class) then
            class = nil -- hidden: can't look it up
        end
        local c = db.colorBy == "class" and class and RAID_CLASS_COLORS[class]
            or db.healthColor or { r = GREEN[1], g = GREEN[2], b = GREEN[3] }
        return c.r, c.g, c.b
    end

    local function paint(r, g, b, tint)
        btn.health:SetStatusBarColor(r, g, b)
        if tint then
            btn.health.bg:SetColorTexture(r * 0.22, g * 0.22, b * 0.22, 0.9)
        else
            btn.health.bg:SetColorTexture(0.06, 0.06, 0.07, 0.9)
        end
    end

    local function colourHealth(cur, max)
        if db.colorBy ~= "health" then
            local r, g, b = fixedColour()
            paint(r, g, b, true)
            return
        end
        if readable(cur) and readable(max) and max and max > 0 then
            paint(gradient(math.min(1, cur / max)))
            return
        end
        local c = colourCurve()
        if c and UnitHealthPercent then
            local ok, col = pcall(UnitHealthPercent, unit, true, c)
            -- col may be hidden: never test it, a nil one just fails inside pcall
            if ok and pcall(function() btn.health:SetStatusBarColor(col:GetRGB()) end) then
                btn.health.bg:SetColorTexture(0.06, 0.06, 0.07, 0.9)
                return
            end
        end
        paint(fixedColour()) -- can't tell: class colour
    end

    -- Border = the background showing around the health bar (0-3px).
    -- Debuffs either overlay the right end of the health bar (default) or sit
    -- in their own row underneath. Icons touch, at exactly the set size.
    local function layout()
        if not btn or InCombatLockdown() then
            pending = true
            return
        end
        btn:SetSize(db.width, db.height)
        btn:SetScale(db.scale)
        local bg = FF.C.bg
        FF.SetBg(btn, { bg[1], bg[2], bg[3], db.bgAlpha / 100 })
        local b, size = db.border, db.debuffSize
        local row = db.debuffs and db.debuffPos == "row"
        local th = db.showTarget and (db.targetSize + 4) or 0 -- target row
        local below = row and (math.max(size, th) + b) or (th > 0 and th + b or 0)
        btn.health:ClearAllPoints()
        btn.health:SetPoint("TOPLEFT", b, -b)
        btn.health:SetPoint("TOPRIGHT", -b, -b)
        local power = db.showPower and db.powerHeight or 0
        btn.health:SetHeight(math.max(8, db.height - 2 * b - below - power))
        btn.power:ClearAllPoints()
        btn.power:SetPoint("TOPLEFT", btn.health, "BOTTOMLEFT")
        btn.power:SetPoint("TOPRIGHT", btn.health, "BOTTOMRIGHT")
        btn.power:SetHeight(math.max(1, power))
        btn.power:SetShown(db.showPower)
        btn.tgt:SetShown(db.showTarget)
        btn.pct:SetShown(db.showPct)
        for i = 1, MAX_AURAS do
            btn.auras[i]:SetSize(size, size)
        end
        M.PlaceAuras(db.debuffCount)
        if btn.container then
            btn.container:ClearAllPoints()
            if row then
                btn.container:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -b, b)
            else
                btn.container:SetPoint("CENTER", btn, "CENTER", 0, 0)
            end
        end
        -- name left, percent right; overlaid debuffs float above both
        btn.pct:ClearAllPoints()
        btn.pct:SetPoint("RIGHT", btn.health, "RIGHT", -4, 0)
        btn.name:ClearAllPoints()
        btn.name:SetPoint("LEFT", btn.health, "LEFT", 4, 0)
        btn.name:SetPoint("RIGHT", btn.health, "RIGHT", -(db.showPct and 40 or 4), 0)
        -- target row: [raid icon] name ........ hp%
        local t, ts = btn.tgt, db.targetSize
        t:ClearAllPoints()
        t:SetPoint("BOTTOMLEFT", b, b)
        t:SetPoint("BOTTOMRIGHT", row and -(b + db.debuffCount * size + 2) or -b, b)
        t:SetHeight(row and math.max(size, th) or th)
        t.icon:SetSize(ts + 2, ts + 2)
        t.icon:SetShown(db.targetIcon)
        t.name:SetFont(FF.FONT, ts, "OUTLINE")
        t.hp:SetFont(FF.FONT, ts, "OUTLINE")
        t.name:ClearAllPoints()
        t.name:SetPoint("LEFT", db.targetIcon and (ts + 7) or 4, 0)
        t.name:SetPoint("RIGHT", t.hp, db.targetHP and "LEFT" or "RIGHT", -4, 0)
        t.name:SetShown(db.targetName)
        t.hp:SetShown(db.targetHP)
        btn.sep:SetShown(db.showPower)
    end

    -- Overlay: n icons centred on the frame. Row: right-aligned along the bottom.
    function M.PlaceAuras(n)
        if not btn then
            return
        end
        local b, size = db.border, db.debuffSize
        local row = db.debuffPos == "row"
        for i = 1, MAX_AURAS do
            local t = btn.auras[i]
            t:ClearAllPoints()
            if row then
                t:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -b - (i - 1) * size, b)
            else
                t:SetPoint("CENTER", btn, "CENTER", (i - 1) * size - (n - 1) * size / 2, 0)
            end
        end
    end

    local function build()
        btn = CreateFrame("Button", "FreshFixesCoTank", UIParent, "SecureUnitButtonTemplate")
        FF.RestorePosition(btn, "CoTank", "CENTER", 0, -180)
        -- standard unit-frame clicks: left targets, right opens the unit menu
        btn:SetAttribute("type1", "target")
        btn:SetAttribute("type2", "togglemenu")
        btn:RegisterForClicks("AnyUp")
        btn:SetMovable(true)
        btn:SetClampedToScreen(true)
        btn:SetScript("OnDragStart", function(self)
            if not InCombatLockdown() then -- secure frame: can't move in combat
                self:StartMoving()
            end
        end)
        btn:SetScript("OnDragStop", function(self)
            self:StopMovingOrSizing()
            FF.SavePosition(self, "CoTank")
        end)
        FF.Skin(btn, "bg")
        for _, e in ipairs(btn.ffEdges or {}) do
            e:Hide() -- no border
        end

        btn.health = CreateFrame("StatusBar", nil, btn)
        btn.health:SetPoint("TOPLEFT", 2, -2)
        btn.health:SetPoint("TOPRIGHT", -2, -2)
        btn.health:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
        btn.health.bg = btn.health:CreateTexture(nil, "BACKGROUND")
        btn.health.bg:SetAllPoints()
        btn.health.bg:SetColorTexture(0, 0, 0, 0.5)

        -- resource bar (mana / rage / energy), coloured by power type
        btn.power = CreateFrame("StatusBar", nil, btn)
        btn.power:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
        btn.power.bg = btn.power:CreateTexture(nil, "BACKGROUND")
        btn.power.bg:SetAllPoints()
        btn.power.bg:SetColorTexture(0, 0, 0, 0.6)
        btn.sep = btn.power:CreateTexture(nil, "OVERLAY") -- 1px line between the bars
        btn.sep:SetPoint("TOPLEFT")
        btn.sep:SetPoint("TOPRIGHT")
        btn.sep:SetColorTexture(0, 0, 0, 1)
        btn.sep:SetHeight(FF.PixelHeight(btn, 1))

        -- text and debuffs live on a layer above the health bar
        btn.top = CreateFrame("Frame", nil, btn)
        btn.top:SetAllPoints()
        btn.top:SetFrameLevel(btn.health:GetFrameLevel() + 5)
        btn.name = FF.Text(btn.top, "outline")
        btn.name:SetJustifyH("LEFT")
        btn.name:SetWordWrap(false)
        btn.pct = FF.Text(btn.top, "outline")
        -- their target; refreshed a few times a second while shown (no events
        -- exist for another player's target)
        local t = CreateFrame("Frame", nil, btn.top)
        t.icon = t:CreateTexture(nil, "ARTWORK")
        t.icon:SetPoint("LEFT", 3, 0)
        t.icon:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcons")
        t.name = t:CreateFontString(nil, "OVERLAY")
        t.name:SetJustifyH("LEFT")
        t.name:SetWordWrap(false)
        t.hp = t:CreateFontString(nil, "OVERLAY")
        t.hp:SetPoint("RIGHT", -4, 0)
        t.hp:SetJustifyH("RIGHT")
        local acc = 0
        t:SetScript("OnUpdate", function(_, dt)
            acc = acc + dt
            if acc >= 0.25 then
                acc = 0
                M.UpdateTarget()
            end
        end)
        btn.tgt = t

        btn.debuffLayer = CreateFrame("Frame", nil, btn)
        btn.debuffLayer:SetAllPoints()
        btn.debuffLayer:SetFrameLevel(btn.top:GetFrameLevel() + 5) -- above the text
        btn.auras = {}
        for i = 1, MAX_AURAS do
            local t = btn.debuffLayer:CreateTexture(nil, "OVERLAY", nil, 1)
            t:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            t.edge = btn.debuffLayer:CreateTexture(nil, "OVERLAY") -- 1px outline
            t.edge:SetPoint("TOPLEFT", t, -1, 1)
            t.edge:SetPoint("BOTTOMRIGHT", t, 1, -1)
            t.edge:SetColorTexture(0, 0, 0, 1)
            t.edge:Hide()
            hooksecurefunc(t, "Show", function() t.edge:Show() end)
            hooksecurefunc(t, "Hide", function() t.edge:Hide() end)
            t.count = btn.debuffLayer:CreateFontString(nil, "OVERLAY")
            t.count:SetFontObject(FF.Fonts.outline)
            t.count:SetPoint("BOTTOMRIGHT", t, 2, -2)
            t:Hide()
            btn.auras[i] = t
        end

        -- Game-rendered debuffs when available (keeps working when auras are secret)
        btn.container = auraContainer(btn.debuffLayer, "player", db.debuffFilter, db.debuffCount, db.debuffSize, hiddenSet())
        if btn.container then
            btn.container:SetFrameLevel(btn.debuffLayer:GetFrameLevel() + 1)
        end

        btn.events = CreateFrame("Frame")
        btn.events:SetScript("OnEvent", function(_, event)
            if event == "UNIT_AURA" then
                M.UpdateAuras()
            elseif event == "UNIT_TARGET" then
                M.UpdateTarget()
            elseif event == "UNIT_POWER_UPDATE" or event == "UNIT_MAXPOWER" or event == "UNIT_DISPLAYPOWER" then
                M.UpdatePower()
            else
                M.UpdateHealth()
            end
        end)
        btn:Hide()
        layout()
    end

    -- Values may be hidden from addons; the status bar can still draw them
    function M.UpdatePower()
        if sample or not unit or not db.showPower then
            return
        end
        local ptype, token = UnitPowerType(unit)
        local c = (PowerBarColor and (PowerBarColor[token] or PowerBarColor[ptype])) or { r = 0.3, g = 0.5, b = 1 }
        btn.power:SetStatusBarColor(c.r, c.g, c.b)
        pcall(btn.power.SetMinMaxValues, btn.power, 0, UnitPowerMax(unit))
        pcall(btn.power.SetValue, btn.power, UnitPower(unit))
    end

    local function setPct(fs, u)
        local cur, max = UnitHealth(u), UnitHealthMax(u)
        if readable(cur) and readable(max) and max and max > 0 then
            fs:SetText(("%d%%"):format(cur / max * 100))
            return
        end
        -- other players' health is hidden from addons here: let the game
        -- format and draw the percentage without us reading it
        -- (pct may be hidden from us: never test or compare it, just hand it over)
        local scale = CurveConstants and CurveConstants.ScaleTo100
        local ok, pct = pcall(UnitHealthPercent, u, true, scale)
        if ok then
            if scale and pcall(fs.SetFormattedText, fs, "%.0f%%", pct) then
                return
            elseif not scale and readable(pct) and type(pct) == "number" then
                fs:SetFormattedText("%.0f%%", pct * 100)
                return
            end
        end
        fs:SetText("")
    end

    function M.UpdateHealth()
        if sample then
            return
        end
        if not unit then
            paint(fixedColour())
            btn.health:SetValue(0) -- unlocked with nobody to show
            btn.power:SetValue(0)
            btn.pct:SetText("")
            return
        end
        local cur, max = UnitHealth(unit), UnitHealthMax(unit)
        pcall(btn.health.SetMinMaxValues, btn.health, 0, max)
        pcall(btn.health.SetValue, btn.health, cur)
        -- dead or offline: grey bar and a word instead of a number
        local dead, online = UnitIsDeadOrGhost(unit), UnitIsConnected(unit)
        local gone = (readable(online) and online == false and "Offline") or (readable(dead) and dead and "Dead")
        if gone then
            paint(0.35, 0.35, 0.37)
            pcall(btn.health.SetValue, btn.health, max)
            btn.pct:SetText(db.showPct and gone or "")
            return
        end
        colourHealth(cur, max)
        if db.showPct then
            setPct(btn.pct, unit)
        else
            btn.pct:SetText("")
        end
    end

    function M.UpdateTarget()
        if sample then
            return
        end
        local t = btn.tgt
        local tu = unit and (unit .. "target")
        -- in combat these can be hidden from addons: a hidden value must never
        -- be tested in an if (that errors), only passed on for the game to draw
        local exists = tu and UnitExists(tu)
        if not tu or not db.showTarget or (readable(exists) and not exists) then
            t.name:SetText("")
            t.hp:SetText("")
            t.icon:SetAlpha(0)
            return
        end
        if db.targetName and not pcall(t.name.SetText, t.name, (UnitName(tu))) then
            t.name:SetText("")
        end
        if db.targetHP then
            setPct(t.hp, tu)
        end
        if db.targetIcon then
            local idx = GetRaidTargetIndex(tu)
            local shown = false
            if type(idx) == "nil" then -- type() is safe on hidden values
                shown = false
            elseif t.icon.SetSpriteSheetCell then
                -- same call as Blizzard's target frame; takes hidden values too
                shown = pcall(t.icon.SetSpriteSheetCell, t.icon, idx, 4, 4)
            elseif readable(idx) and type(idx) == "number" and idx >= 1 and idx <= 8 then
                local c, r = (idx - 1) % 4, math.floor((idx - 1) / 4)
                t.icon:SetTexCoord(c / 4, (c + 1) / 4, r / 4, (r + 1) / 4)
                shown = true
            end
            t.icon:SetAlpha(shown and 1 or 0)
        end
    end


    -- One path for every refresh, so toggling debuffs always restores them
    function M.UpdateAuras()
        if not btn or sample then
            return
        end
        for i = 1, MAX_AURAS do
            btn.auras[i]:Hide()
            btn.auras[i].count:SetText("")
        end
        if btn.container then
            local c = btn.container
            if not (unit and db.debuffs) then
                c:Hide()
            elseif not c:IsShown() then
                c:Show()
                pcall(c.UpdateAllAuras, c) -- catch up after being hidden (SetUnit is a no-op for the same unit)
            end
            return
        end
        if not unit or not db.debuffs then
            return
        end
        local hide, n = hiddenSet(), 0
        for i = 1, 40 do
            local a = C_UnitAuras.GetAuraDataByIndex(unit, i, db.debuffFilter)
            if not a or not readable(a.icon) or not readable(a.spellId) then
                break
            end
            if not hide[a.spellId] then
                n = n + 1
                local t = btn.auras[n]
                FF.SetIcon(t, a.icon)
                t:Show()
                if readable(a.applications) and a.applications and a.applications > 1 then
                    t.count:SetText(a.applications)
                end
                if n >= db.debuffCount then
                    break
                end
            end
        end
        M.PlaceAuras(n)
    end

    local function refresh()
        if not btn then
            return
        end
        layout()
        if sample then
            sample.draw()
            return
        end
        M.UpdateHealth()
        M.UpdatePower()
        M.UpdateTarget()
        M.UpdateAuras()
    end

    local function setName(u)
        local name = u and (UnitName(u))
        if not readable(name) then
            -- hidden: let the game draw it
            if not pcall(btn.name.SetText, btn.name, name) then
                btn.name:SetText("")
            end
            return
        end
        name = name or ""
        btn.name:SetText(db.nicknames and u and FF.NickOr(FF.UnitKey(u), name) or name)
    end

    local function assign()
        if sample then
            pending = true -- the preview owns the frame; catch up when it ends
            refresh() -- redraw the sample with the changed settings
            return
        end
        if InCombatLockdown() then
            pending = true
            -- the roster can shuffle raid unit IDs mid-fight; the click target
            -- can't change until combat ends, so show whoever it clicks now
            if btn and unit then
                setName(unit)
                refresh()
            end
            return
        end
        pending = false
        local u = findCoTank()
        local show = u and (not db.onlyWhenTank or isTank("player")) or unlocked
        if not btn then
            if not show then
                return
            end
            build()
        end
        unit = u
        btn:SetAttribute("unit", u)
        if btn.container and u then
            pcall(btn.container.SetUnit, btn.container, u)
        end
        btn.events:UnregisterAllEvents()
        if u then
            btn.events:RegisterUnitEvent("UNIT_HEALTH", u)
            btn.events:RegisterUnitEvent("UNIT_MAXHEALTH", u)
            btn.events:RegisterUnitEvent("UNIT_CONNECTION", u)
            if db.showPower then
                btn.events:RegisterUnitEvent("UNIT_POWER_UPDATE", u)
                btn.events:RegisterUnitEvent("UNIT_MAXPOWER", u)
                btn.events:RegisterUnitEvent("UNIT_DISPLAYPOWER", u)
            end
            if not btn.container then -- the game-rendered row updates itself
                btn.events:RegisterUnitEvent("UNIT_AURA", u)
            end
            btn.events:RegisterUnitEvent("UNIT_TARGET", u)
        end
        setName(u)
        refresh()
        if u and show and not unlocked then
            -- the game hides it (even in combat) if they leave the group
            RegisterUnitWatch(btn)
        else
            UnregisterUnitWatch(btn)
            btn:SetShown(show and true or false)
        end
    end

    local function pickTarget()
        if InCombatLockdown() then
            FF.print("Not in combat")
            return
        end
        if not (UnitIsPlayer("target") and (UnitInParty("target") or UnitInRaid("target")))
            or UnitIsUnit("target", "player") then
            FF.print("Target the other tank (in your group) first")
            return
        end
        db.pick = FF.UnitKey("target") or ""
        assign()
    end

    FF.On("GROUP_ROSTER_UPDATE", assign)
    FF.On("PLAYER_ROLES_ASSIGNED", assign)
    FF.On("FF_READY", assign)
    FF.On("PLAYER_REGEN_ENABLED", function()
        if pending then
            assign()
        end
    end)

    local function toggleLock()
        if InCombatLockdown() then
            FF.print("Not in combat")
            return
        end
        unlocked = not unlocked
        assign()
        if btn then
            if unlocked then
                btn:RegisterForDrag("LeftButton")
            else
                btn:RegisterForDrag() -- no buttons = not draggable (nil is rejected)
            end
            if not btn.anchor then
                local a = CreateFrame("Frame", nil, btn)
                a:SetPoint("BOTTOMLEFT", btn, "TOPLEFT", 0, 1)
                a:SetPoint("BOTTOMRIGHT", btn, "TOPRIGHT", 0, 1)
                a:SetHeight(FF.UI.TITLE_H)
                FF.Skin(a, "panel", false)
                a.text = FF.Text(a, "small")
                a.text:SetPoint("LEFT", 5, 0)
                a.text:SetPoint("RIGHT", -5, 0)
                a.text:SetJustifyH("LEFT")
                a.text:SetText("Co-tank - drag me")
                a:EnableMouse(true)
                a:RegisterForDrag("LeftButton")
                a:SetScript("OnDragStart", function()
                    if not InCombatLockdown() then
                        btn:StartMoving()
                    end
                end)
                a:SetScript("OnDragStop", function()
                    btn:StopMovingOrSizing()
                    FF.SavePosition(btn, "CoTank")
                end)
                btn.anchor = a
            end
            btn.anchor:SetShown(unlocked)
        end
    end

    -- Preview: the real frame, current settings, a made-up co-tank. The secure
    -- button only changes out of combat; its unit is cleared so clicks do nothing.
    do
        local PREVIEW_SECONDS = 30
        local SAMPLE_DEBUFFS = { { 11597, 5 }, { 12294 }, { 10894 }, { 6343 }, { 1160 }, { 116 }, { 172 }, { 1715 } }
        local timer

        local function draw()
            local s = sample
            btn.name:SetText(s.name)
            btn.health:SetMinMaxValues(0, 1)
            btn.health:SetValue(s.hp)
            if db.colorBy == "health" then
                paint(gradient(s.hp))
            else
                local c = db.colorBy == "class" and RAID_CLASS_COLORS[s.class]
                    or db.healthColor or { r = GREEN[1], g = GREEN[2], b = GREEN[3] }
                paint(c.r, c.g, c.b, true)
            end
            btn.pct:SetText(db.showPct and ("%d%%"):format(s.hp * 100) or "")
            local c = PowerBarColor and PowerBarColor.RAGE or { r = 1, g = 0, b = 0 }
            btn.power:SetStatusBarColor(c.r, c.g, c.b)
            btn.power:SetMinMaxValues(0, 100)
            btn.power:SetValue(s.rage)
            local t = btn.tgt
            t.name:SetText(db.targetName and s.target or "")
            t.hp:SetText(db.targetHP and ("%d%%"):format(s.targetHP * 100) or "")
            if t.icon.SetSpriteSheetCell then
                t.icon:SetSpriteSheetCell(s.mark, 4, 4)
            else
                local col, row = (s.mark - 1) % 4, math.floor((s.mark - 1) / 4)
                t.icon:SetTexCoord(col / 4, (col + 1) / 4, row / 4, (row + 1) / 4)
            end
            t.icon:SetAlpha(1)
            -- our own icons stand in for the game-rendered row (it shows real auras)
            if btn.container then
                btn.container:Hide()
            end
            local hide, n = hiddenSet(), 0
            for i = 1, MAX_AURAS do
                btn.auras[i]:Hide()
                btn.auras[i].count:SetText("")
            end
            if db.debuffs then
                for _, d in ipairs(SAMPLE_DEBUFFS) do
                    if n >= db.debuffCount then
                        break
                    end
                    if not hide[d[1]] then
                        n = n + 1
                        local a = btn.auras[n]
                        FF.SetIcon(a, C_Spell.GetSpellTexture(d[1]) or "Interface\\Icons\\INV_Misc_QuestionMark")
                        a:Show()
                        if d[2] then
                            a.count:SetText(d[2])
                        end
                    end
                end
            end
            M.PlaceAuras(n)
        end

        local function stop()
            if timer then
                timer:Cancel()
                timer = nil
            end
            if not sample then
                return
            end
            sample = nil
            FF.print("Co-tank preview cleared.")
            -- wipe the sample values the real updates may not overwrite
            btn.pct:SetText("")
            btn.health:SetValue(0)
            btn.power:SetValue(0)
            if InCombatLockdown() then
                pending = true -- the secure frame catches up when combat ends
                setName(unit)
                refresh()
            else
                assign()
            end
        end

        -- still before lockdown, so the real co-tank can take the frame back
        FF.On("PLAYER_REGEN_DISABLED", stop)

        function M.Preview()
            if sample then
                stop()
                return
            end
            if InCombatLockdown() then
                FF.print("Co-tank preview only works out of combat.")
                return
            end
            if not btn then
                build()
            end
            sample = { name = "Brakkus", class = "WARRIOR", hp = 0.72, rage = 45,
                target = "Ragnaros", targetHP = 0.63, mark = 8, draw = draw }
            UnregisterUnitWatch(btn)
            btn:SetAttribute("unit", nil)
            btn:Show()
            refresh()
            timer = C_Timer.NewTimer(PREVIEW_SECONDS, stop)
            FF.print(("Co-tank preview for %ds, press Preview again to hide."):format(PREVIEW_SECONDS))
        end
    end

    FF.Settings("CoTank", function(L)
        L:Header("When to show")
        L:Toggle("Only when I'm a tank", db, "onlyWhenTank", { onChange = assign,
            tip = "You count as a tank with the Tank role or as one of the raid's Main Tanks" })
        L:Buttons({ { "Unlock / lock frame", toggleLock } })

        L:Header("Which tank")
        L:Input("Pinned tank (name)", db, "pick", { width = 160, onChange = assign,
            get = function() return FF.BareKey(db.pick) or "" end, -- stored as a character key
            set = function(v) db.pick = FF.CanonicalKey(FF.Key(v)) or "" end, -- a first name is enough
            tip = "Empty = automatic: the raid's Main Tank first, then anyone with the Tank role. Changes wait until combat ends." })
        L:Buttons({
            { "Use my target", function() pickTarget() L:Refresh() end, "Pin the player you have targeted" },
            { "Automatic", function() db.pick = "" assign() L:Refresh() end, "Clear the pinned tank" },
        })

        L:Header("Size")
        L:Slider("Width", db, "width", 100, 300, 5, { onChange = refresh })
        L:Slider("Height", db, "height", 24, 80, 1, { onChange = refresh })
        L:Slider("Scale", db, "scale", 0.5, 2, 0.05, { onChange = refresh })
        L:Slider("Background opacity", db, "bgAlpha", 0, 100, 5, { onChange = refresh, fmt = function(v) return v .. "%" end })
        L:Slider("Border", db, "border", 0, 3, 1, { onChange = refresh, fmt = function(v) return v .. " px" end })

        L:Header("Contents")
        L:Toggle("Their target", db, "showTarget", { onChange = refresh, tip = "A row under the health bar" })
        local tg = function() return db.showTarget end
        L:Toggle("Raid icon", db, "targetIcon", { dep = tg, indent = 12, onChange = refresh })
        L:Toggle("Name", db, "targetName", { dep = tg, indent = 12, onChange = refresh })
        L:Toggle("Target's health percent", db, "targetHP", { dep = tg, indent = 12, onChange = refresh })
        L:Slider("Target text size", db, "targetSize", 8, 24, 1, { dep = tg, indent = 12, onChange = refresh })
        L:Toggle("Tank's health percent", db, "showPct", { onChange = refresh })
        L:Toggle("Resource bar", db, "showPower", { onChange = assign, tip = "Mana, rage or energy under the health bar" })
        L:Slider("Resource bar height", db, "powerHeight", 2, 12, 1, { dep = function() return db.showPower end, onChange = refresh, indent = 12 })
        L:Select("Health colour", db, "colorBy", { { "class", "Class colour" }, { "health", "By HP value" }, { "custom", "Single colour" } },
            { onChange = refresh, tip = "By HP value: green when full, yellow at half, red when low" })
        L:Color("Colour", db, "healthColor", { r = 0.3, g = 0.8, b = 0.3 }, { dep = function() return db.colorBy == "custom", "Set Health colour to Single colour first." end, onChange = refresh, indent = 12 })
        L:Toggle("Show nicknames", db, "nicknames", { onChange = assign, tip = "From the Nicknames module" })
        L:Toggle("Debuffs", db, "debuffs", { onChange = refresh })
        L:Select("Debuffs to show", db, "debuffFilter", { { "HARMFUL", "All debuffs" }, { "HARMFUL|RAID", "Only ones I can dispel" } },
            { dep = function() return db.debuffs end, onChange = refresh, indent = 12,
              tip = "Game-rendered debuffs pick this up after a reload" })
        local deb = function() return db.debuffs end
        L:Select("Debuff position", db, "debuffPos", { { "overlay", "Middle, on top of everything" }, { "row", "Own row underneath" } },
            { dep = deb, onChange = refresh, indent = 12 })
        L:Slider("Debuffs shown", db, "debuffCount", 1, MAX_AURAS, 1, { dep = deb, onChange = refresh, indent = 12,
            tip = "Game-rendered debuffs pick this up after a reload" })
        L:Slider("Debuff size", db, "debuffSize", 8, 32, 1, { dep = deb, onChange = refresh, indent = 12,
            tip = "Game-rendered debuffs pick this up after a reload" })
        L:Input("Hide these debuffs (spell IDs)", db, "hideDebuffs", { dep = deb, indent = 12, width = 200, onChange = refresh,
            tip = "Comma separated spell IDs. The game only lets add-ons hide some debuffs on other players. Takes a reload." })

    end)

    FF.Command("cotank", function(arg)
        arg = (arg or ""):lower()
        if arg == "pick" then
            pickTarget()
        elseif arg == "auto" then
            db.pick = ""
            assign()
        else
            toggleLock()
        end
    end, "unlock/lock the co-tank frame; 'pick' pins your target, 'auto' clears it")
end)
