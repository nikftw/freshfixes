local _, FF = ...
local readable = FF.readable

-- Shared group + guild roster helpers so modules don't each walk the roster.

function FF.GroupUnits()
    local t = {}
    if IsInRaid() then
        for i = 1, GetNumGroupMembers() do
            t[#t + 1] = "raid" .. i
        end
    else
        t[1] = "player"
        for i = 1, GetNumSubgroupMembers() do
            t[#t + 1] = "party" .. i
        end
    end
    return t
end

-- Exact key first, then the same name under another realm spelling
function FF.UnitByKey(key)
    local loose
    for _, u in ipairs(FF.GroupUnits()) do
        local k = FF.UnitKey(u)
        if k == key then
            return u
        elseif not loose and FF.SameChar(k, key) then
            loose = u
        end
    end
    return loose
end

-- The game may not let add-ons set raid markers: after the first refusal stop
-- trying, instead of a "blocked" message for every attempt.
local function markBlocked(_, addon, fn)
    if addon == "FreshFixes" and type(fn) == "string" and fn:find("SetRaidTarget", 1, true) and not FF.marksBlocked then
        FF.marksBlocked = true
        FF.print("The game doesn't let add-ons set raid markers, so automatic marking is off. Use Marker Wheels instead.")
    end
end
FF.On("ADDON_ACTION_FORBIDDEN", markBlocked)
FF.On("ADDON_ACTION_BLOCKED", markBlocked)

-- Leader or assistant. No key = the player.
function FF.IsGroupLead(key)
    local u = "player"
    if key then
        u = FF.UnitByKey(key) -- nil: not in the group
    end
    return u and (UnitIsGroupLeader(u) or UnitIsGroupAssistant(u)) or false
end

---------------------------------------------------------------------------
-- Guild roster cache: rebuilt lazily after GUILD_ROSTER_UPDATE.
-- [key] = { index, name, rank, rankIndex, level, zone, note, officerNote,
--           online, class, guid }
---------------------------------------------------------------------------
local roster, dirty, lastRequest = {}, true, -60
local byFirst = {} -- ["first-realm"] = full key, false when two members share it

local watching
local function rosterChanged()
    dirty = true
end

-- secret values (chat lockdown) are left out instead of stored
local function val(v)
    if readable(v) then
        return v
    end
end

-- Forever's Guild window reads members from C_Club; the legacy
-- GetGuildRosterInfo is only a fallback. Both give nothing during chat
-- lockdown (encounters): nil then, and the last good roster is kept.
local function clubMembers()
    if not (C_Club and C_Club.GetGuildClubId and C_Club.GetClubMembers and C_Club.GetMemberInfo) then
        return
    end
    local club = C_Club.GetGuildClubId()
    if not club or not readable(club) then
        return
    end
    local ids = C_Club.GetClubMembers(club)
    if type(ids) ~= "table" or not readable(ids) or #ids == 0 then
        return
    end
    local P = Enum.ClubMemberPresence
    local list = {}
    for i, id in ipairs(ids) do
        local m = readable(id) and C_Club.GetMemberInfo(club, id)
        if type(m) == "table" and readable(m.name) and type(m.name) == "string" and m.name ~= "" then
            local order, classID, presence = val(m.guildRankOrder), val(m.classID), val(m.presence)
            local class = classID and GetClassInfo and select(2, GetClassInfo(classID))
            list[#list + 1] = {
                index = i, name = m.name, rank = val(m.guildRank),
                rankIndex = type(order) == "number" and order - 1 or nil, -- 0 = guild master, as GetGuildRosterInfo
                level = val(m.level), zone = val(m.zone), note = val(m.memberNote), officerNote = val(m.officerNote),
                online = P and presence ~= nil and presence ~= P.Offline and presence ~= P.OnlineMobile
                    and presence ~= P.Unknown or false,
                class = class, guid = val(m.guid),
            }
        end
    end
    return #list > 0 and list or nil
end

local function legacyMembers()
    if not (GetNumGuildMembers and GetGuildRosterInfo) then
        return
    end
    local n = GetNumGuildMembers()
    if not readable(n) or not n or n == 0 then
        return
    end
    local list = {}
    for i = 1, n do
        local name, rank, rankIndex, level, _, zone, note, officerNote, online, _, class, _, _, mobile, _, _, guid =
            GetGuildRosterInfo(i)
        if readable(name) and name then
            list[#list + 1] = {
                index = i, name = name, rank = val(rank), rankIndex = val(rankIndex), level = val(level),
                zone = val(zone), note = val(note), officerNote = val(officerNote),
                online = val(online) and not val(mobile) or false, class = val(class), guid = val(guid),
            }
        end
    end
    return #list > 0 and list or nil
end

local function rebuild()
    if not watching then
        watching = true
        FF.On("GUILD_ROSTER_UPDATE", rosterChanged)
        FF.On("PLAYER_GUILD_UPDATE", rosterChanged)
    end
    dirty = false
    if not IsInGuild() then
        roster, byFirst = {}, {}
        return
    end
    local ok, list = pcall(clubMembers)
    if not (ok and list) then
        ok, list = pcall(legacyMembers)
    end
    if not (ok and list) then
        dirty = true -- not loaded yet or hidden: keep what we had, try again next time
        return
    end
    roster, byFirst = {}, {}
    for _, m in ipairs(list) do
        local display, key = FF.Identity(m.name)
        if key then
            local first = key:match("^(%a+)") and display:match("^(%S+)")
            local realm = key:match("%-(.+)$")
            if first and realm and display:find(" ", 1, true) then
                local short = first:lower() .. "-" .. realm
                byFirst[short] = byFirst[short] == nil and key or false
            end
            m.name, m.note, m.officerNote = display, m.note or "", m.officerNote or ""
            roster[key] = m
        end
    end
end

function FF.GuildRoster()
    if dirty then
        rebuild()
    end
    return roster
end

-- Forever names are "First Surname-Realm", but a sender can arrive as just
-- "First-Realm". Map that to the one guild / group member it belongs to.
function FF.CanonicalKey(key)
    if not key or key:find(" ", 1, true) then
        return key
    end
    local r = FF.GuildRoster()
    if r[key] then
        return key
    end
    local full = byFirst[key]
    if full then
        return full
    end
    local first, realm = key:match("^(.-)%-(.+)$")
    if first then
        local found
        for _, u in ipairs(FF.GroupUnits()) do
            local k = FF.UnitKey(u)
            if k and k:sub(1, #first) == first and k:match("%-(.+)$") == realm then
                if found and found ~= k then
                    return key -- ambiguous
                end
                found = k
            end
        end
        return found or key
    end
    return key
end

-- A guild member by name, however the realm is written ("Name", "Name-Realm",
-- "First Surname-Realm"): exact key, the roster's full name, then the same
-- name under another realm spelling.
function FF.GuildMember(name)
    local key = FF.Key(name)
    if not key then
        return
    end
    local r = FF.GuildRoster()
    key = FF.CanonicalKey(key)
    if r[key] then
        return r[key]
    end
    for k, m in pairs(r) do
        if FF.SameChar(k, key) then
            return m
        end
    end
end

-- force: skip the 15 s throttle and rebuild from whatever the game has now
function FF.RequestGuildRoster(force)
    if not IsInGuild() or (not force and GetTime() - lastRequest < 15) then
        return
    end
    lastRequest = GetTime()
    dirty = dirty or force
    C_GuildInfo.GuildRoster()
end

-- One place watches zone changes; modules listen to FF_ZONE (no extra
-- game event registrations per module).
local function zoneChanged()
    FF.Fire("FF_ZONE")
end
FF.On("PLAYER_ENTERING_WORLD", zoneChanged)
FF.On("ZONE_CHANGED_NEW_AREA", zoneChanged)

function FF.InRaidInstance()
    return select(2, IsInInstance()) == "raid"
end

-- Inside a dungeon or raid instance
function FF.InGroupContent()
    local inside, kind = IsInInstance()
    return inside and (kind == "party" or kind == "raid") or false
end

function FF.InBattleground()
    return select(2, IsInInstance()) == "pvp"
end

-- "Where to show" choices (Layout:Where): who you are with and where you are.
-- A setting keeps what is unticked: off = { [key] = true }.
FF.WHERE = {
    { title = "Group", { "solo", "Solo" }, { "party", "Party" }, { "raid", "Raid group" } },
    { title = "Place", { "world", "Open world" }, { "dungeon", "Dungeons" }, { "raidzone", "Raid instances" },
        { "pvp", "Battlegrounds" } },
}
-- Place only, with dungeons and raids as one choice (the consumable bars)
FF.WHERE_PLACES = {
    { title = "Place", { "dungeon+raidzone", "Dungeons / raids" }, { "pvp", "Battlegrounds" }, { "world", "Open world" } },
}
-- A choice's keys: "dungeon+raidzone" is two
function FF.WhereKeys(choice)
    local keys = {}
    for k in choice:gmatch("[^+]+") do
        keys[#keys + 1] = k
    end
    return keys
end
-- A choice is ticked while none of its keys is off
function FF.WhereOn(off, choice)
    for _, k in ipairs(FF.WhereKeys(choice)) do
        if off[k] then
            return false
        end
    end
    return true
end
local PLACES = { party = "dungeon", scenario = "dungeon", raid = "raidzone", pvp = "pvp", arena = "pvp" }

-- Shown here? Both your group and the place have to be ticked.
function FF.ShowsHere(off)
    local group = IsInRaid() and "raid" or IsInGroup() and "party" or "solo"
    local inside, kind = IsInInstance()
    local place = inside and PLACES[kind] or "world"
    -- A raid group in a dungeon-type instance is raiding there (Upper
    -- Blackrock Spire reports "party" on Forever), so it counts as a raid instance.
    if place == "dungeon" and group == "raid" then
        place = "raidzone"
    end
    return not (off[group] or off[place])
end

-- "Everywhere", "Nowhere" or what is ticked, for the dropdown
function FF.WhereText(off, sections)
    local parts = {}
    for _, section in ipairs(sections or FF.WHERE) do
        local on = {}
        for _, c in ipairs(section) do
            if FF.WhereOn(off, c[1]) then
                on[#on + 1] = c[2]
            end
        end
        if #on == 0 then
            return "Nowhere"
        end
        if #on < #section then
            parts[#parts + 1] = table.concat(on, ", ")
        end
    end
    return #parts > 0 and table.concat(parts, " / ") or "Everywhere"
end

-- Unit frames: the unit a raid / party frame shows. Blizzard and oUF keep it
-- in a field, secure group buttons (most raid-frame add-ons) in the "unit"
-- attribute.
function FF.FrameUnit(f)
    local u = f and (f.displayedUnit or f.unit)
    if not u and f and f.GetAttribute then
        local ok, a = pcall(f.GetAttribute, f, "unit")
        u = ok and a or nil
    end
    if type(u) == "string" and readable(u) then return u end
end

-- Visible group unit frames, gathered once per pass (the full frame walk is
-- only a fallback when no known raid-frame names are found).
local lastWalk = -10
function FF.GroupUnitFrames()
    local found, seen = {}, {}
    local function try(f)
        if f and not seen[f] and f.IsVisible and f:IsVisible() and FF.FrameUnit(f) then
            seen[f] = true
            found[#found + 1] = f
        end
    end
    for i = 1, 40 do try(_G["CompactRaidFrame" .. i]) end
    for g = 1, 8 do
        for i = 1, 5 do try(_G["CompactRaidGroup" .. g .. "Member" .. i]) end
    end
    for i = 1, 5 do try(_G["CompactPartyFrameMember" .. i]) end
    -- Secure group headers: every unit button they made
    local function header(h)
        if h and h.GetChildren then
            for _, child in ipairs({ h:GetChildren() }) do try(child) end
        end
    end
    -- EllesmereUI raid / party frames
    for g = 1, 8 do header(_G["ERFGroupHeader" .. g]) end
    header(_G.ERFFlatHeader)
    header(_G.ERFPartyHeader)
    try(_G.ERFPartySelfButton)
    -- Grid2
    for i = 1, 16 do header(_G["Grid2LayoutHeader" .. i]) end
    -- ElvUI (oUF keeps a list of every frame it made)
    local ouf = _G.ElvUF
    if type(ouf) == "table" and type(ouf.objects) == "table" then
        for _, f in ipairs(ouf.objects) do
            local n = f.GetName and f:GetName()
            if n and (n:find("^ElvUF_Raid") or n:find("^ElvUF_Party")) then try(f) end
        end
    end
    if #found == 0 and GetTime() - lastWalk >= 10 then -- the walk is slow: not on every pass
        lastWalk = GetTime()
        -- Action buttons aimed at a unit (Fresh Fixes' consume bar, item or
        -- spell buttons) are not unit frames: only unit buttons that target
        -- or open the unit menu count
        local UNIT_TYPES = { target = true, togglemenu = true, menu = true }
        local function isUnitButton(f)
            local name = f:GetName()
            if name and (name:find("NamePlate") or name:find("^FreshFixes")) then
                return false
            end
            if not f.GetAttribute then
                return true
            end
            for _, a in ipairs({ "type", "type1", "*type1" }) do
                local ok, t = pcall(f.GetAttribute, f, a)
                if ok and type(t) == "string" and not UNIT_TYPES[t] then
                    return false
                end
            end
            return true
        end
        local f = EnumerateFrames()
        local n = 0
        while f and n < 20000 do
            n = n + 1
            if not f:IsForbidden() and (rawget(f, "unit") ~= nil or (f.GetAttribute and f:GetAttribute("unit"))) then
                local u = FF.FrameUnit(f)
                if u and (u:find("^raid%d") or u:find("^party%d") or u == "player") and isUnitButton(f) then
                    try(f)
                end
            end
            f = EnumerateFrames(f)
        end
    end
    return found
end
function FF.FramesForUnit(unit, list)
    local found = {}
    for _, f in ipairs(list) do
        local ok, same = pcall(UnitIsUnit, FF.FrameUnit(f), unit)
        if ok and readable(same) and same then found[#found + 1] = f end
    end
    return found
end

---------------------------------------------------------------------------
-- Your main talent tree (1-3, 0 = can't tell yet). Forever's talent API
-- reports 0 points in every tree, so this goes by which deep talents you
-- know: the 31-point talent first, then 21- and 11-point ones. IDs checked
-- on wowhead.com/forever.
---------------------------------------------------------------------------
local TREE_TALENTS = { -- [class] = { [tree] = { { spellID, tier }, ... } }
    WARRIOR = {
        { { 12294, 31 }, { 12292, 21 } },         -- Mortal Strike, Sweeping Strikes
        { { 23881, 31 } },                         -- Bloodthirst
        { { 23922, 31 }, { 12975, 11 } },         -- Shield Slam, Last Stand
    },
    ROGUE = {
        { { 14983, 31 }, { 14177, 21 } },         -- Vigor, Cold Blood
        { { 13750, 31 } },                         -- Adrenaline Rush
        { { 14185, 31 }, { 14183, 21 } },         -- Preparation, Premeditation
    },
    HUNTER = {
        { { 19574, 31 }, { 19577, 21 } },         -- Bestial Wrath, Intimidation
        { { 19506, 31 }, { 19434, 11 } },         -- Trueshot Aura, Aimed Shot
        { { 19306, 21 }, { 19263, 11 } },         -- Counterattack, Deterrence
    },
    MAGE = {
        { { 12042, 31 }, { 12043, 21 } },         -- Arcane Power, Presence of Mind
        { { 11129, 31 }, { 11113, 21 } },         -- Combustion, Blast Wave
        { { 11426, 31 }, { 12472, 11 } },         -- Ice Barrier, Cold Snap
    },
    WARLOCK = {
        { { 18265, 21 } },                         -- Siphon Life
        { { 19028, 31 }, { 18708, 11 } },         -- Soul Link, Fel Domination
        { { 17962, 31 }, { 17877, 11 } },         -- Conflagrate, Shadowburn
    },
    PRIEST = {
        { { 10060, 31 }, { 14751, 11 } },         -- Power Infusion, Inner Focus
        { { 20711, 31 }, { 724, 21 } },           -- Spirit of Redemption, Lightwell
        { { 15473, 31 }, { 15286, 21 } },         -- Shadowform, Vampiric Embrace
    },
    DRUID = {
        { { 24858, 31 }, { 16689, 11 } },         -- Moonkin Form, Nature's Grasp
        { { 17007, 31 } },                         -- Leader of the Pack
        { { 18562, 31 }, { 17116, 21 } },         -- Swiftmend, Nature's Swiftness
    },
    PALADIN = {
        { { 20473, 31 }, { 20216, 11 } },         -- Holy Shock, Divine Favor
        { { 20925, 31 } },                         -- Holy Shield
        { { 20066, 31 }, { 20375, 11 } },         -- Repentance, Seal of Command
    },
    SHAMAN = {
        { { 16166, 31 } },                         -- Elemental / Lightning Mastery
        { { 17364, 31 }, { 16268, 11 } },         -- Stormstrike, Spirit Weapons
        { { 16190, 31 }, { 16188, 21 } },         -- Mana Tide Totem, Nature's Swiftness
    },
}

local function knowsSpell(id)
    for _, fn in ipairs({ IsPlayerSpell, C_SpellBook and C_SpellBook.IsSpellKnown, IsSpellKnown }) do
        if type(fn) == "function" then
            local ok, r = pcall(fn, id)
            if ok and readable(r) and r == true then
                return true
            end
        end
    end
    return false
end

function FF.TalentTree()
    local trees = TREE_TALENTS[select(2, UnitClass("player"))]
    if not trees then
        return 0
    end
    local best, tree, tie = 0, 0, false
    for t, list in ipairs(trees) do
        local score = 0
        for _, e in ipairs(list) do
            if e[2] > score and knowsSpell(e[1]) then
                score = e[2]
            end
        end
        if score > best then
            best, tree, tie = score, t, false
        elseif score > 0 and score == best then
            tie = true
        end
    end
    return tie and 0 or tree
end
