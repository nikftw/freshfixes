local _, FF = ...
local M = FF.Module("Auras")

-- Aura Tracking: a list of triggers ("this buff / debuff on me, on anyone in
-- the raid, on a boss, on my target") that each fire any mix of actions:
-- centre text, countdown, sound, icon with glow, a "who has it" list and
-- raid warning / say / yell. Made for blind progression: add a spell ID
-- mid-raid, share the set with the raid between pulls, and every client
-- then alerts on its own during the fight.
--
-- What works when (Forever hides aura data from addons in combat):
--  * Addon messages and addon chat are blocked during boss encounters. The
--    trigger set is shared before / between pulls; raid warning, say and yell
--    are only sent while chat is not locked down (skipped silently otherwise).
--  * Our own scan (C_UnitAuras) only sees auras whose data is readable: out
--    of combat always, in combat only spells the game never hides.
--  * The client's aura container draws for us in combat (icon, text, stacks,
--    time left). It may match spell IDs only for buffs on friendly units and
--    debuffs on enemies; "any boss aura" and "any dispellable" match on
--    everyone. Its slots can only be made out of combat, and never removed,
--    so a changed trigger gets fresh slots and the old ones are switched off.
--  * Sounds for spell IDs are handed to the client (C_UnitAuras.AddAuraSound),
--    which plays them itself, in combat too.
FF.Init("Auras", function()
    local C = FF.C
    local readable = FF.readable
    local P = {} -- the module's functions, shared by the blocks below

    local db = FF.DB("auras", {
        locked = true,
        acceptLead = true,
        showList = true,
        size = 30,
        width = 320,
    })
    db.triggers = db.triggers or {}
    -- Alerts start a fifth of the way down the screen: once, a later drag sticks
    if not db.posSeed2 then
        if FF.core and FF.core.pos then
            FF.core.pos.AuraAlerts = nil
        end
        db.posSeed = true
        db.posSeed2 = true
    end

    local MAX_TRIGGERS, MAX_SPELLS, MAX_NAMES = 50, 20, 10
    local BOSS = { "boss1", "boss2", "boss3", "boss4", "boss5" }
    local QUESTION = "Interface\\Icons\\INV_Misc_QuestionMark"
    local DISPEL = { Magic = true, Curse = true, Disease = true, Poison = true }

    local UNIT_TYPES = {
        { "me", "Me" },
        { "raid", "Anyone in the group" },
        { "boss", "Boss units" },
        { "target", "My target" },
    }
    local KINDS = { { "debuff", "Debuff" }, { "buff", "Buff" } }
    local MATCH = {
        { "spell", "Spell IDs / names" },
        { "boss", "Any boss aura" },
        { "dispel", "Any dispellable aura" },
    }
    local COUNT = { { "off", "Off" }, { "text", "Big number" }, { "bar", "Bar" } }
    -- FF.SoundChoices keys -> sound files, for sounds the client plays itself
    local SOUND_FILES = {
        RAID_WARNING = "Sound\\Interface\\RaidWarning.ogg",
        READY_CHECK = "Sound\\Interface\\ReadyCheck.ogg",
        ALARM_CLOCK_WARNING_3 = "Sound\\Interface\\AlarmClockWarning3.ogg",
        UI_RAID_BOSS_WHISPER_WARNING = "Sound\\Interface\\UI_RaidBossWhisperWarning.ogg",
        PVP_THROUGH_QUEUE = "Sound\\Spells\\PVPThroughQueue.ogg",
        TELL_MESSAGE = "Sound\\Interface\\iTellMessage.ogg",
        MAP_PING = "Sound\\Interface\\MapPing.ogg",
        IG_QUEST_LOG_ABANDON_QUEST = "Sound\\Interface\\igQuestLogAbandonQuest.ogg",
    }
    local DEFAULTS = {
        on = true, match = "spell", kind = "debuff", unit = "raid", stacks = 0, enc = false,
        text = "%spell on %who", warn = true, count = "off", sound = "none", icon = false,
        list = true, rw = false, say = false, yell = false, frame = false,
    }
    local BOOLS = { "on", "enc", "warn", "icon", "list", "rw", "say", "yell", "frame" }

    local st = {} -- [trigger id] = { [unit] = info } from our own scan
    local fake = {} -- [trigger id] = { [key] = info } while testing / previewing
    local rows = {} -- [trigger id] = alert row frame
    local drawDirty = {} -- [trigger id] = true when its row needs drawing
    local idx, byId = {}, {} -- [trigger id] = { ids = set, names = set }, [trigger id] = trigger
    local byCat = { me = {}, raid = {}, boss = {}, target = {} }
    local inEncounter = false

    ---------------------------------------------------------------------------
    -- Small helpers
    ---------------------------------------------------------------------------
    local function trim(s)
        return (s:match("^%s*(.-)%s*$"))
    end

    local function oneOf(list, v)
        for _, o in ipairs(list) do
            if o[1] == v then
                return true
            end
        end
        return false
    end

    local function val(v)
        if readable(v) then
            return v
        end
    end

    function P.SpellName(id)
        local ok, name = pcall(C_Spell.GetSpellName, id)
        if ok and readable(name) and type(name) == "string" and name ~= "" then
            return name
        end
    end

    function P.SpellIcon(id)
        local ok, tex = pcall(C_Spell.GetSpellTexture, id)
        if ok and tex and readable(tex) then
            return tex
        end
    end

    function P.TriggerIcon(t)
        for _, id in ipairs(t.spells) do
            local tex = P.SpellIcon(id)
            if tex then
                return tex
            end
        end
        return QUESTION
    end

    -- The spell's name as it is known out of combat (static texts, samples)
    function P.TriggerSpell(t)
        for _, id in ipairs(t.spells) do
            local name = P.SpellName(id)
            if name then
                return name
            end
        end
        return t.names[1] or t.name
    end

    function P.InEncounter()
        if inEncounter then
            return true
        end
        local E = C_InstanceEncounter
        return E and E.IsEncounterInProgress and E.IsEncounterInProgress() == true or false
    end

    function P.Size()
        return math.max(16, math.min(64, math.floor(tonumber(db.size) or 30)))
    end

    function P.Width()
        return math.max(160, math.min(600, math.floor(tonumber(db.width) or 320)))
    end

    function P.Font(fs, size)
        size = math.max(8, math.floor(size))
        if not pcall(fs.SetFont, fs, FF.FONT, size, "OUTLINE") then
            pcall(fs.SetFont, fs, "Fonts\\FRIZQT__.TTF", size, "OUTLINE")
        end
    end

    function P.NewId()
        return ("%06x%04x"):format(time() % 16777216, math.random(0, 65535))
    end

    -- "who" for texts ("YOU" for yourself), display name and class for lists
    function P.UnitLabel(unit)
        local name = UnitName(unit)
        if not readable(name) or type(name) ~= "string" or name == "" then
            return "?", "?"
        end
        local key = FF.UnitKey(unit)
        name = FF.NickOr(key, name)
        local _, class = UnitClass(unit)
        local ok, me = pcall(UnitIsUnit, unit, "player")
        local who = (ok and readable(me) and me) and "YOU" or name
        return who, name, val(class)
    end

    -- %spell, %who, %stacks, %name (trigger), %count (players affected)
    function P.Format(text, t, info, n, who)
        who = who or info.who or "?"
        if not who:find(",", 1, true) and n and n > 1 then
            who = who .. " +" .. (n - 1)
        end
        return (text:gsub("%%(%a+)", function(k)
            if k == "spell" then
                return info.spell or P.TriggerSpell(t)
            elseif k == "who" then
                return who
            elseif k == "stacks" then
                return tostring(info.stacks or 0)
            elseif k == "name" then
                return t.name
            elseif k == "count" then
                return tostring(n or 1)
            end
        end))
    end

    ---------------------------------------------------------------------------
    -- Trigger data: defaults and strict validation (imports and shares are
    -- untrusted; nothing in a string is ever executed)
    ---------------------------------------------------------------------------
    do
        local function cleanText(v, max)
            if type(v) ~= "string" then
                return nil
            end
            v = trim((v:sub(1, max * 4):gsub("|", "/"):gsub("%c", " ")))
            if #v > max then
                v = v:sub(1, max)
            end
            return v
        end
        P.CleanText = cleanText

        -- a plain array of at most max entries
        local function isList(v, max)
            if type(v) ~= "table" then
                return false
            end
            local n = 0
            for k in pairs(v) do
                if type(k) ~= "number" or k < 1 or k ~= math.floor(k) then
                    return false
                end
                n = n + 1
            end
            return n == #v and n <= max
        end

        local function validId(id)
            return type(id) == "number" and id == math.floor(id) and id >= 1 and id <= 2147483647
        end
        P.ValidId = validId

        -- Returns a new, clean trigger or nil, reason
        -- keep: a saved one of ours that isn't finished stays, switched off
        function P.Clean(s, keep)
            if type(s) ~= "table" then
                return nil, "not a trigger"
            end
            local t = {}
            t.name = cleanText(s.name, 40)
            if not t.name or t.name == "" then
                return nil, "a trigger has no name"
            end
            t.id = type(s.id) == "string" and #s.id <= 16 and s.id:match("^%w+$") and s.id or P.NewId()
            t.spells, t.names = {}, {}
            if s.spells ~= nil then
                if not isList(s.spells, MAX_SPELLS) then
                    return nil, t.name .. ": bad spell ID list"
                end
                for _, id in ipairs(s.spells) do
                    if not validId(id) then
                        return nil, t.name .. ": spell IDs must be whole numbers"
                    end
                    t.spells[#t.spells + 1] = id
                end
            end
            if s.names ~= nil then
                if not isList(s.names, MAX_NAMES) then
                    return nil, t.name .. ": bad spell name list"
                end
                for _, n in ipairs(s.names) do
                    local c = cleanText(n, 60)
                    if not c then
                        return nil, t.name .. ": spell names must be text"
                    end
                    if c ~= "" then
                        t.names[#t.names + 1] = c
                    end
                end
            end
            for _, k in ipairs(BOOLS) do
                if s[k] ~= nil and type(s[k]) ~= "boolean" then
                    return nil, t.name .. ": " .. k .. " must be true or false"
                end
                if s[k] == nil then
                    t[k] = DEFAULTS[k]
                else
                    t[k] = s[k]
                end
            end
            local choices = { match = MATCH, kind = KINDS, unit = UNIT_TYPES, count = COUNT, sound = FF.SoundChoices }
            for k, list in pairs(choices) do
                if s[k] == nil then
                    t[k] = DEFAULTS[k]
                elseif not oneOf(list, s[k]) then
                    return nil, t.name .. ": unknown " .. k
                else
                    t[k] = s[k]
                end
            end
            if s.stacks ~= nil and (type(s.stacks) ~= "number" or s.stacks < 0 or s.stacks > 99) then
                return nil, t.name .. ": stacks must be 0-99"
            end
            t.stacks = math.floor(s.stacks or 0)
            if s.text ~= nil and type(s.text) ~= "string" then
                return nil, t.name .. ": text must be text"
            end
            t.text = cleanText(s.text, 80) or DEFAULTS.text
            if s.chat ~= nil and type(s.chat) ~= "string" then
                return nil, t.name .. ": chat text must be text"
            end
            local chat = cleanText(s.chat, 80)
            t.chat = chat ~= "" and chat or nil
            if t.match == "spell" and #t.spells == 0 and #t.names == 0 then
                if not keep then
                    return nil, t.name .. ": needs a spell ID or name"
                end
                t.on = false
            end
            t.rev = 0
            return t
        end

        -- What goes into strings and shares: the trigger without local state
        function P.Export(t)
            local e = {}
            for k in pairs(DEFAULTS) do
                e[k] = t[k]
            end
            e.id, e.name, e.chat = t.id, t.name, t.chat
            e.spells, e.names = { unpack(t.spells) }, { unpack(t.names) }
            return e
        end

        function P.Pack(list)
            local out = {}
            for _, t in ipairs(list) do
                if P.Clean(t) then -- one unfinished trigger would spoil the whole string
                    out[#out + 1] = P.Export(t)
                end
            end
            return { triggers = out }
        end

        -- string -> list of clean triggers, or nil, error
        function P.Unpack(text)
            if type(text) ~= "string" or #text > 100000 then
                return nil, "String is too long"
            end
            local data, kind, schema = FF.Decode(text, "AURA")
            if not data then
                return nil, kind
            end
            if schema ~= 1 then
                return nil, "Made by a newer Fresh Fixes - update first"
            end
            if not isList(data.triggers, MAX_TRIGGERS) or #data.triggers == 0 then
                return nil, "No triggers in this string"
            end
            local list = {}
            for i, s in ipairs(data.triggers) do
                local t, err = P.Clean(s)
                if not t then
                    return nil, ("Trigger %d: %s"):format(i, err)
                end
                list[i] = t
            end
            return list
        end

        -- Same id replaces the trigger in place, new ones are added at the end
        function P.Merge(list, source)
            local added, updated = 0, 0
            for _, t in ipairs(list) do
                t.source = source
                local found
                for i, old in ipairs(db.triggers) do
                    if old.id == t.id then
                        found = i
                    end
                end
                if found then
                    t.rev = (db.triggers[found].rev or 0) + 1
                    db.triggers[found] = t
                    st[t.id] = nil
                    P.Quiet()
                    updated = updated + 1
                elseif #db.triggers < MAX_TRIGGERS then
                    t.rev = (P.lastRev and P.lastRev[t.id] or -1) + 1 -- deleted before: not its old slots
                    db.triggers[#db.triggers + 1] = t
                    added = added + 1
                end
            end
            P.Apply()
            FF.RebuildSettings("Auras")
            return added, updated
        end

        function P.ParseIds(text)
            local out = {}
            for n in tostring(text or ""):gmatch("%d+") do
                local id = tonumber(n)
                if validId(id) and #out < MAX_SPELLS then
                    out[#out + 1] = id
                end
            end
            return out
        end

        function P.ParseNames(text)
            local out = {}
            for part in tostring(text or ""):gmatch("[^,]+") do
                local c = cleanText(part, 60)
                if c and c ~= "" and #out < MAX_NAMES then
                    out[#out + 1] = c
                end
            end
            return out
        end
    end

    -- Saved triggers go through the same checks once (older or hand-edited data)
    do
        local clean = {}
        for _, s in ipairs(db.triggers) do
            local t = P.Clean(s, true)
            if t then
                t.source = type(s.source) == "string" and P.CleanText(s.source, 40) or nil
                t.rev = type(s.rev) == "number" and s.rev or 0
                clean[#clean + 1] = t
            end
        end
        db.triggers = clean
    end

    function P.Rebuild()
        wipe(idx)
        wipe(byId)
        for _, list in pairs(byCat) do
            wipe(list)
        end
        for _, t in ipairs(db.triggers) do
            local ix = { ids = {}, names = {} }
            for _, id in ipairs(t.spells) do
                ix.ids[id] = true
            end
            for _, n in ipairs(t.names) do
                ix.names[n:lower()] = true
            end
            idx[t.id], byId[t.id] = ix, t
            if t.on then
                local list = byCat[t.unit]
                list[#list + 1] = t
            end
        end
    end

    ---------------------------------------------------------------------------
    -- Our own scan: readable aura data only
    ---------------------------------------------------------------------------
    do
        local dirty, scheduled = {}, false
        local selfRaid -- the player's raidN token
        local seen, seenCount = {}, 0
        P.seen = seen

        function P.Category(unit)
            if unit == "player" then
                return "me"
            elseif unit == "target" then
                return "target"
            elseif unit:find("^boss%d$") then
                return "boss"
            elseif unit:find("^raid%d+$") or unit:find("^party%d$") then
                return "raid"
            end
        end

        -- every readable aura of one filter, plus whether any was hidden
        local function read(cache, unit, filter)
            if cache[filter] then
                return cache[filter]
            end
            local out = { secret = false }
            for i = 1, 40 do
                local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, filter)
                if not ok then
                    out.secret = true -- refused: can't tell what's there
                    break
                elseif not a then
                    break
                end
                local id = readable(a) and a.spellId
                if id and readable(id) and type(id) == "number" then
                    local name = val(a.name)
                    out[#out + 1] = {
                        id = id,
                        name = type(name) == "string" and name or nil,
                        lname = type(name) == "string" and name:lower() or nil,
                        icon = val(a.icon),
                        stacks = tonumber(val(a.applications)) or 0,
                        expires = tonumber(val(a.expirationTime)),
                        duration = tonumber(val(a.duration)),
                        boss = val(a.isBossAura) == true,
                        dispel = val(a.dispelName),
                        mine = val(a.isFromPlayerOrPlayerPet) == true,
                    }
                else
                    out.secret = true
                end
            end
            cache[filter] = out
            return out
        end

        local function match(t, auras)
            local ix = idx[t.id]
            local best
            for _, a in ipairs(auras) do
                local hit
                if t.match == "boss" then
                    hit = a.boss
                elseif t.match == "dispel" then
                    hit = type(a.dispel) == "string" and DISPEL[a.dispel]
                else
                    hit = ix.ids[a.id] or (a.lname and ix.names[a.lname])
                end
                if hit and (t.stacks <= 1 or a.stacks >= t.stacks)
                    and (not best or (a.expires or 0) > (best.expires or 0)) then
                    best = a
                end
            end
            return best
        end

        -- keep: the unit's data was hidden, so "not found" means "can't tell"
        local function update(t, unit, best, keep)
            local s = st[t.id]
            local cur = s and s[unit]
            if best then
                if not s then
                    s = {}
                    st[t.id] = s
                end
                local who, name, class = P.UnitLabel(unit)
                s[unit] = {
                    spell = best.name, id = best.id, icon = best.icon, stacks = best.stacks,
                    expires = best.expires, duration = best.duration, who = who, name = name, class = class,
                }
                drawDirty[t.id] = true
                if not cur then
                    P.Gain(t, s[unit])
                end
            elseif cur and not keep then
                s[unit] = nil
                drawDirty[t.id] = true
            end
        end

        local function record(unit, auras)
            local now = GetTime()
            for _, a in ipairs(auras) do
                if not a.mine and a.name then
                    local e = seen[a.id]
                    if not e then
                        if seenCount >= 150 then -- forget the oldest
                            local old
                            for sid, o in pairs(seen) do
                                if not old or o.last < seen[old].last then
                                    old = sid
                                end
                            end
                            seen[old] = nil
                            seenCount = seenCount - 1
                        end
                        e = { id = a.id, name = a.name, icon = a.icon, units = {} }
                        seen[a.id] = e
                        seenCount = seenCount + 1
                    end
                    e.units[unit] = true
                    e.last = now
                    e.boss = e.boss or a.boss
                end
            end
        end

        local function scanList(list, unit, cache, exists)
            local enc = P.InEncounter()
            for _, t in ipairs(list) do
                local auras = exists and read(cache, unit, t.kind == "buff" and "HELPFUL" or "HARMFUL")
                local best = auras and match(t, auras)
                local allowed = not t.enc or enc
                update(t, unit, allowed and best or nil, allowed and auras and auras.secret)
            end
        end

        function P.ScanUnit(unit)
            local cat = P.Category(unit)
            if not cat then
                return
            end
            local cache, exists = {}, UnitExists(unit) and true or false
            local group = cat == "raid" or (cat == "me" and not IsInRaid())
            scanList(byCat[cat], unit, cache, exists)
            if cat == "me" and group then
                scanList(byCat.raid, unit, cache, exists)
            end
            if group and exists and (IsInGroup() or FF.InGroupContent()) then
                record(unit, read(cache, unit, "HARMFUL"))
            end
        end

        function P.Flush()
            scheduled = false
            local list = dirty
            dirty = {}
            for unit in pairs(list) do
                P.ScanUnit(unit)
            end
            P.DrawDirty()
        end

        function P.Dirty(unit)
            dirty[unit] = true
            if unit == "player" and selfRaid then
                dirty[selfRaid] = true
            end
            if not scheduled then
                scheduled = true
                -- hidden auras tell us nothing: look less often then
                local s = C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret()
                C_Timer.After((not readable(s) or s) and 1 or 0.1, P.Flush)
            end
        end

        function P.DirtyAll()
            P.Dirty("player")
            P.Dirty("target")
            for _, u in ipairs(BOSS) do
                P.Dirty(u)
            end
            for _, u in ipairs(FF.GroupUnits()) do
                P.Dirty(u)
            end
        end

        -- Unit tokens move when the roster changes: start the group over
        function P.Roster()
            selfRaid = nil
            if IsInRaid() then
                for i = 1, GetNumGroupMembers() do
                    local ok, me = pcall(UnitIsUnit, "raid" .. i, "player")
                    if ok and readable(me) and me then
                        selfRaid = "raid" .. i
                    end
                end
            end
            P.Quiet()
            for _, t in ipairs(byCat.raid) do
                if st[t.id] then
                    wipe(st[t.id])
                    drawDirty[t.id] = true
                end
            end
            P.DirtyAll()
        end
    end

    ---------------------------------------------------------------------------
    -- Actions fired by our own scan: sound, chat
    ---------------------------------------------------------------------------
    do
        local lastSound, lastChat, queue = {}, {}, {}
        P.clientSound = {} -- [trigger id] = true while the client plays the sound itself

        local function send(msg, channel)
            local fn = C_ChatInfo and C_ChatInfo.SendChatMessage
            if fn then
                pcall(fn, msg, channel)
            end
        end

        function P.ChatMessage(t, info, who)
            return P.Format(t.chat or t.text, t, info, 1, who):sub(1, 250)
        end

        -- Several players hit at once: one message naming them all
        local function flush(id)
            local q = queue[id]
            queue[id] = nil
            local t = q and byId[id]
            if not t or P.InEncounter() then
                return -- boss fight: addon chat is blocked, skip silently
            end
            local now = GetTime()
            if lastChat[id] and now - lastChat[id] < 3 then
                return
            end
            lastChat[id] = now
            local n = #q.who
            local who = table.concat(q.who, ", ", 1, math.min(n, 5)) .. (n > 5 and (" +" .. (n - 5)) or "")
            local msg = P.ChatMessage(t, q.info, who)
            if t.rw and IsInRaid() and (UnitIsGroupLeader("player") or UnitIsGroupAssistant("player")) then
                send(msg, "RAID_WARNING")
            end
            -- addons may only say / yell inside instances
            if IsInInstance() then
                if t.say then
                    send(msg, "SAY")
                end
                if t.yell then
                    send(msg, "YELL")
                end
            end
        end

        -- Rescans after a roster or settings change find auras that were
        -- already up: draw them, but don't alert again
        local quietUntil = 0
        function P.Quiet()
            quietUntil = GetTime() + 1.5
        end

        function P.Gain(t, info)
            local now = GetTime()
            if now < quietUntil then
                return
            end
            if not P.clientSound[t.id] and t.sound ~= "none" and (not lastSound[t.id] or now - lastSound[t.id] > 1.5) then
                lastSound[t.id] = now
                FF.PlaySound(t.sound)
            end
            if (t.rw or t.say or t.yell) and not P.InEncounter() then
                local q = queue[t.id]
                if not q then
                    q = { who = {}, info = info }
                    queue[t.id] = q
                    C_Timer.After(0.5, function()
                        flush(t.id)
                    end)
                end
                q.who[#q.who + 1] = info.name or info.who
            end
            local r = rows[t.id]
            if r and r.p.anim and r.parts:IsShown() then
                r.p.anim:Stop()
                r.p.anim:Play()
            end
        end
    end

    ---------------------------------------------------------------------------
    -- Alert rows: one per trigger, stacked on a movable anchor. Our own scan
    -- fills them in; client slots (below) draw into the same spot in combat.
    ---------------------------------------------------------------------------
    do
        local anchor

        function P.Anchor()
            if anchor then
                return anchor
            end
            anchor = CreateFrame("Frame", "FreshFixesAuraAlerts", UIParent)
            anchor:SetSize(P.Width(), P.Size())
            anchor:SetClampedToScreen(true)
            anchor:SetMovable(true)
            anchor:SetFrameStrata("HIGH")
            -- about three quarters of the way up the screen, centred
            FF.RestorePosition(anchor, "AuraAlerts", "TOP", UIParent, "TOP", 0, -math.floor(UIParent:GetHeight() / 5))
            anchor.bg = anchor:CreateTexture(nil, "BACKGROUND")
            anchor.bg:SetAllPoints()
            anchor.bg:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.2)
            anchor.label = FF.Text(anchor, "small")
            anchor.label:SetPoint("BOTTOM", anchor, "TOP", 0, 2)
            anchor.label:SetText("Aura alerts - drag me")
            anchor:RegisterForDrag("LeftButton")
            anchor:SetScript("OnDragStart", function(self)
                if not db.locked then
                    self:StartMoving()
                end
            end)
            anchor:SetScript("OnDragStop", function(self)
                self:StopMovingOrSizing()
                FF.SavePosition(self, "AuraAlerts")
            end)
            return anchor
        end

        -- Icon (+ glow, stacks), text, countdown text or bar on frame f.
        -- Used for our rows and, unchanged, for the client's aura frames.
        function P.Build(f, t)
            local size = P.Size()
            local p = {}
            if t.icon then
                p.icon = f:CreateTexture(nil, "ARTWORK")
                p.icon:SetSize(size, size)
                p.icon:SetPoint("LEFT")
                p.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                p.glow = f:CreateTexture(nil, "OVERLAY", nil, 1)
                p.glow:SetTexture(FF.MEDIA .. "glow")
                p.glow:SetBlendMode("ADD")
                p.glow:SetVertexColor(1, 0.75, 0.2, 1)
                p.glow:SetPoint("CENTER", p.icon)
                p.glow:SetSize(size * 1.8, size * 1.8)
                p.anim = f:CreateAnimationGroup()
                p.anim:SetLooping("BOUNCE")
                local a = p.anim:CreateAnimation("Alpha")
                a:SetTarget(p.glow)
                a:SetFromAlpha(1)
                a:SetToAlpha(0.15)
                a:SetDuration(0.45)
                p.count = f:CreateFontString(nil, "OVERLAY", nil, 7)
                P.Font(p.count, size * 0.42)
                p.count:SetPoint("BOTTOMRIGHT", p.icon, "BOTTOMRIGHT", -1, 1)
            end
            local left, leftPoint, leftX = f, "LEFT", 0
            if p.icon then
                left, leftPoint, leftX = p.icon, "RIGHT", 6
            end
            if t.count == "text" then
                p.timer = f:CreateFontString(nil, "OVERLAY")
                P.Font(p.timer, size * 0.8)
                p.timer:SetPoint("RIGHT", f, "RIGHT")
                p.timer:SetWidth(size * 2)
                p.timer:SetJustifyH("RIGHT")
            elseif t.count == "bar" then
                p.bar = CreateFrame("StatusBar", nil, f)
                p.bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
                p.bar:SetStatusBarColor(C.warn[1], C.warn[2], C.warn[3], 0.9)
                p.bar:SetMinMaxValues(0, 1)
                p.bar:SetValue(1)
                p.bar:SetPoint("BOTTOMLEFT", left, leftPoint == "RIGHT" and "BOTTOMRIGHT" or "BOTTOMLEFT", leftX, 0)
                p.bar:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT")
                p.bar:SetHeight(t.warn and math.max(10, size * 0.4) or size * 0.6)
                local bg = p.bar:CreateTexture(nil, "BACKGROUND")
                bg:SetAllPoints()
                bg:SetColorTexture(0, 0, 0, 0.55)
                -- seconds left, at the bar's right end
                p.timer = p.bar:CreateFontString(nil, "OVERLAY")
                P.Font(p.timer, math.max(10, p.bar:GetHeight() * 0.9))
                p.timer:SetPoint("RIGHT", p.bar, "RIGHT", -3, 0)
                p.timer:SetJustifyH("RIGHT")
            end
            if t.warn then
                p.text = f:CreateFontString(nil, "OVERLAY")
                P.Font(p.text, math.max(11, size * 0.55))
                p.text:SetJustifyH("LEFT")
                p.text:SetWordWrap(false)
                local y = p.bar and size * 0.22 or 0
                p.text:SetPoint("LEFT", left, leftPoint, leftX, y)
                if p.timer and not p.bar then
                    p.text:SetPoint("RIGHT", p.timer, "LEFT", -4, y)
                else
                    p.text:SetPoint("RIGHT", f, "RIGHT", 0, y)
                end
            end
            return p
        end

        -- The row for a trigger; rebuilt when its settings or the size change
        function P.Row(t)
            local sig = (t.rev or 0) .. ":" .. P.Size() .. ":" .. P.Width()
            local r = rows[t.id]
            if r and r.sig == sig then
                return r
            end
            if r then
                r:Hide()
                r.parts:Hide()
            end
            r = CreateFrame("Frame", nil, P.Anchor())
            r:SetSize(P.Width(), P.Size())
            r.sig = sig
            r.parts = CreateFrame("Frame", nil, r)
            r.parts:SetAllPoints()
            r.parts:Hide()
            r.p = P.Build(r.parts, t)
            rows[t.id] = r
            return r
        end

        -- Space our own rows take; the client's rows (in boss fights) are
        -- stacked by the client itself, starting at this frame's bottom.
        -- One pixel taller: each client container is at least one pixel tall
        -- and overlaps the one above by a pixel, so empty ones take no room.
        local block
        function P.Block()
            if not block then
                block = CreateFrame("Frame", nil, P.Anchor())
                block:SetPoint("TOPLEFT")
                block:SetSize(1, 1)
            end
            return block
        end

        -- Our showing alerts stack down from the anchor in list order, so the
        -- first one always sits on the anchor; rows with nothing up take no space
        function P.Reflow()
            local a = P.Anchor()
            local size, y = P.Size(), 0
            for _, t in ipairs(db.triggers) do
                local r = rows[t.id]
                if r and r:IsShown() then
                    r:ClearAllPoints()
                    r:SetPoint("TOP", a, "TOP", 0, -y)
                    if r.parts:IsShown() then
                        y = y + size + 6
                    end
                end
            end
            P.Block():SetHeight(y + 1)
        end

        function P.Layout()
            local a = P.Anchor()
            local keep = {}
            for _, t in ipairs(db.triggers) do
                local r = P.Row(t)
                keep[t.id] = true
                -- triggers that draw nothing on screen (list / raid frames only) get no row
                r:SetShown(t.on and (t.warn or t.icon or t.count ~= "off") and true or false)
            end
            for id, r in pairs(rows) do
                if not keep[id] then
                    r:Hide()
                    rows[id] = nil
                end
            end
            -- one row tall, so keeping it on screen never pushes it up
            a:SetSize(P.Width(), P.Size())
            P.Reflow()
        end

        function P.ApplyLock()
            local a = P.Anchor()
            a:EnableMouse(not db.locked)
            a.bg:SetShown(not db.locked)
            a.label:SetShown(not db.locked)
            P.DrawList()
        end
    end

    ---------------------------------------------------------------------------
    -- Drawing our own scan's results (and test / preview samples)
    ---------------------------------------------------------------------------
    do
        local ticker

        function P.States(t)
            return fake[t.id] or st[t.id]
        end

        -- the entry to show (soonest to expire) and how many there are
        function P.Primary(s)
            local best, n = nil, 0
            for _, info in pairs(s or {}) do
                n = n + 1
                local e = info.expires and info.expires > 0 and info.expires or math.huge
                if not best or e < best.e then
                    best = info
                    best.e = e
                end
            end
            return best, n
        end

        local function timeLeft(info, now)
            if not info.expires or info.expires <= 0 then
                return nil
            end
            return math.max(0, info.expires - now)
        end

        local function drawTimer(r, now)
            local info, p = r.primary, r.p
            local left = timeLeft(info, now)
            if p.timer then
                if not left then
                    p.timer:SetText("")
                elseif left >= 60 then
                    p.timer:SetText(("%dm"):format(math.floor(left / 60)))
                else
                    p.timer:SetText(left < 10 and ("%.1f"):format(left) or tostring(math.floor(left)))
                end
            end
            if p.bar then
                local d = info.duration
                if left and d and d > 0 then
                    p.bar:SetMinMaxValues(0, d)
                    p.bar:SetValue(math.min(d, left))
                else
                    p.bar:SetMinMaxValues(0, 1)
                    p.bar:SetValue(1)
                end
            end
        end

        function P.DrawRow(t)
            local r = rows[t.id]
            if not r then
                return
            end
            local primary, n = P.Primary(P.States(t))
            -- the game's own row only knows spell IDs: a match by name is ours to show
            local theirs = primary and not fake[t.id] and P.ClientDraws(t)
                and (t.match ~= "spell" or idx[t.id].ids[primary.id])
            local show = t.on and primary and (t.warn or t.icon or t.count ~= "off") and not theirs
            if not show then
                r.primary = nil
                if r.parts:IsShown() then
                    r.parts:Hide()
                    if r.p.anim then
                        r.p.anim:Stop()
                    end
                    P.Reflow()
                end
                return
            end
            local p = r.p
            r.primary = primary
            if p.icon then
                p.icon:SetTexture(primary.icon or P.TriggerIcon(t))
                p.count:SetText((primary.stacks or 0) > 1 and primary.stacks or "")
            end
            if p.text then
                p.text:SetText(P.Format(t.text, t, primary, n))
            end
            if not r.parts:IsShown() then
                r.parts:Show()
                if p.anim then
                    p.anim:Play()
                end
                P.Reflow()
            end
            drawTimer(r, GetTime())
        end

        function P.DrawDirty()
            for id in pairs(drawDirty) do
                local t = byId[id]
                if t then
                    P.DrawRow(t)
                end
            end
            wipe(drawDirty)
            P.DrawList(true)
            P.DrawFrames()
            P.Ticker()
        end

        function P.DrawAll()
            for _, t in ipairs(db.triggers) do
                drawDirty[t.id] = true
            end
            P.DrawDirty()
        end

        -- Entries hidden by combat stay until their own time runs out
        local function purge(now)
            for id, s in pairs(st) do
                for unit, info in pairs(s) do
                    if info.expires and info.expires > 0 and info.expires < now - 0.3 then
                        s[unit] = nil
                        drawDirty[id] = true
                    end
                end
            end
        end

        local function tick()
            local now = GetTime()
            purge(now)
            if next(drawDirty) then
                P.DrawDirty()
            end
            for _, r in pairs(rows) do
                if r.primary then
                    drawTimer(r, now)
                end
            end
            P.DrawList()
            if not P.Busy() and ticker then
                ticker:Cancel()
                ticker = nil
            end
        end

        -- anything on screen or in the list that counts down
        function P.Busy()
            if next(fake) then
                return true
            end
            for _, r in pairs(rows) do
                if r.primary then
                    return true
                end
            end
            for _, s in pairs(st) do
                if next(s) then
                    return true
                end
            end
            return false
        end

        function P.Ticker()
            if not ticker and P.Busy() then
                ticker = C_Timer.NewTicker(0.1, tick)
            end
        end
    end

    ---------------------------------------------------------------------------
    -- "Who has it": one list for every trigger with the list action
    ---------------------------------------------------------------------------
    do
        local win, last = nil, 0

        local function ensure()
            if not win then
                win = FF.ListWindow("AuraList", "Who has it", 220, 30, true)
                win.rightWidth = 54
                FF.RestorePosition(win, "AuraList", "TOPLEFT", UIParent, "CENTER", 260, 120)
            end
            win.locked = db.locked
            return win
        end

        local function sorted(s)
            local list = {}
            for _, info in pairs(s) do
                list[#list + 1] = info
            end
            table.sort(list, function(a, b)
                local ea = a.expires and a.expires > 0 and a.expires or math.huge
                local eb = b.expires and b.expires > 0 and b.expires or math.huge
                if ea ~= eb then
                    return ea < eb
                end
                return (a.name or "") < (b.name or "")
            end)
            return list
        end

        local function rowsFor(now)
            local out = {}
            for _, t in ipairs(db.triggers) do
                local s = t.on and t.list and P.States(t)
                if s and next(s) then
                    out[#out + 1] = { text = t.name, header = true }
                    for _, info in ipairs(sorted(s)) do
                        local left = info.expires and info.expires > 0 and math.max(0, info.expires - now)
                        local right = left and FF.Clock(left) or ""
                        if (info.stacks or 0) > 1 then
                            right = "x" .. info.stacks .. " " .. right
                        end
                        out[#out + 1] = {
                            icon = info.icon or P.TriggerIcon(t),
                            text = FF.ClassColor(info.class, info.name or info.who or "?"),
                            right = right,
                            tooltip = (info.spell or P.TriggerSpell(t)) .. (info.id and (" (" .. info.id .. ")") or ""),
                        }
                    end
                end
            end
            return out
        end

        function P.DrawList(force)
            local now = GetTime()
            local list = db.showList and rowsFor(now) or {}
            if #list == 0 and db.locked then
                if win then
                    win:Hide()
                end
                return
            end
            if #list > 0 and win and win:IsShown() and now - last < 0.25 and not force then
                return -- the ticker redraws often; times only need 4 updates a second
            end
            last = now
            local w = ensure()
            if #list == 0 then
                list = { { text = "Who has it - drag me" } }
            end
            w:SetRows(list)
            w:Show()
        end
    end

    ---------------------------------------------------------------------------
    -- Client-drawn display (works while auras are secret). One aura container
    -- per unit token, one single-frame aura group per trigger and unit, all
    -- made out of combat. Each container stacks its showing rows itself in
    -- list order, with no gaps; containers chain down below our own rows.
    ---------------------------------------------------------------------------
    do
        local containers = {} -- [unit] = container, or false when refused
        local slots = {} -- [group key] = first frame, or false
        local slotUnit = {} -- [group key] = unit
        local slotOn = {} -- [group key] = true while enabled
        -- the order containers chain in: you, your target, bosses, then the group
        local ORDER = { "player", "target", "boss1", "boss2", "boss3", "boss4", "boss5",
            "party1", "party2", "party3", "party4" }
        for i = 1, 40 do
            ORDER[#ORDER + 1] = "raid" .. i
        end

        local function chain()
            local prev = P.Block()
            for _, unit in ipairs(ORDER) do
                local c = containers[unit]
                if c then
                    pcall(c.ClearAllPoints, c)
                    pcall(c.SetPoint, c, "TOPLEFT", prev, "BOTTOMLEFT", 0, 1)
                    prev = c
                end
            end
        end
        local built = {} -- [trigger id] = row signature its slots were made for
        local soundIDs = {}
        local pending = false
        local okContainer -- nil until the first container was tried

        -- Slot frames deny addon access while auras are secret
        function P.Restricted()
            if InCombatLockdown() then
                return true
            end
            if not (C_Secrets and C_Secrets.ShouldAurasBeSecret) then
                return false
            end
            local ok, secret = pcall(C_Secrets.ShouldAurasBeSecret)
            return ok and secret == true
        end

        local function container(unit)
            if containers[unit] ~= nil then
                return containers[unit] or nil
            end
            -- anchored to each other, so their secret sizes can't run our scripts
            local ok, c = pcall(CreateFrame, "AuraContainer", nil, P.Anchor(),
                "CustomAuraContainerTemplate, DisableUntrustedLayoutScriptsTemplate")
            if ok and c and c.AddAuraGroup and pcall(c.SetUnit, c, unit) then
                local L = AnchorUtil
                pcall(c.SetFlowLayoutAxis, c, L.FlowLayoutAxis.Vertical)
                pcall(c.SetFlowLayoutAnchorPoint, c, "TOPLEFT")
                pcall(c.SetFlowLayoutGrowthDirection, c, L.FlowDirection.Right, L.FlowDirection.Down)
                pcall(c.SetEnabled, c, true)
                containers[unit] = c
                okContainer = true
                chain()
                return c
            end
            containers[unit] = false
            if okContainer == nil then
                okContainer = false
            end
        end

        -- Can the client draw this trigger? Spell ID matching is only allowed
        -- for buffs on friendly units and debuffs on enemies.
        function P.Drawable(t)
            if not t.on or not (t.warn or t.icon or t.count ~= "off") then
                return false
            end
            if okContainer == nil then
                container("player")
            end
            if not okContainer then
                return false
            end
            if t.match ~= "spell" then
                return true
            end
            if not next(idx[t.id].ids) then
                return false -- names only: the client matches IDs
            end
            if t.kind == "buff" then
                return t.unit == "me" or t.unit == "raid"
            end
            return t.unit == "boss" or t.unit == "target"
        end

        -- True when the client's slots for this trigger are in place
        function P.ClientDraws(t)
            local r = rows[t.id]
            return r ~= nil and built[t.id] == r.sig and P.Drawable(t)
        end

        function P.SlotUnits(t)
            if t.unit == "me" then
                return { "player" }
            elseif t.unit == "target" then
                return { "target" }
            elseif t.unit == "boss" then
                return BOSS
            end
            if IsInRaid() then
                local list = {}
                for i = 1, 40 do
                    list[i] = "raid" .. i
                end
                return list
            end
            return { "player", "party1", "party2", "party3", "party4" }
        end

        -- The fixed text a slot shows: names can't be filled in while hidden
        function P.StaticText(t, unit)
            local who = unit == "player" and "YOU" or nil
            local s = t.text
            if not who then
                s = s:gsub("%s+on%s+%%who", ""):gsub("%%who", "")
            end
            local spell = P.TriggerSpell(t)
            s = s:gsub("%%(%a+)", function(k)
                if k == "spell" then
                    return spell
                elseif k == "who" then
                    return who
                elseif k == "name" then
                    return t.name
                elseif k == "stacks" or k == "count" then
                    return ""
                end
            end)
            return trim(s)
        end

        local formatter
        local function durationFormatter()
            if formatter == nil then
                formatter = false
                pcall(function()
                    local f = C_StringUtil.CreateNumericRuleFormatter()
                    local down = Enum.NumericRuleFormatRounding.Down
                    f:SetBreakpoints({
                        { threshold = 0, step = 1, format = "%d", rounding = down },
                        { threshold = 60, format = "%dm", components = { { div = 60, step = 1, rounding = down } } },
                    })
                    formatter = f
                end)
            end
            return formatter or nil
        end

        -- One-time setup of a client frame, run by the client when it makes it;
        -- the client places it
        local function initSlot(f, t, unit)
            f:SetSize(P.Width(), P.Size())
            local host = f
            if t.stacks > 1 then
                -- everything sits on a bar the client only shows at enough stacks
                local bar = CreateFrame("StatusBar", nil, f)
                bar:SetAllPoints()
                bar:Hide()
                pcall(f.SetApplicationBar, f, bar, { minApplications = t.stacks, maxApplications = t.stacks })
                host = bar
            end
            local p = P.Build(host, t)
            if p.icon then
                pcall(f.SetIcon, f, p.icon)
                pcall(f.SetApplicationCount, f, p.count, {})
                pcall(f.AddAuraShownAnimation, f, p.anim)
            end
            if p.text then
                if t.match == "spell" then
                    p.text:SetText(P.StaticText(t, unit))
                else
                    pcall(f.SetSpellName, f, p.text) -- the actual aura's name
                end
            end
            if p.timer then
                local fmt = durationFormatter()
                pcall(f.SetDurationText, f, p.timer, fmt and { textFormatter = fmt } or {})
            end
            if p.bar then
                local dir = Enum.StatusBarTimerDirection and Enum.StatusBarTimerDirection.RemainingTime
                pcall(f.SetDurationBar, f, p.bar, dir and { direction = dir } or {})
            end
            pcall(f.EnableMouse, f, false)
        end

        -- Room each row takes in the client's stack, and where it sits in it
        local function groupLayout(index)
            return { elementWidth = P.Width(), elementHeight = P.Size() + 6, layoutIndex = index }
        end

        local function slot(t, unit, row, index)
            local key = ("%s:%s:%s"):format(t.id, row.sig, unit)
            local f = slots[key]
            if f ~= nil then
                return key, f or nil
            end
            local c = container(unit)
            if not c then
                slots[key] = false
                return key
            end
            local filters
            if t.match == "boss" then
                filters = { isBossAura = true }
            elseif t.match == "dispel" then
                filters = { includeDispelTypes = { Magic = true, Curse = true, Disease = true, Poison = true } }
            else
                filters = { includeSpellIDs = CopyTable(idx[t.id].ids) }
            end
            local ok = pcall(c.AddAuraGroup, c, key, t.kind == "buff" and "HELPFUL" or "HARMFUL", {
                initializeFrame = function(fr)
                    pcall(initSlot, fr, t, unit)
                end,
                candidateFilters = filters,
                maxFrameCount = 1,
                layout = groupLayout(index),
            })
            slots[key] = ok and c or false
            slotUnit[key] = unit
            return key, ok and c or nil
        end

        local function setOn(key, on)
            local c = containers[slotUnit[key]]
            if c and (slotOn[key] or false) ~= on and pcall(c.SetAuraGroupEnabled, c, key, on) then
                slotOn[key] = on or nil
            end
        end

        local function buildSlots()
            local want = {}
            wipe(built)
            for index, t in ipairs(db.triggers) do
                if P.Drawable(t) and (not t.enc or FF.InRaidInstance()) then
                    local row = P.Row(t)
                    for _, unit in ipairs(P.SlotUnits(t)) do
                        local key, c = slot(t, unit, row, index)
                        if c then
                            want[key] = true
                            -- list order may have changed since it was made
                            pcall(c.SetAuraGroupLayout, c, key, groupLayout(index))
                            setOn(key, true)
                            built[t.id] = row.sig
                        end
                    end
                end
            end
            for key in pairs(slotOn) do
                if not want[key] then
                    setOn(key, false)
                end
            end
        end

        -- The client plays these itself when a spell lands on the unit
        local function registerSounds()
            local U = C_UnitAuras
            for _, id in ipairs(soundIDs) do
                pcall(U.RemoveAuraSound, id)
            end
            wipe(soundIDs)
            wipe(P.clientSound)
            if not (U.AddAuraSound and Enum.UnitAuraSoundTrigger) then
                return
            end
            for _, t in ipairs(db.triggers) do
                local file = t.on and t.match == "spell" and SOUND_FILES[t.sound]
                local units = file and P.SlotUnits(t)
                if units and #t.spells > 0 and #t.spells * #units <= 200 and (not t.enc or FF.InRaidInstance()) then
                    local when = t.stacks > 1 and Enum.UnitAuraSoundTrigger.ApplicationsIncreased
                        or Enum.UnitAuraSoundTrigger.Added
                    for _, unit in ipairs(units) do
                        for _, spell in ipairs(t.spells) do
                            local ok, sid = pcall(U.AddAuraSound, when, {
                                unitToken = unit, spellID = spell, soundFileName = file,
                                outputChannel = "Master", throttleSeconds = 2,
                            })
                            if ok and sid then
                                soundIDs[#soundIDs + 1] = sid
                                P.clientSound[t.id] = true
                            end
                        end
                    end
                end
            end
        end

        -- Out of combat only; otherwise remembered for later
        function P.BuildClient()
            if P.Restricted() then
                pending = true
                return
            end
            pending = false
            buildSlots()
            registerSounds()
            P.DrawAll()
        end

        function P.Pending()
            if pending then
                P.BuildClient()
            end
        end

        -- same unit token, new mob: the client needs a full refresh
        function P.RefreshUnit(unit)
            local c = containers[unit]
            if c then
                pcall(c.UpdateAllAuras, c)
            end
        end
    end

    ---------------------------------------------------------------------------
    -- Icons on raid frames for whoever has a trigger's aura ("Icon on raid
    -- frames"). Fed by our own scan, so only while the aura data is readable.
    ---------------------------------------------------------------------------
    do
        local marks = {} -- [unit frame] = icon frame (parented to UIParent: safe in combat)
        local function mark(f)
            local m = marks[f]
            if not m then
                m = CreateFrame("Frame", nil, UIParent)
                m.tex = m:CreateTexture(nil, "OVERLAY")
                m.tex:SetAllPoints()
                m.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                marks[f] = m
            end
            return m
        end

        function P.DrawFrames()
            local want = {} -- [unit] = icon, first trigger in list order wins
            for _, t in ipairs(db.triggers) do
                local s = t.on and t.frame and st[t.id]
                if s then
                    for unit, info in pairs(s) do
                        if not want[unit] then
                            want[unit] = info.icon or P.TriggerIcon(t)
                        end
                    end
                end
            end
            local shown = {}
            if next(want) then
                local frames = FF.GroupUnitFrames()
                for unit, icon in pairs(want) do
                    for _, f in ipairs(FF.FramesForUnit(unit, frames)) do
                        local m = mark(f)
                        local h = f:GetHeight() or 30
                        local size = math.max(14, math.min(30, math.floor(h * 0.6)))
                        m:SetFrameStrata(f:GetFrameStrata())
                        m:SetFrameLevel(f:GetFrameLevel() + 20)
                        m:SetSize(size, size)
                        m:ClearAllPoints()
                        m:SetPoint("CENTER", f, "CENTER")
                        m.tex:SetTexture(icon or QUESTION)
                        m:Show()
                        shown[m] = true
                    end
                end
            end
            for _, m in pairs(marks) do
                if not shown[m] then
                    m:Hide()
                end
            end
        end
    end

    ---------------------------------------------------------------------------
    -- Apply, events
    ---------------------------------------------------------------------------
    local ev = CreateFrame("Frame")

    local applyTimer, lastNote = nil, 0

    function P.Apply()
        if applyTimer then
            applyTimer:Cancel()
            applyTimer = nil
        end
        for _, t in ipairs(db.triggers) do
            t.bumped = nil
        end
        P.Rebuild()
        P.Layout()
        P.ApplyLock()
        P.BuildClient()
        P.DirtyAll()
        P.DrawAll()
    end

    -- Sliders fire on every step: apply once they settle (each apply of a
    -- changed trigger costs new client slots, which can't be removed)
    function P.ApplySoon()
        if applyTimer then
            applyTimer:Cancel()
        end
        applyTimer = C_Timer.NewTimer(0.4, P.Apply)
    end

    -- A trigger's settings changed: fresh slots and row (page: rebuild settings)
    function P.Changed(t, page)
        if not t.bumped then
            t.rev = (t.rev or 0) + 1
            t.bumped = true
        end
        if st[t.id] then
            wipe(st[t.id])
            P.Quiet()
        end
        if P.Restricted() and GetTime() - lastNote > 10 then
            lastNote = GetTime()
            FF.print("Aura Tracking: changes to the in-combat display apply when combat ends")
        end
        if page then
            P.Apply()
            FF.RebuildSettings("Auras")
        else
            P.ApplySoon()
        end
    end

    -- Someone else is behind this unit now
    function P.Forget(unit)
        for id, s in pairs(st) do
            if s[unit] then
                s[unit] = nil
                drawDirty[id] = true
            end
        end
    end

    ev:SetScript("OnEvent", function(_, event, unit)
        if event == "UNIT_AURA" then
            if not readable(unit) or type(unit) ~= "string" then
                P.DirtyAll()
            elseif P.Category(unit) then
                P.Dirty(unit)
            end
        elseif event == "PLAYER_TARGET_CHANGED" then
            P.Forget("target")
            P.RefreshUnit("target")
            P.Dirty("target")
        elseif event == "INSTANCE_ENCOUNTER_ENGAGE_UNIT" then
            for _, u in ipairs(BOSS) do
                P.Forget(u)
                P.RefreshUnit(u)
                P.Dirty(u)
            end
        elseif event == "GROUP_ROSTER_UPDATE" then
            local raid = IsInRaid() and true or false
            if raid ~= P.wasRaid then
                P.wasRaid = raid
                P.BuildClient() -- raid1..40 instead of party slots (or back)
            end
            P.Roster()
        elseif event == "ENCOUNTER_START" then
            inEncounter = true
            P.DirtyAll()
        elseif event == "ENCOUNTER_END" then
            inEncounter = false
            P.DirtyAll()
            C_Timer.After(1, P.Pending)
        elseif event == "PLAYER_REGEN_ENABLED" then
            P.Pending()
            P.Quiet() -- what was hidden shows up now: no alarms for old news
            P.DirtyAll()
        end
    end)

    FF.On("FF_READY", function()
        P.wasRaid = IsInRaid() and true or false
        for _, e in ipairs({ "UNIT_AURA", "PLAYER_TARGET_CHANGED", "INSTANCE_ENCOUNTER_ENGAGE_UNIT",
            "GROUP_ROSTER_UPDATE", "ENCOUNTER_START", "ENCOUNTER_END", "PLAYER_REGEN_ENABLED" }) do
            pcall(ev.RegisterEvent, ev, e)
        end
        P.Roster()
        P.Apply()
    end)
    -- "only in boss fights" slots follow the zone (no switching in combat)
    FF.On("FF_ZONE", function()
        P.BuildClient()
        P.DirtyAll()
    end)

    ---------------------------------------------------------------------------
    -- Creating, quick add, deleting, sharing, import / export
    ---------------------------------------------------------------------------
    do
        local pendingShares, shareN = {}, 0

        function P.Add(spec)
            if #db.triggers >= MAX_TRIGGERS then
                FF.print(("Aura Tracking holds at most %d triggers"):format(MAX_TRIGGERS))
                return
            end
            local t = P.Clean(spec)
            if not t then
                return
            end
            t.source = "You"
            db.triggers[#db.triggers + 1] = t
            P.Apply()
            FF.RebuildSettings("Auras")
            return t
        end

        -- "/ff aura add 12345" or "/ff aura add Shadow Vulnerability"
        function P.QuickAdd(arg)
            arg = trim(arg or "")
            if arg == "" then
                FF.print("Usage: /ff aura add <spell ID or name>")
                return
            end
            local id = tonumber(arg)
            local spec = { kind = "debuff", unit = "raid", warn = true, list = true, text = "%spell on %who" }
            if id and P.ValidId(id) then
                local name = P.SpellName(id)
                spec.name, spec.spells = name or ("Spell " .. id), { id }
                if not name then
                    FF.print(("No spell %d in this client - added anyway"):format(id))
                end
            else
                spec.name, spec.names = arg:sub(1, 40), { arg }
                -- the ID as well where the client knows the spell (needed in combat)
                local ok, info = pcall(C_Spell.GetSpellInfo, arg)
                local sid = ok and type(info) == "table" and val(info.spellID)
                if sid and P.ValidId(sid) then
                    spec.spells = { sid }
                end
            end
            local t = P.Add(spec)
            if t then
                FF.print(("Tracking %s (debuff on anyone in the group). /ff aura to change it."):format(t.name))
            end
            return t
        end

        function P.Delete(id)
            for i, t in ipairs(db.triggers) do
                if t.id == id then
                    P.lastRev = P.lastRev or {}
                    P.lastRev[id] = t.rev or 0
                    table.remove(db.triggers, i)
                    st[id], fake[id] = nil, nil
                    P.Apply()
                    FF.RebuildSettings("Auras")
                    return
                end
            end
        end

        StaticPopupDialogs.FF_AURA_DELETE = {
            text = "Delete the aura trigger \"%s\"?",
            button1 = YES, button2 = NO,
            OnAccept = function(_, id)
                P.Delete(id)
            end,
            timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
        }

        function P.ExportString(list)
            return FF.Encode("AURA", 1, P.Pack(list))
        end

        function P.ShowExport(list, title)
            if #list == 0 then
                FF.print("No aura triggers to export")
                return
            end
            FF.ShowText(title, P.ExportString(list))
        end

        function P.ShowImport()
            FF.ShowText("Import aura triggers", "", function(text)
                local list, err = P.Unpack(text)
                if not list then
                    return err
                end
                local added, updated = P.Merge(list, "Imported")
                FF.print(("Aura Tracking: %d trigger(s) added, %d updated"):format(added, updated))
            end, "Import")
        end

        function P.Share(list)
            if #list == 0 then
                FF.print("No aura triggers to share")
                return
            end
            if not FF.GroupChannel() then
                FF.print("Join a group to share aura triggers")
                return
            end
            FF.Send("A", "S" .. P.ExportString(list), "GROUP")
            if P.InEncounter() then
                FF.print("Boss fight in progress: the triggers go out when it ends")
            else
                FF.print(("Shared %d aura trigger(s) with the group"):format(#list))
            end
        end

        function P.Accept(n)
            n = tonumber(n) or shareN
            local s = pendingShares[n]
            if not s then
                FF.print("No shared aura triggers waiting")
                return
            end
            pendingShares[n] = nil
            local added, updated = P.Merge(s.list, "Shared by " .. s.from)
            FF.print(("Aura triggers from %s: %d added, %d updated"):format(s.from, added, updated))
        end

        FF.OnComm("A", function(payload, _, display, key)
            if FF.SameChar(key, FF.UnitKey("player")) or payload:sub(1, 1) ~= "S" then
                return -- our own share echoes back
            end
            local list = P.Unpack(payload:sub(2))
            if not list then
                return
            end
            local from = P.CleanText(display or "?", 40)
            if db.acceptLead and FF.IsGroupLead(key) then
                local added, updated = P.Merge(list, "Shared by " .. from)
                FF.print(("Aura triggers from %s: %d added, %d updated"):format(from, added, updated))
                return
            end
            shareN = shareN + 1
            pendingShares[shareN] = { from = from, list = list }
            pendingShares[shareN - 5] = nil -- keep the last few only
            FF.print(("%s shared %d aura trigger(s): %s|Haddon:FreshFixesAura:%d|h[Accept]|h|r (or /ff aura accept %d)")
                :format(from, #list, FF.Hex(C.accent), shareN, shareN))
        end)

        -- [Accept] links in chat
        EventRegistry:RegisterCallback("SetItemRef", function(_, link)
            local n = type(link) == "string" and link:match("^addon:FreshFixesAura:(%d+)")
            if n then
                P.Accept(n)
            end
        end, M)
    end

    ---------------------------------------------------------------------------
    -- Seen debuffs: what landed on the group recently (readable data only)
    ---------------------------------------------------------------------------
    do
        local win

        function P.DrawSeen()
            local list, now = {}, GetTime()
            for _, e in pairs(P.seen) do
                list[#list + 1] = e
            end
            table.sort(list, function(a, b)
                if a.boss ~= b.boss then
                    return a.boss and true or false
                end
                return a.last > b.last
            end)
            local out = {}
            for _, e in ipairs(list) do
                local n = 0
                for _ in pairs(e.units) do
                    n = n + 1
                end
                local id = e.id
                out[#out + 1] = {
                    icon = e.icon or QUESTION,
                    text = e.name .. FF.Hex(C.muted) .. " " .. id .. "|r" .. (e.boss and (FF.Hex(C.warn) .. " boss|r") or ""),
                    right = FF.Clock(now - e.last),
                    tooltip = ("On %d player(s). Click to track it on the group."):format(n),
                    onClick = function()
                        P.QuickAdd(tostring(id))
                    end,
                }
            end
            if #out == 0 then
                out[1] = { text = "Nothing yet - debuffs show up here as they land" }
            end
            win:SetRows(out)
        end

        function P.ShowSeen()
            if not win then
                win = FF.ListWindow("AuraSeen", "Seen debuffs - click one to track it", 320, 25)
                win.rightWidth = 40
                local acc = 0
                win:HookScript("OnUpdate", function(_, dt)
                    acc = acc + dt
                    if acc > 1 then
                        acc = 0
                        P.DrawSeen()
                    end
                end)
            end
            if win:IsShown() then
                win:Hide()
                return
            end
            P.DrawSeen()
            win:Show()
        end
    end

    ---------------------------------------------------------------------------
    -- Test (one trigger) and Preview (all enabled triggers), sample data
    ---------------------------------------------------------------------------
    do
        local previewTimer
        local testTimers = {}
        local CLASSES = { "WARRIOR", "PRIEST", "MAGE", "ROGUE", "DRUID" }
        local NAMES = { "Aldren", "Brisa", "Corvel", "Dunmar", "Elsie" }

        local function sample(t, seconds)
            local n = (t.unit == "raid" or t.unit == "boss") and 3 or 1
            local now, out = GetTime(), {}
            for i = 1, n do
                local name = t.unit == "me" and (UnitName("player") or "You") or NAMES[i]
                out["sample" .. i] = {
                    spell = P.TriggerSpell(t), icon = P.TriggerIcon(t), stacks = math.max(t.stacks, i == 1 and 3 or 0),
                    expires = now + seconds - (i - 1) * 4, duration = seconds,
                    who = t.unit == "me" and "YOU" or name, name = name, class = CLASSES[i],
                }
            end
            return out
        end

        function P.Test(t)
            fake[t.id] = sample(t, 8)
            if testTimers[t.id] then
                testTimers[t.id]:Cancel()
            end
            testTimers[t.id] = C_Timer.NewTimer(8, function()
                testTimers[t.id] = nil
                if not previewTimer then
                    fake[t.id] = nil
                end
                P.DrawAll()
            end)
            P.DrawAll()
            FF.PlaySound(t.sound)
            if t.rw or t.say or t.yell then
                local first = fake[t.id].sample1
                local msg = P.ChatMessage(t, first, first.name)
                FF.print(("Test - would send%s%s%s: %s"):format(t.rw and " raid warning" or "", t.say and " say" or "",
                    t.yell and " yell" or "", msg))
            end
        end

        local function stop()
            if previewTimer then
                previewTimer:Cancel()
                previewTimer = nil
            end
            wipe(fake)
            P.DrawAll()
            FF.print("Aura Tracking preview cleared")
        end

        function M.Preview()
            if previewTimer then
                stop()
                return
            end
            local any
            for _, t in ipairs(db.triggers) do
                if t.on then
                    fake[t.id] = sample(t, 30)
                    any = true
                end
            end
            if not any then
                FF.print("Aura Tracking: nothing to preview - add a trigger first")
                return
            end
            previewTimer = C_Timer.NewTimer(30, stop)
            P.DrawAll()
            FF.print("Aura Tracking preview for 30s, press Preview again to hide")
        end
    end

    function M.ToggleLock()
        db.locked = not db.locked
        P.ApplyLock()
        FF.print(db.locked and "Aura alerts locked"
            or "Aura alerts unlocked - drag the alert box and the list, then press the button again to lock")
    end

    ---------------------------------------------------------------------------
    -- Slash command
    ---------------------------------------------------------------------------
    FF.Command("aura", function(arg)
        local cmd, rest = (arg or ""):match("^(%S*)%s*(.-)$")
        cmd = (cmd or ""):lower()
        if cmd == "add" then
            P.QuickAdd(rest)
        elseif cmd == "seen" then
            P.ShowSeen()
        elseif cmd == "import" then
            P.ShowImport()
        elseif cmd == "export" then
            P.ShowExport(db.triggers, "Aura triggers")
        elseif cmd == "share" then
            P.Share(db.triggers)
        elseif cmd == "accept" then
            P.Accept(rest)
        elseif cmd == "lock" or cmd == "unlock" then
            if db.locked ~= (cmd == "lock") then
                M.ToggleLock()
            end
        elseif cmd == "test" then
            local t = db.triggers[tonumber(rest) or 0]
            if t then
                P.Test(t)
            else
                FF.print("Usage: /ff aura test <number from the list>")
            end
        elseif cmd == "list" then
            for i, t in ipairs(db.triggers) do
                FF.print(("%d. %s%s"):format(i, t.name, t.on and "" or " (off)"))
            end
        elseif cmd == "" then
            FF.ShowOptions("Auras")
        else
            FF.print("aura add <spell ID or name> | seen | list | test <n> | import | export | share | accept | lock | unlock")
        end
    end, "aura tracking: add <spell ID or name>, seen, import, export, share")

    ---------------------------------------------------------------------------
    -- Settings
    ---------------------------------------------------------------------------
    do
        local quick = { v = "" }
        -- trigger-name filter for the list (not saved); refocus after a rebuild
        local search = { v = "", focus = false, timer = nil }

        local function searchBox(L)
            local top = L.y - FF.UI.HEADER_H -- the header row just taken
            local box = FF.UI.Input(L.parent, 180, 20, function() return search.v end, nil)
            -- right end of the header row, inside the card (which spans 6 .. width - 6)
            box:SetPoint("TOPLEFT", L.parent, "TOPLEFT", L.width - 14 - box:GetWidth(), -top - 8)
            local e = box.edit
            local hint = FF.Text(box, "small")
            hint:SetPoint("LEFT", 6, 0)
            hint:SetText("Search triggers")
            hint:SetTextColor(FF.C.muted[1], FF.C.muted[2], FF.C.muted[3])
            hint:SetShown(search.v == "")
            e:SetScript("OnTextChanged", function(self, user)
                hint:SetShown(self:GetText() == "")
                if not user then return end
                search.v = self:GetText()
                search.focus = true
                if search.timer then search.timer:Cancel() end
                search.timer = C_Timer.NewTimer(0.3, function()
                    search.timer = nil
                    FF.RebuildSettings("Auras")
                end)
            end)
            e:HookScript("OnEditFocusLost", function()
                if not search.timer then search.focus = false end
            end)
            e:SetScript("OnEscapePressed", function(self)
                self:SetText("")
                search.v = ""
                search.focus = false
                self:ClearFocus()
                FF.RebuildSettings("Auras")
            end)
            if search.focus then
                C_Timer.After(0, function()
                    e:SetFocus()
                    e:SetCursorPosition(#search.v)
                end)
            end
        end

        local function matches(t)
            local q = search.v:lower():match("^%s*(.-)%s*$")
            return q == "" or (t.name or ""):lower():find(q, 1, true) ~= nil
        end
        local open -- id of the trigger being edited

        -- What this trigger can do in combat, in plain words
        local function editor(L, t)
            local function changed()
                P.Changed(t)
            end
            local function changedPage()
                P.Changed(t, true)
            end
            L:Input("Name", t, "name", { set = function(v)
                local c = P.CleanText(v, 40)
                if c and c ~= "" then
                    t.name = c
                end
                changedPage()
            end })
            L:Select("Match", t, "match", MATCH, { onChange = changedPage })
            local isSpell = function()
                return t.match == "spell"
            end
            L:Input("Spell IDs (comma separated)", t, "spells", {
                get = function() return table.concat(t.spells, ", ") end,
                set = function(v)
                    t.spells = P.ParseIds(v)
                    changedPage()
                end,
                dep = isSpell,
                tip = "Every rank you want matched needs its own ID. IDs are what work in combat.",
            })
            L:Input("Spell names (comma separated)", t, "names", {
                get = function() return table.concat(t.names, ", ") end,
                set = function(v)
                    t.names = P.ParseNames(v)
                    changedPage()
                end,
                dep = isSpell,
                tip = "Exact aura names, any rank. Names only match out of combat.",
            })
            L:Select("Type", t, "kind", KINDS, { onChange = changedPage })
            L:Select("On", t, "unit", UNIT_TYPES, { onChange = changedPage })
            L:Slider("Minimum stacks", t, "stacks", 0, 20, 1, { onChange = changed })
            L:Toggle("Only during boss fights", t, "enc", { onChange = changed,
                tip = "In combat the game-drawn display can't tell bosses from trash: it is on inside raid instances." })
            L:Toggle("Centre-screen text", t, "warn", { onChange = changedPage })
            L:Input("Text", t, "text", {
                set = function(v)
                    t.text = P.CleanText(v, 80) or t.text
                    changed()
                end,
                dep = function() return t.warn end,
                tip = "%spell = aura, %who = player (YOU for you), %stacks, %count = players affected, %name = trigger",
            })
            L:Select("Countdown", t, "count", COUNT, { onChange = changed })
            L:Select("Sound", t, "sound", FF.SoundChoices, { onChange = changed,
                tip = "With spell IDs the game plays it itself, in combat too" })
            L:Toggle("Icon with glow", t, "icon", { onChange = changed })
            L:Toggle("Who-has-it list", t, "list", { onChange = changed })
            L:Toggle("Icon on raid frames", t, "frame", { onChange = changed,
                tip = "The aura's icon on the raid frame of whoever has it (Blizzard, EllesmereUI, ElvUI, Grid2)."
                    .. " Only while the game shows the aura's data." })
            L:Toggle("Raid warning (lead / assist; not during boss fights)", t, "rw", { onChange = changedPage })
            L:Toggle("Say (in instances; not during boss fights)", t, "say", { onChange = changedPage })
            L:Toggle("Yell (in instances; not during boss fights)", t, "yell", { onChange = changedPage })
            L:Input("Chat text", t, "chat", {
                get = function() return t.chat or "" end,
                set = function(v)
                    local c = P.CleanText(v, 80)
                    t.chat = c ~= "" and c or nil
                    changed()
                end,
                dep = function() return t.rw or t.say or t.yell end,
                tip = "Empty: the same as the centre text. %who lists everyone hit at once.",
            })
        end

        -- Ready-made alerts for the Forever raids, from the client's spell data.
        -- "you": on you, with centre text, countdown and a sound the game plays
        -- itself (so in combat too). "raid": on anyone, with the who-has-it
        -- list, raid-frame icons and a raid warning. Same ids each time, so
        -- adding a pack again updates it in place.
        local PRESET_SOURCE = "Fresh Fixes raid pack"
        local function you(id, name, spells, text, more)
            local t = { id = id, name = name, spells = spells, match = "spell", kind = "debuff", unit = "me",
                enc = true, warn = true, text = text, count = "bar", sound = "RAID_WARNING", icon = true,
                list = false, rw = false, frame = false }
            for k, v in pairs(more or {}) do t[k] = v end
            return t
        end
        local function anyone(id, name, spells, text, more)
            local t = { id = id, name = name, spells = spells, match = "spell", kind = "debuff", unit = "raid",
                enc = true, warn = true, text = text, count = "bar", sound = "none", icon = false,
                list = true, rw = true, frame = true }
            for k, v in pairs(more or {}) do t[k] = v end
            return t
        end
        local quiet = { warn = false, count = "off" } -- the "you" alert already covers your own screen
        local function tank(id, name, spells, stacks)
            return you(id, name, spells, "SWAP",
                { stacks = stacks, sound = "ALARM_CLOCK_WARNING_3" })
        end
        local PACKS = {
            {
                title = "Hyjal Summit", tip = "Every boss: marks to walk out, bad ground, cleanses, heals and tank swaps",
                list = {
                    -- Kathris the Haunted
                    you("hsSoulRipMe", "Soul Rip (you)", { 1269555 }, "SPREAD 5"),
                    anyone("hsSoulRip", "Soul Rip", { 1269555 }, "%spell on %who", quiet),
                    -- Anara Chillwind
                    you("hsLunarMe", "Lunar Mark (you)", { 1271351 }, "GO STAR SIDE"),
                    anyone("hsLunar", "Lunar Mark", { 1271351 }, "%spell on %who", quiet),
                    you("hsUmbralMe", "Umbral Mark (you)", { 1271352 }, "GO TO EDGE"),
                    anyone("hsUmbral", "Umbral Mark", { 1271352 }, "%spell on %who", quiet),
                    -- Nythus the Dreambound
                    you("hsFireMe", "Lunar / Umbral Fire (you)", { 1270650, 1270651 }, "MOVE AWAY 20"),
                    anyone("hsFire", "Lunar / Umbral Fire", { 1270650, 1270651 }, "%spell on %who", quiet),
                    tank("hsBreach", "Furious Breach (tank)", { 1270825 }, 1),
                    -- Tracker Stillwind
                    you("hsArrowMe", "Freezing Arrow (you)", { 1288850 }, "MOVE"),
                    anyone("hsArrow", "Freezing Arrow", { 1288850 }, "%spell on %who", quiet),
                    -- Standing in it: stars, voids, ice, arrows, spores, pools, Hurricane, water
                    you("hsGround", "Bad ground (you)", { 1271414, 1294914, 1294444, 1272606, 1290054, 1269532,
                        1289130, 1328846 }, "MOVE OUT"),
                    -- Council of Thorns
                    anyone("hsEnfeeble", "Enfeeble", { 1288558, 1290040 }, "DECURSE %who"),
                    anyone("hsRuination", "Ruination", { 1272973 }, "DECURSE %who"),
                    anyone("hsBloom", "Bloom", { 1288559 }, "CURE %who"),
                    anyone("hsBrambles", "Crushing Brambles", { 1271000, 1270998 }, "FREE %who"),
                    -- Sylvestris Dusksong & Stormwraith
                    anyone("hsSting", "Serpent Sting", { 1287976 }, "HEAL %who", { rw = false }),
                    -- Old Gloomlurker
                    anyone("hsCyclone", "Cyclonic Winds", { 1289941 }, "HEAL %who", { rw = false }),
                    tank("hsRevolt", "Revolting Strike (tank)", { 1271844 }, 4),
                    -- Elder Minderel
                    anyone("hsMistrot", "Mistrot", { 1293928 }, "DISPEL %who"),
                    -- Ancient of Decay
                    anyone("hsRot", "Blooming Rot", { 1289531 }, "CURE %who", { rw = false }),
                    tank("hsDecay", "Breath of Decay (tank)", { 1315237 }, 3),
                    -- Time-Lost Battalion
                    tank("hsPierce", "Pierce Armor (tank)", { 1288908 }, 3),
                    -- The Wild King
                    tank("hsLacer", "Dire Laceration (tank)", { 1269603 }, 2),
                    you("hsShroudMe", "Shrouding Bolt (you)", { 1269404 }, "ROTATE", { stacks = 2 }),
                    anyone("hsWeb", "Silken Tomb", { 1269632 }, "FREE %who"),
                    anyone("hsMalign", "Malignancy", { 1269624 }, "CURE %who", { rw = false }),
                    anyone("hsScreech", "Dreadful Screech", { 1269585 }, "DISPEL %who", { rw = false }),
                },
            },
            {
                title = "Barrow Deeps", tip = "Khalith's Fixate, plus any boss debuff on you and any dispellable debuff"
                    .. " in the group (no other Barrow Deeps spell IDs are known yet; these two show in every raid)",
                list = {
                    you("bdFixateMe", "Fixate (you)", { 1330970 }, "KITE"),
                    anyone("bdFixate", "Fixate", { 1330970 }, "%spell on %who", quiet),
                    -- No spell IDs needed: whatever the boss puts on you, and what can be cleansed
                    you("bdBossMe", "Boss debuff (you)", {}, "%spell", { match = "boss", sound = "none" }),
                    anyone("bdDispel", "Dispellable debuff", {}, "%spell on %who", { match = "dispel", warn = false,
                        count = "off", rw = false }),
                },
            },
        }
        local function addPack(pack)
            local list = {}
            for _, s in ipairs(pack.list) do
                local t, err = P.Clean(s)
                if not t then
                    FF.print("Aura pack: " .. tostring(err))
                    return
                end
                list[#list + 1] = t
            end
            local added, updated = P.Merge(list, PRESET_SOURCE)
            local missed = #list - added - updated
            FF.print(("%s alerts: %d added, %d updated%s"):format(pack.title, added, updated,
                missed > 0 and (", " .. missed .. " skipped (50 triggers max)") or ""))
        end
        local function removePacks()
            local keep, n = {}, 0
            for _, t in ipairs(db.triggers) do
                if t.source == PRESET_SOURCE then
                    n = n + 1
                    st[t.id], fake[t.id] = nil, nil
                else
                    keep[#keep + 1] = t
                end
            end
            db.triggers = keep
            P.Apply()
            FF.RebuildSettings("Auras")
            FF.print(("Removed %d raid pack alert(s)"):format(n))
        end

        local function triggerBlock(L, i, t)
            local head = L:Header(("%d. %s%s"):format(i, t.name, t.on and "" or "  (off)"))
            -- Hover the title: the tracked spell's own tooltip and the alert
            local hit = CreateFrame("Frame", nil, L.parent)
            hit:SetPoint("TOPLEFT", head, "TOPLEFT", -4, 6)
            hit:SetPoint("RIGHT", L.parent, "RIGHT", -12, 0)
            hit:SetHeight(head:GetStringHeight() + 12)
            hit:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
                local first = t.spells and t.spells[1]
                if first and pcall(GameTooltip.SetSpellByID, GameTooltip, first) then
                    GameTooltip:AddLine(" ")
                else
                    GameTooltip:SetText(t.name, 1, 1, 1)
                end
                if t.spells and #t.spells > 0 then
                    GameTooltip:AddLine("Spell IDs: " .. table.concat(t.spells, ", "), 0.7, 0.7, 0.7, true)
                end
                if t.names and #t.names > 0 then
                    GameTooltip:AddLine("Names: " .. table.concat(t.names, ", "), 0.7, 0.7, 0.7, true)
                end
                if t.text and t.text ~= "" then
                    GameTooltip:AddLine("Alert: " .. t.text, 1, 0.82, 0)
                end
                GameTooltip:AddLine(t.on and "On" or "Off", t.on and 0.3 or 1, t.on and 1 or 0.3, 0.3)
                GameTooltip:Show()
            end)
            hit:SetScript("OnLeave", GameTooltip_Hide)
            local id = t.id
            L:Buttons({
                { t.on and "On" or "Off", function()
                    t.on = not t.on
                    P.Changed(t, true)
                    FF.RebuildSettings("Auras")
                end, "Turn this trigger on or off" },
                { open == id and "Close" or "Edit", function()
                    open = open ~= id and id or nil
                    FF.RebuildSettings("Auras")
                end },
                { "Test", function() P.Test(t) end, "Shows this trigger's alerts with sample data for 8 seconds" },
                { "Share", function() P.Share({ t }) end, "Sends this trigger to group members running Fresh Fixes" },
                { "Export", function() P.ShowExport({ t }, "Aura trigger: " .. t.name) end },
                { "Up", function()
                    if i > 1 then
                        db.triggers[i], db.triggers[i - 1] = db.triggers[i - 1], db.triggers[i]
                        P.Apply()
                        FF.RebuildSettings("Auras")
                    end
                end, "Move up (alerts are stacked in this order)" },
                { "Delete", function()
                    StaticPopup_Show("FF_AURA_DELETE", t.name, nil, id)
                end },
            })
            if open == id then
                editor(L, t)
            end
        end

        FF.Settings("Auras", function(L)
            L:Header("Aura Tracking")
            L:Buttons({
                { "New trigger", function()
                    local t = P.Add({ name = "New trigger", match = "boss", kind = "debuff", unit = "me",
                        text = "%spell on %who", icon = true, count = "text" })
                    if t then
                        open = t.id
                        FF.RebuildSettings("Auras")
                    end
                end, "Starts as: any boss debuff on you, with icon, text and countdown" },
                { "Seen debuffs", P.ShowSeen, "Debuffs that landed on the group lately - click one to track it" },
                { "Unlock / lock", M.ToggleLock },
            })
            L:Buttons({
                { "Import", P.ShowImport },
                { "Export all", function() P.ShowExport(db.triggers, "Aura triggers") end },
                { "Share all with group", function() P.Share(db.triggers) end,
                    "Sends every trigger to group members running Fresh Fixes (not during boss fights)" },
            })
            L:Toggle("Accept shared triggers from lead / assist", db, "acceptLead",
                { tip = "Off: every share asks first (a chat link)" })
            L:Toggle("Show the who-has-it list", db, "showList", { onChange = P.DrawList })
            L:Slider("Alert size", db, "size", 16, 64, 1, { onChange = P.ApplySoon })
            L:Slider("Alert width", db, "width", 160, 600, 10, { onChange = P.ApplySoon })

            L:Header("Raid boss alerts")
            L:Desc("Ready-made alerts for the debuffs you have to act on: walk out, get cleansed, swap tanks. Your own"
                .. " gets centre text and a sound; everyone's shows in the who-has-it list, on raid frames and as a raid"
                .. " warning. During boss fights the game hides most debuffs and blocks raid warnings, so there the"
                .. " sound is what still fires.")
            local packButtons = {}
            for _, pack in ipairs(PACKS) do
                packButtons[#packButtons + 1] = { "Add " .. pack.title, function() addPack(pack) end, pack.tip }
            end
            packButtons[#packButtons + 1] = { "Remove raid packs", removePacks, "Deletes every alert the packs added" }
            L:Buttons(packButtons)

            L:Header("Quick add")
            L:Desc("A spell ID or exact name: tracks it as a debuff on anyone in the group, with centre text and the"
                .. " who-has-it list. Same as /ff aura add <ID or name>.")
            L:Input("Spell ID or name", quick, "v")
            L:Buttons({ { "Add trigger", function()
                if P.QuickAdd(quick.v) then
                    quick.v = ""
                end
            end } })

            -- the list starts here, with its search box on the header row
            L:Header(("Triggers (%d)"):format(#db.triggers))
            searchBox(L)
            local shown = 0
            for i, t in ipairs(db.triggers) do
                if matches(t) then
                    triggerBlock(L, i, t)
                    shown = shown + 1
                end
            end
            if shown == 0 and #db.triggers > 0 then
                L:Desc(('No trigger name contains "%s".'):format(search.v))
            end
        end)
    end
end)
