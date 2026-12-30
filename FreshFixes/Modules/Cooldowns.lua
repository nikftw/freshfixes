local _, FF = ...
local M = FF.Module("Cooldowns")

-- Raid cooldown tracker. Forever's combat log payload is secure-only
-- (C_CombatLogSecure.GetCurrentEventInfo), so cooldowns come from:
--  1. Fresh Fixes users reporting their own. Comms tag "D" (unchanged since
--     v0.4, so older versions still talk to this one):
--       U<spell>:<remaining>[:<target>]     used a cooldown
--       H<spell>:<rem>;<spell>:<rem>;...    cooldowns I have (answer to Q / on join)
--       Q                                   ask everyone for H
--  2. oRA3's cooldown sharing (prefix "oRA", plain text, receive only):
--       "CooldownUpdate <spellID> <seconds left>"   (0 = ready)
--       "Reincarnation <seconds left>"
--  3. MRT / Method Raid Tools (prefix "EXRTADD", receive only):
--       "rcd\tSQ\t<spellID>:<seconds left>;<spellID>:<seconds left>..."
--     (ExCD2.lua SPELL_UPDATE_COOLDOWN / core.lua SendExMsg). MRT only sends
--     this on retail clients and only for a few shaman spells; its Classic
--     cooldown module sends nothing, so on Forever it rarely shows anything.
--  4. Casts seen on raid/party members with no add-on (UNIT_SPELLCAST_SUCCEEDED,
--     only while the client isn't hiding spell IDs as secret values; the
--     cooldown is the spell's base cooldown).
-- Utility totems (TOTEM_STATE) have no cooldown: their "ready" time is when
-- the totem runs out, so the displays show down / not down with time left.
-- Own totems come from GetTotemInfo + PLAYER_TOTEM_UPDATE; other shamans'
-- from their "D" reports or seen casts (a cast of another totem of the same
-- element ends it). A totem killed early is only seen for Fresh Fixes users.
--  5. ForeverCDs (prefix "FCDS", receive only): "H|2|<spell>=<seconds left>,..."
--     and "C|<spell>|<seconds>"; <spell> is the name in lower case, letters only.
--  6. Boss fights, worked out from what stays visible: a druid's cast that
--     lines up with a res landing on a dead raid member (Rebirth), and a
--     shaman who stands up with no res (Reincarnation), and a "big defensive"
--     buff that appears the moment someone casts (Shield Wall, Divine Shield,
--     Blessing of Protection...; see BIG).
-- Our own casts can always be read, also in combat, and are sent the moment
-- they happen (FF.SendNow). Everyone with the module on reports in any group,
-- wherever their own window is set to show.
-- Forever limits: during boss encounters the game refuses addon messages, so
-- those "U" reports are kept and sent with the time left the moment it takes
-- them again; after each boss everyone also sends their full list. In any
-- combat the client hides other players' casts (secret spell IDs), so a player
-- with no add-on who uses a cooldown in combat is only seen through 6.
-- Not supported: LibOpenRaid (Details!/OmniCD) doesn't load below interface
-- 100000, so it never runs on Forever; NovaRaidCompanion sends
-- AceSerializer/LibDeflate blobs. Merfin's raid cooldowns (a paid WeakAura
-- pack) have no public source to read a message format from.
FF.Init("Cooldowns", function()
    local readable = FF.readable
    local db = FF.DB("cooldowns", {
        show = true, raidOnly = false, openWorld = true, hideBG = false, onlyOnCooldown = false,
        width = 200, perColumn = 12, columns = 3, locked = true, showSpellName = false, showTitle = false,
        sortBy = "spellReady", readyFirst = false, reverse = false,
        clickCall = true, barFills = false, showLastOn = true, barRight = true, nicknames = true,
        reqHighlight = true, reqAlert = true,
        reqSound = "RAID_WARNING", reqDuration = 8, reqIconSize = 80, reqGlow = "solid", reqFrameIcon = true, reqReply = true,
        -- the optional icon-button display
        btnShow = false, btnLocked = true, btnSize = 36, btnPerRow = 6, btnGrow = "RIGHT",
        btnNames = true, btnClick = true,
        btnMode = "grouped", -- "grouped": one button per spell; "individual": one per player and spell
    })
    -- where it shows (FF.ShowsHere). New: a raid group in a raid instance.
    -- Anyone who changed the old switches keeps what they picked: never solo,
    -- "Only in raids", "Also work in the open world", "Never in battlegrounds"
    if not db.where then
        if rawget(db, "raidOnly") ~= nil or rawget(db, "openWorld") ~= nil or rawget(db, "hideBG") ~= nil then
            db.where = { solo = true, party = db.raidOnly or nil, world = db.openWorld == false or nil,
                pvp = db.hideBG or nil }
        else
            db.where = { solo = true, party = true, world = true, dungeon = true, pvp = true }
        end
    end
    db.off = db.off or {} -- [spell] = true: not shown
    -- [spell] = true: has a button (its own list, separate from the bars' db.off)
    db.btnSpells = db.btnSpells or {
        ["Innervate"] = true, ["Mana Tide Totem"] = true, ["Power Infusion"] = true, ["Blessing of Protection"] = true,
    }
    -- These no longer get a button by default (once; ticking them back on sticks)
    if not db.btnSeed then
        for _, n in ipairs({ "Rebirth", "Soulstone Resurrection", "Divine Intervention", "Tranquility", "Lay on Hands" }) do
            db.btnSpells[n] = nil
        end
        db.btnSeed = true
    end
    db.extra = db.extra or {} -- [spell name] = cooldown seconds (user additions)

    -- Checked against Wowhead's Forever spell database (Dec 2026). Order = priority.
    -- Forever is level-60 vanilla spells plus Forever additions: no Bloodlust/
    -- Heroism, Pain Suppression or Misdirection (2825, 32182, 33206, 34477 don't
    -- exist). Soulstone's 30 min is the item's cooldown.
    -- { name, cooldown, spell ID (for the icon - any class, known or not) }
    local DEFAULTS = {
        { "Rebirth", 1800, 20484 }, { "Soulstone Resurrection", 1800, 20707 }, { "Reincarnation", 3600, 20608 },
        { "Divine Intervention", 3600, 19752 }, { "Innervate", 360, 29166 }, { "Mana Tide Totem", 300, 16190 },
        { "Tranquility", 300, 740 }, { "Power Infusion", 180, 10060 }, { "Lay on Hands", 1200, 633 },
        { "Blessing of Protection", 300, 1022 }, { "Contingency Plan", 600, 1277462 }, { "Divine Grace", 600, 1277370 },
        { "Fear Ward", 180, 6346 }, { "Shield Wall", 900, 871 }, { "Last Stand", 180, 12975 }, { "Retaliation", 900, 20230 },
        { "Recklessness", 1800, 1719 }, { "Challenging Shout", 600, 1161 }, { "Challenging Roar", 600, 5209 },
        { "Divine Shield", 300, 642 }, { "Ice Block", 300, 11958 }, { "Evocation", 480, 12051 },
        -- Templar's Bulwark 1311015: Forever paladin talent (Protection), 5 min
        -- (4 with 2/2 Sacred Duty), lasts 8 s
        { "Templar's Bulwark", 300, 1311015 },
        -- Silence 15487 (Shadow talent, 45 s); Counterspell 2139 (every mage, 30 s)
        { "Silence", 45, 15487 }, { "Counterspell", 30, 2139 },
        -- Hammer of Justice 853/5588/5589/10308 (every paladin, 1 min);
        -- Kidney Shot 408/8643 (every rogue, 20 s)
        { "Hammer of Justice", 60, 10308 }, { "Kidney Shot", 20, 8643 },
        { "Tranquilizing Shot", 20, 19801 },
        -- Druid: Barkskin 22812 (1 min, every druid), Frenzied Regeneration
        -- 22842 (3 min, shown when their raid role is Tank)
        { "Barkskin", 60, 22812 }, { "Frenzied Regeneration", 180, 22842 },
        -- Totems (wowhead.com/forever): Mana Tide 16190/17354/17359 (13 s, 5 min
        -- cd, above); Grounding 8177 (45 s, 15 s cd). No cooldown, 5 min totems
        -- (the number here is how long they last): Tremor 8143, Poison
        -- Cleansing 8166, Disease Cleansing 8170, Nature Resistance 10595/10600/10601.
        { "Grounding Totem", 15, 8177 }, { "Tremor Totem", 300, 8143 }, { "Poison Cleansing Totem", 300, 8166 },
        { "Disease Cleansing Totem", 300, 8170 }, { "Nature Resistance Totem", 300, 10595 },
    }
    -- totems shown as down / not down instead of a cooldown
    local TOTEM_STATE = { ["Tremor Totem"] = true, ["Poison Cleansing Totem"] = true,
        ["Disease Cleansing Totem"] = true, ["Nature Resistance Totem"] = true }
    -- every shaman totem's element: one totem per element, a new one replaces the old
    local ELEMENT = {}
    for el, list in pairs({
        earth = { "Tremor Totem", "Earthbind Totem", "Stoneclaw Totem", "Stoneskin Totem", "Strength of Earth Totem" },
        water = { "Poison Cleansing Totem", "Disease Cleansing Totem", "Mana Tide Totem", "Healing Stream Totem",
            "Mana Spring Totem", "Fire Resistance Totem" },
        air = { "Nature Resistance Totem", "Grounding Totem", "Windfury Totem", "Grace of Air Totem", "Windwall Totem",
            "Tranquil Air Totem", "Sentry Totem" },
    }) do
        for _, n in ipairs(list) do
            ELEMENT[n] = el
        end
    end
    -- new spells start hidden on the bars (once; ticking them back on sticks)
    if not db.totemSeed then
        for _, n in ipairs({ "Grounding Totem", "Poison Cleansing Totem", "Disease Cleansing Totem", "Nature Resistance Totem" }) do
            if db.off[n] == nil then
                db.off[n] = true
            end
        end
        db.totemSeed = true
    end
    -- Default bar list: raid cooldowns everyone plans around are on; personal
    -- cooldowns, short ones and situational totems start off (once; your own
    -- ticks stick afterwards)
    if not db.offSeed then
        for _, n in ipairs({ "Contingency Plan", "Divine Grace", "Retaliation",
            "Recklessness", "Evocation", "Tranquilizing Shot" }) do
            if db.off[n] == nil then
                db.off[n] = true
            end
        end
        db.offSeed = true
    end
    -- Reincarnation, Last Stand, Divine Shield and Ice Block are now on by
    -- default; saves that turned them off with the old seed get them back (once)
    if not db.offSeed2 then
        for _, n in ipairs({ "Reincarnation", "Last Stand", "Divine Shield", "Ice Block" }) do
            db.off[n] = nil
        end
        db.offSeed2 = true
    end
    -- Ice Block starts off (once; ticking it back on sticks)
    if not db.iceSeed then
        db.off["Ice Block"] = true
        db.iceSeed = true
    end
    -- Tremor Totem starts off too (once; ticking it back on sticks)
    if not db.tremorSeed then
        if db.off["Tremor Totem"] == nil then
            db.off["Tremor Totem"] = true
        end
        db.tremorSeed = true
    end
    -- So do these stuns, interrupts and resurrections (once; same)
    if not db.offSeed3 then
        for _, n in ipairs({ "Hammer of Justice", "Kidney Shot", "Counterspell", "Silence",
            "Soulstone Resurrection", "Divine Intervention", "Reincarnation" }) do
            db.off[n] = true
        end
        db.offSeed3 = true
    end
    db.extraIds = db.extraIds or {} -- [spell name] = spell ID for spells you added by ID

    local tracked, order, rank = {}, {}, {} -- [name] = cd, list, [name] = priority
    local function buildList()
        tracked, order, rank = {}, {}, {}
        for _, d in ipairs(DEFAULTS) do
            tracked[d[1]] = d[2]
            order[#order + 1] = d[1]
        end
        for name, cd in pairs(db.extra) do
            if cd and not tracked[name] then
                order[#order + 1] = name
            end
            tracked[name] = cd or nil
        end
        local kept = {}
        for _, name in ipairs(order) do
            if tracked[name] then
                kept[#kept + 1] = name
            end
        end
        order = kept
        for i, name in ipairs(order) do
            rank[name] = i
        end
    end
    buildList()

    -- [bare key] = { key, name, class, spells = {[spell] = readyAt}, total = {[spell] = cd} }
    -- Indexed by the name without the realm: each Forever client writes its
    -- own realm on characters, so the same player can arrive as different keys.
    local members = {}
    local function slot(key)
        return FF.BareKey(key)
    end

    local spellName = C_Spell.GetSpellName
    local myKey

    -- Every rank's spell ID on Forever (kovarel.com/wow-forever spell pages,
    -- Dec 2026), highest first. A rank-1 ID isn't "known" once a higher rank
    -- replaces it (Lay on Hands 633 -> 10310), so check every rank.
    -- Soulstone Resurrection: a warlock has it if they know Create Soulstone.
    local RANKS = {
        ["Rebirth"] = { 20748, 20747, 20742, 20739, 20484 },
        ["Soulstone Resurrection"] = { 20757, 20756, 20755, 20752, 693 },
        ["Reincarnation"] = { 20608 },
        ["Divine Intervention"] = { 19752 },
        ["Innervate"] = { 29166 },
        ["Mana Tide Totem"] = { 1325256, 17359, 17354, 16190 },
        ["Tranquility"] = { 9863, 9862, 8918, 740 },
        ["Power Infusion"] = { 10060 },
        ["Lay on Hands"] = { 10310, 2800, 633 },
        ["Blessing of Protection"] = { 10278, 5599, 1022 },
        ["Contingency Plan"] = { 1277640, 1277639, 1277638, 1277634, 1277462 },
        ["Divine Grace"] = { 1277378, 1277377, 1277376, 1277374, 1277372, 1277371, 1277370 },
        ["Fear Ward"] = { 6346 },
        ["Shield Wall"] = { 871 },
        ["Last Stand"] = { 12975 },
        ["Retaliation"] = { 20230 },
        ["Recklessness"] = { 1719 },
        ["Challenging Shout"] = { 1161 },
        ["Challenging Roar"] = { 5209 },
        ["Divine Shield"] = { 1020, 642 },
        ["Ice Block"] = { 11958 },
        ["Templar's Bulwark"] = { 1311015 },
        ["Silence"] = { 15487 },
        ["Counterspell"] = { 2139 },
        ["Hammer of Justice"] = { 10308, 5589, 5588, 853 },
        ["Kidney Shot"] = { 8643, 408 },
        ["Evocation"] = { 12051 },
        ["Tranquilizing Shot"] = { 19801 },
        ["Barkskin"] = { 22812 },
        ["Frenzied Regeneration"] = { 22842 },
        ["Grounding Totem"] = { 8177 },
        ["Tremor Totem"] = { 8143 },
        ["Poison Cleansing Totem"] = { 8166 },
        ["Disease Cleansing Totem"] = { 8170 },
        ["Nature Resistance Totem"] = { 10601, 10600, 10595 },
    }
    local isKnownId = (C_SpellBook and C_SpellBook.IsSpellKnown) or IsSpellKnown
    local function knowsId(id)
        for _, fn in ipairs({ isKnownId, IsPlayerSpell }) do
            local ok, has = pcall(fn, id)
            if ok and readable(has) and has == true then
                return true
            end
        end
        return false
    end
    -- The highest rank of a spell I know (nil = none / not in RANKS)
    local function myRank(name)
        for _, id in ipairs(RANKS[name] or { db.extraIds[name] }) do
            if knowsId(id) then
                return id
            end
        end
    end
    -- Spell ID (or name) to ask the client about one of my spells
    local function mySpell(name)
        return myRank(name) or name
    end

    -- Talents that shorten a tracked cooldown. Forever talents are traits: one
    -- spell ID whatever the rank, so the rank comes from the talent tree.
    -- { talent spell ID, { seconds off at each rank } }, or with pct the share
    -- left at each rank. Checked on wowhead.com/forever.
    local TALENT_CD = {
        ["Blessing of Protection"] = { 20174, { -60, -120 } }, -- Guardian's Favor
        ["Divine Shield"] = { 1224697, { -30, -60 } }, -- Sacred Duty
        ["Templar's Bulwark"] = { 1224697, { -30, -60 } }, -- Sacred Duty
        ["Reincarnation"] = { 16184, { -600, -1200 } }, -- Improved Reincarnation
        ["Tranquility"] = { 17123, { 0.7, 0.4 }, pct = true }, -- Improved Tranquility
        ["Grounding Totem"] = { 16258, { -1, -2 } }, -- Guardian Totems
        ["Shield Wall"] = { 12312, { -330, -660 } }, -- Improved Shield Wall
        ["Hammer of Justice"] = { 20487, { -5, -10, -15 } }, -- Improved Hammer of Justice
    }
    -- My talents: [spell ID] = points spent (nil = can't be read yet)
    local myTalents
    local function readTalents()
        local ok, out = pcall(function()
            local config = C_ClassTalents.GetActiveConfigID()
            local found, any = {}, false
            for _, tree in ipairs(C_Traits.GetConfigInfo(config).treeIDs) do
                for _, node in ipairs(C_Traits.GetTreeNodes(tree)) do
                    local info = C_Traits.GetNodeInfo(config, node)
                    local points = info and info.ranksPurchased or 0
                    local entry = points > 0 and info.activeEntry and C_Traits.GetEntryInfo(config, info.activeEntry.entryID)
                    local def = entry and entry.definitionID and C_Traits.GetDefinitionInfo(entry.definitionID)
                    if def and def.spellID then
                        found[def.spellID], any = points, true
                    end
                end
            end
            return any and found or nil
        end)
        return ok and out or nil
    end
    M.realCd = {} -- [spell] = its cooldown as the game gave it after a cast (talents, gear)
    FF.On("TRAIT_CONFIG_UPDATED", function()
        myTalents = nil
        wipe(M.realCd)
    end)
    -- My full cooldown for a spell, with my talents
    local function myCd(name, base)
        if M.realCd[name] then
            return M.realCd[name]
        end
        local t = TALENT_CD[name]
        if not t then
            return base
        end
        myTalents = myTalents or readTalents()
        local points = myTalents and myTalents[t[1]]
        local by = points and t[2][math.min(points, #t[2])]
        if not by then
            return base
        end
        return math.max(1, math.floor((t.pct and base * by or base + by) + 0.5))
    end

    -- Do I have this spell? Any Forever rank; spells you added by name only
    -- fall back to the client resolving the name
    local function known(name)
        if myRank(name) then
            return true
        end
        if RANKS[name] then
            return false
        end
        local ok, info = pcall(C_Spell.GetSpellInfo, name)
        return ok and readable(info) and info ~= nil or false
    end

    -- My utility totems that are down: [name] = seconds left, or nil while
    -- the totem slots are secret
    local function ownTotems()
        local out, now = {}, GetTime()
        for i = 1, GetNumTotemSlots and GetNumTotemSlots() or 4 do
            local have, tname, start, dur, _, _, id = GetTotemInfo(i)
            if not (readable(have) and readable(tname) and readable(start) and readable(dur) and readable(id)) then
                return nil
            end
            if have and start and dur and dur > 0 then
                local n = id and spellName(id)
                if not (n and readable(n)) then
                    n = type(tname) == "string" and (tname:gsub(" [IVX]+$", "")) -- "Nature Resistance Totem III"
                end
                if n and TOTEM_STATE[n] then
                    out[n] = math.max(out[n] or 0, start + dur - now)
                end
            end
        end
        return out
    end

    local castAt = {} -- [spell] = when I last cast it
    -- Seconds left on one of my spells (utility totems: time until it runs
    -- out); in combat the times can be secret, so fall back to what we last
    -- recorded (nil = don't know).
    local function remaining(name)
        local start, duration, hidden = FF.SpellCooldown(mySpell(name))
        local totems = TOTEM_STATE[name] and ownTotems()
        if totems then
            return totems[name] or 0
        end
        if hidden and not TOTEM_STATE[name] and name ~= "Soulstone Resurrection"
            and GetTime() - (castAt[name] or 0) > 3 and FF.SpellReady(mySpell(name)) then
            return 0
        end
        if hidden or TOTEM_STATE[name] then
            local me = myKey and members[slot(myKey)]
            local ready = me and me.spells[name]
            return ready and math.max(0, ready - GetTime()) or nil
        end
        if name == "Soulstone Resurrection" then
            -- the stone's cooldown is on the item: keep the time from when it was used
            local me = myKey and members[slot(myKey)]
            local ready = me and me.spells[name]
            return ready and math.max(0, ready - GetTime()) or 0
        end
        return start and duration > 1.5 and math.max(0, start + duration - GetTime()) or 0
    end

    -- People who left (or were here before a reload), kept for an hour: their
    -- cooldowns go on running, and they often come back
    M.gone = {}
    function M.Recall(s)
        local g = M.gone[s]
        if g and not members[s] and GetTime() - (g.leftAt or 0) < 3600 then
            members[s] = g
        end
        M.gone[s] = nil
        return members[s]
    end

    -- unit: optional, saves walking the group to find the class
    local function record(key, display, spells, lastOn, unit)
        if not key or not display then
            return
        end
        local s = slot(key)
        local m = M.Recall(s) or { spells = {}, total = {}, lastOn = {}, cd = {} }
        m.at = m.at or {} -- [spell] = when we learned of its last use
        m.no = m.no or {} -- [spell] = true: they told us they don't have it
        m.key = key
        members[s] = m
        m.name = display:match("^[^%-]+")
        local u = unit or FF.UnitByKey(key)
        if u then
            local _, class = UnitClass(u)
            m.class = class
        end
        local now = GetTime()
        for spell, rem in pairs(spells) do
            if tracked[spell] then
                m.no[spell] = nil
                local moved = math.abs(math.max(m.spells[spell] or 0, now) - (now + rem)) > 3
                if moved and rem > 0 then
                    m.at[spell] = now
                end
                m.spells[spell] = now + rem
                -- bar length: their full cooldown (talented, when they told us),
                -- or the report's time when that's longer
                local full = m.cd[spell] or tracked[spell]
                m.total[spell] = rem > full and rem or full
                if rem > 0 and lastOn and lastOn[spell] then
                    m.lastOn[spell] = lastOn[spell]
                elseif rem <= 0 or moved then
                    m.lastOn[spell] = nil -- ready, or used again on someone we don't know
                end
            end
        end
        return m
    end

    -- my known spells and their time left (spells I can't read right now are left out)
    local function mySpells()
        local spells, list = {}, {}
        for _, name in ipairs(order) do
            if known(name) then
                local rem = remaining(name)
                if rem then
                    spells[name] = rem
                    list[#list + 1] = name
                end
            end
        end
        return spells, list
    end

    -- The game's "messaging lockdown" flag: up in boss fights, and possibly in
    -- the whole raid or dungeon, so it's a hint, not proof that a send fails
    local function lockedDown()
        local f = C_ChatInfo.InChatMessagingLockdown
        local v = f and f()
        return not readable(v) or v == true
    end

    -- Our own known spells go straight into the window, then to the group.
    -- onlyChanged: skip the message unless a ready time moved since we last
    -- sent it (after combat, to catch casts the client hid from us)
    local sentReady = {} -- [spell] = readyAt we last told the group
    M.listsWaiting, M.lastFull = 0, 0
    local function announceHave(onlyChanged)
        if not IsInGroup() then
            return
        end
        local spells, list = mySpells()
        myKey = myKey or FF.UnitKey("player")
        if myKey and next(spells) then
            local me = members[slot(myKey)]
            if me then
                for name in pairs(me.spells) do
                    if not known(name) and name ~= "Soulstone Resurrection" then
                        me.spells[name] = nil -- talented out of it
                    end
                end
                for _, name in ipairs(list) do
                    me.cd[name] = myCd(name, tracked[name]) ~= tracked[name] and myCd(name, tracked[name]) or nil
                end
            end
            record(myKey, FF.UnitIdentity("player"), spells, nil, "player")
        end
        if M.listsWaiting > 0 then
            return -- one is waiting to go out, and it's written when it does
        end
        local now = GetTime()
        -- now and then the whole list anyway: someone may have missed a message
        local changed = not onlyChanged or now - M.lastFull > 120
        for _, name in ipairs(list) do
            local ready = now + spells[name]
            if not sentReady[name] or math.abs(math.max(sentReady[name], now) - ready) > 3 then
                changed = true
            end
        end
        if not changed or #list == 0 then
            return
        end
        M.lastFull = now
        -- "H" lists, as many spells to each as fit in one message
        local batches, size = {}, math.huge
        for _, name in ipairs(list) do
            if size + #name + 6 > 240 then
                batches[#batches + 1], size = {}, 0
            end
            local b = batches[#batches]
            b[#b + 1], size = name, size + #name + 6
        end
        for _, names in ipairs(batches) do
            M.listsWaiting = M.listsWaiting + 1
            FF.SendBuilt("D", function()
                local parts, at = {}, GetTime()
                for _, name in ipairs(names) do
                    local rem = remaining(name)
                    if rem and tracked[name] then
                        sentReady[name] = at + rem
                        parts[#parts + 1] = ("%s:%d"):format(name, rem)
                    end
                end
                return #parts > 0 and "H" .. table.concat(parts, ";") or nil
            end, function()
                M.listsWaiting = M.listsWaiting - 1
            end)
        end
        -- how long mine take, with talents ("T"), and what my class has that I
        -- don't ("N"); older versions ignore what they don't know
        local tal, no = {}, {}
        for _, name in ipairs(list) do
            tal[#tal + 1] = ("%s:%d"):format(name, myCd(name, tracked[name]))
        end
        FF.Send("D", "T" .. table.concat(tal, ";"), "GROUP")
        local _, class = UnitClass("player")
        for _, name in ipairs(readable(class) and M.CLASS_BASE[class] or {}) do
            if tracked[name] and name ~= "Soulstone Resurrection" and not known(name) then
                no[#no + 1] = name
            end
        end
        FF.Send("D", "N" .. table.concat(no, ";"), "GROUP")
    end

    -- Boss fights refuse addon messages. A "U" from then is kept here (ready
    -- time and target) and tried again until the game takes it, always with the
    -- time left at that moment. One that was taken while the lockdown flag was
    -- up is sent once more when the flag drops, in case nobody got it.
    local heldUses = {} -- [spell] = { readyAt, target, sent }
    local flushTimer
    local function sendU(name, u)
        local rem = math.max(0, math.floor(u[1] - GetTime() + 0.5))
        local how = FF.SendNow("D", ("U%s:%d:%s"):format(name, rem, u[2] or ""), "GROUP")
        if how == "sent" or how == "queued" then
            sentReady[name] = u[1]
            return true
        end
        return false
    end
    local function flushUses()
        flushTimer = nil
        if not IsInGroup() then
            wipe(heldUses)
            return
        end
        local flag = lockedDown()
        for name, u in pairs(heldUses) do
            if u[1] <= GetTime() then
                heldUses[name] = nil -- ready again by now: nothing to tell
            elseif not (flag and u[3]) then
                if not sendU(name, u) then
                    break -- still refused: so are the others
                end
                if flag then
                    u[3] = true
                else
                    heldUses[name] = nil
                end
            end
        end
        if next(heldUses) then
            flushTimer = C_Timer.NewTimer(2, flushUses)
        end
    end
    local function flushSoon()
        if next(heldUses) then
            if flushTimer then
                flushTimer:Cancel()
            end
            flushTimer = C_Timer.NewTimer(0.1, flushUses)
        end
    end
    FF.On("PLAYER_REGEN_ENABLED", flushSoon)
    FF.On("ADDON_RESTRICTION_STATE_CHANGED", flushSoon)
    FF.On("ENCOUNTER_END", function()
        flushSoon()
        -- then everyone's full list, spread out: replaces whatever others had
        -- to work out during the fight
        M.tellAll = true -- and once more when combat ends: times can be hidden until then
        C_Timer.After(2 + math.random() * 4, function()
            announceHave()
            M.Refresh()
        end)
    end)
    local function sendUse(name, rem, target)
        if not IsInGroup() then
            return
        end
        local u = { GetTime() + rem, target }
        local ok = sendU(name, u)
        heldUses[name] = nil
        if not ok or lockedDown() then
            u[3] = ok
            heldUses[name] = u
            if not flushTimer then
                flushTimer = C_Timer.NewTimer(2, flushUses)
            end
        end
    end

    -- `name` is a totem a shaman (m) just put down: their utility totem of the
    -- same element is gone
    local function endElement(m, name, now)
        local el = ELEMENT[name]
        if not (el and m) then
            return
        end
        for t in pairs(TOTEM_STATE) do
            if t ~= name and ELEMENT[t] == el and m.spells[t] and m.spells[t] > now then
                m.spells[t] = now
            end
        end
    end

    -- Either display on, and in a raid group, dungeon or raid instance (or
    -- anywhere with open world on)
    local function active()
        return (db.show or db.btnShow) and FF.ShowsHere(db.where) and true or false
    end

    -- Tell the group about my cooldowns? In any group, wherever my own window is
    -- set to show: others may be watching. Not to strangers in battlegrounds.
    local function sharing()
        if not IsInGroup() then
            return false
        end
        local _, kind = IsInInstance()
        return active() or (kind ~= "pvp" and kind ~= "arena")
    end

    -- Keep track of everyone? Wherever messages are shared, also while the
    -- display is hidden here, so it's right the moment it shows
    local function listening()
        return (db.show or db.btnShow) and sharing() and true or false
    end

    -- Not tracking here: drop everyone else, keep my own times
    local function forgetOthers()
        local mine = myKey and slot(myKey)
        for s in pairs(members) do
            if s ~= mine then
                members[s] = nil
            end
        end
    end

    -- Cooldowns every level-60 member of a class has (no talents, races or
    -- books), listed as ready until a report or a seen cast says otherwise, so
    -- players without an add-on show up before their first cast.
    M.CLASS_BASE = {
        DRUID = { "Rebirth", "Innervate", "Tranquility", "Challenging Roar", "Barkskin", "Frenzied Regeneration" },
        SHAMAN = { "Reincarnation", "Grounding Totem", "Tremor Totem", "Poison Cleansing Totem",
            "Disease Cleansing Totem", "Nature Resistance Totem" },
        PALADIN = { "Divine Intervention", "Lay on Hands", "Blessing of Protection", "Divine Shield",
            "Hammer of Justice" },
        ROGUE = { "Kidney Shot" },
        WARLOCK = { "Soulstone Resurrection" },
        WARRIOR = { "Shield Wall", "Challenging Shout", "Retaliation", "Recklessness" },
        MAGE = { "Evocation", "Counterspell" },
        PRIEST = { "Fear Ward" },
    }
    -- the level each is learned at, where players below 60 may not have it yet
    M.MIN_LEVEL = { ["Recklessness"] = 50, ["Barkskin"] = 44, ["Innervate"] = 40, ["Disease Cleansing Totem"] = 38,
        ["Frenzied Regeneration"] = 36, ["Divine Shield"] = 34, ["Rebirth"] = 20, ["Shield Wall"] = 28,
        ["Reincarnation"] = 30, ["Tranquility"] = 30, ["Divine Intervention"] = 30, ["Fear Ward"] = 20 }
    -- Shown only for players whose raid role is Tank
    local TANK_ONLY = { ["Frenzied Regeneration"] = true }
    local function isTank(m)
        local u = m and m.key and FF.UnitByKey(m.key)
        local role = u and UnitGroupRolesAssigned and UnitGroupRolesAssigned(u)
        return readable(role) and role == "TANK" or false
    end

    local function seedRoster()
        if not listening() then
            return
        end
        for _, u in ipairs(FF.GroupUnits()) do
            local _, class = UnitClass(u)
            local list = readable(class) and M.CLASS_BASE[class]
            local display, key = FF.UnitIdentity(u)
            if key then
                M.Recall(slot(key))
            end
            if list and key and not UnitIsUnit(u, "player") then
                local m, spells = members[slot(key)], {}
                local level = UnitLevel(u)
                level = readable(level) and level and level > 0 and level or 60
                for _, spell in ipairs(list) do
                    if tracked[spell] and not (m and (m.spells[spell] or m.no and m.no[spell]))
                        and level >= (M.MIN_LEVEL[spell] or 0) then
                        spells[spell] = 0
                    end
                end
                if next(spells) then
                    record(key, display, spells, nil, u)
                end
            end
        end
    end

    FF.OnComm("D", function(payload, channel, display, key)
        if channel == "WHISPER" or channel == "GUILD" then
            return
        end
        local op, data = payload:sub(1, 1), payload:sub(2)
        if op == "R" then -- "R<spell>:<player>": someone clicked that player's cooldown
            local spell, who = data:match("^([^:]+):(.+)$")
            if spell and FF.SameChar(who, myKey or FF.UnitKey("player")) and M.Requested then
                M.Requested(spell, key)
            end
            return
        end
        if op == "Q" then
            if sharing() then
                C_Timer.After(math.random() * 3, function() announceHave() end)
            end
            return
        end
        if not listening() then
            return
        end
        if FF.SameChar(key, myKey or FF.UnitKey("player")) then
            return -- our own message echoed back; recorded when sent
        end
        M.heardAt = GetTime()
        local spells, lastOn = {}, {}
        if op == "U" then
            local name, rem, target = data:match("^([^:;]+):(%d+):?([^:;]*)$")
            if name then
                spells[name] = tonumber(rem)
                lastOn[name] = target ~= "" and target or nil
            end
        elseif op == "H" then
            local m = members[slot(key)]
            for name, rem in data:gmatch("([^:;]+):(%d+)") do
                spells[name] = tonumber(rem)
                if m and not m.full then
                    m.cd[name] = nil -- older version: a "T" follows if it's talented
                end
            end
        elseif op == "N" then
            -- what their class has but they don't (too low a level, no talent)
            local m = record(key, display, {}, nil)
            if m then
                m.full = true -- their "T" names every spell
                for name in data:gmatch("[^;]+") do
                    if tracked[name] then
                        m.no[name] = true
                        m.spells[name] = nil
                    end
                end
            end
            M.Refresh()
            return
        elseif op == "T" then
            -- their talented cooldowns: bar lengths, and seen casts in boss fights
            local m = record(key, display, {}, nil)
            if m then
                for name, cd in data:gmatch("([^:;]+):(%d+)") do
                    cd = tonumber(cd)
                    if tracked[name] and cd and cd > 0 then
                        m.cd[name] = cd ~= tracked[name] and cd or nil
                        if m.spells[name] then
                            m.total[name] = cd
                        end
                    end
                end
            end
            M.Refresh()
            return
        else
            return -- an op from a newer version
        end
        local m = record(key, display, spells, lastOn)
        if m then
            m.ours = m.ours or {} -- [spell] = true: they report it themselves, to the second
            for name in pairs(spells) do
                m.ours[name] = true
            end
        end
        M.Refresh()
    end)

    ---------------------------------------------------------------------------
    -- Other add-ons, receive only (never sent in their formats):
    --  oRA3 (BigWigsMods/oRA3, modules/Cooldowns): prefix "oRA", space-separated
    --  MRT (ExCD2.lua): prefix "EXRTADD", tab-separated "rcd SQ id:sec;id:sec"
    -- Their times are cooldowns, so utility totems (TOTEM_STATE) are ignored.
    ---------------------------------------------------------------------------
    local ORA, MRT, FCDS = "oRA", "EXRTADD", "FCDS"
    C_ChatInfo.RegisterAddonMessagePrefix(ORA)
    C_ChatInfo.RegisterAddonMessagePrefix(MRT)
    C_ChatInfo.RegisterAddonMessagePrefix(FCDS)
    -- ForeverCDs writes "blessingofprotection"
    local function cdFromKey(spells, key, rem)
        if not rem or rem < 0 or rem > 7200 then
            return
        end
        for name in pairs(tracked) do
            local k = name:lower():gsub("[^%w]", "")
            if (k == key or (key == "soulstone" and name == "Soulstone Resurrection")) and not TOTEM_STATE[name] then
                spells[name] = rem
            end
        end
    end
    local OTHER_CHANNELS = { RAID = true, PARTY = true, INSTANCE_CHAT = true }
    local function cdFromId(spells, id, rem)
        local name = id and spellName(id)
        if name and readable(name) and tracked[name] and not TOTEM_STATE[name] and rem and rem >= 0 then
            spells[name] = rem
        end
    end
    local function onOtherAddon(_, prefix, msg, channel, sender)
        if not readable(prefix) or (prefix ~= ORA and prefix ~= MRT and prefix ~= FCDS) then
            return
        end
        if not (readable(msg) and readable(channel) and readable(sender)) or type(msg) ~= "string"
            or #msg > 255 or not OTHER_CHANNELS[channel] then
            return
        end
        if not listening() then
            return
        end
        local spells, lacks = {}, {}
        if prefix == ORA then
            local op, a, b = strsplit(" ", msg)
            if op == "CooldownUpdate" then
                cdFromId(spells, tonumber(a), tonumber(b))
            elseif op == "Reincarnation" and tracked["Reincarnation"] and tonumber(a) and tonumber(a) >= 0 then
                spells["Reincarnation"] = tonumber(a)
            end
        elseif prefix == FCDS then
            local key, sec = msg:match("^C|(%w+)|(%d+)$")
            if key then
                cdFromKey(spells, key, tonumber(sec))
            else
                for k, v in (msg:match("^H|%d+|(.*)$") or ""):gmatch("(%w+)=(%d+)") do
                    cdFromKey(spells, k, tonumber(v))
                end
                for k in (msg:match("^H|%d+|(.*)$") or ""):gmatch("(%w+)=%-") do
                    cdFromKey(lacks, k, 0) -- doesn't have it
                end
            end
        else
            local sub, op, list = strsplit("\t", msg)
            if sub ~= "rcd" or op ~= "SQ" or not list then
                return
            end
            for id, sec in list:gmatch("(%d+):(%d+)") do
                cdFromId(spells, tonumber(id), tonumber(sec))
            end
        end
        if not next(spells) and not next(lacks) then
            return
        end
        local display, key = FF.Identity(sender)
        key = key and FF.CanonicalKey(key)
        if not key or FF.SameChar(key, myKey or FF.UnitKey("player")) then
            return
        end
        local unit = FF.UnitByKey(key)
        if not unit then
            return -- not in my group
        end
        local m = members[slot(key)]
        for name in pairs(m and m.ours or {}) do
            spells[name], lacks[name] = nil, nil -- running both: Fresh Fixes' own report is newer
        end
        m = record(key, display, spells, nil, unit)
        if m then
            m.told = m.told or {} -- [spell] = true: their other add-on reports it
            for name in pairs(spells) do
                m.told[name] = true
            end
        end
        for name in pairs(m and lacks or {}) do
            m.no[name] = true
            m.spells[name] = nil
        end
        M.Refresh()
    end
    FF.On("CHAT_MSG_ADDON", onOtherAddon)

    local casts = CreateFrame("Frame")
    local others = CreateFrame("Frame") -- group members' casts (players without an add-on)
    local sentTo = {} -- [spell name] = target name from UNIT_SPELLCAST_SENT

    ---------------------------------------------------------------------------
    -- Boss fights: nobody's messages arrive and other players' spells are
    -- hidden, but who starts a cast, who has a res coming and who is dead
    -- aren't. Only used in combat; the lists sent after the fight replace it.
    ---------------------------------------------------------------------------
    local boss = CreateFrame("Frame")
    local watchers = {} -- frames, one per group member (tells us who cast)
    local druidCast = {} -- [unit] = when their current cast started (every class)
    local druidStart = {} -- [druid unit] = when they last started a cast, finished or not
    local resOn = {} -- [player slot] = { target name, time }: res on its way to a dead member
    local sentAt = {} -- [spell] = when I last pressed it
    local downAt, resAt = {}, {} -- [player slot] = died / last had a res coming

    -- The res that a cast of druid `u` at time `t` brought, if it can't have been
    -- anyone else's. Returns its slot in resOn.
    local function pairRes(u, t)
        local hit
        for s, r in pairs(resOn) do
            if math.abs(t - r[2]) < 0.4 then
                if hit or math.abs((sentAt["Rebirth"] or 0) - r[2]) < 0.8 then
                    return -- two at once, or it was mine
                end
                hit = s
                for other, at in pairs(druidStart) do
                    if other ~= u and math.abs(at - r[2]) < 0.4 then
                        return -- two druids started at once: can't tell
                    end
                end
            end
        end
        return hit
    end
    local function sawRebirth(u, t)
        local s = pairRes(u, t)
        if not s then
            return
        end
        local target, now = resOn[s][1], GetTime()
        resOn[s] = nil
        local display, key = FF.UnitIdentity(u)
        local m = key and members[slot(key)]
        if key and tracked["Rebirth"] and not (m and (m.spells["Rebirth"] or 0) > now + 1) then
            record(key, display, { ["Rebirth"] = m and m.cd["Rebirth"] or tracked["Rebirth"] },
                { ["Rebirth"] = target }, u)
            M.Refresh()
        end
    end
    -- Buffs stay hidden in a fight, except that one is there and that the game
    -- counts it as a big defensive (AuraIsBigDefensive says which spells are).
    -- Who cast at that instant gives the caster; their class and what they
    -- have ready gives the spell; if two fit, how long the buff lasted decides.
    -- { spell, class, buff seconds at each rank, on others too }
    local BIG = {
        { "Shield Wall", "WARRIOR", { 12 } }, { "Last Stand", "WARRIOR", { 20 } },
        { "Retaliation", "WARRIOR", { 15 } }, { "Recklessness", "WARRIOR", { 15 } },
        { "Divine Shield", "PALADIN", { 12, 10 } }, { "Blessing of Protection", "PALADIN", { 10, 8, 6 }, true },
        { "Templar's Bulwark", "PALADIN", { 8 } }, { "Ice Block", "MAGE", { 10 } },
        { "Barkskin", "DRUID", { 15 } }, { "Frenzied Regeneration", "DRUID", { 10 } },
    }
    local isBig = {}
    local function big(name)
        if isBig[name] == nil then
            isBig[name] = false
            local ids = { unpack(RANKS[name] or {}) }
            if name == "Last Stand" then
                ids[#ids + 1] = 12976 -- the buff isn't the spell you cast
            end
            for _, id in ipairs(ids) do
                local ok, v = pcall(C_UnitAuras.AuraIsBigDefensive, id)
                if ok and readable(v) and v == true then
                    isBig[name] = true
                end
            end
        end
        return isBig[name]
    end
    local inFight = false -- boss fight
    local fighting = false -- any other combat in a dungeon or raid
    local castTime = {} -- [unit] = their last finished cast
    local buffs = {} -- [unit] = { [aura instance] = { since, candidates } }
    local dirty, scanTimer = {}, nil

    local function bigUsed(c, since)
        local display, key = FF.UnitIdentity(c.unit)
        local m = key and members[slot(key)]
        if key and not (m and (m.spells[c.spell] or 0) > GetTime() + 1) then
            local full = m and m.cd[c.spell] or tracked[c.spell]
            record(key, display, { [c.spell] = math.max(0, full - (GetTime() - since)) },
                c.on and { [c.spell] = c.on } or nil, c.unit)
            M.Refresh()
        end
    end
    -- Which tracked spells could this new buff on `unit` be?
    local function candidates(unit, now)
        local out = {}
        if math.abs(now - (castAt["Blessing of Protection"] or 0)) < 0.5 then
            return out -- mine, and I told everyone already
        end
        for _, u in ipairs(FF.GroupUnits()) do
            local mine = u == unit
            if castTime[u] and math.abs(now - castTime[u]) < 0.5 then
                local _, class = UnitClass(u)
                local _, key = FF.UnitIdentity(u)
                local m = key and members[slot(key)]
                for _, b in ipairs(BIG) do
                    if readable(class) and b[2] == class and (mine or b[4]) and tracked[b[1]] and big(b[1])
                        and m and m.spells[b[1]] and m.spells[b[1]] <= now + 1 then
                        local n = not mine and UnitName(unit)
                        out[#out + 1] = { unit = u, spell = b[1], dur = b[3], on = n and readable(n) and n or nil }
                    end
                end
            end
        end
        return out
    end
    local function scanBuffs(unit, first, at)
        local ok, ids = pcall(C_UnitAuras.GetUnitAuraInstanceIDs, unit, "HELPFUL|BIG_DEFENSIVE")
        if not ok or not readable(ids) or type(ids) ~= "table" then
            return
        end
        local had, has, now = buffs[unit] or {}, {}, at or GetTime()
        for _, id in ipairs(ids) do
            if readable(id) then
                has[id] = had[id]
                if not has[id] then
                    local c = not first and candidates(unit, now) or {}
                    if #c == 1 then
                        bigUsed(c[1], now)
                        c = {}
                    end
                    has[id] = { now, c }
                end
            end
        end
        for id, b in pairs(had) do
            if not has[id] and #b[2] > 1 then
                -- gone: the length says which one it was
                local lasted, hit, n = now - b[1], nil, 0
                for _, c in ipairs(b[2]) do
                    for _, d in ipairs(c.dur or {}) do
                        if math.abs(lasted - d) < 0.8 then
                            hit = c
                            n = n + 1
                        end
                    end
                end
                if n == 1 then
                    bigUsed(hit, b[1])
                end
            end
        end
        buffs[unit] = has
    end
    local function scanDirty()
        scanTimer = nil
        for u, at in pairs(dirty) do
            dirty[u] = nil
            scanBuffs(u, nil, at)
        end
    end

    local function memberEvent(self, event, _, _, _, bar)
        local u, now = self.unit, GetTime()
        if event == "UNIT_AURA" then
            dirty[u] = dirty[u] or now
            scanTimer = scanTimer or C_Timer.NewTimer(0.15, scanDirty)
            return
        end
        if event == "UNIT_SPELLCAST_START" then
            druidCast[u] = now
            if self.druid then
                druidStart[u] = now
            end
        elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
            local t = druidCast[u]
            if t or bar ~= nil then -- had a cast bar, so not one of the defensives
                druidCast[u] = nil
                if t and self.druid and now - t > 1 and (inFight or InCombatLockdown()) then
                    sawRebirth(u, t)
                end
                return
            end
            castTime[u] = now
            if self.druid and (inFight or InCombatLockdown()) then
                -- instant: Rebirth with Nature's Swiftness, if a res lands right now
                C_Timer.After(0.4, function()
                    sawRebirth(u, now)
                end)
            end
        else -- stopped: SUCCEEDED can come just after
            C_Timer.After(0.3, function()
                if druidCast[u] and druidCast[u] <= now then
                    druidCast[u] = nil
                end
            end)
        end
    end
    -- A soulstone on this player that we know of
    local function stoned(name)
        for _, m in pairs(members) do
            local on = m.lastOn["Soulstone Resurrection"]
            if on and on:match("^%S+") == name:match("^%S+") then
                return true
            end
        end
        return false
    end
    boss:SetScript("OnEvent", function(_, event, unit)
        if not readable(unit) or type(unit) ~= "string" or not (inFight or InCombatLockdown())
            or not (unit:find("^raid%d") or unit:find("^party%d")) then
            return
        end
        local name = UnitName(unit)
        local display, key = FF.UnitIdentity(unit)
        if not key or not readable(name) then
            return
        end
        local s, now = slot(key), GetTime()
        if event == "INCOMING_RESURRECT_CHANGED" then
            local has = UnitHasIncomingResurrection and UnitHasIncomingResurrection(unit)
            if readable(has) and has and UnitIsDeadOrGhost(unit) then
                resAt[s] = now
                if not resOn[s] or now - resOn[s][2] > 0.5 then
                    resOn[s] = { name, now }
                end
            end
            return
        end
        -- UNIT_HEALTH: a shaman who died and stands again
        local _, class = UnitClass(unit)
        if not readable(class) or class ~= "SHAMAN" then
            return
        end
        if UnitIsDeadOrGhost(unit) then
            downAt[s] = downAt[s] or now
            if UnitIsGhost(unit) then
                downAt[s] = math.huge -- released: they can run back in
            end
        elseif downAt[s] then
            local died = downAt[s]
            downAt[s] = nil
            local m = members[s]
            if died ~= math.huge and now > died and (resAt[s] or 0) < died and not stoned(name) and not UnitIsUnit(unit, "player")
                and tracked["Reincarnation"] and not (m and (m.spells["Reincarnation"] or 0) > now + 1) then
                record(key, display, { ["Reincarnation"] = m and m.cd["Reincarnation"] or tracked["Reincarnation"] }, nil, unit)
                M.Refresh()
            end
        end
    end)
    -- In a boss fight where nobody's reports have come through
    function M.Blind()
        return inFight and lockedDown() and (M.heardAt or 0) <= (M.bossAt or 0) + 3
    end
    -- Is "ready" certain? Only when the player's own add-on says so, and in a
    -- boss fight only for what can be worked out without messages.
    function M.Sure(m, spell)
        if m.test then
            return not m.guess
        end
        if myKey and FF.SameChar(m.key, myKey) then
            return true
        end
        if M.Blind() and spell ~= "Rebirth" and spell ~= "Reincarnation" and not big(spell) then
            return false
        end
        return (m.ours and m.ours[spell] or m.told and m.told[spell]) and true or false
    end
    -- Group members who are dead or offline: [player slot] = "Dead" / "Offline",
    -- and a string that changes whenever what the displays show would
    function M.Away()
        local out, sig = {}, { tostring(M.Blind()) }
        for _, u in ipairs(FF.GroupUnits()) do
            local key = FF.UnitKey(u)
            local on, dead = UnitIsConnected(u), UnitIsDeadOrGhost(u)
            local feign = UnitIsFeignDeath and UnitIsFeignDeath(u)
            local state = readable(on) and on == false and "Offline"
                or readable(dead) and dead and not (readable(feign) and feign) and "Dead" or nil
            if key and state then
                out[slot(key)] = state
                sig[#sig + 1] = key .. state
            end
        end
        return out, table.concat(sig, " ")
    end
    -- Why this player can't use `spell` right now, or nil. A dead shaman can
    -- still use Reincarnation; utility totems only say what's down.
    function M.Out(away, m, spell)
        local state = m.test and m.away or not m.test and m.key and away[slot(m.key)] or nil
        if state == "Dead" and spell == "Reincarnation" then
            return nil
        end
        return state
    end
    function M.WatchBoss()
        boss:UnregisterAllEvents()
        for _, f in ipairs(watchers) do
            f:UnregisterAllEvents()
        end
        wipe(druidCast)
        wipe(druidStart)
        wipe(castTime)
        wipe(buffs) -- unit numbers may have moved
        wipe(dirty)
        if not listening() then
            return
        end
        local watch = inFight or fighting
        boss:RegisterEvent("INCOMING_RESURRECT_CHANGED")
        local n, shaman = 0, false
        for _, u in ipairs(FF.GroupUnits()) do
            local _, class = UnitClass(u)
            if readable(class) and not UnitIsUnit(u, "player") then
                if class == "DRUID" or watch then
                    n = n + 1
                    local f = watchers[n]
                    if not f then
                        f = CreateFrame("Frame")
                        f:SetScript("OnEvent", memberEvent)
                        watchers[n] = f
                    end
                    f.unit, f.druid = u, class == "DRUID"
                    f:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", u)
                    f:RegisterUnitEvent("UNIT_SPELLCAST_START", u)
                    f:RegisterUnitEvent("UNIT_SPELLCAST_STOP", u)
                    if watch and C_UnitAuras.GetUnitAuraInstanceIDs then
                        f:RegisterUnitEvent("UNIT_AURA", u)
                        scanBuffs(u, true) -- what's already up doesn't count
                    end
                end
                if class == "SHAMAN" then
                    shaman = true
                end
            end
        end
        if shaman then
            boss:RegisterEvent("UNIT_HEALTH")
        end
    end
    FF.On("ENCOUNTER_START", function()
        inFight = true
        M.bossAt = GetTime()
        M.WatchBoss()
    end)
    FF.On("ENCOUNTER_END", function()
        inFight = false
        M.WatchBoss()
    end)
    FF.On("PLAYER_REGEN_DISABLED", function()
        if not inFight and IsInInstance() then
            fighting = true -- casts are hidden here too
            M.WatchBoss()
        end
    end)
    FF.On("PLAYER_REGEN_ENABLED", function()
        if inFight then
            return -- I died; the others fight on
        end
        wipe(downAt)
        wipe(resAt)
        wipe(resOn)
        if fighting then
            fighting = false
            M.WatchBoss()
        end
    end)

    -- Outside combat buffs can be read, with who cast them and when they end:
    -- gives the caster's cooldown even if nobody saw or told us about the cast
    local LASTING = { "Soulstone Resurrection", "Fear Ward", "Divine Intervention" }
    function M.ReadBuffs()
        if not listening() then
            return
        end
        local hidden = C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret()
        if not readable(hidden) or hidden then
            return
        end
        local now, hit = GetTime(), false
        for _, u in ipairs(FF.GroupUnits()) do
            for _, spell in ipairs(LASTING) do
                local ok, a = pcall(C_UnitAuras.GetAuraDataBySpellName, u, spell, "HELPFUL")
                a = tracked[spell] and ok and readable(a) and a or nil
                local by = a and a.sourceUnit
                if a and readable(by) and by and readable(a.expirationTime) and readable(a.duration)
                    and (a.duration or 0) > 0 and UnitIsPlayer(by) and not UnitIsUnit(by, "player") then
                    local display, key = FF.UnitIdentity(by)
                    local m = key and members[slot(key)]
                    local left = (m and m.cd[spell] or tracked[spell]) - (now - (a.expirationTime - a.duration))
                    if key and FF.UnitByKey(key) and left > 3 and not (m and (m.ours and m.ours[spell]
                        or (m.spells[spell] or 0) > now + 1)) then
                        local on = UnitName(u)
                        record(key, display, { [spell] = left }, { [spell] = readable(on) and on or nil })
                        hit = true
                    end
                end
            end
        end
        if hit then
            M.Refresh()
        end
    end

    local function listenCasts()
        casts:UnregisterAllEvents()
        others:UnregisterAllEvents()
        -- mine also while alone: they're still running when I join a group
        casts:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
        casts:RegisterUnitEvent("UNIT_SPELLCAST_SENT", "player")
        if sharing() then
            casts:RegisterEvent("PLAYER_REGEN_ENABLED")
            casts:RegisterEvent("PLAYER_TOTEM_UPDATE")
            casts:RegisterEvent("SPELL_UPDATE_COOLDOWN")
        end
        if listening() then
            others:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
        end
        M.WatchBoss()
    end

    -- [spellID] = spell name or false
    local castNames = {}
    others:SetScript("OnEvent", function(_, _, unit, _, spellID)
        if not (readable(unit) and readable(spellID)) or type(unit) ~= "string" or not spellID then
            return
        end
        if IsInRaid() then
            if not unit:find("^raid%d") then
                return
            end
        elseif not unit:find("^party%d") then
            return
        end
        local name = castNames[spellID]
        if name == nil then
            local n = spellName(spellID)
            name = n and readable(n) and n or false
            castNames[spellID] = name
        end
        if not name or not (tracked[name] or ELEMENT[name]) or UnitIsUnit(unit, "player") then
            return
        end
        local display, key = FF.UnitIdentity(unit)
        if not key then
            return
        end
        local m, now = members[slot(key)], GetTime()
        endElement(m, name, now)
        -- an add-on's report of this very cast is more exact than the base
        -- cooldown: keep it. An older time was wrong: they just cast it.
        if tracked[name] and (TOTEM_STATE[name] or not (m and m.spells[name] and m.spells[name] > now + 1
            and m.at and now - (m.at[name] or 0) < 5)) then
            record(key, display, { [name] = m and m.cd[name] or tracked[name] }, nil, unit)
        end
        M.Refresh()
    end)
    M.ListenCasts = listenCasts

    -- Became active (setting changed): fill the window right away
    function M.Wake()
        listenCasts()
        if listening() then
            FF.Send("D", "Q", "GROUP")
            announceHave()
            seedRoster()
        else
            forgetOthers()
        end
        M.Refresh()
    end
    -- Every 30 s outside boss fights: tell the group about any of my cooldowns whose
    -- time moved since I last said (a cast the client hid, a report that never
    -- arrived). Nothing is sent when nothing changed.
    C_Timer.NewTicker(30, function()
        if sharing() then
            announceHave(true)
            M.ReadBuffs()
        end
    end)

    -- Cooldowns still running at logout or /reload, on the server's clock
    FF.On("PLAYER_LOGOUT", function()
        local now, clock, out = GetTime(), GetServerTime(), {}
        for _, list in ipairs({ M.gone, members }) do
            for s, m in pairs(list) do
                local e = { key = m.key, name = m.name, class = m.class, cd = m.cd, ends = {}, on = {} }
                for spell, ready in pairs(m.spells) do
                    if ready > now + 5 then
                        e.ends[spell], e.on[spell] = math.floor(clock + ready - now), m.lastOn[spell]
                    end
                end
                if next(e.ends) then
                    out[s] = e
                end
            end
        end
        db.saved = out
    end)
    local function restore()
        local now, clock = GetTime(), GetServerTime()
        for s, e in pairs(type(db.saved) == "table" and db.saved or {}) do
            local m = { key = e.key, name = e.name, class = e.class, cd = e.cd or {}, spells = {}, total = {},
                lastOn = {}, at = {}, no = {}, leftAt = now }
            for spell, ends in pairs(e.ends or {}) do
                if tracked[spell] and ends > clock then
                    m.spells[spell] = now + ends - clock
                    m.total[spell] = math.max(m.cd[spell] or tracked[spell], ends - clock)
                    m.lastOn[spell] = e.on and e.on[spell]
                end
            end
            if next(m.spells) and not members[s] then
                M.gone[s] = m
            end
        end
        db.saved = nil
        myKey = myKey or FF.UnitKey("player")
        if myKey then
            M.Recall(slot(myKey))
        end
    end

    FF.On("FF_READY", function()
        pcall(restore)
        local E = C_InstanceEncounter
        inFight = E and E.IsEncounterInProgress and E.IsEncounterInProgress() == true or false -- reloaded mid-fight
        listenCasts()
        -- after a login or reload in a group: list everyone and tell them mine
        C_Timer.After(5, function()
            if sharing() then
                if listening() then
                    FF.Send("D", "Q", "GROUP")
                    seedRoster()
                    M.ReadBuffs()
                end
                announceHave()
                M.Refresh()
            end
        end)
    end)
    FF.On("FF_ZONE", function()
        listenCasts()
        if listening() then
            FF.Send("D", "Q", "GROUP")
            seedRoster()
        end
        M.Refresh()
    end)
    -- My utility totems changed (put down, replaced, run out or destroyed):
    -- record them and tell the group about each one that moved
    local function totemUpdate()
        local t = ownTotems()
        myKey = myKey or FF.UnitKey("player")
        if not t or not myKey then
            return -- secret right now: after combat announceHave catches up
        end
        local me, now, spells = members[slot(myKey)], GetTime(), {}
        for name in pairs(TOTEM_STATE) do
            if tracked[name] and known(name) then
                local left = math.floor((t[name] or 0) + 0.5)
                spells[name] = left
                local was = me and me.spells[name]
                if not was or math.abs(math.max(was, now) - (now + left)) > 2 then
                    sendUse(name, left)
                end
            end
        end
        if next(spells) then
            record(myKey, FF.UnitIdentity("player"), spells, nil, "player")
            M.Refresh()
        end
    end

    -- I cast a totem: read the slots, or if they're secret assume the full
    -- duration and that it replaced my totem of the same element
    local function ownTotemCast(name)
        C_Timer.After(0.3, function()
            if ownTotems() then
                totemUpdate()
                return
            end
            myKey = myKey or FF.UnitKey("player")
            if not myKey then
                return
            end
            endElement(members[slot(myKey)], name, GetTime())
            if TOTEM_STATE[name] and tracked[name] then
                record(myKey, FF.UnitIdentity("player"), { [name] = tracked[name] }, nil, "player")
                sendUse(name, tracked[name])
            end
            M.Refresh()
        end)
    end

    -- A cooldown of mine ended sooner than I told the group (a reset, or a
    -- talent we don't know about): say so, also in combat
    local readyTimer
    local function checkReady()
        readyTimer = nil
        myKey = myKey or FF.UnitKey("player")
        local me, now, hit = myKey and members[slot(myKey)], GetTime(), false
        for name, ready in pairs(me and me.spells or {}) do
            if ready > now + 3 and tracked[name] and not TOTEM_STATE[name] and name ~= "Soulstone Resurrection"
                and now - (castAt[name] or 0) > 3 and known(name) and FF.SpellReady(mySpell(name)) then
                me.spells[name] = now
                me.lastOn[name] = nil
                sendUse(name, 0)
                hit = true
            end
        end
        if hit then
            M.Refresh()
        end
    end

    -- A cooldown of mine started without a cast of that spell: Reincarnation,
    -- or one that shares its cooldown with what I just cast. Whether it's only
    -- the global cooldown can be trusted during this event.
    local lastTracked -- { spell, time }
    local function checkStarted()
        local now = GetTime()
        local near = lastTracked and now - lastTracked[2] < 2 and lastTracked[1]
        myKey = myKey or FF.UnitKey("player")
        local me = myKey and members[slot(myKey)]
        if not me then
            return
        end
        for name, ready in pairs(me.spells) do
            if ready <= now and tracked[name] and not TOTEM_STATE[name] and name ~= near and name ~= "Soulstone Resurrection"
                and (near or name == "Reincarnation") and known(name) then
                local cd = C_Spell.GetSpellCooldown(mySpell(name))
                if cd and readable(cd.isActive) and readable(cd.isOnGCD) and cd.isActive == true and cd.isOnGCD == false then
                    local _, _, hidden = FF.SpellCooldown(mySpell(name))
                    local left = not hidden and remaining(name) or 0
                    if left <= 0 then
                        left = name == "Reincarnation" and myCd(name, tracked[name]) or myCd(near, tracked[near])
                    end
                    castAt[name] = now
                    record(myKey, FF.UnitIdentity("player"), { [name] = left }, nil, "player")
                    sendUse(name, left)
                    M.Refresh()
                end
            end
        end
    end

    casts:SetScript("OnEvent", function(_, event, _, a2, a3, a4)
        if event == "SPELL_UPDATE_COOLDOWN" then
            checkStarted()
            readyTimer = readyTimer or C_Timer.NewTimer(1, checkReady)
            return
        end
        if event == "PLAYER_TOTEM_UPDATE" then
            totemUpdate()
            return
        elseif event == "PLAYER_REGEN_ENABLED" then
            -- casts during a restricted fight never reached us: tell the group
            -- whatever changed now that our cooldowns are readable again
            C_Timer.After(1 + math.random() * 2, function()
                if sharing() then
                    announceHave(not M.tellAll)
                    M.tellAll = nil
                    M.ReadBuffs()
                    M.Refresh()
                end
            end)
            return
        elseif event == "UNIT_SPELLCAST_SENT" then
            local target, spell = a2, a4
            local n = readable(spell) and spellName(spell)
            if n and readable(n) and tracked[n] then
                sentTo[n] = readable(target) and target ~= "" and target or nil
                sentAt[n] = GetTime()
            end
            return
        end
        local spellID = a3
        if not readable(spellID) then
            return
        end
        local name = spellName(spellID)
        if not name or not readable(name) then
            return
        end
        if ELEMENT[name] then
            ownTotemCast(name)
        end
        if not tracked[name] or TOTEM_STATE[name] then
            return
        end
        castAt[name] = GetTime()
        lastTracked = { name, GetTime() }
        C_Timer.After(0.2, function()
            local start, duration, hidden = FF.SpellCooldown(mySpell(name))
            local rem = not hidden and start and duration > 1.5 and math.max(0, start + duration - GetTime()) or 0
            if rem <= 0 then
                rem = myCd(name, tracked[name]) -- secret in combat: my talented time
            elseif name ~= "Soulstone Resurrection" then
                M.realCd[name] = math.floor(duration + 0.5)
            end
            myKey = myKey or FF.UnitKey("player")
            local target = sentTo[name]
            sentTo[name] = nil
            target = target and target:match("^[^%-]+") -- drop the realm
            record(myKey, FF.UnitIdentity("player"), { [name] = rem }, { [name] = target }, "player")
            sendUse(name, rem, target)
            M.Refresh()
        end)
    end)

    local wasInGroup = false
    local rosterTimer
    FF.On("GROUP_ROSTER_UPDATE", function()
        listenCasts()
        if rosterTimer then
            rosterTimer:Cancel()
        end
        rosterTimer = C_Timer.NewTimer(2, function()
            rosterTimer = nil
            local inGroup = IsInGroup()
            -- prune people who left
            local present = {}
            for _, u in ipairs(FF.GroupUnits()) do
                local k = FF.UnitKey(u)
                if k then
                    present[slot(k)] = true
                end
            end
            local mine = FF.UnitKey("player")
            mine = mine and slot(mine)
            for s, m in pairs(members) do
                if not present[s] and s ~= mine then
                    m.leftAt = GetTime()
                    M.gone[s], members[s] = m, nil
                end
            end
            for s, m in pairs(M.gone) do
                if GetTime() - (m.leftAt or 0) > 3600 then
                    M.gone[s] = nil
                end
            end
            local on = listening()
            if on and inGroup and not wasInGroup then
                FF.Send("D", "Q", "GROUP")
            end
            if sharing() then
                announceHave()
            end
            if on and inGroup then
                seedRoster()
            end
            wasInGroup = inGroup
            M.Refresh()
        end)
    end)

    ---------------------------------------------------------------------------
    -- Window
    ---------------------------------------------------------------------------
    local win

    -- Test mode: a made-up group kept in its own table (never in `members`,
    -- never sent anywhere), shown instead of the real data until it's cleared
    -- (second press) or after TEST_SECONDS.
    local TEST_SECONDS = 30
    local TEST_GROUP = {
        { "Oakhorn", "DRUID", { "Rebirth", "Innervate", "Tranquility", "Challenging Roar" } },
        { "Leafsong", "DRUID", { "Rebirth", "Innervate", "Tranquility" }, nil, true }, -- no add-on: "Ready?"
        { "Stormcall", "SHAMAN", { "Reincarnation", "Mana Tide Totem", "Tremor Totem", "Poison Cleansing Totem",
            "Grounding Totem" } },
        { "Tidecaller", "SHAMAN", { "Reincarnation", "Mana Tide Totem", "Tremor Totem", "Disease Cleansing Totem",
            "Nature Resistance Totem" } },
        { "Lightwell", "PRIEST", { "Power Infusion", "Fear Ward", "Contingency Plan", "Divine Grace", "Silence" }, "Dead" },
        { "Brightvow", "PALADIN", { "Divine Intervention", "Lay on Hands", "Blessing of Protection", "Divine Shield", "Templar's Bulwark",
            "Hammer of Justice" } },
        { "Felspark", "WARLOCK", { "Soulstone Resurrection" } },
        { "Quickblade", "ROGUE", { "Kidney Shot" } },
        { "Ironwall", "WARRIOR", { "Shield Wall", "Last Stand", "Challenging Shout", "Recklessness", "Retaliation" } },
        { "Frostweave", "MAGE", { "Ice Block", "Evocation", "Counterspell" }, "Offline" },
    }
    local testMembers, testTimer

    -- what the displays show
    local function data()
        return testMembers or members
    end

    local function fillTest()
        local now, n = GetTime(), 0
        testMembers = {}
        for _, p in ipairs(TEST_GROUP) do
            local m = { key = "test:" .. p[1], name = p[1], class = p[2], test = true, spells = {}, total = {}, lastOn = {}, cd = {},
                away = p[4], guess = p[5] }
            for _, spell in ipairs(p[3]) do
                local cd = tracked[spell]
                if cd then
                    n = n + 1
                    m.total[spell] = cd
                    if n % 2 == 0 then
                        -- on cooldown: somewhere between 5% and 90% of it left
                        m.spells[spell] = now + math.floor(cd * (0.05 + math.random() * 0.85))
                        if n % 4 == 0 then
                            m.lastOn[spell] = TEST_GROUP[math.random(#TEST_GROUP)][1]
                        end
                    else
                        m.spells[spell] = now
                    end
                end
            end
            testMembers[m.key] = m
        end
    end

    local function stopTest()
        if testTimer then
            testTimer:Cancel()
            testTimer = nil
        end
        if testMembers then
            testMembers = nil
            M.Refresh()
        end
    end

    -- Test button / "/ff cd test": on, or off again if it's already on
    function M.Test()
        if testMembers then
            stopTest()
            FF.print("Raid cooldowns test cleared.")
            return
        end
        if not (db.show or db.btnShow) then
            FF.print("Turn on the cooldown bars or buttons first, then press Test.")
            return
        end
        fillTest()
        testTimer = C_Timer.NewTimer(TEST_SECONDS, function()
            testTimer = nil
            stopTest()
        end)
        FF.print(("Raid cooldowns test: made-up entries for %d seconds (press Test again to clear). Nothing is sent."):format(TEST_SECONDS))
        M.Refresh()
    end
    M.Preview = M.Test -- the Preview button at the top of the settings page

    -- Sorting (MRT-style rules). Keys compared in order; ties fall through.
    local SORTS = {
        { "spellReady", "Spell > time left > player", { "spell", "left", "name" } },
        { "spell", "Spell > player", { "spell", "name" } },
        { "player", "Player > spell", { "name", "spell" } },
        { "classSpell", "Class > spell > player", { "class", "spell", "name" } },
        { "classPlayer", "Class > player > spell", { "class", "name", "spell" } },
        { "ready", "Time left > spell > player", { "left", "spell", "name" } },
    }
    local KEYS = {
        spell = function(e) return rank[e.spell] or 999 end,
        name = function(e) return e.m.name or "" end,
        class = function(e) return e.m.class or "" end,
        left = function(e) return e.left end,
    }
    local function sortEntries(list)
        local keys = SORTS[1][3]
        for _, s in ipairs(SORTS) do
            if s[1] == db.sortBy then
                keys = s[3]
            end
        end
        table.sort(list, function(a, b)
            if db.readyFirst and (a.left > 0) ~= (b.left > 0) then
                return a.left == 0 -- usable cooldowns first, kept above any reverse
            end
            for _, k in ipairs(keys) do
                local x, y = KEYS[k](a), KEYS[k](b)
                if x ~= y then
                    if db.reverse then
                        return x > y
                    end
                    return x < y
                end
            end
            return false
        end)
    end

    -- Row clicks: whisper the player to use it, or (shift) call it in group chat
    local function callCooldown(d, button)
        if button ~= "LeftButton" or not d.spell or not d.who then
            return
        end
        local status = d.left > 0 and not TOTEM_STATE[d.spell] and (" (ready in " .. FF.Clock(d.left) .. ")") or ""
        if d.test then
            -- made-up entry: say what would happen, never send anything
            FF.print(("Test mode - would %s: %s please%s"):format(IsShiftKeyDown() and "ask the group" or ("whisper " .. d.who),
                d.spell, status))
            return
        end
        -- the global SendChatMessage is only a deprecation fallback on Forever
        local send = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
        if not send then
            return
        end
        if IsShiftKeyDown() then
            if IsInGroup() then
                local channel = IsInRaid() and "RAID" or "PARTY"
                pcall(send, ("%s: %s please%s"):format(d.who, d.spell, status), channel)
            end
        else
            pcall(send, ("%s please%s"):format(d.spell, status), "WHISPER", nil, d.who)
            if d.key then
                FF.SendNow("D", ("R%s:%s"):format(d.spell, d.key), "GROUP") -- also as an add-on message
            end
        end
    end

    -- Icons come from spell IDs (works for every class's spells); a name
    -- lookup only finds spells you know, so it's the last resort.
    local IDS = {}
    for _, d in ipairs(DEFAULTS) do
        IDS[d[1]] = d[3]
    end
    local icons = {}
    local function spellIcon(spell)
        if icons[spell] == nil then
            local id = IDS[spell] or db.extraIds[spell]
            local tex = C_Spell.GetSpellTexture(id or spell)
            icons[spell] = tex or false
        end
        return icons[spell] or 134400
    end

    local function visible()
        if not db.locked then
            return db.show -- unlocked to be moved
        end
        if testMembers then
            return db.show
        end
        return db.show and active() and IsInGroup() and next(members) ~= nil
    end

    -- The status text of one cooldown (bars and button tooltips); out = M.Out()
    function M.StateText(m, spell, left, out)
        if TOTEM_STATE[spell] then -- utility totem: down (time left) / not down
            return left > 0 and (FF.Hex(FF.C.good) .. "Down " .. FF.Clock(left) .. "|r")
                or (FF.Hex(FF.C.muted) .. "Not down|r")
        elseif left > 0 then
            return out and (FF.Hex(FF.C.muted) .. FF.Clock(left) .. "|r") or FF.Clock(left)
        elseif out then
            return FF.Hex(FF.C.muted) .. out .. "|r"
        elseif M.Sure(m, spell) then
            return FF.Hex(FF.C.good) .. "Ready|r"
        end
        return FF.Hex(FF.C.warn) .. "Ready?|r"
    end

    local ticking -- something is on cooldown: redraw on the timer
    local function refreshBars()
        if not visible() then
            if win then
                win:Hide()
            end
            return
        end
        if not win then
            win = FF.ListWindow("Cooldowns", "Raid Cooldowns", db.width, db.perColumn * db.columns, true)
            -- default: snug in the top-left corner of the screen
            FF.RestorePosition(win, "Cooldowns", "TOPLEFT", UIParent, "TOPLEFT", 6, -6)
            win.close:Hide() -- it would only be back at the next update
            win.iconFull = true -- spell icon fills the row
            win.dragRows = true -- when unlocked, drag by any row
            win:SetTitleShown(db.showTitle)
            local acc = 0
            win:SetScript("OnUpdate", function(_, dt)
                acc = acc + dt
                if acc > 0.5 then
                    acc = 0
                    if ticking or select(2, M.Away()) ~= win.awaySig then
                        refreshBars()
                    end
                end
            end)
        end
        local rows, now = {}, GetTime()
        local away
        away, win.awaySig = M.Away()
        win.barRight = db.barRight
        win.locked = db.locked
        local wantTitle = db.showTitle or not db.locked
        if win.titleBar:IsShown() ~= wantTitle then
            win:SetTitleShown(wantTitle)
        end
        win.title:SetText(db.locked and "Raid Cooldowns" or "Raid Cooldowns - drag me")
        win:SetGrid(db.perColumn, db.columns, db.width)
        local list = {}
        for _, m in pairs(data()) do
            for spell, ready in pairs(m.spells) do
                if tracked[spell] and not db.off[spell] and (not db.onlyOnCooldown or ready > now)
                    and (not TANK_ONLY[spell] or m.test or isTank(m)) then
                    list[#list + 1] = { m = m, spell = spell, left = math.max(0, ready - now) }
                end
            end
        end
        sortEntries(list)
        ticking = false
        for _, e in ipairs(list) do
            ticking = ticking or e.left > 0
            local frac = math.min(1, e.left / (e.m.total and e.m.total[e.spell] or tracked[e.spell]))
            if e.left <= 0 and e.m.lastOn then
                e.m.lastOn[e.spell] = nil
            end
            local on = db.showLastOn and e.left > 0 and e.m.lastOn and e.m.lastOn[e.spell]
            local nicks = FF.modules.Nicknames
            if on and db.nicknames and nicks and nicks.loaded and nicks.Get then
                on = nicks.Get(on) or on
            end
            local totem = TOTEM_STATE[e.spell]
            local out = M.Out(away, e.m, e.spell)
            local who = db.nicknames and FF.NickOr(e.m.key, e.m.name) or e.m.name
            rows[#rows + 1] = {
                icon = spellIcon(e.spell),
                text = (db.showSpellName and (e.spell .. "  ") or "") .. (out and (FF.Hex(FF.C.muted) .. who .. "|r") or FF.ClassColor(e.m.class, who))
                    .. (on and (FF.Hex(FF.C.muted) .. " > " .. on .. "|r") or ""),
                right = M.StateText(e.m, e.spell, e.left, out),
                dim = out ~= nil, -- dead or offline: greyed out
                -- default: the red drains away as the cooldown comes back
                -- (totems: green, the time the totem has left)
                bar = e.left > 0 and (db.barFills and (1 - frac) or frac) or nil,
                barColor = totem and { 0.2, 0.6, 0.3 } or { 0.8, 0.3, 0.2 },
                spell = e.spell, who = e.m.name, key = e.m.key, left = e.left, test = e.m.test,
                onClick = db.clickCall and callCooldown or nil,
            }
        end
        win:SetRows(rows)
        win:Show()
    end

    ---------------------------------------------------------------------------
    -- Buttons: optional second display, one icon per chosen spell. Swipe and
    -- clock while nobody has it, count of who has it ready, tooltip lists all.
    ---------------------------------------------------------------------------
    local bwin
    local btns = {}
    local btnTicking
    local BTN_GAP = 4

    local function btnVisible()
        if not db.btnLocked then
            return db.btnShow -- unlocked to be moved
        end
        if testMembers then
            return db.btnShow
        end
        return db.btnShow and active() and IsInGroup() and next(members) ~= nil
    end

    local function shownName(m)
        return db.nicknames and FF.NickOr(m.key, m.name) or m.name
    end

    -- Everyone with `spell`: dead and offline players last, ready first (known
    -- before assumed, others before me, so a click never whispers myself while
    -- someone else has it), then soonest back
    local function holders(spell, now, away)
        local list = {}
        local me = myKey or FF.UnitKey("player")
        for _, m in pairs(data()) do
            local ready = m.spells[spell]
            if ready and (not TANK_ONLY[spell] or m.test or isTank(m)) then
                list[#list + 1] = { m = m, left = math.max(0, ready - now), out = M.Out(away, m, spell),
                    sure = M.Sure(m, spell),
                    mine = (not m.test and me and FF.SameChar(m.key, me)) and true or false }
            end
        end
        table.sort(list, function(a, b)
            if (a.out == nil) ~= (b.out == nil) then
                return a.out == nil
            end
            if (a.left > 0) ~= (b.left > 0) then
                return a.left == 0
            end
            if a.left ~= b.left then
                return a.left < b.left
            end
            if a.sure ~= b.sure then
                return a.sure
            end
            if a.mine ~= b.mine then
                return b.mine
            end
            return (a.m.name or "") < (b.m.name or "")
        end)
        return list
    end

    local function btnTip(b)
        local d = b.data
        if not d then
            return
        end
        local lines = {}
        for _, h in ipairs(d.list) do
            local name = shownName(h.m)
            lines[#lines + 1] = { text = (h.out and (FF.Hex(FF.C.muted) .. name .. "|r") or FF.ClassColor(h.m.class, name))
                .. "  " .. M.StateText(h.m, d.spell, h.left, h.out) }
        end
        if #lines == 0 then
            lines[1] = { text = FF.Hex(FF.C.muted) .. "Nobody in the group has it|r" }
        end
        FF.TipRich(b, d.spell, lines)
    end

    local function saveBtnPos()
        bwin:StopMovingOrSizing()
        FF.SavePosition(bwin, "CDButtons")
    end

    local function startBtnMove()
        if not db.btnLocked then
            bwin:StartMoving()
        end
    end

    local function makeBtn()
        local b = CreateFrame("Button", nil, bwin)
        b:RegisterForClicks("LeftButtonUp")
        b:RegisterForDrag("LeftButton")
        b:SetScript("OnDragStart", startBtnMove)
        b:SetScript("OnDragStop", saveBtnPos)
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetPoint("TOP")
        b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        b.bg = b:CreateTexture(nil, "BACKGROUND")
        b.bg:SetPoint("TOPLEFT", b.icon, "TOPLEFT", -1, 1)
        b.bg:SetPoint("BOTTOMRIGHT", b.icon, "BOTTOMRIGHT", 1, -1)
        b.bg:SetColorTexture(0, 0, 0, 0.7)
        b.cd = CreateFrame("Cooldown", nil, b, "CooldownFrameTemplate")
        b.cd:SetAllPoints(b.icon)
        b.cd:SetDrawEdge(false)
        b.cd:SetHideCountdownNumbers(true) -- our own clock, same as the bars
        local over = CreateFrame("Frame", nil, b) -- text above the swipe
        over:SetAllPoints(b.icon)
        over:SetFrameLevel(b.cd:GetFrameLevel() + 2)
        b.timer = over:CreateFontString(nil, "OVERLAY")
        b.timer:SetPoint("CENTER", 0, 0)
        b.count = over:CreateFontString(nil, "OVERLAY")
        b.count:SetPoint("BOTTOMRIGHT", -1, 2)
        b.label = FF.Text(b, "small")
        b.label:SetPoint("TOP", b.icon, "BOTTOM", 0, -1)
        b.label:SetWordWrap(false)
        local hl = b:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints(b.icon)
        hl:SetColorTexture(1, 1, 1, 0.12)
        b:SetScript("OnEnter", btnTip)
        b:SetScript("OnLeave", FF.HideTip)
        b:SetScript("OnClick", function(self, button)
            if self.data and db.btnClick then
                callCooldown(self.data, button)
            end
        end)
        return b
    end

    local refreshButtons
    local function ensureBtnWin()
        if bwin then
            return bwin
        end
        bwin = CreateFrame("Frame", "FreshFixesCDButtons", UIParent)
        bwin:SetSize(100, 40)
        bwin:SetClampedToScreen(true)
        bwin:SetMovable(true)
        bwin:RegisterForDrag("LeftButton")
        bwin:SetScript("OnDragStart", startBtnMove)
        bwin:SetScript("OnDragStop", saveBtnPos)
        FF.RestorePosition(bwin, "CDButtons", "CENTER", 0, 0)
        bwin.shade = bwin:CreateTexture(nil, "BACKGROUND", nil, -8) -- only while unlocked
        bwin.shade:SetPoint("TOPLEFT", -2, 2)
        bwin.shade:SetPoint("BOTTOMRIGHT", 2, -2)
        bwin.shade:SetColorTexture(0, 0, 0, 0.4)
        bwin.hint = FF.Text(bwin, "small")
        bwin.hint:SetPoint("BOTTOMLEFT", bwin, "TOPLEFT", 0, 4)
        bwin.hint:SetText("Cooldown Buttons - drag me")
        local acc = 0
        bwin:SetScript("OnUpdate", function(_, dt)
            acc = acc + dt
            if acc > 0.5 then
                acc = 0
                if btnTicking or select(2, M.Away()) ~= bwin.awaySig then
                    refreshButtons()
                end
            end
        end)
        return bwin
    end

    refreshButtons = function()
        if not btnVisible() then
            btnTicking = false
            if bwin then
                bwin:Hide()
            end
            return
        end
        ensureBtnWin()
        local now, away = GetTime(), nil
        away, bwin.awaySig = M.Away()
        local size = math.max(16, tonumber(db.btnSize) or 36)
        local per = math.max(1, tonumber(db.btnPerRow) or 6)
        local labelH = db.btnNames and 12 or 0
        local cellW, cellH = size + BTN_GAP, size + labelH + BTN_GAP
        local shown = {}
        for _, spell in ipairs(order) do
            if db.btnSpells[spell] then
                local list = holders(spell, now, away)
                if db.btnMode == "individual" and #list > 0 then
                    for _, h in ipairs(list) do -- one button per player with it
                        shown[#shown + 1] = { spell = spell, list = { h } }
                    end
                -- unlocked: every chosen spell, so the full layout can be placed
                elseif #list > 0 or not db.btnLocked then
                    shown[#shown + 1] = { spell = spell, list = list }
                end
            end
        end
        local unlocked = not db.btnLocked
        bwin:EnableMouse(unlocked)
        bwin.shade:SetShown(unlocked)
        bwin.hint:SetShown(unlocked)
        if #shown == 0 and not unlocked then
            btnTicking = false
            bwin:Hide()
            return
        end
        btnTicking = false
        local timerFont, countFont = math.max(9, math.floor(size * 0.34)), math.max(9, math.floor(size * 0.36))
        for i, s in ipairs(shown) do
            local b = btns[i] or makeBtn()
            btns[i] = b
            local along, across = (i - 1) % per, math.floor((i - 1) / per)
            local col, row = along, across
            if db.btnGrow == "DOWN" then
                col, row = across, along
            end
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", col * cellW, -row * cellH)
            b:SetSize(size, size + labelH)
            b.icon:SetSize(size, size)
            b.icon:SetTexture(spellIcon(s.spell))
            if b.fontSize ~= size then
                b.timer:SetFont(FF.FONT, timerFont, "OUTLINE")
                b.count:SetFont(FF.FONT, countFont, "OUTLINE")
                b.fontSize = size
            end
            b.label:SetWidth(size + BTN_GAP)
            local list, ready, down, best = s.list, 0, 0, nil
            for _, h in ipairs(list) do
                if h.left <= 0 then
                    ready = ready + (h.out and 0 or 1) -- the dead and offline can't use it
                else
                    btnTicking = true
                    down = down + 1
                    if not best or h.left > best.left then
                        best = h
                    end
                end
            end
            local first = list[1]
            local totem = TOTEM_STATE[s.spell]
            b.cd:SetReverse(totem and true or false)
            if totem then
                -- utility totem: lit with the longest time left while any
                -- shaman has it down (count = how many), dim while nobody does
                if best then
                    local total = best.m.total and best.m.total[s.spell] or tracked[s.spell]
                    local start = best.m.spells[s.spell] - total
                    if b.cdStart ~= start or b.cdDur ~= total then
                        b.cd:SetCooldown(start, total)
                        b.cdStart, b.cdDur = start, total
                    end
                    b.timer:SetText(FF.Clock(best.left))
                elseif b.cdStart then
                    b.cd:Clear()
                    b.cdStart, b.cdDur = nil, nil
                    b.timer:SetText("")
                else
                    b.timer:SetText("")
                end
                b.icon:SetDesaturated(not best)
                b.icon:SetAlpha(best and 1 or (first and 0.6 or 0.35))
                b.count:SetText(down > 1 and tostring(down) or "")
            elseif first and ready == 0 and first.left > 0 then
                -- nobody has it: dim, swipe and clock to whoever gets it back first
                local total = first.m.total and first.m.total[s.spell] or tracked[s.spell]
                local start = first.m.spells[s.spell] - total
                if b.cdStart ~= start or b.cdDur ~= total then
                    b.cd:SetCooldown(start, total)
                    b.cdStart, b.cdDur = start, total
                end
                b.icon:SetDesaturated(true)
                b.icon:SetAlpha(0.6)
                b.timer:SetText(FF.Clock(first.left))
                b.count:SetText("")
            else
                if b.cdStart then
                    b.cd:Clear()
                    b.cdStart, b.cdDur = nil, nil
                end
                b.icon:SetDesaturated(ready == 0) -- nobody has it, or only the dead and offline
                b.icon:SetAlpha(ready > 0 and 1 or (first and 0.6 or 0.35))
                b.timer:SetText("")
                b.count:SetText(ready > 0 and db.btnMode ~= "individual" and tostring(ready) or "")
            end
            if db.btnNames and totem then
                b.label:SetText(best and FF.ClassColor(best.m.class, shownName(best.m))
                    or (FF.Hex(FF.C.muted) .. "Not down|r"))
            elseif db.btnNames and first then
                b.label:SetText(ready > 0 and FF.ClassColor(first.m.class, shownName(first.m))
                    or (FF.Hex(FF.C.muted) .. shownName(first.m) .. "|r"))
            else
                b.label:SetText("")
            end
            b.label:SetShown(db.btnNames and true or false)
            b.data = { spell = s.spell, list = list, who = first and first.m.name, left = first and first.left or 0,
                test = first and first.m.test }
            b:Show()
            if b:IsMouseOver() then
                btnTip(b) -- keep an open tooltip current
            end
        end
        for i = #shown + 1, #btns do
            btns[i]:Hide()
            btns[i].data = nil
        end
        local n = math.max(1, #shown)
        local along, across = math.min(n, per), math.ceil(n / per)
        local cols, rows = along, across
        if db.btnGrow == "DOWN" then
            cols, rows = across, along
        end
        bwin:SetSize(math.max(size, cols * cellW - BTN_GAP), math.max(size, rows * cellH - BTN_GAP))
        bwin:Show()
    end

    function M.Refresh()
        refreshBars()
        refreshButtons()
    end

    ---------------------------------------------------------------------------
    -- Highlight on request: whisper ("<Spell> please") borders the requester's
    -- raid frame (glow style: solid / dotted / soft / off) and optionally shows
    -- a movable centre popup with the spell icon.
    ---------------------------------------------------------------------------
    local C = FF.C
    local pool, lit = {}, {} -- released overlays; lit[senderKey] = { frames = {}, spell, timer }
    local GLOW_STYLES = {
        { "solid", "Solid border" },
        { "dotted", "Dotted border" },
        { "soft", "Soft glow only" },
        { "off", "No frame glow" },
    }

    local function partTex(o, i)
        o.parts = o.parts or {}
        local t = o.parts[i]
        if not t then
            t = o:CreateTexture(nil, "OVERLAY", nil, 7)
            o.parts[i] = t
        end
        t:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 1)
        t:Show()
        return t
    end

    local function layoutOverlay(o)
        local style = db.reqGlow or "solid"
        local w, h = o:GetWidth(), o:GetHeight()
        if o.parts then
            for _, t in ipairs(o.parts) do t:Hide() end
        end
        if o.glow then
            if style == "off" then
                o.glow:Hide()
            else
                o.glow:Show()
                o.glow:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], style == "soft" and 0.28 or 0.12)
            end
        end
        -- the requested spell's icon in the middle of their frame
        if o.icon then
            local show = db.reqFrameIcon and o.spell and w >= 8 and h >= 8
            o.icon:SetShown(show and true or false)
            if show then
                local sz = math.floor(math.min(h * 0.7, w * 0.7, 40))
                o.icon:SetSize(sz, sz)
                o.icon:SetTexture(spellIcon(o.spell))
            end
        end
        if style == "off" or style == "soft" or w < 4 or h < 4 then return end
        local i = 0
        local function edge(x, y, ew, eh)
            i = i + 1
            local t = partTex(o, i)
            t:ClearAllPoints()
            t:SetPoint("TOPLEFT", o, "TOPLEFT", x, -y)
            t:SetSize(ew, eh)
        end
        if style == "dotted" then
            local dash, gap, th = 5, 4, 2
            local x = 0
            while x < w do
                local dw = math.min(dash, w - x)
                edge(x, 0, dw, th)
                edge(x, h - th, dw, th)
                x = x + dash + gap
            end
            local y = dash
            while y < h - th do
                local dh = math.min(dash, h - th - y)
                edge(0, y, th, dh)
                edge(w - th, y, th, dh)
                y = y + dash + gap
            end
        else -- solid
            local th = 2
            edge(0, 0, w, th)
            edge(0, h - th, w, th)
            edge(0, 0, th, h)
            edge(w - th, 0, th, h)
        end
    end

    local function makeOverlay()
        local o = CreateFrame("Frame", nil, UIParent)
        o:Hide()
        o.parts = {}
        o.glow = o:CreateTexture(nil, "OVERLAY", nil, 6)
        o.glow:SetAllPoints()
        o.glow:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.12)
        local ag = o:CreateAnimationGroup()
        ag:SetLooping("BOUNCE")
        local a = ag:CreateAnimation("Alpha")
        a:SetFromAlpha(1)
        a:SetToAlpha(0.35)
        a:SetDuration(0.5)
        o.pulse = ag
        o.icon = o:CreateTexture(nil, "OVERLAY", nil, 7)
        o.icon:SetPoint("CENTER")
        o.icon:SetTexCoord(0.1, 0.9, 0.1, 0.9)
        o.icon:Hide()
        o:SetScript("OnSizeChanged", layoutOverlay)
        return o
    end

    -- Centre-screen request warning: who wants which cooldown. Unlock it to
    -- drag it anywhere; the position is saved.
    local reqPopup, pendingSpell

    local function hideReqPopup()
        pendingSpell = nil
        if reqPopup then
            if reqPopup.timer then
                reqPopup.timer:Cancel()
                reqPopup.timer = nil
            end
            if not reqPopup.unlocked then
                reqPopup:Hide()
            end
        end
    end

    local function ensureReqPopup()
        if reqPopup then
            return reqPopup
        end
        local f = CreateFrame("Frame", "FreshFixesCDRequest", UIParent)
        f:SetFrameStrata("DIALOG")
        f:SetClampedToScreen(true)
        f:SetMovable(true)
        f:EnableMouse(false)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", function(self)
            self:StopMovingOrSizing()
            FF.SavePosition(self, "CDRequest")
        end)
        FF.RestorePosition(f, "CDRequest", "CENTER", 0, 120)
        f.shade = f:CreateTexture(nil, "BACKGROUND") -- only while unlocked
        f.shade:SetAllPoints()
        f.shade:SetColorTexture(0, 0, 0, 0.5)
        f.shade:Hide()
        f.icon = f:CreateTexture(nil, "ARTWORK")
        f.icon:SetPoint("LEFT", 0, 0)
        f.icon:SetTexCoord(0.1, 0.9, 0.1, 0.9)
        f.label = FF.Text(f, "normal")
        f.label:SetPoint("LEFT", f.icon, "RIGHT", 10, 0)
        f.label:SetPoint("RIGHT", f, "RIGHT", 0, 0)
        f.label:SetJustifyH("LEFT")
        f.label:SetWordWrap(true)
        f:Hide()
        reqPopup = f
        return f
    end

    local function fillPopup(f, spell, text)
        local size = math.max(24, math.min(96, tonumber(db.reqIconSize) or 48))
        f.icon:SetSize(size, size)
        f.icon:SetTexture(spellIcon(spell))
        -- 6 px bigger than the add-on's normal text
        local face, fsz, flags = FF.Fonts.normal:GetFont()
        if face then
            f.label:SetFont(face, (fsz or 12) + 6, flags)
        end
        f:SetSize(math.max(260, size + 260), math.max(size + 8, 56))
        f.label:SetText(text)
        f:Show()
    end

    local function requestAlert(who, spell, onName)
        if not db.reqAlert or not spell then
            return
        end
        local f = ensureReqPopup()
        if f.timer then
            f.timer:Cancel()
        end
        pendingSpell = spell
        fillPopup(f, spell, ("%s requested\n%s%s"):format(who or "?", spell, onName and (" on " .. onName) or ""))
        f.timer = C_Timer.NewTimer(db.reqDuration or 8, hideReqPopup)
    end

    -- The icon size slider moved while the warning is up
    function M.ResizeRequest()
        if reqPopup and reqPopup:IsShown() then
            local size = math.max(24, math.min(96, tonumber(db.reqIconSize) or 48))
            reqPopup.icon:SetSize(size, size)
            reqPopup:SetSize(math.max(260, size + 260), math.max(size + 8, 56))
        end
    end

    local function toggleReqLock()
        local f = ensureReqPopup()
        f.unlocked = not f.unlocked
        f:EnableMouse(f.unlocked)
        f.shade:SetShown(f.unlocked)
        if f.unlocked then
            fillPopup(f, order[1] or "Innervate", "Request warning\n|cff9b9b9bdrag me, then lock|r")
        else
            hideReqPopup()
        end
    end

    local function release(key)
        local a = lit[key]
        if not a then return end
        if a.timer then a.timer:Cancel() end
        for _, o in ipairs(a.frames) do
            o.pulse:Stop()
            o.spell = nil
            o:Hide()
            o:ClearAllPoints()
            pool[#pool + 1] = o
        end
        lit[key] = nil
    end

    -- Unit frames showing `unit`, from every frame system we know
    -- Raid / party frames showing `unit` (Blizzard, EllesmereUI, Grid2, ElvUI)
    local function framesFor(unit)
        return FF.FramesForUnit(unit, FF.GroupUnitFrames())
    end

    local castWatch = CreateFrame("Frame")
    local function watchCasts()
        if next(lit) or (reqPopup and reqPopup:IsShown()) then
            castWatch:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
        else
            castWatch:UnregisterAllEvents()
        end
    end
    castWatch:SetScript("OnEvent", function(_, _, _, _, spellID)
        if not readable(spellID) then return end
        local n = spellName(spellID)
        if not n or not readable(n) then return end
        for key, a in pairs(lit) do
            if a.spell == n then release(key) end
        end
        if pendingSpell == n then
            hideReqPopup()
        end
        watchCasts()
    end)

    function M.Highlight(unit, key, spell)
        release(key) -- a new request replaces this sender's old one
        if (db.reqGlow or "solid") == "off" and not db.reqFrameIcon then
            lit[key] = { frames = {}, spell = spell }
            lit[key].timer = C_Timer.NewTimer(db.reqDuration or 8, function()
                release(key)
                watchCasts()
            end)
            watchCasts()
            return 0
        end
        local frames = framesFor(unit)
        local a = { frames = {}, spell = spell }
        for _, f in ipairs(frames) do
            local o = table.remove(pool) or makeOverlay()
            o:SetFrameStrata(f:GetFrameStrata())
            o:SetFrameLevel(math.min(10000, f:GetFrameLevel() + 20))
            o:ClearAllPoints()
            o:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
            o:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0)
            o.spell = spell
            o:Show()
            layoutOverlay(o)
            if (db.reqGlow or "solid") ~= "off" then
                o.pulse:Play()
            end
            a.frames[#a.frames + 1] = o
        end
        lit[key] = a
        a.timer = C_Timer.NewTimer(db.reqDuration or 8, function()
            release(key)
            watchCasts()
        end)
        watchCasts()
        return #a.frames
    end

    -- A spell ID from a chat link to the name we track it under
    local function trackedNameForId(id)
        for name, ids in pairs(RANKS) do
            for _, x in ipairs(ids) do
                if x == id then return name end
            end
        end
        for name, x in pairs(db.extraIds) do
            if x == id then return name end
        end
        local ok, name = pcall(C_Spell.GetSpellName, id)
        if ok and readable(name) and type(name) == "string" then return name end
    end

    -- Ours: "<Spell> please" or "<Spell> please (ready in 1:23)" / "(ready in 1h02m)".
    -- CDR's: "Please use <spell link or name> on me", "... on <Name Realm>"
    -- (a request for someone else) or "Please use <totem>".
    -- Returns the spell and, for a request for someone else, their name.
    local function parseRequest(text)
        local spell = text:match("^(.-) please$") or text:match("^(.-) please %(ready in [%dhm:]+%)$")
        if spell then
            return spell
        end
        local body = text:match("^Please use (.+)$")
        if not body then
            return
        end
        -- a spell link becomes the name we track it under
        body = body:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
            :gsub("|Hspell:(%d+)[^|]*|h%[(.-)%]|h", function(id, name)
                return trackedNameForId(tonumber(id)) or name
            end)
        if tracked[body] then
            return body -- "Lay on Hands" has an " on " of its own
        end
        local payload, target = body:match("^(.+) on (.-)$")
        if target == "me" then
            target = nil
        end
        return payload or body, target
    end

    -- A group member from a name as CDR writes it ("Name" or "Name Realm")
    local function unitByName(name)
        local first = name and name:match("^(%S+)")
        if not first then return end
        for _, u in ipairs(FF.GroupUnits()) do
            local n = UnitName(u)
            if readable(n) and n == first then return u end
        end
    end

    local function wantRequests()
        return db.reqHighlight or db.reqAlert
    end

    -- Someone asked for `spell` and it isn't ready: whisper them the time left,
    -- and tell the group again, since their window must have it wrong
    local repliedAt = {}
    function M.ReplyBusy(spell, unit, ask, left)
        if not db.reqReply or left < 1 or (repliedAt[ask] and GetTime() - repliedAt[ask] < 10) then
            return
        end
        repliedAt[ask] = GetTime()
        sendUse(spell, left)
        local name, realm = UnitName(unit)
        local send = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
        if not send or not (readable(name) and readable(realm)) or not name or (inFight and lockedDown()) then
            return -- whispers are blocked in boss fights
        end
        if realm and realm ~= "" then
            name = name .. "-" .. realm
        end
        pcall(send, ("%s: ready in %s"):format(spell, FF.Clock(left)), "WHISPER", nil, name)
    end

    -- saidBusy: the request itself said it's on cooldown
    local lastAsk = {} -- [sender .. spell] = time; a click arrives as whisper and add-on message
    local function request(spell, key, who, forName, saidBusy)
        if not wantRequests() or not tracked[spell] or not known(spell) then return end -- only my tracked spells
        local unit = key and FF.UnitByKey(key)
        if not unit or UnitIsUnit(unit, "player") then return end -- must be in my group
        local ask = FF.BareKey(key) .. spell
        if lastAsk[ask] and GetTime() - lastAsk[ask] < 2 then return end
        lastAsk[ask] = GetTime()
        if db.nicknames then
            who = FF.NickOr(key, who) or who
        end
        -- a request for someone else (CDR) highlights their frame
        local forUnit = forName and unitByName(forName)
        -- Nothing at all when I cannot use it: my own cooldown is the truth
        -- when it can be read. If it is hidden (boss fights), trust the
        -- "(ready in ...)" our request whisper adds when the requester sees it on cooldown.
        local onCd, left = false, nil
        if not TOTEM_STATE[spell] then
            left = remaining(spell)
            if left ~= nil then
                onCd = left > 0
            else
                onCd = saidBusy
            end
        end
        if onCd then
            if left and not saidBusy then -- saidBusy: they can see the time already
                M.ReplyBusy(spell, unit, ask, left)
            end
            return
        end
        FF.PlaySound(db.reqSound)
        if db.reqHighlight then
            M.Highlight(forUnit or unit, key, spell)
        end
        requestAlert(who, spell, forName and (forUnit and UnitName(forUnit) or forName))
        watchCasts()
    end

    local function onRequest(text, sender)
        if not (readable(text) and readable(sender)) or type(text) ~= "string" then return end
        local spell, forName = parseRequest(text)
        local key = spell and FF.Key(sender)
        if not key then return end
        local who = Ambiguate and Ambiguate(sender, "short") or sender:match("^([^-]+)") or sender
        request(spell, FF.CanonicalKey(key), who, forName, text:match(" please %(ready in [%dhm:]+%)$") ~= nil)
    end

    function M.Requested(spell, key)
        local unit = FF.UnitByKey(key)
        local who = unit and UnitName(unit)
        if who and readable(who) then
            request(spell, key, who)
        end
    end

    -- A pretend request from yourself for one of your own cooldowns, so you
    -- can see the sound, frame highlight and warning
    local function testRequest()
        if not wantRequests() then
            FF.print("Turn on the request highlight or warning first.")
            return
        end
        local spell
        for _, name in ipairs(order) do
            if myRank(name) and not (db.off and db.off[name]) then
                spell = name
                break
            end
        end
        spell = spell or order[1]
        local key = FF.UnitKey("player") or "player"
        FF.PlaySound(db.reqSound)
        if db.reqHighlight then
            M.Highlight("player", key, spell)
        end
        requestAlert(UnitName("player"), spell)
        watchCasts()
    end

    local function onWhisper(_, text, sender)
        onRequest(text, sender)
    end

    local function applyRequest()
        local on = wantRequests()
        FF.Listen("CHAT_MSG_WHISPER", onWhisper, on and true or false)
        if not db.reqHighlight then
            for key in pairs(lit) do release(key) end
            watchCasts()
        end
        if not db.reqAlert then
            if reqPopup then
                reqPopup.unlocked = nil
                reqPopup:EnableMouse(false)
                reqPopup.shade:Hide()
            end
            hideReqPopup()
        end
    end
    M.ApplyRequest = applyRequest
    FF.On("FF_READY", applyRequest)

    FF.Settings("Cooldowns", function(L)
        -- hovering a spell row shows the game's spell tooltip
        local function spellTip(spell)
            local id = IDS[spell] or db.extraIds[spell]
            return id and { spell = id } or nil
        end
        local function spellLabel(spell)
            return ("%s%s%s)"):format(spell, TOTEM_STATE[spell] and " (lasts " or "  (", FF.Clock(tracked[spell]))
        end
        L:Header("Visibility")
        L:Where("Where to show", db.where, { width = 220, dep = function() return db.show or db.btnShow end, onChange = M.Wake,
            tip = "Tick where the window and buttons may show. Your group and the place both have to be ticked: with only Raid group and Raid instances ticked, they show in a raid group inside a raid." })

        L:Header("Window")
        L:Toggle("Show the raid cooldown window", db, "show", { onChange = M.Wake, tip = "The list of bars" })
        L:Buttons({ { "Unlock / lock window", function()
            db.locked = not db.locked
            M.Refresh()
        end } }, { dep = function() return db.show end })
        local on = function() return db.show end
        local anyOn = function() return db.show or db.btnShow end
        L:Toggle("Only list spells that are on cooldown", db, "onlyOnCooldown", { dep = on, onChange = M.Refresh })
        L:Toggle("Show spell names", db, "showSpellName", { dep = on, onChange = M.Refresh, tip = "The spell icon is always shown" })
        L:Slider("Column width", db, "width", 100, 300, 10, { dep = on, onChange = M.Refresh })
        L:Slider("Spells per column", db, "perColumn", 1, 40, 1, { dep = on, onChange = M.Refresh })
        L:Slider("Columns", db, "columns", 1, 6, 1, { dep = on, onChange = M.Refresh, tip = "Anything past the last column isn't shown" })

        L:Header("Sorting")
        L:Select("Sort by", db, "sortBy", (function()
            local list = {}
            for _, s in ipairs(SORTS) do
                list[#list + 1] = { s[1], s[2] }
            end
            return list
        end)(), { dep = on, onChange = M.Refresh, width = 220 })
        L:Toggle("Ready cooldowns first", db, "readyFirst", { dep = on, onChange = M.Refresh })
        L:Toggle("Reverse order", db, "reverse", { dep = on, onChange = M.Refresh })

        L:Header("Rows")
        L:Toggle("Bar fills up instead of draining", db, "barFills", { dep = on, onChange = M.Refresh,
            tip = "Off: the red shrinks away as the cooldown comes back" })
        L:Select("Bar starts from", db, "barRight", { { true, "Right side" }, { false, "Left side" } }, { dep = on, onChange = M.Refresh })
        L:Toggle("Show nicknames", db, "nicknames", { dep = function() return anyOn() or wantRequests() end, onChange = M.Refresh,
            tip = "From the Nicknames module. Also on the buttons and in requests." })
        L:Toggle("Show who it was last used on", db, "showLastOn", { dep = on, onChange = M.Refresh,
            tip = "Adds the target of the last cast (from players running Fresh Fixes)" })
        L:Toggle("Click to call cooldowns", db, "clickCall", { dep = on, onChange = M.Refresh,
            tip = "Click a row: whisper that player to use it. Shift-click: ask for it in raid/party chat." })
        L:TitleToggle(db, function() return win end)

        L:Header("Tracked spells")
        L:Desc("Fresh Fixes and ForeverCDs users report their own cooldowns, talents included. Everyone else is listed as \"Ready?\" until you see them cast, at the base cooldown: ready as far as we know. Dead and offline players are greyed out. In boss fights the game blocks those reports: Rebirth, Reincarnation and the big defensives are worked out from what stays visible, the rest shows \"Ready?\" and is corrected right after. Utility totems show whether each shaman has one down and how long it has left. Turn off spells you don't care about.")
        L:Columns(2)
        for _, spell in ipairs(order) do
            L:Toggle(spellLabel(spell), db.off, spell, { invert = true, onChange = M.Refresh,
                icon = spellIcon(spell), tip = spellTip(spell) })
        end

        -- spells you added: one row each with an x to remove it
        local custom = {}
        for name, cd in pairs(db.extra) do
            if cd then
                custom[#custom + 1] = name
            end
        end
        table.sort(custom)
        L:Header("Added spells")
        if #custom == 0 then
            L:Desc("None yet - add one below.")
        end
        for _, name in ipairs(custom) do
            L:Custom(28, function(f, width)
                local t = FF.Text(f)
                t:SetPoint("LEFT", 24, 0)
                t:SetText(("%s  %s(%s)|r"):format(name, FF.Hex(FF.C.muted), FF.Clock(db.extra[name])))
                local x = FF.UI.CloseButton(f, function()
                    FF.Run("cd remove " .. name)
                    FF.RebuildSettings("Cooldowns")
                end)
                x:SetPoint("RIGHT", f, "LEFT", width - 12, 0)
            end)
        end
        db._newSpell = db._newSpell or ""
        db._newCd = db._newCd or ""
        L:Input("Spell name or ID", db, "_newSpell", { width = 200 })
        L:Input("Cooldown (seconds)", db, "_newCd", { width = 80 })
        L:Buttons({ { "Add spell", function()
            local secs = tonumber(db._newCd)
            if db._newSpell == "" or not secs or secs <= 0 then
                FF.print("Type a spell name or ID and its cooldown in seconds.")
                return
            end
            FF.Run(("cd add %s %d"):format(db._newSpell, secs))
            db._newSpell, db._newCd = "", ""
            FF.RebuildSettings("Cooldowns")
        end } })

        L:Header("Buttons")
        L:Desc("A second display, on its own or next to the bars: one icon per spell you pick below, with how many have it ready and a countdown while nobody does. Hover for everyone's status.")
        L:Toggle("Show cooldown buttons", db, "btnShow", { onChange = M.Wake })
        local bon = function() return db.btnShow end
        L:Buttons({ { "Unlock / lock buttons", function()
            db.btnLocked = not db.btnLocked
            M.Refresh()
        end } }, { dep = bon })
        L:Slider("Icon size", db, "btnSize", 20, 64, 2, { dep = bon, onChange = M.Refresh })
        L:Slider("Buttons per row", db, "btnPerRow", 1, 20, 1, { dep = bon, onChange = M.Refresh,
            tip = "Per column when growing vertically" })
        L:Select("Show", db, "btnMode", { { "grouped", "Grouped: one button per spell" },
            { "individual", "Individual: one per player" } }, { dep = bon, onChange = M.Refresh, width = 220,
            tip = "Grouped: one button per spell with how many have it ready. Individual: a button for each player's cooldown." })
        L:Select("Grow", db, "btnGrow", { { "RIGHT", "Horizontally" }, { "DOWN", "Vertically" } }, { dep = bon, onChange = M.Refresh })
        L:Toggle("Show who has it", db, "btnNames", { dep = bon, onChange = M.Refresh,
            tip = "Name under the icon: the first player with it ready, or (grey) whoever gets it back first" })
        L:Toggle("Click to call cooldowns", db, "btnClick", { dep = bon, onChange = M.Refresh,
            tip = "Click a button: whisper the first player with it ready. Shift-click: ask for it in raid/party chat." })
        L:Desc("Spells with a button (separate from the bars' list above):")
        L:Columns(2)
        for _, spell in ipairs(order) do
            L:Toggle(spellLabel(spell), db.btnSpells, spell, { dep = bon, onChange = M.Refresh,
                icon = spellIcon(spell), tip = spellTip(spell) })
        end

        L:Header("Requests")
        L:Toggle("Highlight on raid cooldown request", db, "reqHighlight", { onChange = M.ApplyRequest,
            tip = "When someone clicks your cooldown in their window, puts a border on their raid frame and plays a sound. Nothing happens while that cooldown isn't ready." })
        local hl = function() return db.reqHighlight end
        L:Select("Frame glow style", db, "reqGlow", GLOW_STYLES, { dep = hl, width = 180,
            tip = "Border drawn over the requester's raid/party frame" })
        L:Toggle("Spell icon on their raid frame", db, "reqFrameIcon", { dep = hl,
            tip = "The requested cooldown's icon in the middle of the requester's raid/party frame" })
        L:Toggle("Raid warning on request", db, "reqAlert", { onChange = M.ApplyRequest,
            tip = "Centre-screen popup with the spell icon: who requested which cooldown" })
        local alert = function() return db.reqAlert end
        L:Slider("Warning icon size", db, "reqIconSize", 24, 96, 4, { dep = alert, onChange = M.ResizeRequest,
            tip = "Pixel size of the spell icon on the request popup" })
        L:Buttons({ { "Unlock / lock warning", toggleReqLock, "Shows the warning so you can drag it where you want it" } }, { dep = alert })
        L:Buttons({ { "Test request", testRequest,
            "A pretend request from you for one of your own cooldowns: sound, your raid frame highlighted and the warning" } },
            { dep = function() return wantRequests() end })
        local req = function() return wantRequests() end
        L:Toggle("Reply with the time left", db, "reqReply", { dep = req,
            tip = "When someone asks for a cooldown of yours that isn't ready, whispers them how long it still takes. Not in boss fights, where the game blocks whispers." })
        L:Select("Request sound", db, "reqSound", FF.SoundChoices, { dep = req, width = 180,
            onChange = function() FF.PlaySound(db.reqSound) end })
        L:Slider("Request duration (seconds)", db, "reqDuration", 3, 30, 1, { dep = req,
            tip = "How long the highlight and warning popup stay up" })
    end)

    FF.Command("cd", function(rest)
        local cmd, arg = rest:match("^(%S*)%s*(.-)$")
        cmd = cmd:lower()
        if cmd == "add" then
            local spell, secs = arg:match("^(.-)%s+(%d+)$")
            if not spell then
                FF.print("Usage: /ff cd add <spell name or ID> <cooldown seconds>")
                return
            end
            -- an ID becomes its name (cooldowns are shared by name); names get the game's spelling
            local name = spell
            if tonumber(spell) then
                name = spellName(tonumber(spell))
                if name and readable(name) then
                    db.extraIds[name] = tonumber(spell) -- icon for everyone, known or not
                end
            else
                local info = C_Spell.GetSpellInfo(spell)
                name = info and info.name or spell
            end
            if not name or not readable(name) then
                FF.print("No spell with ID " .. spell)
                return
            end
            db.extra[name] = tonumber(secs)
            icons[name] = nil
            buildList()
            M.Refresh()
            FF.print("Tracking", name, "(" .. FF.Clock(tonumber(secs)) .. ")")
        elseif cmd == "remove" and arg ~= "" then
            db.extra[arg] = nil
            buildList()
            M.Refresh()
            FF.print("Stopped tracking", arg)
        elseif cmd == "test" then
            M.Test()
        else
            FF.ShowOptions("Cooldowns")
        end
    end, "raid cooldowns: add <spell or ID> <seconds> / remove <spell> / test")
end)
