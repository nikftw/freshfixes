local _, FF = ...
local M = FF.Module("Totems")

-- Totems: which totems every shaman in the group has down, so two of them
-- don't drop the same one.
--
-- Sources:
--  1. My own: GetTotemInfo, and my casts while the game hides the totem slots.
--  2. Other shamans with this module: comm tag "O",
--     "<element>:<spellID>:<seconds left>;..." (0 = gone, was the last one used);
--     "?" asks everyone to send theirs.
--  3. Shamans without it: casts seen. Out of combat only: in combat Forever
--     hides other players' spell IDs, and in boss fights it refuses add-on
--     messages too (the latest state is then sent right after).
-- Spell IDs, durations and who a totem reaches: wowhead.com/forever (Dec 2026).
FF.Init("Totems", function()
    local readable = FF.readable
    local db = FF.DB("totems", {
        locked = true, width = 220, rowH = 22, showTitle = false,
        showMe = true, doubles = true, seconds = 30,
    })
    db.where = db.where or { solo = true, pvp = true }

    -- Elements are the game's totem slots: 1 fire, 2 earth, 3 water, 4 air
    local ORDER = { 2, 1, 3, 4 }
    local ELEMENT = { "Fire", "Earth", "Water", "Air" }
    local RECALL = 36936 -- Totemic Recall
    -- { first rank, element, seconds, reach } - reach: a second one is wasted
    -- on the whole "raid" or on the same "party"; nil = doubles are fine
    local TOTEMS = {
        { 8075, 2, 300, "raid" }, -- Strength of Earth
        { 8071, 2, 300, "party" }, -- Stoneskin
        { 2484, 2, 45 }, -- Earthbind
        { 5730, 2, 15 }, -- Stoneclaw
        { 8143, 2, 300 }, -- Tremor
        { 3599, 1, 55 }, -- Searing (30 to 55 by rank)
        { 8190, 1, 20 }, -- Magma
        { 8181, 1, 300, "raid" }, -- Frost Resistance
        { 8227, 1, 300, "raid" }, -- Flametongue
        { 5394, 3, 300, "party" }, -- Healing Stream
        { 5675, 3, 300, "party" }, -- Mana Spring
        { 8166, 3, 300 }, -- Poison Cleansing
        { 8170, 3, 300 }, -- Disease Cleansing
        { 8184, 3, 300, "raid" }, -- Fire Resistance
        { 16190, 3, 12 }, -- Mana Tide
        { 8177, 4, 45 }, -- Grounding
        { 8512, 4, 300, "raid" }, -- Windfury
        { 8835, 4, 300, "raid" }, -- Grace of Air
        { 10595, 4, 300, "raid" }, -- Nature Resistance
        { 15107, 4, 300, "party" }, -- Windwall
        { 6495, 4, 300 }, -- Sentry
    }

    -- Every rank has the same name, so totems are looked up by name, in the
    -- client's own language
    local byName, named = {}, 0
    local function spellName(id)
        local n = C_Spell.GetSpellName(id)
        return readable(n) and n or nil
    end
    local function known(name)
        if named < #TOTEMS then -- (a name can still be loading at login)
            named = 0
            for _, t in ipairs(TOTEMS) do
                local n = spellName(t[1])
                if n then
                    byName[n] = t
                    named = named + 1
                end
            end
        end
        return name and byName[name]
    end

    -- [bare key] = { [element] = { spell ID, when it's gone } }
    local shamans = {}
    local function slots(key)
        shamans[key] = shamans[key] or {}
        return shamans[key]
    end
    local function myKey()
        return FF.BareKey(FF.UnitKey("player"))
    end
    local function isShaman(u)
        local _, class = UnitClass(u)
        return readable(class) and class == "SHAMAN"
    end
    local amShaman = isShaman("player")

    local function recall(s)
        for _, t in pairs(s) do
            t[2] = 0
        end
    end
    -- A cast: true when it changed what this shaman has down
    local function sawCast(key, id)
        if id == RECALL then
            recall(slots(key))
            return true
        end
        local t = known(spellName(id))
        if t then
            slots(key)[t[2]] = { id, GetTime() + t[3] }
            return true
        end
    end

    -- My totem slots; nothing changes while the game hides them
    local function readMine()
        local key = myKey()
        if not key then
            return
        end
        local s, now = slots(key), GetTime()
        for el = 1, 4 do
            local have, name, start, dur, _, _, id = GetTotemInfo(el)
            if readable(have) and readable(name) and readable(start) and readable(dur) and readable(id) then
                if have and start and dur and dur > 0 then
                    if not (id and id > 0) then
                        local t = known(type(name) == "string" and name:gsub(" [IVX]+$", "") or nil)
                        id = t and t[1]
                    end
                    if id then
                        s[el] = { id, start + dur }
                    end
                elseif s[el] and s[el][2] > now then
                    s[el][2] = 0
                end
            end
        end
    end

    -- Sharing ----------------------------------------------------------------
    local function sharing()
        local _, kind = IsInInstance()
        return amShaman and IsInGroup() and kind ~= "pvp" and kind ~= "arena" -- no strangers
    end
    local queued, sent
    local function signature()
        local parts, s = {}, shamans[myKey() or ""] or {}
        for el = 1, 4 do
            parts[el] = s[el] and s[el][1] .. ":" .. s[el][2] or ""
        end
        return table.concat(parts, ";")
    end
    -- Written when it leaves the queue, so it's current even after a boss fight
    local function build()
        if not sharing() then
            return
        end
        local parts, s, now = {}, shamans[myKey() or ""] or {}, GetTime()
        for el = 1, 4 do
            if s[el] then
                parts[#parts + 1] = ("%d:%d:%d"):format(el, s[el][1], math.max(0, math.ceil(s[el][2] - now)))
            end
        end
        sent = signature()
        return #parts > 0 and table.concat(parts, ";") or nil
    end
    -- One message for a whole set of totems
    local function share(delay)
        if queued or not sharing() then
            return
        end
        queued = true
        C_Timer.After(delay, function()
            FF.SendBuilt("O", build, function()
                queued = nil
                if signature() ~= sent and sharing() then
                    share(1.5) -- changed since
                end
            end)
        end)
    end

    -- Window -----------------------------------------------------------------
    local win, sample

    -- Every shaman in the group: { key, name, group, slots }
    local function list()
        local out, me = {}, myKey()
        for _, u in ipairs(FF.GroupUnits()) do
            if isShaman(u) then
                local display, full = FF.UnitIdentity(u)
                local key = FF.BareKey(full)
                if key and (db.showMe or key ~= me) then
                    local group = 1
                    if IsInRaid() then
                        local _, _, g = GetRaidRosterInfo(tonumber(u:match("%d+")))
                        group = readable(g) and g or 0
                    end
                    -- totems go with their shaman
                    local dead, on = UnitIsDeadOrGhost(u), UnitIsConnected(u)
                    if key ~= me and shamans[key] and (readable(dead) and dead or readable(on) and on == false) then
                        recall(shamans[key])
                    end
                    out[#out + 1] = { key = key, name = FF.NickOr(full, display:match("^[^%-]+")), group = group,
                        slots = shamans[key] or {} }
                end
            end
        end
        table.sort(out, function(a, b)
            if a.group ~= b.group then
                return a.group < b.group
            end
            return a.name < b.name
        end)
        return out
    end

    -- Someone else with the same totem down, where a second one does nothing
    local function double(all, who, el, now)
        local mine = who.slots[el]
        local name = spellName(mine[1])
        local t = known(name)
        if not (t and t[4]) then
            return
        end
        for _, o in ipairs(all) do
            local s = o ~= who and (t[4] == "raid" or o.group == who.group) and o.slots[el]
            if s and s[2] > now and spellName(s[1]) == name then
                return o.name
            end
        end
    end

    local function refresh()
        local all = sample or (IsInGroup() or not db.where.solo) and FF.ShowsHere(db.where) and list() or {}
        if #all == 0 and db.locked then
            if win then
                win:Hide()
            end
            return
        end
        if not win then
            win = FF.ListWindow("Totems", "Totems", db.width, 20, true)
            FF.RestorePosition(win, "Totems", "LEFT", UIParent, "LEFT", 20, 120)
            win.close:Hide()
            win.dragRows = true
            local acc = 0
            win:SetScript("OnUpdate", function(_, dt)
                acc = acc + dt
                if acc > 0.5 then
                    acc = 0
                    refresh()
                end
            end)
        end
        win.locked = db.locked
        win.rowH = db.rowH
        win:SetWidth(db.width)
        local titled = db.showTitle or not db.locked
        if win.titleBar:IsShown() ~= titled then
            win:SetTitleShown(titled)
        end
        win.title:SetText(db.locked and "Totems" or "Totems - drag me")
        local rows, now = {}, GetTime()
        for _, who in ipairs(all) do
            local badges, tip = {}, { who.name }
            for i, el in ipairs(ORDER) do
                local s = who.slots[el]
                if s then
                    local left = s[2] - now
                    local up = left > 0
                    local other = up and db.doubles and double(all, who, el, now)
                    local name = spellName(s[1]) or ELEMENT[el]
                    badges[i] = {
                        icon = C_Spell.GetSpellTexture(s[1]) or 134400,
                        dim = not up,
                        text = other and "|cffff4040x2|r" or up and left <= db.seconds and tostring(math.ceil(left)) or "",
                    }
                    tip[#tip + 1] = ("%s: %s"):format(name, up and FF.Clock(left) or "not down now")
                        .. (other and " |cffff4040(" .. other .. " has it down too)|r" or "")
                else
                    badges[i] = { icon = "Interface\\PaperDoll\\UI-Backpack-EmptySlot", dim = true }
                    tip[#tip + 1] = ELEMENT[el] .. ": nothing seen"
                end
            end
            rows[#rows + 1] = {
                text = FF.ClassColor("SHAMAN", who.name),
                right = (sample or IsInRaid()) and "G" .. who.group or "",
                badges = badges,
                tooltip = table.concat(tip, "\n"),
            }
        end
        win:SetRows(rows)
        win:Show()
    end
    M.Refresh = refresh

    -- Events -----------------------------------------------------------------
    local function changed()
        share(1.5) -- a set of four goes down over a few seconds
        refresh()
    end
    if amShaman then
        local own = CreateFrame("Frame")
        own:RegisterEvent("PLAYER_TOTEM_UPDATE")
        own:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
        own:SetScript("OnEvent", function(_, event, _, _, id)
            if event == "PLAYER_TOTEM_UPDATE" then
                readMine()
                changed()
            elseif readable(id) and id and myKey() and sawCast(myKey(), id) then
                changed()
            end
        end)
    end

    local others = CreateFrame("Frame")
    others:SetScript("OnEvent", function(_, _, unit, _, id)
        if not (readable(unit) and readable(id)) or type(unit) ~= "string" or not id
            or not (unit:find("^raid%d") or unit:find("^party%d")) or not isShaman(unit) then
            return
        end
        local key = FF.BareKey(FF.UnitKey(unit))
        if key and key ~= myKey() and sawCast(key, id) then
            refresh()
        end
    end)

    FF.OnComm("O", function(payload, channel, _, from)
        if channel == "GUILD" or channel == "WHISPER" or FF.SameChar(from, FF.UnitKey("player")) then
            return
        end
        if payload == "?" then
            share(1 + math.random() * 3) -- not all at once
            return
        end
        local u = FF.UnitByKey(from)
        local key = u and isShaman(u) and FF.BareKey(FF.UnitKey(u))
        if not key then
            return
        end
        local s, now = {}, GetTime()
        for el, id, left in payload:gmatch("([1-4]):(%d+):(%d+)") do
            id, left = tonumber(id), tonumber(left)
            if id < 2 ^ 31 and spellName(id) then
                s[tonumber(el)] = { id, left > 0 and now + math.min(left, 600) or 0 }
            end
        end
        shamans[key] = s
        refresh()
    end)

    local inGroup
    local function roster()
        local now = IsInGroup() and true or false
        if now and not inGroup then
            -- just joined (or logged in): get everyone's, tell them mine
            C_Timer.After(3, function()
                if IsInGroup() then
                    FF.Send("O", "?", "GROUP")
                    share(0)
                end
            end)
        elseif inGroup and not now then
            local key = myKey()
            shamans = { [key or ""] = key and shamans[key] }
        end
        inGroup = now
        if now and FF.ShowsHere(db.where) then
            others:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
        else
            others:UnregisterAllEvents()
        end
        refresh()
    end
    FF.On("GROUP_ROSTER_UPDATE", roster)
    FF.On("FF_ZONE", roster)
    FF.On("FF_READY", function()
        if amShaman then
            readMine()
        end
        roster()
    end)

    -- Settings ---------------------------------------------------------------
    do
        local timer
        local function stop()
            if timer then
                timer:Cancel()
            end
            timer, sample = nil, nil
            refresh()
        end
        function M.Preview()
            if sample then
                stop()
                return
            end
            local now = GetTime()
            local function set(earth, fire, water, air)
                return { [2] = earth, [1] = fire, [3] = water, [4] = air }
            end
            sample = {
                { key = "a", name = "Thrall", group = 1, slots = set({ 8075, now + 240 }, { 8227, now + 200 },
                    { 5675, now + 25 }, { 8512, now + 250 }) },
                { key = "b", name = "Rehgar", group = 2, slots = set({ 8143, now + 180 }, { 3599, 0 },
                    { 5394, now + 220 }, { 8512, now + 270 }) },
                { key = "c", name = "Nobundo", group = 3, slots = set({ 8071, now + 280 }, nil,
                    { 16190, now + 12 }, { 8835, now + 210 }) },
            }
            timer = C_Timer.NewTimer(30, stop)
            refresh()
            FF.print("Totems preview for 30s, press Preview again to hide.")
        end
    end

    local function toggleLock()
        db.locked = not db.locked
        refresh()
    end
    FF.Command("totems", toggleLock, "unlock / lock the Totems window")

    FF.Settings("Totems", function(L)
        L:Header("Totems")
        L:HeaderButton("Unlock / lock", toggleLock, "Unlock the window to drag it where you want it.")
        L:Desc("One row per shaman in your group, with their earth, fire, water and air totem. Greyed out: the last one they used, not down now. Shamans have to turn this module on to share theirs in combat; from everyone else only casts out of combat can be seen. Boss fights block sharing, so changes made there show up after the fight.")
        L:Where("Show the window", db.where, { onChange = roster })
        L:Toggle("Show my own totems too", db, "showMe", { onChange = refresh })
        L:Toggle("Mark doubles", db, "doubles", { onChange = refresh,
            tip = "A red x2 when another shaman has the same totem down and yours adds nothing. Strength of Earth, Windfury, Grace of Air, Flametongue and the resistance totems reach the whole raid; Stoneskin, Windwall, Mana Spring and Healing Stream only count within a party." })
        L:Slider("Show seconds for the last", db, "seconds", 0, 120, 5, { onChange = refresh, fmt = function(v)
            return v == 0 and "Off" or v .. "s"
        end })
        L:Slider("Row height", db, "rowH", 16, 40, 1, { onChange = refresh })
        L:Slider("Width", db, "width", 140, 400, 10, { onChange = refresh })
        L:Toggle("Show the title bar", db, "showTitle", { onChange = refresh })
    end)
end)
