local _, FF = ...
FF.Module("NpcMarks")

-- Auto-mark NPCs: give each raid marker a list of NPC IDs; hovering such a mob
-- while holding the chosen key marks it. Event-driven only (mouseover and the
-- modifier key), no polling. Never re-marks a unit that already has the right
-- marker. The same ID under several markers marks a pack in the usual order
-- (Skull, Cross, Square, ...), one marker per mob, without stealing a marker
-- that is still on a live mob.
FF.Init("NpcMarks", function()
    local readable = FF.readable
    local db = FF.DB("npcmarks", { modifier = "SHIFT" })
    db.ids = db.ids or {} -- [1..8] = "12459, 12457"

    local MARKS = { "Star", "Circle", "Diamond", "Triangle", "Moon", "Square", "Cross", "Skull" }
    local byNpc = {} -- [npcID] = { marker, ... } in priority order, Skull first
    local function rebuild()
        byNpc = {}
        for i = 8, 1, -1 do
            local list = db.ids[i]
            if type(list) == "string" then
                -- "npc=12459" (Wowhead links) and plain "12459" both work
                for id in list:gmatch("%d+") do
                    id = tonumber(id)
                    if id and id > 0 then
                        local marks = byNpc[id]
                        if not marks then
                            marks = {}
                            byNpc[id] = marks
                        end
                        if marks[#marks] ~= i then
                            marks[#marks + 1] = i
                        end
                    end
                end
            end
        end
    end
    rebuild()

    local MODS = {
        SHIFT = IsShiftKeyDown, CTRL = IsControlKeyDown, ALT = IsAltKeyDown,
        NONE = function() return true end,
    }
    local function canMark()
        if not IsInRaid() then return true end
        return UnitIsGroupLeader("player") or UnitIsGroupAssistant("player")
            or (IsEveryoneAssistant and IsEveryoneAssistant()) or false
    end

    -- Unit identity can be secret while the client restricts addons (some
    -- combat, boss encounters): then the mob can't be identified and is skipped.
    local function npcID(unit)
        if UnitCreatureID then
            local id = UnitCreatureID(unit)
            if not readable(id) then return end
            if type(id) == "number" and id > 0 then return id end
        end
        local guid = UnitGUID(unit)
        if not readable(guid) or type(guid) ~= "string" then return end
        local kind, _, _, _, _, id = strsplit("-", guid)
        if kind == "Creature" or kind == "Vehicle" then return tonumber(id) end
    end

    local function guidOf(unit)
        local guid = UnitGUID(unit)
        if readable(guid) and type(guid) == "string" then return guid end
    end

    -- [marker] = GUID of the mob we last put it on. A marker is free unless
    -- that mob can still be found alive and still wears it.
    local placed = {}
    local function isFree(mark, guid)
        local owner = placed[mark]
        if not owner or owner == guid or not UnitTokenFromGUID then return true end
        local unit = UnitTokenFromGUID(owner)
        if not readable(unit) then return false end
        if not unit then return true end -- out of sight (or gone)
        local dead, idx = UnitIsDead(unit), GetRaidTargetIndex(unit)
        if not (readable(dead) and readable(idx)) then return false end
        return dead or idx ~= mark
    end

    local lastGuid, lastTime = nil, 0
    local function onMouseover()
        local held = MODS[db.modifier] or MODS.SHIFT
        if FF.marksBlocked or not held() or not next(byNpc) then return end
        if not UnitExists("mouseover") or UnitIsPlayer("mouseover") or UnitIsDead("mouseover") then return end
        local id = npcID("mouseover")
        local marks = id and byNpc[id]
        if not marks or not canMark() then return end
        local current = GetRaidTargetIndex("mouseover")
        if not readable(current) then return end
        for _, m in ipairs(marks) do
            if current == m then
                placed[m] = guidOf("mouseover") -- someone else's marker counts too
                return
            end
        end
        local guid = guidOf("mouseover")
        if not guid then return end
        -- The marker shows up a moment after we set it; don't hand out another meanwhile.
        if guid == lastGuid and GetTime() - lastTime < 1 then return end
        for _, m in ipairs(marks) do
            if isFree(m, guid) then
                for k, g in pairs(placed) do
                    if g == guid then placed[k] = nil end
                end
                placed[m] = guid
                lastGuid, lastTime = guid, GetTime()
                SetRaidTarget("mouseover", m)
                return
            end
        end
    end

    -- Pressing the key while already hovering a mob counts too.
    local function onModifier(_, _, down)
        if down == 1 and UnitExists("mouseover") then onMouseover() end
    end

    local function apply()
        local on = next(byNpc) ~= nil
        FF.Listen("UPDATE_MOUSEOVER_UNIT", onMouseover, on)
        FF.Listen("MODIFIER_STATE_CHANGED", onModifier, on and db.modifier ~= "NONE")
    end
    FF.On("FF_READY", apply)

    -- Player always-mark (Group Setup) using the same marker?
    local function clash(i)
        local g = FreshFixesDB and FreshFixesDB.groups
        if not (g and g.autoMark and FF.IsEnabled("Groups")) then return false end
        local list = g.marks and g.marks[i]
        return type(list) == "string" and list:find("%S") ~= nil
    end

    FF.Settings("NpcMarks", function(L)
        L:Header("Auto-mark NPCs")
        L:Desc("List NPC IDs for each marker (comma separated; Wowhead npc= links work too). Hover one of those mobs while holding the key below to mark it. Put the same ID under several markers to mark a pack: Skull goes on first, then Cross, Square and so on. Needs lead or assist in raids; works solo and in parties. While the game hides unit identity (some combat, boss encounters) mobs can't be identified, so mark before the pull.")
        L:Select("Mark while holding", db, "modifier", {
            { "SHIFT", "Shift" }, { "CTRL", "Ctrl" }, { "ALT", "Alt" }, { "NONE", "Nothing (always on hover)" },
        }, { width = 200, onChange = apply })
        for i = 1, 8 do
            local box = L:Input(("|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_%d:14|t  %s"):format(i, MARKS[i]), db.ids, i, {
                width = 260, indent = 12, onChange = function() rebuild(); apply() end,
                tip = "NPC IDs, e.g. 12459, 12457",
            })
            local warn = CreateFrame("Frame", nil, box)
            warn:SetSize(16, 16)
            warn:SetPoint("RIGHT", box, "LEFT", -6, 0)
            local t = warn:CreateTexture(nil, "ARTWORK")
            t:SetAllPoints()
            t:SetTexture("Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew")
            warn:EnableMouse(true)
            warn:SetScript("OnEnter", function(self)
                FF.Tip(self, ("Group Setup's always-mark players also uses %s. Both will fight over it."):format(MARKS[i]), "Marker in use")
            end)
            warn:SetScript("OnLeave", FF.HideTip)
            local function check() warn:SetShown(clash(i)) end
            box:HookScript("OnShow", check)
            check()
        end
    end)
end)
