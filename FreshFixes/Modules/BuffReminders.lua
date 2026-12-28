local _, FF = ...
local M = FF.Module("BuffReminders")

-- Self-buff reminders for the buffs a raid counts on you to keep up:
--   Paladin tank: Righteous Fury    Warrior: Battle Shout    Druid: Thorns
-- A glowing icon for each one missing (or about to run out); click it to cast.
-- Who in the raid is missing your Battle Shout is the Battle Shout Tracker's job.
-- Auras can be secret in combat, and the icons are secure buttons (they cast),
-- so the check runs out of combat: icons appear and go then. In combat a cast
-- of the buff still fades its icon out.
FF.Init("BuffReminders", function()
    local readable = FF.readable
    local db = FF.DB("buffreminders", {
        locked = true, size = 44, spacing = 6, warnSeconds = 60, sound = true, label = true,
        rf = true, shout = true, thorns = true, thornsTankOnly = true,
    })
    -- where they show (FF.ShowsHere); new: in a group, in dungeons and raids
    db.where = db.where or { solo = true, world = true, pvp = true }

    local _, myClass = UnitClass("player")
    local function name(id)
        local n = C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(id)
        return readable(n) and n or nil
    end
    local function tanking()
        local role = UnitGroupRolesAssigned and UnitGroupRolesAssigned("player")
        if readable(role) and role == "TANK" then
            return true
        end
        local form = GetShapeshiftFormID and GetShapeshiftFormID()
        if myClass == "DRUID" then
            return readable(form) and (form == 5 or form == 8) or false -- Bear / Dire Bear
        end
        return myClass == "PALADIN" and FF.TalentTree() == 2 -- Protection
    end

    -- Righteous Fury 25780, Battle Shout 6673 (any rank counts, the button
    -- casts your best), Thorns 467 (wowhead.com/forever)
    local BUFFS = {
        { key = "rf", class = "PALADIN", spell = 25780, label = "Righteous Fury",
            want = function() return tanking() end },
        { key = "shout", class = "WARRIOR", spell = 6673, label = "Battle Shout",
            want = function() return IsInGroup() end },
        { key = "thorns", class = "DRUID", spell = 467, label = "Thorns",
            want = function() return not db.thornsTankOnly or tanking() end },
    }

    -- Seconds left on my buff: 0 = missing, nil = can't tell right now
    local function timeLeft(spellName)
        if not (spellName and C_UnitAuras and C_UnitAuras.GetAuraDataBySpellName) then
            return nil
        end
        local hidden = C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret()
        if not readable(hidden) or hidden then
            return nil -- a hidden buff would read as missing
        end
        local ok, a = pcall(C_UnitAuras.GetAuraDataBySpellName, "player", spellName, "HELPFUL")
        if not ok or not readable(a) then
            return nil
        end
        if not a then
            return 0
        end
        local exp = a.expirationTime
        if not readable(exp) then
            return nil
        end
        return (exp and exp > 0) and math.max(0, exp - GetTime()) or math.huge
    end

    local holder, preview
    local buttons = {}
    local alerted = {} -- [key] = true once the sound played for this gap

    local function makeButton(b)
        local f = CreateFrame("Button", nil, holder, "SecureActionButtonTemplate")
        f:RegisterForClicks("AnyUp", "AnyDown")
        f.icon = f:CreateTexture(nil, "ARTWORK")
        f.icon:SetAllPoints()
        f.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        f.icon:SetTexture(C_Spell.GetSpellTexture(b.spell) or 134400)
        f.glow = f:CreateTexture(nil, "OVERLAY")
        f.glow:SetPoint("TOPLEFT", -6, 6)
        f.glow:SetPoint("BOTTOMRIGHT", 6, -6)
        f.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
        f.glow:SetBlendMode("ADD")
        f.glow:SetTexCoord(0.2, 0.8, 0.2, 0.8)
        f.glow:SetVertexColor(1, 0.8, 0.2)
        f.text = FF.Text(f, "small")
        f.text:SetPoint("TOP", f, "BOTTOM", 0, -2)
        f:SetAttribute("type", "spell")
        f:SetAttribute("unit", "player")
        f:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetSpellByID(b.spell)
            GameTooltip:AddLine(preview and "Preview - clicking does nothing" or "Click to cast", 0.4, 0.8, 1)
            GameTooltip:Show()
        end)
        f:SetScript("OnLeave", function(self)
            if GameTooltip:IsOwned(self) then
                GameTooltip:Hide()
            end
        end)
        buttons[b.key] = f
        return f
    end

    local function build()
        if holder then
            return
        end
        holder = CreateFrame("Frame", "FreshFixesBuffReminders", UIParent)
        holder:SetSize(db.size, db.size)
        FF.RestorePosition(holder, "BuffReminders", "CENTER", 0, 120)
        holder:SetMovable(true)
        holder:SetClampedToScreen(true)
        local mover = CreateFrame("Frame", nil, holder)
        mover:SetAllPoints()
        mover:SetFrameLevel(holder:GetFrameLevel() + 10)
        mover:EnableMouse(true)
        mover:RegisterForDrag("LeftButton")
        mover:SetScript("OnDragStart", function() holder:StartMoving() end)
        mover:SetScript("OnDragStop", function()
            holder:StopMovingOrSizing()
            FF.SavePosition(holder, "BuffReminders")
        end)
        local shade = mover:CreateTexture(nil, "BACKGROUND")
        shade:SetAllPoints()
        shade:SetColorTexture(FF.C.accent[1], FF.C.accent[2], FF.C.accent[3], 0.25)
        local label = FF.Text(mover, "small")
        label:SetPoint("BOTTOM", mover, "TOP", 0, 2)
        label:SetText("Buff reminders - drag me")
        mover:Hide()
        holder.mover = mover
    end

    -- Out of combat: which icons show, and where
    local function check()
        if InCombatLockdown() then
            return
        end
        build()
        local here = FF.ShowsHere(db.where)
        local n = 0
        for _, b in ipairs(BUFFS) do
            local f = buttons[b.key] or makeButton(b)
            local spellName = name(b.spell)
            local due, left = false, nil
            if preview then
                due = b.class == myClass or not buttons.anyMine
            elseif db[b.key] and b.class == myClass and here and not UnitIsDeadOrGhost("player") and b.want() then
                left = timeLeft(spellName)
                -- the Battle Shout Tracker already warns before your shout runs out:
                -- with it on, only a missing shout is shown here
                local st = b.key == "shout" and FF.Module("ShoutTracker")
                local warn = (st and st.loaded and st.Reminds and st.Reminds()) and 0 or (db.warnSeconds or 60)
                due = left ~= nil and left <= warn
            end
            if due then
                n = n + 1
                f:SetAttribute("spell", (not preview) and spellName or nil)
                f:SetSize(db.size, db.size)
                f:SetAlpha(1)
                f:ClearAllPoints()
                f:SetPoint("LEFT", holder, "LEFT", (n - 1) * (db.size + db.spacing), 0)
                f.text:SetText(db.label and ((left and left > 0) and (b.label .. " " .. FF.Clock(left)) or b.label) or "")
                f:Show()
                if not alerted[b.key] and not preview then
                    alerted[b.key] = true
                    if db.sound then
                        PlaySound(SOUNDKIT.RAID_WARNING, "Master")
                    end
                end
            else
                alerted[b.key] = nil
                f:Hide()
            end
        end
        local slots = math.max(n, db.locked and 0 or 1)
        holder:SetSize(math.max(db.size, slots * db.size + math.max(0, slots - 1) * db.spacing), db.size)
        holder.mover:SetShown(not db.locked)
        holder:SetShown(n > 0 or not db.locked)
    end
    M.Check = check

    -- In combat a cast of the buff fades its icon (it can't be hidden then)
    local casts = CreateFrame("Frame")
    casts:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
    casts:SetScript("OnEvent", function(_, _, _, _, spellID)
        if not readable(spellID) then
            return
        end
        local n = name(spellID)
        for _, b in ipairs(BUFFS) do
            local f = buttons[b.key]
            if f and n and n == name(b.spell) and f:IsShown() then
                f:SetAlpha(0.25)
            end
        end
        if not InCombatLockdown() then
            C_Timer.After(0.5, check)
        end
    end)

    local auras = CreateFrame("Frame") -- my own auras, out of combat
    auras:RegisterUnitEvent("UNIT_AURA", "player")
    auras:SetScript("OnEvent", function()
        if not InCombatLockdown() then
            check()
        end
    end)
    for _, e in ipairs({ "FF_READY", "FF_ZONE", "GROUP_ROSTER_UPDATE", "PLAYER_REGEN_ENABLED",
        "UPDATE_SHAPESHIFT_FORM", "PLAYER_ALIVE", "PLAYER_UNGHOST", "PLAYER_ROLES_ASSIGNED" }) do
        FF.On(e, function()
            C_Timer.After(0.5, check)
        end)
    end
    -- the "runs out in ..." time moves without events
    C_Timer.NewTicker(5, function()
        if not InCombatLockdown() then
            check()
        end
    end)

    FF.On("PLAYER_REGEN_DISABLED", function() -- just before the buttons lock
        if preview then
            preview:Cancel()
            preview = nil
            check()
        end
    end)

    function M.Preview()
        if InCombatLockdown() then
            return
        end
        if preview then
            preview:Cancel()
            preview = nil
            check()
            return
        end
        buttons.anyMine = nil
        for _, b in ipairs(BUFFS) do
            if b.class == myClass then
                buttons.anyMine = true
            end
        end
        preview = C_Timer.NewTimer(30, function()
            preview = nil
            check()
        end)
        check()
        FF.print("Buff reminders preview for 30s; press Preview again to hide.")
    end

    FF.Settings("BuffReminders", function(L)
        L:Header("Buff reminders")
        L:Desc("A glowing icon when a buff the raid counts on you is missing or about to run out. Click it to cast. Checked out of combat (the game hides auras in combat). Who is missing your Battle Shout is in the Battle Shout Tracker.")
        L:Buttons({ { "Unlock / lock", function() db.locked = not db.locked; check() end,
            "Shows the icons' spot so you can drag it" } })
        L:Where("Where to show", db.where, { width = 220, onChange = check,
            tip = "Tick where the reminders may show. Your group and the place both have to be ticked." })
        L:Header("Buffs")
        L:Toggle("Righteous Fury (Paladin, when tanking)", db, "rf", { onChange = check })
        L:Toggle("Battle Shout (Warrior, in a group)", db, "shout", { onChange = check })
        L:Toggle("Thorns on yourself (Druid)", db, "thorns", { onChange = check })
        L:Toggle("Thorns only when tanking", db, "thornsTankOnly", { onChange = check,
            dep = function() return db.thorns end, tip = "Bear form or the Tank raid role" })
        L:Header("Look")
        L:Slider("Remind this long before it runs out (s)", db, "warnSeconds", 0, 300, 15, { onChange = check })
        L:Toggle("Play a sound", db, "sound")
        L:Toggle("Show the buff's name", db, "label", { onChange = check })
        L:Slider("Icon size", db, "size", 24, 80, 2, { onChange = check })
    end)
end)
