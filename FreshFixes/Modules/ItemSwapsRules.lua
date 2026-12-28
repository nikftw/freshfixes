local _, FF = ...
local M = FF.Module("ItemSwaps")

-- Item Swaps rules: WHEN all of a rule's triggers have happened (each with its
-- own +/- seconds, plus the rule's delay) THEN equip a trinket in slot 13 or
-- 14, and optionally switch back afterwards (after you use it, after some
-- seconds, or when the next combat ends).
--
-- A rule fires at the latest of its triggers' times. When those times change
-- (a new pull, re-entering a zone, another /tb fire) it can fire again; the
-- same moment never fires twice.
--
-- Kills and health come from nameplates / unit frames: the combat log is
-- hidden from addons on this client.
FF.Init("ItemSwaps", function()
    if M.standalone then return end -- the old addon runs them

    local IsSecret = issecretvalue or function() return false end
    local GetItemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local GetItemSpell       = (C_Item and C_Item.GetItemSpell) or GetItemSpell

    local function Norm(s) return strtrim(tostring(s or "")):lower() end

    -------------------------------------------------------------------------------
    --  Rules storage (per character)
    -------------------------------------------------------------------------------
    local function CharKey()
        return (UnitName("player") or "?") .. "-" .. ((GetRealmName and GetRealmName()) or "")
    end

    local function Rules()
        -- Rules live outside the profiles: they're always per character.
        local db = M.Root()
        db.rules = type(db.rules) == "table" and db.rules or {}
        local k = CharKey()
        db.rules[k] = type(db.rules[k]) == "table" and db.rules[k] or {}
        return db.rules[k]
    end

    -------------------------------------------------------------------------------
    --  Triggers
    -------------------------------------------------------------------------------
    local TRIGGERS = {
        { "combat", "Combat starts" },
        { "leave",  "Combat ends" },
        { "end",    "Boss killed" },
        { "enc",    "Encounter starts" },
        { "target", "NPC pulled" },
        { "kills",  "NPC killed" },
        { "hp",     "NPC health under" },
        { "phase",  "BigWigs stage" },
        { "emote",  "Boss says" },
        { "bar",    "BigWigs bar" },
        { "zone",   "In zone" },
        { "pos",    "At a position" },
        { "key",    "Command" },
    }
    local TRIGGER_NAME = {}
    for _, t in ipairs(TRIGGERS) do TRIGGER_NAME[t[1]] = t[2] end

    -- Only true during a pull (or, for combat with minus seconds, the pull timer).
    local PULL_TYPES = { combat = true, enc = true, target = true, phase = true, hp = true, emote = true, bar = true }

    local S -- what has happened, with when
    local function ResetPull()
        S.pull, S.emotes, S.bars = {}, {}, {}
    end
    local function ResetRun()
        S.run, S.kills, S.killTimes, S.deadSeen = {}, {}, {}, {}
    end
    S = { combat = false, combatAt = nil, leaveAt = nil, pullAt = nil, zone = {}, near = {}, keys = {} }
    ResetPull(); ResetRun()

    local function Latch(tbl, key)
        if not tbl[key] then tbl[key] = GetTime() end
    end

    local function CondKey(c)
        if c.t == "hp" then return "hp:" .. (tonumber(c.n) or 0) .. ":" .. (tonumber(c.p) or 0) end
        if c.t == "pos" then return "pos:" .. (tonumber(c.n) or 0) .. ":" .. (tonumber(c.px) or 0) .. ":" .. (tonumber(c.py) or 0) end
        if c.t == "target" or c.t == "phase" then return c.t .. ":" .. (tonumber(c.n) or 0) end
        return c.t .. ":" .. Norm(c.x)
    end

    -- When c happened (plus its seconds), or nil.
    local function Met(c)
        local s = tonumber(c.s) or 0
        local prepull = c.t == "combat" and s < 0 and S.pullAt
        if PULL_TYPES[c.t] and not S.combat and not prepull then return nil end
        local t
        if prepull then t = S.pullAt
        elseif c.t == "combat" then t = S.combatAt
        elseif c.t == "leave" then t = (not S.combat) and S.leaveAt or nil
        elseif c.t == "enc" or c.t == "target" or c.t == "phase" or c.t == "hp" then t = S.pull[CondKey(c)]
        elseif c.t == "end" then t = S.run[CondKey(c)]
        elseif c.t == "kills" then
            local k = S.killTimes[tonumber(c.n) or 0]
            t = k and k[math.max(1, tonumber(c.c) or 1)]
        elseif c.t == "zone" then t = S.zone[Norm(c.x)]
        elseif c.t == "pos" then t = S.near[CondKey(c)]
        elseif c.t == "key" then t = S.keys[Norm(c.x)]
        elseif c.t == "emote" or c.t == "bar" then
            local want = Norm(c.x)
            if want ~= "" then
                for _, e in ipairs(c.t == "emote" and S.emotes or S.bars) do
                    if e[1]:lower():find(want, 1, true) then t = e[2]; break end
                end
            end
        end
        return t and (t + s) or nil
    end

    local function AllMet(list)
        if not list or #list == 0 then return nil end
        local latest = 0
        for _, c in ipairs(list) do
            local t = Met(c)
            if not t then return nil end
            if t > latest then latest = t end
        end
        return latest
    end

    -- Which trigger types any enabled rule uses (to skip work otherwise).
    local uses = {}
    local function RulesChanged()
        wipe(uses)
        for _, r in ipairs(Rules()) do
            if r.on ~= false then
                for _, c in ipairs(r.when or {}) do uses[c.t] = true end
            end
        end
    end
    M.RulesChanged = RulesChanged

    -------------------------------------------------------------------------------
    --  Items
    -------------------------------------------------------------------------------
    local function ItemName(id)
        if not id then return "Pick a trinket" end
        local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
        local name = (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)) or (getInfo and getInfo(id))
        return name or ("Item " .. id)
    end
    local function ItemIcon(id)
        if not id then return nil end
        return (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(id)) or select(5, GetItemInfoInstant(id))
    end

    -- A link for an item you have (equipped or in bags), or nil.
    local function LinkFor(id)
        for _, s in ipairs({ 13, 14 }) do
            if GetInventoryItemID("player", s) == id then return GetInventoryItemLink("player", s) end
        end
        for _, e in ipairs(M.ScanBagTrinkets()) do
            if e.itemID == id then return e.link end
        end
    end

    -- Trinkets you have: equipped first, then bags (one entry per item).
    local function OwnedTrinkets()
        local out, seen = {}, {}
        for _, s in ipairs({ 13, 14 }) do
            local id = GetInventoryItemID("player", s)
            if id and not seen[id] then
                seen[id] = true
                out[#out + 1] = { id = id, name = ItemName(id), icon = ItemIcon(id), note = "slot " .. s }
            end
        end
        for _, e in ipairs(M.ScanBagTrinkets()) do
            if not seen[e.itemID] then
                seen[e.itemID] = true
                out[#out + 1] = { id = e.itemID, name = e.name, icon = e.icon }
            end
        end
        return out
    end

    -------------------------------------------------------------------------------
    --  Firing and switching back
    -------------------------------------------------------------------------------
    local fired = {}   -- [rule] = the trigger time it last fired for
    local worn  = {}   -- [rule] = { slot, link (what it replaced), onAt }

    local function SwitchBack(r)
        local w = worn[r]
        if not w then return end
        worn[r] = nil
        if not w.link then return end
        local inSlot = GetInventoryItemID("player", w.slot) == r.item
        -- In combat the swap may still be queued: queueing the old one replaces it.
        if inSlot or M.InCombat() then
            if r.say ~= false then M.Print(("|cff8c8c8c%s:|r back to %s"):format(r.name or "Rule", w.link)) end
            M.Equip(w.slot, w.link)
        end
    end

    local function Fire(r, test)
        local id, slot = tonumber(r.item), (r.slot == 14) and 14 or 13
        if not id then
            if test then M.Print("Pick a trinket for this rule first.") end
            return
        end
        if GetInventoryItemID("player", slot) == id then
            if test then M.Print(ItemName(id) .. " is already in slot " .. slot .. ".") end
            return
        end
        local link = LinkFor(id)
        if not link then
            M.Print(("|cff8c8c8c%s:|r %s isn't in your bags."):format(r.name or "Rule", ItemName(id)))
            return
        end
        if r.back and r.back ~= "STAY" then
            -- (not on yet, checked above: what's in the slot is what it replaces)
            worn[r] = { slot = slot, link = GetInventoryItemLink("player", slot) }
        end
        if r.say ~= false then M.Print(("|cff8c8c8c%s:|r %s → slot %d"):format(r.name or "Rule", link, slot)) end
        M.Equip(slot, link)
    end

    local function RunRules()
        local now = GetTime()
        for _, r in ipairs(Rules()) do
            if r.on ~= false and r.item then
                local t = AllMet(r.when)
                if t then
                    t = t + (tonumber(r.delay) or 0)
                    if now >= t and fired[r] ~= t then
                        fired[r] = t
                        -- Something long past (a reload) isn't acted on.
                        if now - t < 15 then Fire(r) end
                    end
                end
            end
        end
    end

    -------------------------------------------------------------------------------
    --  Watching the game
    -------------------------------------------------------------------------------
    local function NpcFromGuid(guid)
        if type(guid) ~= "string" or IsSecret(guid) then return nil end
        local kind, _, _, _, _, id = strsplit("-", guid)
        if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
        return tonumber(id)
    end
    local function UnitGuid(unit)
        local ok, guid = pcall(UnitGUID, unit)
        if ok and type(guid) == "string" and not IsSecret(guid) then return guid end
    end
    local function NpcOf(unit)
        if not unit or not UnitExists(unit) then return nil end
        return NpcFromGuid(UnitGuid(unit))
    end

    local function SawNpc(npc)
        if npc and S.combat then Latch(S.pull, "target:" .. npc) end
    end
    local function ScanBosses()
        for k = 1, 5 do SawNpc(NpcOf("boss" .. k)) end
        local t = NpcOf("target")
        if t and UnitCanAttack("player", "target") then SawNpc(t) end
    end

    local function PullStart()
        if S.combat then return end
        S.combat, S.combatAt = true, GetTime()
        ResetPull()
        S.pull["phase:1"] = GetTime()
        ScanBosses()
    end

    local function PullEnd()
        if not S.combat then return end
        S.combat, S.pullAt = false, nil
        S.leaveAt = GetTime()
        -- "Switch back when combat ends": only swaps that were already on
        -- before this fight started.
        for r, w in pairs(worn) do
            if r.back == "LEAVE" and w.onAt and S.combatAt and w.onAt < S.combatAt then
                C_Timer.After(0.5, function() if worn[r] == w then SwitchBack(r) end end)
            end
        end
    end

    local function BossKilled(id, name)
        if id and not IsSecret(id) then Latch(S.run, "end:" .. Norm(id)) end
        if type(name) == "string" and not IsSecret(name) and name ~= "" then Latch(S.run, "end:" .. Norm(name)) end
    end

    local function AddKill(npc)
        if not npc then return end
        S.kills[npc] = (S.kills[npc] or 0) + 1
        S.killTimes[npc] = S.killTimes[npc] or {}
        S.killTimes[npc][S.kills[npc]] = GetTime()
    end

    local function OnPlateGone(unit)
        local guid = UnitGuid(unit)
        if not guid or S.deadSeen[guid] then return end
        local ok, dead = pcall(UnitIsDead, unit)
        if not ok or IsSecret(dead) or not dead then return end
        S.deadSeen[guid] = true
        AddKill(NpcFromGuid(guid))
    end

    local function CheckHealth(unit)
        if not S.combat or not UnitExists(unit) then return end
        local okH, h = pcall(UnitHealth, unit)
        local okM, m = pcall(UnitHealthMax, unit)
        if not okH or not okM or IsSecret(h) or IsSecret(m) or not m or m == 0 then return end
        local pct, npc = h / m * 100, NpcOf(unit)
        for _, r in ipairs(Rules()) do
            for _, c in ipairs(r.on ~= false and r.when or {}) do
                local want = tonumber(c.n)
                if c.t == "hp" and pct <= (tonumber(c.p) or 0) and (not want or want == 0 or want == npc) then
                    Latch(S.pull, CondKey(c))
                end
            end
        end
    end

    -- Zone triggers: true while you're there (zone, sub-zone or map id).
    local function CheckZone()
        local names = {}
        for _, z in ipairs({ GetSubZoneText and GetSubZoneText() or "", GetZoneText and GetZoneText() or "",
                             GetRealZoneText and GetRealZoneText() or "" }) do
            if z ~= "" then names[z:lower()] = true end
        end
        if C_Map and C_Map.GetBestMapForUnit then
            local ok, map = pcall(C_Map.GetBestMapForUnit, "player")
            if ok and map then names[tostring(map)] = true end
        end
        for _, r in ipairs(Rules()) do
            for _, c in ipairs(r.when or {}) do
                if c.t == "zone" then
                    local key = Norm(c.x)
                    if key ~= "" and names[key] then Latch(S.zone, key) else S.zone[key] = nil end
                end
            end
        end
    end

    local function MyPosition()
        if not (C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition) then return end
        local okM, map = pcall(C_Map.GetBestMapForUnit, "player")
        if not okM or not map then return end
        local okP, pos = pcall(C_Map.GetPlayerMapPosition, map, "player")
        if not okP or not pos then return end
        local x, y = pos:GetXY()
        if not x or IsSecret(x) then return end
        return map, x * 100, y * 100
    end

    -- Position triggers: true while within 3 map-% of the spot.
    local function CheckPos()
        local map, x, y = MyPosition()
        for _, r in ipairs(Rules()) do
            for _, c in ipairs(r.when or {}) do
                if c.t == "pos" then
                    local key = CondKey(c)
                    local px, py = tonumber(c.px), tonumber(c.py)
                    local inside = map and tonumber(c.n) == map and px and py
                        and ((x - px) ^ 2 + (y - py) ^ 2) <= (tonumber(c.p) or 3) ^ 2
                    if inside then Latch(S.near, key) else S.near[key] = nil end
                end
            end
        end
    end

    -- /tb fire <name>: every press counts.
    function M.RemoteFire(name)
        name = Norm(name)
        if name == "" then return M.Print("Usage: /tb fire <name>") end
        S.keys[name] = GetTime()
        RunRules()
    end

    -- BigWigs: bars, stages, boss wins (fights the game doesn't time) and the pull timer.
    local bw = {}
    local function HookBigWigs()
        if bw.done or not (BigWigsLoader and BigWigsLoader.RegisterMessage) then return end
        bw.done = true
        local function reg(msg, fn) pcall(BigWigsLoader.RegisterMessage, bw, msg, function(_, ...) fn(...) end) end
        reg("BigWigs_StartBar", function(_, _, text)
            if type(text) == "string" and not IsSecret(text) and S.combat then S.bars[#S.bars + 1] = { text, GetTime() } end
        end)
        reg("BigWigs_SetStage", function(_, stage)
            stage = tonumber(stage)
            if stage and S.combat then Latch(S.pull, "phase:" .. stage) end
        end)
        reg("BigWigs_OnBossWin", function(module)
            if type(module) == "table" then BossKilled(nil, module.displayName or module.moduleName) end
        end)
        reg("BigWigs_StartPull", function(_, secs)
            secs = tonumber(secs)
            if secs and secs > 0 and not S.combat then S.pullAt = GetTime() + secs end
        end)
        reg("BigWigs_StopPull", function(_, why)
            if why ~= "COMBAT" and not S.combat then S.pullAt = nil end
        end)
    end

    local lastInstance
    local ev = CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
        "ENCOUNTER_START", "ENCOUNTER_END", "PLAYER_TARGET_CHANGED", "NAME_PLATE_UNIT_REMOVED", "UNIT_HEALTH",
        "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA", "UNIT_SPELLCAST_SUCCEEDED",
        "PLAYER_EQUIPMENT_CHANGED", "CHAT_MSG_RAID_BOSS_EMOTE", "RAID_BOSS_EMOTE", "CHAT_MSG_MONSTER_EMOTE",
        "CHAT_MSG_MONSTER_YELL", "CHAT_MSG_MONSTER_SAY" }) do
        pcall(ev.RegisterEvent, ev, e)
    end
    ev:SetScript("OnEvent", function(_, event, ...)
        if event == "PLAYER_ENTERING_WORLD" then
            -- A new instance (or back outside): kills and boss wins start over.
            local inst = select(8, GetInstanceInfo())
            if inst ~= lastInstance then lastInstance = inst; ResetRun() end
            CheckZone()
        elseif event == "PLAYER_REGEN_DISABLED" then
            PullStart()
        elseif event == "PLAYER_REGEN_ENABLED" then
            PullEnd()
        elseif event == "ENCOUNTER_START" then
            local id, name = ...
            PullStart()
            if id and not IsSecret(id) then Latch(S.pull, "enc:" .. Norm(id)) end
            if type(name) == "string" and not IsSecret(name) then Latch(S.pull, "enc:" .. Norm(name)) end
            ScanBosses()
        elseif event == "ENCOUNTER_END" then
            local id, name, _, _, success = ...
            if success == 1 or success == true then BossKilled(id, name) end
            if not M.InCombat() then PullEnd() end -- watched it without fighting
        elseif event == "PLAYER_TARGET_CHANGED" then
            if S.combat and uses.target then SawNpc(NpcOf("target")) end
        elseif event == "NAME_PLATE_UNIT_REMOVED" then
            if uses.kills then OnPlateGone(...) end
        elseif event == "UNIT_HEALTH" then
            local unit = ...
            if uses.hp and (unit == "target" or (type(unit) == "string" and (unit:find("^boss") or unit:find("^nameplate")))) then
                CheckHealth(unit)
            end
        elseif event:find("^ZONE_CHANGED") then
            CheckZone()
        elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
            local unit, _, spellID = ...
            if unit ~= "player" or not next(worn) or IsSecret(spellID) then return end
            for r in pairs(worn) do
                if r.back == "USED" and r.item then
                    local ok, _, sid = pcall(GetItemSpell, r.item)
                    if ok and sid and sid == spellID then
                        -- A moment on, so the use goes through first.
                        C_Timer.After(0.5, function() SwitchBack(r) end)
                    end
                end
            end
        elseif event == "PLAYER_EQUIPMENT_CHANGED" then
            for r, w in pairs(worn) do
                if not w.onAt and GetInventoryItemID("player", w.slot) == r.item then
                    w.onAt = GetTime()
                    if r.back == "SECS" then -- counted from when it's actually on
                        C_Timer.After(math.max(1, tonumber(r.backSecs) or 10), function()
                            if worn[r] == w then SwitchBack(r) end
                        end)
                    end
                end
            end
        else -- boss emotes / yells
            local text = ...
            if uses.emote and type(text) == "string" and not IsSecret(text) and S.combat then
                S.emotes[#S.emotes + 1] = { text, GetTime() }
            end
        end
        -- Health / nameplate events come constantly: the ticker covers those.
        if next(uses) and event ~= "UNIT_HEALTH" and event ~= "NAME_PLATE_UNIT_REMOVED" then RunRules() end
    end)

    HookBigWigs()
    RulesChanged()
    CheckZone()

    local tick = 0
    C_Timer.NewTicker(0.2, function()
        if not next(uses) then return end
        if S.combat and uses.target then ScanBosses() end
        tick = tick + 1
        if uses.pos and tick % 2 == 0 then CheckPos() end
        RunRules()
    end)

    -- For the settings page
    M.Rules, M.TRIGGERS, M.TRIGGER_NAME, M.OwnedTrinkets = Rules, TRIGGERS, TRIGGER_NAME, OwnedTrinkets
    M.ItemName, M.ItemIcon, M.FireRule, M.NpcOf, M.MyPosition = ItemName, ItemIcon, Fire, NpcOf, MyPosition
    function M.RulesEdited()
        RulesChanged()
        CheckZone()
    end
    function M.DeleteRule(rule)
        local list = Rules()
        for i, r in ipairs(list) do
            if r == rule then
                table.remove(list, i)
                break
            end
        end
        worn[rule], fired[rule] = nil, nil
        M.RulesEdited()
    end
end)
