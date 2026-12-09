local _, FF = ...
local M = FF.Module("Blessings")
M.blessDur = {} -- [aura spell ID] = duration, from the last readable aura

-- Paladin blessings, PallyPower-compatible.
-- Assignment traffic uses PallyPower's own prefix and message formats, matched
-- to PallyPower Forever (github.com/AznamirWoW/PallyPower, Forever port): prefix
-- "PLPWR" on PARTY / RAID / INSTANCE_CHAT (replies to non-leaders by WHISPER).
--   SELF <6x rank,talent hex|"nn">@<9 class assignments, digit|"n">
--   ASSIGN <name> <class> <skill>
--   PASSIGN <name>@<9 digits>   MASSIGN <name> <skill>   CLEAR [SKIP]
--   (ASELF / AASSIGN from PallyPower are ignored — we do not track group auras)
--   NASSIGN <pname_> <class> <tname_> <skill>[@...]   (spaces sent as "_")
--   FREEASSIGN YES|NO | SYMCOUNT n | COOLDOWNS:..   PPLEADER <name>   REQ
-- Forever classes 1..9: Warrior Rogue Priest Druid Paladin Hunter Mage Warlock Shaman.
-- Blessings (PallyPower numbering): 1 Wisdom 2 Might 3 Kings 4 Salvation 5 Light
-- 6 Sanctuary 7 Sacrifice. Forever is level 60 on the vanilla spell set; Blessing of
-- Salvation does not exist there, so slot 4 is never sent, cast or shown: an
-- incoming 4 (PallyPower users) reads as "none". Light and Sanctuary are only
-- offered when the client reports them known. Talent nibble is always 0 (Forever
-- has no improved blessings). Older Fresh Fixes "SALV" / "SALVASSIGN" messages are
-- ignored. If the real PallyPower addon is loaded, this module stays passive.
FF.Init("Blessings", function()
    local db = FF.DB("blessings", {
        panel = false, helper = true, free = true, greater = true,
        layout = "vertical", showNick = true, showTitle = false,
        -- Assignments control on the helper (always first by default).
        assignBtn = true,
        helperLocked = true, -- red = locked; green = unlocked (drag to move)
        autoBtn = true, -- PallyPower-style Auto Buff button on the helper
        -- "assign_auto" | "auto_assign" — which control comes first on the shared 50/50 row.
        ctrlOrder = "assign_auto",
        -- Fixed helper column width (px); timer text is centered in its slot.
        colWidth = 80,
        -- Expanded player-row width on the buff helper (px).
        playerWidth = 90,
        -- Timer placement: "left" | "right" | "above" | "below" (default right).
        timerPos = "right",
        -- Active indicator channels
        activeBorder = true, activeTimer = true, activeFill = false, activeIcon = true,
        -- Tint blessing icon (requires Blessing icon). Green / orange / red by buff state.
        activeColorIcon = true,
        -- Timer on blessed cells: "m:ss" | "m" | "h:mm:ss" | "compact"
        timerFormat = "m:ss",
        -- Centre icon on raid/party frames for players missing your assigned blessing.
        raidMissingIcon = false,
        raidMissingIconSize = 18,
        -- "icon" (the blessing), "square" (a block of colour) or "tint" (whole frame)
        raidMissingStyle = "icon", raidMissingPoint = "CENTER",
        raidMissingColor = { r = 1, g = 0.2, b = 0.2 },
        helperTips = false, -- tooltips on the buff helper's buttons
        popSide = "left", -- which side of a class cell its player pop-out opens on
    })
    db.assign = db.assign or {}
    db.normal = db.normal or {}
    -- Blessing of Salvation is gone: drop its old settings and any saved
    -- Salvation assignments; every other assignment stays as it was.
    db.salv, db.salvIcon, db.salvTimer, db.salvColorIcon = nil, nil, nil, nil
    for _, byClass in pairs(db.assign) do
        if type(byClass) == "table" then
            for c, v in pairs(byClass) do
                if v == 4 then byClass[c] = 0 end
            end
        end
    end
    for _, byClass in pairs(db.normal) do
        if type(byClass) == "table" then
            for _, byName in pairs(byClass) do
                if type(byName) == "table" then
                    for tname, v in pairs(byName) do
                        if v == 4 then byName[tname] = nil end
                    end
                end
            end
        end
    end
    local C, UI = FF.C, FF.UI
    local readable = FF.readable

    if C_AddOns.IsAddOnLoaded("PallyPower") then
        M.passive = true
        FF.Settings("Blessings", function(L)
            L:Header("Blessings")
            L:Desc("PallyPower is installed and running, so this module stays off (no panel, no messages) to avoid duplicates. Use PallyPower; assignments are the same either way.")
        end)
        return
    end

    local PREFIX = "PLPWR"
    C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
    local sendRaw = C_ChatInfo.SendAddonMessage

    local MAXC = 9
    local CLASS = { "WARRIOR", "ROGUE", "PRIEST", "DRUID", "PALADIN", "HUNTER", "MAGE", "WARLOCK", "SHAMAN" }
    local CLASSID = {}
    for i, c in ipairs(CLASS) do CLASSID[c] = i end
    -- Level-60 rank lists (highest first), checked on wowhead.com/forever. Slot 4
    -- (Salvation) stays empty so the PallyPower numbering is unchanged. Light and
    -- Sanctuary IDs do not resolve on Forever's database; they are kept (plus a
    -- by-name lookup) so the module still works if the client has them.
    local RANKS = {
        { 25290, 19854, 19853, 19852, 19850, 19742 },           -- Wisdom R6..R1
        { 25291, 19838, 19837, 19836, 19835, 19834, 19740 },   -- Might R7..R1
        { 20217 },                                             -- Kings
        {},                                                    -- (Salvation: removed)
        { 19979, 19978, 19977 },                               -- Light R3..R1
        { 20914, 20913, 20912, 20911 },                        -- Sanctuary R4..R1
        { 20729, 6940 },                                       -- Sacrifice R2..R1
    }
    -- Rank-1 (or only) IDs for icons / name lookup.
    local BASE = { 19742, 19740, 20217, nil, 19977, 20911, 6940 }
    -- Greater ranks (highest first); they use Symbol of Kings.
    local GREATER = {
        { 25918, 25894 }, -- Greater Wisdom R2..R1
        { 25916, 25782 }, -- Greater Might R2..R1
        { 25898 },        -- Greater Kings
        {},               -- (Salvation: removed)
        { 25890 },        -- Greater Light
        { 25899 },        -- Greater Sanctuary
    }
    -- English names: only used when the client has no data for the IDs above.
    local NAME_EN = { "Blessing of Wisdom", "Blessing of Might", "Blessing of Kings", nil,
        "Blessing of Light", "Blessing of Sanctuary", "Blessing of Sacrifice" }
    local GNAME_EN = { "Greater Blessing of Wisdom", "Greater Blessing of Might", "Greater Blessing of Kings", nil,
        "Greater Blessing of Light", "Greater Blessing of Sanctuary" }
    local ICON = {
        "Interface\\Icons\\Spell_Holy_SealOfWisdom", "Interface\\Icons\\Spell_Holy_FistOfJustice",
        "Interface\\Icons\\Spell_Magic_MageArmor", nil,
        "Interface\\Icons\\Spell_Holy_PrayerOfHealing02", "Interface\\Icons\\Spell_Nature_LightningShield",
        "Interface\\Icons\\Spell_Holy_SealOfSacrifice",
    }
    local SHORT = { "Wis", "Might", "Kings", nil, "Light", "Sanc", "Sac" }
    -- Blessings we handle at all, and those that can be a class (Greater) assign.
    local VALID = { [1] = true, [2] = true, [3] = true, [5] = true, [6] = true, [7] = true }
    local CLASSVALID = { [1] = true, [2] = true, [3] = true, [5] = true, [6] = true }

    local function spellInfo(id)
        if not id then return end
        local ok, i = pcall(C_Spell.GetSpellInfo, id)
        if ok and type(i) == "table" and readable(i.name) then return i.name, i.iconID end
    end
    local function knows(id)
        if not id then return end
        -- C_SpellBook.IsSpellKnown is the real API on Forever; IsPlayerSpell /
        -- IsSpellKnown only exist with loadDeprecationFallbacks.
        if C_SpellBook and C_SpellBook.IsSpellKnown then
            local ok, r = pcall(C_SpellBook.IsSpellKnown, id)
            if ok and readable(r) and r then return true end
        end
        if IsPlayerSpell then
            local ok, r = pcall(IsPlayerSpell, id)
            if ok and readable(r) and r then return true end
        end
        if IsSpellKnown then
            local ok, r = pcall(IsSpellKnown, id)
            if ok and readable(r) and r then return true end
        end
    end
    local function firstKnown(list)
        if type(list) ~= "table" then return end
        for _, id in ipairs(list) do
            if knows(id) then return id end
        end
    end
    -- A spell name resolves only for spells in the player's spellbook.
    local function knownByName(name)
        if type(name) ~= "string" then return end
        local ok, i = pcall(C_Spell.GetSpellInfo, name)
        if ok and type(i) == "table" and readable(i.spellID) and knows(i.spellID) then return i.spellID end
    end
    local function blessName(b)
        return spellInfo(BASE[b]) or spellInfo(RANKS[b] and RANKS[b][1]) or NAME_EN[b]
    end
    local function greaterName(b)
        return spellInfo(GREATER[b] and GREATER[b][1]) or GNAME_EN[b]
    end
    local function blessLabel(v)
        return blessName(v) or SHORT[v] or "?"
    end
    -- What this character can cast for blessing b (cached; wiped on SPELLS_CHANGED):
    -- { rank = n (PallyPower rank digit), normal = name, greater = name }
    local spellCache = {}
    local function spellData(b)
        local d = spellCache[b]
        if d then return d end
        d = {}
        if VALID[b] then
            local id = firstKnown(RANKS[b]) or knownByName(blessName(b))
            if id then
                d.normal = spellInfo(id) or blessName(b)
                local sub
                local getSub = (C_Spell and C_Spell.GetSpellSubtext) or GetSpellSubtext
                if getSub then
                    local ok, s = pcall(getSub, id)
                    if ok and readable(s) and type(s) == "string" then sub = tonumber(s:match("(%d+)")) end
                end
                d.rank = (sub and sub >= 1 and sub <= 15) and sub or 1
            end
            if CLASSVALID[b] then
                local gid = firstKnown(GREATER[b]) or knownByName(greaterName(b))
                if gid then d.greater = spellInfo(gid) or greaterName(b) end
            end
        end
        spellCache[b] = d
        return d
    end
    -- Spell rank as PallyPower encodes it (spell subtext digit), nil if unknown.
    local function knownRank(b)
        return spellData(b).rank
    end
    local function normalSpell(b)
        return spellData(b).normal
    end
    local function greaterKnown(b)
        return spellData(b).greater
    end
    -- Symbol of Kings (Greater Blessing reagent). Modern clients only have C_Item.GetItemCount.
    local SYMBOL_KINGS = 21177
    local function symbolCount()
        local f = (C_Item and C_Item.GetItemCount) or GetItemCount
        if not f then return 0 end
        local ok, n = pcall(f, SYMBOL_KINGS)
        return (ok and readable(n) and type(n) == "number") and n or 0
    end
    -- Names as PallyPower keys them: "First Surname", realm dropped
    local function bare(n)
        if type(n) ~= "string" or not readable(n) then return end
        n = n:match("^([^%-]+)") or n
        if n == "" or #n > 48 then return end
        return n
    end
    local function unitName(u)
        local ok, n = pcall(GetUnitName, u, true)
        return ok and bare(n) or nil
    end
    local me, myClass, isPally
    local function refreshIdentity()
        me = unitName("player") or me
        myClass = select(2, UnitClass("player")) or myClass
        isPally = myClass == "PALADIN"
    end
    refreshIdentity()

    -- roster: name -> unit, rebuilt on demand
    local roster, rosterDirty = {}, true
    local function getRoster()
        if rosterDirty then
            roster = {}
            for _, u in ipairs(FF.GroupUnits()) do
                local n = unitName(u)
                if n then roster[n] = u end
            end
            rosterDirty = false
        end
        return roster
    end
    -- senders can arrive as "First" only: match a unique group member
    local function resolve(n)
        n = bare(n)
        if not n then return end
        local r = getRoster()
        if r[n] then return n, r[n] end
        local found
        for name, u in pairs(r) do
            if name:sub(1, #n + 1) == n .. " " then
                if found then return end
                found = name
            end
        end
        if found then return found, r[found] end
    end
    -- PallyPower Forever: no "leaders" inside instance groups (CanControl / CheckLeader).
    local function inInstanceGroup()
        return IsInGroup(LE_PARTY_CATEGORY_INSTANCE) and IsInInstance()
    end
    local leaders = {}
    local function refreshLeaders()
        wipe(leaders)
        if inInstanceGroup() then return end
        for _, u in ipairs(FF.GroupUnits()) do
            if UnitIsGroupLeader(u) or UnitIsGroupAssistant(u) then
                local n = unitName(u)
                if n then leaders[n] = true end
            end
        end
    end
    local function checkLeader(name)
        return name and leaders[name] == true
    end
    local function isLead(u)
        return u and (UnitIsGroupLeader(u) or UnitIsGroupAssistant(u)) or false
    end
    local function unitClass(u)
        if not u then return end
        local c = select(2, UnitClass(u))
        if readable(c) then return c end
    end
    -- Connected and alive. Unknown (secret, in combat) counts as usable.
    local function usable(u)
        if not u then return false end
        local ok, v = pcall(UnitIsConnected, u)
        if ok and readable(v) and not v then return false end
        ok, v = pcall(UnitIsDeadOrGhost, u)
        if ok and readable(v) and v then return false end
        return true
    end

    ---------------------------------------------------------------------------
    -- State: assignments persist in SavedVariables; ranks re-sync via PLPWR
    ---------------------------------------------------------------------------
    local pals = {}   -- [name] = { ranks = {}, free = bool, spec = 0..3 }
    local assign = db.assign -- [name][class] = blessing (saved)
    local normal = db.normal -- [pname][class][tname] = blessing (saved)
    M.pals, M.assign = pals, assign

    local refreshPanel, refreshHelper, refreshRaidMissingIcons -- forward
    local panelPending

    local function hoverOn(self)
        FF.SetBg(self, C.hover)
        FF.SetBorder(self, C.accent)
    end
    local function hoverOff(self)
        FF.SetBg(self, C.row)
        FF.SetBorder(self, C.border)
    end
    local function iconIn(f, inset)
        local t = f:CreateTexture(nil, "ARTWORK")
        t:SetPoint("TOPLEFT", inset, -inset)
        t:SetPoint("BOTTOMRIGHT", -inset, inset)
        t:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        return t
    end
    -- Hard-clip long names (no "..."). Clip frame sizes the slot; text is left-anchored only.
    local function clipLabel(parent, font)
        local clip = CreateFrame("Frame", nil, parent)
        clip:SetClipsChildren(true)
        local fs = FF.Text(clip, font or "small")
        fs:SetJustifyH("LEFT")
        fs:SetWordWrap(false)
        if fs.SetNonSpaceWrap then fs:SetNonSpaceWrap(false) end
        fs:SetPoint("LEFT", 0, 0)
        return clip, fs
    end
    -- Debounce panel; helper has its own debounce (avoids scroll/wheel thrash).
    local function changed()
        if refreshPanel and not panelPending then
            panelPending = true
            C_Timer.After(0.15, function()
                panelPending = false
                if refreshPanel then refreshPanel() end
            end)
        end
        if refreshHelper then refreshHelper() end
        if refreshRaidMissingIcons then refreshRaidMissingIcons() end
    end

    local function mySpec()
        -- Primary talent tab (1..3) by points invested; 0 unknown. Works for any class.
        -- C_SpecializationInfo is the real API on Forever; GetTalentTabInfo is
        -- only there with loadDeprecationFallbacks.
        local S = C_SpecializationInfo
        if not ((S and S.GetSpecializationInfo) or GetTalentTabInfo) then return 0 end
        local best, spec = 0, 0
        for t = 1, 3 do
            local pts = 0
            if S and S.GetSpecializationInfo then
                local ok, _, _, _, _, _, _, p = pcall(S.GetSpecializationInfo, t)
                if ok and readable(p) and type(p) == "number" then pts = p end
            elseif GetTalentTabInfo then
                local ok, a, b, c, d, e = pcall(GetTalentTabInfo, t)
                pts = ok and ((type(c) == "number" and c) or (type(e) == "number" and e) or (type(d) == "number" and d)) or 0
            end
            if readable(pts) and type(pts) == "number" and pts > best then best, spec = pts, t end
        end
        return spec
    end

    local function scanSelf()
        if not (isPally and me) then return end
        local p = pals[me] or {}
        p.ranks = {}
        for b = 1, 7 do
            p.ranks[b] = knownRank(b) -- nil for Salvation (4) and anything not known
        end
        p.free, p.spec = db.free and true or false, mySpec()
        pals[me] = p
        assign[me] = assign[me] or {}
    end

    ---------------------------------------------------------------------------
    -- Sending: small queue, one message per 0.25s, group only, dedup repeats
    ---------------------------------------------------------------------------
    local q, pumping, last = {}, false, nil
    local function pump()
        local m = table.remove(q, 1)
        if m then
            pcall(sendRaw, PREFIX, m[1], m[2], m[3])
        end
        if #q > 0 then
            C_Timer.After(0.25, pump)
        else
            pumping = false
        end
    end
    local function send(msg, target)
        if not IsInGroup() or #msg > 250 then return end
        if not target then
            if msg == last then return end
            last = msg
        end
        local ch = target and "WHISPER" or FF.GroupChannel()
        if not ch or #q > 40 then return end
        q[#q + 1] = { msg, ch, target }
        if not pumping then
            pumping = true
            C_Timer.After(0, pump)
        end
    end

    local function sendSelf(target)
        if not (isPally and me and IsInGroup()) then return end
        refreshLeaders()
        if checkLeader(me) then
            send("PPLEADER " .. me, target)
        end
        scanSelf()
        local p, s = pals[me], {}
        -- Six pairs: blessings 1..6 (Salvation slot is always "nn"). Digits = spell rank + talent.
        for b = 1, 6 do
            s[#s + 1] = p.ranks[b] and ("%x0"):format(p.ranks[b]) or "nn"
        end
        s[#s + 1] = "@"
        local a = assign[me] or {}
        for c = 1, MAXC do
            local v = tonumber(a[c]) or 0
            if not VALID[v] then v = 0 end
            s[#s + 1] = v > 0 and tostring(v) or "n"
        end
        send("SELF " .. table.concat(s), target)
        local list = {}
        local wme = me:gsub(" ", "_")
        for c, t in pairs(normal[me] or {}) do
            for tn, b in pairs(t) do
                if VALID[b] then
                    local wtn = tn:gsub(" ", "_")
                    list[#list + 1] = ("%s %d %s %d"):format(wme, c, wtn, b)
                end
            end
        end
        for i = 1, #list, 5 do
            send("NASSIGN " .. table.concat(list, "@", i, math.min(i + 4, #list)), target)
        end
        send(("FREEASSIGN %s | SYMCOUNT %d | COOLDOWNS:n:n:n:n"):format(db.free and "YES" or "NO", symbolCount()), target)
        if not target then
            FF.Send("B", "s" .. (p.spec or 0), "GROUP") -- spec for other Fresh Fixes paladins
        end
    end

    -- debounced triggers
    local selfPending = false
    local function sendSelfSoon()
        if selfPending then return end
        selfPending = true
        C_Timer.After(2, function()
            selfPending = false
            last = nil
            sendSelf()
        end)
    end

    -- PallyPower REQ reply: instance raid → group; else whisper unless requester is PP-leader.
    local function replyToReq(sender)
        if not isPally then return end
        last = nil
        if IsInRaid() and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) and IsInInstance() then
            sendSelf()
        elseif checkLeader(sender) then
            sendSelf()
        else
            sendSelf(sender)
        end
    end

    -- outgoing assignment changes, batched per paladin
    local dirty, flushPending = {}, false
    local function flush()
        flushPending = false
        for name, classes in pairs(dirty) do
            local a = assign[name] or {}
            local n = 0
            for _ in pairs(classes) do n = n + 1 end
            if n > 2 then
                local s = {}
                for c = 1, MAXC do
                    local v = tonumber(a[c]) or 0
                    if not VALID[v] then v = 0 end
                    s[c] = v > 0 and tostring(v) or "n"
                end
                send("PASSIGN " .. name .. "@" .. table.concat(s))
            else
                for c in pairs(classes) do
                    local v = tonumber(a[c]) or 0
                    if not VALID[v] then v = 0 end
                    send(("ASSIGN %s %d %d"):format(name, c, v))
                end
            end
        end
        dirty = {}
    end
    local function setAssign(name, c, b)
        b = tonumber(b) or 0
        if not CLASSVALID[b] then b = 0 end -- no Salvation (4); Sacrifice (7) is individual-only
        assign[name] = assign[name] or {}
        if (assign[name][c] or 0) == (b or 0) then return end
        assign[name][c] = b
        dirty[name] = dirty[name] or {}
        dirty[name][c] = true
        if not flushPending then
            flushPending = true
            C_Timer.After(0.5, flush)
        end
    end

    -- Individual (small) blessings: normal[pname][class][tname] = blessing
    -- PallyPower NASSIGN — e.g. Holy on Might for Pallies but small Wisdom on themselves.
    local normalDirty, normalFlushPending = {}, false
    local function flushNormal()
        normalFlushPending = false
        local list = {}
        for _, e in ipairs(normalDirty) do
            local wp, wt = e.pname:gsub(" ", "_"), nil
            wt = e.tname:gsub(" ", "_")
            list[#list + 1] = ("%s %d %s %d"):format(wp, e.c, wt, e.b or 0)
        end
        wipe(normalDirty)
        if #list == 0 or not IsInGroup() then return end
        for i = 1, #list, 5 do
            send("NASSIGN " .. table.concat(list, "@", i, math.min(i + 4, #list)))
        end
    end
    -- quiet = skip UI refresh (caller updates a single row; used by mousewheel).
    local function setNormal(pname, c, tname, b, quiet)
        if not (pname and c and tname) then return end
        b = tonumber(b) or 0
        if not VALID[b] then b = 0 end -- no Salvation (4)
        if b == 7 and tname == pname then b = 0 end -- no Sacrifice on self
        normal[pname] = normal[pname] or {}
        normal[pname][c] = normal[pname][c] or {}
        local cur = normal[pname][c][tname]
        local nextv = b > 0 and b or nil
        if cur == nextv then return end
        normal[pname][c][tname] = nextv
        normalDirty[#normalDirty + 1] = { pname = pname, c = c, tname = tname, b = b }
        if not normalFlushPending then
            normalFlushPending = true
            C_Timer.After(0.5, flushNormal)
        end
        if not quiet then changed() end
    end
    local function getNormal(pname, c, tname)
        local t = normal[pname] and normal[pname][c]
        local v = t and t[tname]
        return (type(v) == "number" and v > 0) and v or 0
    end
    -- Like PallyPower GetSpellID: individual normal (or class greater), plus class greater.
    local function blessingFor(pname, c, tname)
        local greater = (assign[pname] or {})[c] or 0
        local n = getNormal(pname, c, tname)
        if n == 0 then n = greater end
        return n, greater
    end
    -- Cached per roster generation (getRoster replaces the table when dirty).
    local memberCache, memberCacheRoster = {}, nil
    local function classMembers(c)
        local r = getRoster()
        if memberCacheRoster ~= r then
            wipe(memberCache)
            memberCacheRoster = r
        end
        local cached = memberCache[c]
        if cached then return cached end
        local out = {}
        for name, u in pairs(r) do
            if CLASSID[unitClass(u) or ""] == c then
                out[#out + 1] = { name = name, unit = u }
            end
        end
        table.sort(out, function(a, b) return a.name < b.name end)
        memberCache[c] = out
        return out
    end
    local function shortName(n)
        if type(n) ~= "string" then return "" end
        return n:match("^(%S+)") or n
    end
    -- Blessings a paladin can be assigned: what they know (us) or reported in SELF.
    -- A paladin we have no SELF from yet gets Wisdom / Might / Kings.
    -- individual = per-player assign (adds Sacrifice, never on the paladin himself).
    local function blessOptions(pname, individual, tname)
        local p = pals[pname]
        local ranks = pname ~= me and p and p.ranks or nil
        local any = ranks and next(ranks) ~= nil
        local opts = {}
        for b = 1, 7 do
            local ok = (individual and VALID[b] or CLASSVALID[b]) and true or false
            if ok and b == 7 and tname == pname then ok = false end
            if ok then
                if pname == me then
                    ok = knownRank(b) ~= nil
                elseif any then
                    ok = ranks[b] ~= nil
                else
                    ok = b <= 3
                end
            end
            if ok then opts[#opts + 1] = b end
        end
        return opts
    end
    local function cycleNormal(pname, c, tname, dir, quiet)
        local opts = { 0 }
        for _, b in ipairs(blessOptions(pname, true, tname)) do opts[#opts + 1] = b end
        if #opts == 1 then return end
        local cur, idx = getNormal(pname, c, tname), 1
        for i, v in ipairs(opts) do if v == cur then idx = i end end
        idx = (idx - 1 + (dir or 1)) % #opts + 1
        setNormal(pname, c, tname, opts[idx], quiet)
    end

    -- PallyPower CanControl: in instance → self or their freeassign; else lead/assist or self or freeassign
    local function canEdit(name)
        if name == me then return true end
        if pals[name] and pals[name].free then return true end
        if not inInstanceGroup() and isLead("player") then return true end
        return false
    end

    ---------------------------------------------------------------------------
    -- Receiving: PLPWR from a group member; paladin-only for paladin data
    ---------------------------------------------------------------------------
    do
        local CH = { PARTY = true, RAID = true, INSTANCE_CHAT = true, WHISPER = true }
        local function skillOk(v)
            v = tonumber(v)
            if type(v) ~= "number" or v < 0 or v > 8 or math.floor(v) ~= v then return end
            if v == 4 then return 0 end -- Salvation (PallyPower users may still send it): read as none
            return v
        end
        local function classOk(v)
            v = tonumber(v)
            if type(v) ~= "number" or v < 1 or v > MAXC or math.floor(v) ~= v then return end
            return v
        end

        -- PallyPower ParseMessage accept: self, CheckLeader(sender), or *our* freeassign
        local function allowed(sender, _su, target)
            return target == sender or checkLeader(sender) or db.free
        end

        local function parse(sender, su, msg)
            local senderPally = unitClass(su) == "PALADIN"
            if msg == "REQ" then
                replyToReq(sender)
                return
            end
            if msg:find("^PPLEADER ") then
                local name = bare(msg:match("^PPLEADER (.+)"))
                name = name and (resolve(name) or name)
                if name and not inInstanceGroup() then leaders[name] = true end
                return
            end
            if msg:find("^SELF ") then
                if not senderPally then return end
                local nums, a = msg:match("^SELF ([0-9a-fn]+)@([0-9n]*)")
                if not nums or #nums < 12 then return end
                a = a or ""
                local p = pals[sender] or {}
                p.ranks = {}
                for b = 1, 6 do
                    local r = nums:sub(b * 2 - 1, b * 2 - 1)
                    if r ~= "n" and b ~= 4 then p.ranks[b] = tonumber(r, 16) end
                end
                pals[sender] = p
                assign[sender] = {}
                for c = 1, MAXC do
                    assign[sender][c] = skillOk(a:sub(c, c)) or 0
                end
            elseif msg:find("^PASSIGN ") then
                local name, a = msg:match("^PASSIGN (.+)@([0-9n]*)")
                local target, tu = resolve(name)
                if not target or unitClass(tu) ~= "PALADIN" or not a or #a > MAXC or not allowed(sender, su, target) then return end
                assign[target] = {}
                for c = 1, MAXC do assign[target][c] = skillOk(a:sub(c, c)) or 0 end
            elseif msg:find("^ASSIGN ") then
                local name, c, b = msg:match("^ASSIGN (.+) (%d+) (%d+)$")
                local target, tu = resolve(name)
                c, b = classOk(c), skillOk(b)
                if not (target and c and b ~= nil) or unitClass(tu) ~= "PALADIN" or not allowed(sender, su, target) then return end
                assign[target] = assign[target] or {}
                assign[target][c] = b
            elseif msg:find("^MASSIGN ") then
                local name, b = msg:match("^MASSIGN (.+) (%d+)$")
                local target, tu = resolve(name)
                b = skillOk(b)
                if not (target and b ~= nil) or unitClass(tu) ~= "PALADIN" or not allowed(sender, su, target) then return end
                assign[target] = {}
                for c = 1, MAXC do assign[target][c] = b end
            elseif msg:find("^NASSIGN ") then
                local n = 0
                for pn, c, tn, b in msg:sub(9):gmatch("([^@]*) ([^@]*) ([^@]*) ([^@]*)") do
                    n = n + 1
                    if n > 5 then break end
                    if pn ~= "" and tn ~= "" then
                        local target, tu = resolve((pn:gsub("_", " ")))
                        local tname = bare((tn:gsub("_", " ")))
                        c, b = classOk(c), skillOk(b)
                        if target and tname and c and b ~= nil and unitClass(tu) == "PALADIN" and allowed(sender, su, target) then
                            normal[target] = normal[target] or {}
                            normal[target][c] = normal[target][c] or {}
                            local t = normal[target][c]
                            local count = 0
                            for _ in pairs(t) do count = count + 1 end
                            if b == 0 then t[tname] = nil elseif t[tname] or count < 40 then t[tname] = b end
                        end
                    end
                end
            elseif msg:find("^CLEAR") then
                if checkLeader(sender) then
                    for name in pairs(assign) do assign[name] = {} end
                    wipe(normal)
                elseif db.free then
                    assign[me] = {}
                    normal[me] = nil
                end
            elseif msg:find("^ASELF ") or msg:find("^AASSIGN ") then
                return -- group auras: ignore PallyPower aura traffic
            elseif msg:find("^SALV") then
                return -- "SALV" / "SALVASSIGN" from older Fresh Fixes: Salvation is gone, ignore
            end
            if senderPally and pals[sender] then
                if msg:find("FREEASSIGN YES", 1, true) then pals[sender].free = true
                elseif msg:find("FREEASSIGN NO", 1, true) then pals[sender].free = false end
            end
            changed()
        end

        local function onAddon(_, prefix, msg, channel, source)
            if not readable(prefix) or prefix ~= PREFIX then return end
            if not (readable(msg) and readable(channel) and readable(source)) then return end
            if type(msg) ~= "string" or #msg > 255 or not CH[channel] or not IsInGroup() then return end
            local sender, su = resolve(Ambiguate and Ambiguate(source, "none") or source)
            if not sender or sender == me then return end -- must be in our group
            parse(sender, su, msg)
        end
        FF.On("CHAT_MSG_ADDON", onAddon)
    end

    ---------------------------------------------------------------------------
    -- Paladin rows: you first, then every other paladin in the party/raid
    ---------------------------------------------------------------------------
    local function ensurePal(name)
        if not pals[name] then
            pals[name] = { ranks = {}, free = false, spec = 0 }
        end
        assign[name] = assign[name] or {}
        return pals[name]
    end

    local function nickFor(name, unit)
        if not db.showNick then return end
        local nicks = FF.modules.Nicknames
        if not (nicks and nicks.loaded) then return end
        local nick
        if unit and nicks.ForUnit then nick = nicks.ForUnit(unit) end
        if not nick and name and nicks.Get then nick = nicks.Get(name) end
        if not nick and unit then nick = FF.NickOr(FF.UnitKey(unit)) end
        if type(nick) == "string" and nick ~= "" then return nick end
    end

    -- Display name: nickname when enabled, else first name (no color).
    local function dispName(name, unit)
        return nickFor(name, unit) or shortName(name) or "?"
    end

    -- Assignment list label: nickname only when enabled, else character first name.
    local function palLabel(name, unit)
        local short = dispName(name, unit)
        return FF.ClassColor("PALADIN", short)
    end

    local function activePals()
        refreshIdentity()
        rosterDirty = true
        local list, seen, units = {}, {}, {}
        local function add(name, u, front)
            if not name or seen[name] then return end
            local class = unitClass(u)
            if u ~= "player" and not (readable(class) and class == "PALADIN") then return end
            if u == "player" and not isPally then return end
            seen[name] = true
            ensurePal(name)
            units[name] = u
            if front then
                table.insert(list, 1, name)
            else
                list[#list + 1] = name
            end
        end
        if isPally and me then
            scanSelf()
            add(me, "player", true)
        end
        for _, u in ipairs(FF.GroupUnits()) do
            if u ~= "player" then
                add(unitName(u), u, false)
            end
        end
        if #list > 1 then
            if isPally and me and list[1] == me then
                local rest = {}
                for i = 2, #list do rest[#rest + 1] = list[i] end
                table.sort(rest)
                list = { me }
                for _, n in ipairs(rest) do list[#list + 1] = n end
            else
        table.sort(list)
            end
        end
        return list, units
    end

    ---------------------------------------------------------------------------
    -- Auto-assign (assignment panel only — not in settings)
    ---------------------------------------------------------------------------
    do
        -- Forever: no Sanctuary (was 6). Prefer Kings / Might / Wisdom / Light.
        local PRIO = {
            { 3, 2, 5 }, { 3, 2, 5 }, { 3, 1, 5 }, { 3, 1, 2, 5 }, { 3, 1, 2, 5 },
            { 3, 2, 1, 5 }, { 3, 1, 5 }, { 3, 1, 5 }, { 3, 1, 2, 5 },
        }
        local PREFER = { [1] = 1, [2] = 3, [6] = 2, [3] = 2 } -- paladin spec → preferred blessing
        -- 1 Wisdom, 2 Might. Hybrids report talent-tab preference via FFIXES "B" (Q / N1|N2).
        local CASTER = { PRIEST = true, MAGE = true, WARLOCK = true }
        local PHYSICAL = { WARRIOR = true, ROGUE = true }
        -- Primary talent tab → preferred bless (each client reads only its own talents).
        local TAB_NEED = {
            DRUID   = { [1] = 1, [2] = 2, [3] = 1 }, -- Balance Wis, Feral Might, Resto Wis
            SHAMAN  = { [1] = 1, [2] = 2, [3] = 1 }, -- Ele Wis, Enh Might, Resto Wis
            HUNTER  = { [1] = 1, [2] = 1, [3] = 2 }, -- BM Wis, MM Wis, Survival Might
            PALADIN = { [1] = 1, [2] = 2, [3] = 2 }, -- Holy Wis, Prot Might, Ret Might
        }

        local function palKnows(n, b)
            local p = pals[n]
            return p and p.ranks and p.ranks[b] and true or false
        end

        -- Local talent-tab preference (no inspect). Role overrides when set.
        local function myNeedBless()
            local role = UnitGroupRolesAssigned("player")
            if role == "HEALER" then return 1 end
            if role == "TANK" then return 2 end
            local _, class = UnitClass("player")
            if CASTER[class] then return 1 end
            if PHYSICAL[class] then return 2 end
            local map = TAB_NEED[class]
            if map then
                local tab = mySpec()
                if tab and map[tab] then return map[tab] end
                return 1
            end
            return 1
        end

        -- [canonicalKey] = 1|2 from Fresh Fixes peers (and self). Filled by Auto Q/N.
        local needByKey = {}

        local function reportNeed()
            if not IsInGroup() then return end
            FF.Send("B", "N" .. myNeedBless(), "GROUP")
        end

        -- FFIXES "B": s<0-3> pala talent tab · Q ask preferred Wis/Might · N1|N2 reply
        FF.OnComm("B", function(payload, _, display, key)
            if payload == "Q" then
                if key == FF.UnitKey("player") then return end
                C_Timer.After(math.random() * 0.25, reportNeed)
                return
            end
            local need = payload:match("^N([12])$")
            if need and key then
                needByKey[FF.CanonicalKey(key)] = tonumber(need)
                return
            end
            local sender, su = resolve(display)
            local s = payload:match("^s([0-3])$")
            if sender and s and unitClass(su) == "PALADIN" and pals[sender] then
                pals[sender].spec = tonumber(s)
                changed()
            end
        end)

        -- Preferred Might(2) / Wisdom(1): reported talent need → role → class default.
        local function unitNeedBless(u)
            if not u then return 1 end
            local key = FF.UnitKey(u)
            if key then
                local reported = needByKey[FF.CanonicalKey(key)]
                if reported == 1 or reported == 2 then return reported end
            end
            if u == "player" then return myNeedBless() end

            local role = UnitGroupRolesAssigned(u)
            if role == "HEALER" then return 1 end
            if role == "TANK" then return 2 end
            local class = unitClass(u)
            if CASTER[class] then return 1 end
            if PHYSICAL[class] then return 2 end
            if class == "PALADIN" then return 2 end
            -- Hybrid / unknown without a Fresh Fixes reply: Wisdom
            return 1
        end

        local function clearNormalsQuiet(pal)
            local byClass = normal[pal]
            if not byClass then return end
            for c, byName in pairs(byClass) do
                local names = {}
                for tname in pairs(byName) do names[#names + 1] = tname end
                for _, tname in ipairs(names) do setNormal(pal, c, tname, 0, true) end
            end
        end

        -- 3+ paladins: classic one-blessing-per-class.
        local function autoClassic(list)
            local plan = {}
            for _, n in ipairs(list) do plan[n] = {} end
            for c = 1, MAXC do
                local used = {}
                for _, b in ipairs(PRIO[c]) do
                    local best, score
                    for _, n in ipairs(list) do
                        local p = pals[n]
                        if not used[n] and p.ranks and p.ranks[b] then
                            local s = p.ranks[b] + ((p.spec or 0) == PREFER[b] and 100 or 0)
                            if not score or s > score then best, score = n, s end
                        end
                    end
                    if best then
                        used[best] = true
                        plan[best][c] = b
                    end
                end
            end
            return plan
        end

        -- 1–2 paladins: Kings + Might/Wisdom by player specs, with individuals for the odd ones out.
        local function autoSmart(list)
            local plan = {}
            for _, n in ipairs(list) do plan[n] = {} end

            -- Pick Kings paladin (Holy preferred, then highest Kings rank).
            local kingsPal, otherPal
            if #list == 1 then
                kingsPal = list[1]
            else
                local best, score
                for _, n in ipairs(list) do
                    if palKnows(n, 3) then
                        local p = pals[n]
                        local s = (p.ranks[3] or 0) + ((p.spec or 0) == 1 and 100 or 0) + ((p.spec or 0) == 2 and 40 or 0)
                        if not score or s > score then best, score = n, s end
                    end
                end
                kingsPal = best or list[1]
                otherPal = list[1] == kingsPal and list[2] or list[1]
                if not palKnows(otherPal, 1) and not palKnows(otherPal, 2) then
                    -- Swap if the "other" can't do Wis/Might but kingsPal can.
                    if palKnows(kingsPal, 1) or palKnows(kingsPal, 2) then
                        kingsPal, otherPal = otherPal, kingsPal
                    end
                end
            end

            -- Every class, present or not, so the plan is ready before anyone joins
            for c = 1, MAXC do
                local members = classMembers(c)
                local nMight, nWis = 0, 0
                for _, m in ipairs(members) do
                    if unitNeedBless(m.unit) == 2 then nMight = nMight + 1 else nWis = nWis + 1 end
                end
                if #members == 0 then -- nobody here: the class's usual need
                    local cls = CLASS[c]
                    if PHYSICAL[cls] or cls == "PALADIN" then nMight = 1 else nWis = 1 end
                end
                local majority = nMight >= nWis and 2 or 1 -- Might or Wisdom
                local minority = majority == 2 and 1 or 2

                if #list == 1 then
                    -- Solo: one blessing per player, so the class gets what most
                    -- of it needs; individuals cover only the ones it doesn't fit.
                    local p = list[1]
                    if palKnows(p, majority) then
                        plan[p][c] = majority
                    elseif palKnows(p, minority) then
                        plan[p][c] = minority
                    else
                        for _, b in ipairs(PRIO[c]) do
                            if palKnows(p, b) then plan[p][c] = b; break end
                        end
                    end
                elseif kingsPal and palKnows(kingsPal, 3) then
                    plan[kingsPal][c] = 3
                elseif kingsPal then
                    -- No Kings: fall back to class priority on the sole / kings slot.
                    for _, b in ipairs(PRIO[c]) do
                        if palKnows(kingsPal, b) then plan[kingsPal][c] = b; break end
                    end
                end

                if otherPal then
                    if palKnows(otherPal, majority) then
                        plan[otherPal][c] = majority
                    elseif palKnows(otherPal, minority) then
                        plan[otherPal][c] = minority
                        majority, minority = minority, majority
                    else
                        for _, b in ipairs(PRIO[c]) do
                            if b ~= 3 and palKnows(otherPal, b) then plan[otherPal][c] = b; break end
                        end
                    end
                elseif kingsPal and plan[kingsPal][c] == 3 then
                    -- Solo pally on Kings: class stays Kings; individuals cover Might/Wisdom below.
                elseif kingsPal and not plan[kingsPal][c] then
                    if palKnows(kingsPal, majority) then plan[kingsPal][c] = majority
                    else
                        for _, b in ipairs(PRIO[c]) do
                            if palKnows(kingsPal, b) then plan[kingsPal][c] = b; break end
                        end
                    end
                end
            end

            return plan, kingsPal, otherPal
        end

        local function applySmartIndividuals(list, plan, kingsPal, otherPal)
            -- Clear old individuals for pals we can edit, then set new ones.
            for _, n in ipairs(list) do
                if canEdit(n) then clearNormalsQuiet(n) end
            end
            for c = 1, MAXC do
                local members = classMembers(c)
                if #members == 0 then -- skip
                else
                    local classBless = {}
                    for _, n in ipairs(list) do classBless[n] = plan[n] and plan[n][c] or 0 end

                    for _, m in ipairs(members) do
                        local need = unitNeedBless(m.unit) -- 1 Wis or 2 Might
                        if #list == 1 then
                            local pal = list[1]
                            local cb = classBless[pal] or 0
                            -- Solo: Kings (or other) as class; individual for Might/Wisdom when different.
                            if canEdit(pal) and palKnows(pal, need) and need ~= cb then
                                setNormal(pal, c, m.name, need, true)
                            end
                        else
                            -- Duo: Kings from kingsPal, Wis/Might class from otherPal.
                            -- Individual when this player needs the opposite of otherPal's class bless.
                            local secondary = otherPal and classBless[otherPal] or 0
                            local giver = otherPal
                            if giver and canEdit(giver) and need ~= secondary and palKnows(giver, need) then
                                setNormal(giver, c, m.name, need, true)
                            elseif kingsPal and canEdit(kingsPal) and need ~= (classBless[kingsPal] or 0)
                                and need ~= secondary and palKnows(kingsPal, need) then
                                -- Fallback if other can't cover.
                                setNormal(kingsPal, c, m.name, need, true)
                            end
                        end
                    end
                end
            end
        end

        local autoBusy = false
        local function finishAuto(list, smart)
            local plan, kingsPal, otherPal
            if smart then
                plan, kingsPal, otherPal = autoSmart(list)
            else
                plan = autoClassic(list)
            end

            local skipped = 0
            for n, a in pairs(plan) do
                if canEdit(n) then
                    for c = 1, MAXC do setAssign(n, c, a[c] or 0) end
                else
                    skipped = skipped + 1
                end
            end
            if smart then
                applySmartIndividuals(list, plan, kingsPal, otherPal)
            end
            FF.print(skipped > 0
                and ("Assigned; %d paladin(s) skipped (need lead/assist or Free Assignment)"):format(skipped)
                or (smart and "Blessings assigned (smart: class + individuals by talent)" or "Blessings assigned"))
            changed()
            autoBusy = false
        end

        function M.Auto()
            -- Data and messages only (no secure frames), so this also works in combat;
            -- the buff helper's buttons pick the change up when combat ends.
            if autoBusy then return end
            refreshIdentity()
            scanSelf()
            rosterDirty = true
            local list = activePals()
            if #list == 0 then FF.print("No paladins found") return end

            local smart = #list <= 2
            wipe(needByKey)
            local myKey = FF.UnitKey("player")
            if myKey then needByKey[FF.CanonicalKey(myKey)] = myNeedBless() end

            -- Smart Auto: ask Fresh Fixes peers for talent-tab Wis/Might, then assign.
            if smart and IsInGroup() then
                autoBusy = true
                FF.Send("B", "Q", "GROUP")
                C_Timer.After(0.55, function()
                    finishAuto(list, true)
                end)
                return
            end
            finishAuto(list, smart)
        end

        function M.Clear()
            -- Match PallyPower: only non-instance lead/assist can CLEAR the raid.
            if not inInstanceGroup() and isLead("player") then
                for n in pairs(assign) do assign[n] = {} end
                wipe(normal)
                send("CLEAR")
            elseif me then
                for c = 1, MAXC do setAssign(me, c, 0) end
                clearNormalsQuiet(me)
            end
            changed()
        end
    end

    ---------------------------------------------------------------------------
    -- Assignment panel: set who buffs which class (not the cast bar)
    ---------------------------------------------------------------------------
    -- Preview (settings page button): PV.data holds made-up paladins, classes and
    -- assignments while it runs. Real tables, saved variables and secure frames are
    -- never written with it; panel and helper clicks only print.
    local PV = {}
    local panel
    local CELL, NAMEW = 20, 130
    -- Wider class columns so nicknames fit under the class icons (PallyPower-style).
    local COLW = 52
    local function classColSpan()
        return MAXC * (COLW + 2)
    end
    local function icon(b)
        local _, ic = spellInfo(BASE[b])
        if not ic then
            local id = firstKnown(RANKS[b]) or (RANKS[b] and RANKS[b][1])
            if id then _, ic = spellInfo(id) end
        end
        return ic or ICON[b] or "Interface\\Icons\\INV_Misc_QuestionMark"
    end
    local function cycle(name, c, dir)
        if not pals[name] then return end
        local opts = { 0 }
        for _, b in ipairs(blessOptions(name, false)) do opts[#opts + 1] = b end
        if #opts == 1 then return end
        local cur, idx = (assign[name] or {})[c] or 0, 1
        for i, b in ipairs(opts) do if b == cur then idx = i end end
        idx = (idx - 1 + dir) % #opts + 1
        setAssign(name, c, opts[idx])
        changed()
    end

    local function buildPanel()
        panel = UI.Window("Blessings", "Blessings", NAMEW + classColSpan() + 12, 80, { keepOpen = true })
        panel.rows = {}
        panel.headers = {}
        local y0 = -(UI.TITLE_H + 6)
        for c = 1, MAXC do
            local h = CreateFrame("Frame", nil, panel)
            h:SetSize(COLW, CELL)
            FF.Skin(h, "panel")
            local tex = iconIn(h, 2)
            tex:ClearAllPoints()
            tex:SetSize(CELL - 2, CELL - 2)
            tex:SetPoint("CENTER")
            FF.SetIcon(tex, "Interface\\Icons\\ClassIcon_" .. CLASS[c]:sub(1, 1) .. CLASS[c]:sub(2):lower())
            panel.headers[c] = h
        end
        panel.auto = UI.Button(panel, "Auto", 50, 18, function()
            if PV.data then FF.print("Preview: Auto would assign blessings (nothing changed).") return end
            M.Auto()
        end, "Smart assign: with 1–2 paladins uses Kings + Might/Wisdom by player specs (class + individuals). With 3+ uses classic per-class assign.")
        panel.clear = UI.Button(panel, "Clear", 50, 18, function()
            if PV.data then FF.print("Preview: Clear would clear assignments (nothing changed).") return end
            M.Clear()
        end, "Leader: clear everyone's. Otherwise: clear yours")
        panel.status = FF.Text(panel, "small")
        panel.status:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
        panel:SetScript("OnHide", function() db.panel = false end)
        panel._y0 = y0
    end

    local function row(i)
        local r = panel.rows[i]
        if r then return r end
        r = CreateFrame("Frame", nil, panel)
        r:SetSize(NAMEW + classColSpan(), CELL)
        r.strip = CreateFrame("Frame", nil, r)
        r.strip:SetPoint("TOPLEFT")
        r.strip:SetSize(NAMEW - 2, CELL)
        r.strip:SetClipsChildren(true)
        FF.Skin(r.strip, "card", C.cardBd)
        r.name = FF.Text(r.strip, "small")
        r.name:SetPoint("LEFT", 4, 0)
        r.name:SetJustifyH("LEFT")
        r.name:SetWordWrap(false)
        if r.name.SetNonSpaceWrap then r.name:SetNonSpaceWrap(false) end
        -- Plain (insecure) buttons: assignments can be changed in combat too.
        r.cells = {}
        for c = 1, MAXC do
            local b = CreateFrame("Button", nil, r)
            b:SetSize(CELL, CELL)
            FF.Skin(b, "row")
            b.tex = iconIn(b, 2)
            b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
            b:SetScript("OnClick", function(self, btn)
                if PV.data then FF.print("Preview: this would change " .. shortName(r.pal) .. "'s class blessing.") return end
                if not canEdit(r.pal) then return end
                if IsShiftKeyDown() then
                    setAssign(r.pal, c, 0)
                    changed()
                else
                    cycle(r.pal, c, btn == "RightButton" and -1 or 1)
                end
            end)
            b:EnableMouseWheel(true)
            b:SetScript("OnMouseWheel", function(_, delta)
                if PV.data or not canEdit(r.pal) then return end
                cycle(r.pal, c, delta > 0 and -1 or 1)
            end)
            b:SetScript("OnEnter", function(self)
                hoverOn(self)
                local v = ((PV.data and PV.data.assign or assign)[r.pal] or {})[c] or 0
                local tipName = v > 0 and blessLabel(v) or "None"
                FF.Tip(self, tipName ..
                    ((PV.data or canEdit(r.pal)) and "\nClick / scroll to change, Shift-click to clear"
                        or "\nLocked (needs lead/assist or their Free Assignment)"),
                    FF.ClassColor(CLASS[c], CLASS[c]:sub(1, 1) .. CLASS[c]:sub(2):lower()))
            end)
            b:SetScript("OnLeave", function(self)
                hoverOff(self)
                FF.HideTip()
            end)
            r.cells[c] = b
        end
        panel.rows[i] = r
        return r
    end

    local MAXPERCLASS = 15

    -- PallyPower-style: pick which paladin gives which small blessing to this player.
    local function openNormalMenu(owner, tname, class)
        local list = activePals()
        local palOpts = {}
        for _, pal in ipairs(list) do
            if canEdit(pal) then
                local mark = getNormal(pal, class, tname)
                local label = shortName(pal) .. (mark > 0 and (" · " .. (SHORT[mark] or "?")) or "")
                palOpts[#palOpts + 1] = { pal, label }
            end
        end
        if #palOpts == 0 then return end
        UI.OpenMenu(owner, palOpts, function(pal)
            local bopts = { { 0, "(none)" } }
            for _, b in ipairs(blessOptions(pal, true, tname)) do
                bopts[#bopts + 1] = { b, blessLabel(b) }
            end
            UI.OpenMenu(owner, bopts, function(bless)
                setNormal(pal, class, tname, bless)
                refreshPanel()
            end)
        end)
    end

    local function clearAllNormals(tname, class)
        local list = activePals()
        for _, pal in ipairs(list) do
            if canEdit(pal) and getNormal(pal, class, tname) > 0 then
                setNormal(pal, class, tname, 0)
            end
        end
        -- Also clear any we can see even if not editable display — only send for editable.
        refreshPanel()
    end

    -- Icon only when *you* are assigned to buff them (not other paladins' individual assigns).
    local function myNormalIcon(tname, class)
        if not me then return end
        local v = getNormal(me, class, tname)
        if v > 0 then return icon(v) end
    end

    local function playerBtn(c, i)
        panel.pCols = panel.pCols or {}
        panel.pCols[c] = panel.pCols[c] or {}
        local b = panel.pCols[c][i]
        if b then return b end
        b = CreateFrame("Button", nil, panel)
        b:SetSize(COLW, CELL)
        FF.Skin(b, "row")
        b.tex = iconIn(b, 1)
        b.tex:ClearAllPoints()
        b.tex:SetPoint("LEFT", 1, 0)
        b.tex:SetSize(CELL - 4, CELL - 4)
        b.nameClip, b.label = clipLabel(b, "small")
        b.nameClip:SetPoint("LEFT", 2, 0)
        b.nameClip:SetPoint("RIGHT", -1, 0)
        b.nameClip:SetHeight(CELL)
        b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        b:SetScript("OnClick", function(_, btn)
            if not b.tname or not b.class then return end
            if PV.data then FF.print("Preview: this would set " .. b.tname .. "'s own blessing.") return end
            if btn == "RightButton" then
                clearAllNormals(b.tname, b.class)
            else
                openNormalMenu(b, b.tname, b.class)
            end
        end)
        b:SetScript("OnEnter", function(self)
            hoverOn(self)
            if PV.data then
                FF.Tip(self, "Sample player (preview)", b.tname)
                return
            end
            local lines = {}
            local function addLine(text, blessId)
                lines[#lines + 1] = { text = text, icon = blessId and blessId > 0 and icon(blessId) or nil }
            end
            local any
            -- One line per paladin: individual overrides class for that paladin.
            for _, pal in ipairs(activePals()) do
                local nId = getNormal(pal, b.class, b.tname)
                local gId = (assign[pal] or {})[b.class] or 0
                local effective = nId > 0 and nId or gId
                if effective > 0 then
                    any = true
                    local who = (pal == me) and "You" or dispName(pal, getRoster()[pal])
                    if nId > 0 then
                        addLine(who .. (pal == me and " are" or " is") .. " buffing them: " .. blessLabel(nId), nId)
                    else
                        addLine(who .. (pal == me and " are" or " is") .. " buffing their class: " .. blessLabel(gId), gId)
                    end
                end
            end
            if not any then addLine("No blessings assigned") end
            addLine("Left-click: assign · Right-click: clear")
            FF.TipRich(self, dispName(b.tname, b.unit), lines)
        end)
        b:SetScript("OnLeave", function(self) hoverOff(self); FF.HideTip() end)
        panel.pCols[c][i] = b
        return b
    end

    refreshPanel = function()
        if not panel or not panel:IsShown() then return end
        local list, units = activePals()
        local S = PV.data -- preview: sample paladins / players / assignments
        if S then list, units = S.list, S.units end
        local A = S and S.assign or assign
        local side = 0
        local y0 = -(UI.TITLE_H + 6)
        for c = 1, MAXC do
            panel.headers[c]:ClearAllPoints()
            panel.headers[c]:SetPoint("TOPLEFT", 6 + NAMEW + side + (c - 1) * (COLW + 2), y0 + 2)
        end

        -- Players under each class icon (PallyPower-style individual assigns).
        local membersByClass, maxPlayers = {}, 0
        for c = 1, MAXC do
            membersByClass[c] = S and S.members[c] or classMembers(c)
            if #membersByClass[c] > maxPlayers then maxPlayers = #membersByClass[c] end
        end
        maxPlayers = math.min(maxPlayers, MAXPERCLASS)
        local playerY = y0 - CELL - 2
        for c = 1, MAXC do
            local members = membersByClass[c]
            for i = 1, MAXPERCLASS do
                local b = playerBtn(c, i)
                if members[i] then
                    local m = members[i]
                    b.class, b.tname, b.unit = c, m.name, m.unit
                    b:ClearAllPoints()
                    b:SetPoint("TOPLEFT", 6 + NAMEW + side + (c - 1) * (COLW + 2), playerY - (i - 1) * (CELL + 2))
                    b:SetSize(COLW, CELL)
                    b.label:SetText(dispName(m.name, m.unit))
                    -- Only the paladin assigned to buff them sees the icon on their client.
                    local ic
                    if S then
                        ic = S.normal[m.name] and icon(S.normal[m.name])
                    else
                        ic = myNormalIcon(m.name, c)
                    end
                    b.nameClip:ClearAllPoints()
                    if ic then
                        b.tex:SetTexture(ic)
                        b.tex:Show()
                        b.nameClip:SetPoint("LEFT", b.tex, "RIGHT", 2, 0)
                    else
                        b.tex:Hide()
                        b.nameClip:SetPoint("LEFT", 2, 0)
                    end
                    b.nameClip:SetPoint("RIGHT", -1, 0)
                    b.nameClip:SetHeight(CELL)
                    b:Show()
                else
                    b:Hide()
                    b.tname, b.class, b.unit = nil, nil, nil
                end
            end
        end
        if panel.indivLabel then panel.indivLabel:Hide() end

        local playerBlock = maxPlayers > 0 and (maxPlayers * (CELL + 2)) or 0
        local y = playerY - playerBlock - 4
        for i, name in ipairs(list) do
            local r = row(i)
            r.pal = name
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", 6, y - (i - 1) * (CELL + 2))
            r:SetWidth(NAMEW + side + classColSpan())
            local p = (S and S.pals or pals)[name] or {}
            local tag = p.spec == 1 and " H" or p.spec == 2 and " P" or p.spec == 3 and " R" or ""
            local u = units and units[name] or (getRoster()[name])
            r.name:SetText(palLabel(name, u) .. FF.Hex(C.muted) .. tag .. (p.free and " *" or "") .. "|r")
            for c = 1, MAXC do
                local v = (A[name] or {})[c] or 0
                local cell = r.cells[c]
                cell:ClearAllPoints()
                -- Center blessing icon in the expanded class column.
                cell:SetPoint("LEFT", NAMEW + side + (c - 1) * (COLW + 2) + math.floor((COLW - CELL) / 2), 0)
                if v > 0 then
                    cell.tex:SetTexture(icon(v))
                    cell.tex:Show()
                else
                    cell.tex:Hide()
                end
                cell:SetAlpha((S or canEdit(name)) and 1 or 0.6)
            end
            r:Show()
        end
        for i = #list + 1, #panel.rows do panel.rows[i]:Hide() end

        local by = y - math.max(1, #list) * (CELL + 2) - 4
        panel.auto:ClearAllPoints()
        panel.auto:SetPoint("TOPLEFT", 6, by)
        panel.clear:SetPoint("LEFT", panel.auto, "RIGHT", 4, 0)
        panel.status:SetPoint("LEFT", panel.clear, "RIGHT", 6, 0)
        panel.status:SetText((#list == 0 and "no paladins" or (#list .. " paladin" .. (#list == 1 and "" or "s")))
            .. (S and " (preview)" or ""))
        panel:SetWidth(NAMEW + side + classColSpan() + 12)
        panel:SetHeight(-by + 26)
    end

    function M.TogglePanel(on)
        if on == nil then on = not (panel and panel:IsShown()) end
        db.panel = on and true or false
        if on then
            if not panel then buildPanel() end
            panel:Show()
            if IsInGroup() then
                sendSelf()
                send("REQ")
            end
            refreshPanel()
        elseif panel then
            panel:Hide()
        end
    end

    ---------------------------------------------------------------------------
    -- Buff helper: your assigned classes only (click to cast). No paladin list.
    --
    -- Combat (PallyPower-style secure buttons, own code):
    -- * Every casting button (Auto, the class cells, the player pop-out) is a
    --   SecureActionButtonTemplate. Their attributes are written only out of
    --   combat: on every layout, on PLAYER_REGEN_DISABLED (the last moment
    --   before lockdown) and again once PLAYER_REGEN_ENABLED fires.
    -- * Auto and the class cells hold a precomputed queue (most urgent first).
    --   A secure OnClick snippet steps to the next entry on every click and
    --   skips targets that are gone or dead, so clicks keep casting in combat.
    -- * Hovering a class cell opens its player pop-out from a secure OnEnter
    --   snippet (auto-hides), so that works in combat too.
    -- * Colours, icons, timers and counts are insecure and keep updating in
    --   combat; rows, sizes and positions wait for combat to end.
    ---------------------------------------------------------------------------
    local helper, hCells = nil, {}
    local HCELL_W, HCELL_H = 78, 24
    local GAP = 1
    local layoutPending = false

    local blessNameCache = {}
    local function blessNames(b)
        local cached = blessNameCache[b]
        if cached then return cached end
        local t = {}
        local function add(n)
            if type(n) == "string" then t[n] = true end
        end
        for _, id in ipairs(RANKS[b] or {}) do add(spellInfo(id)) end
        for _, id in ipairs(GREATER[b] or {}) do add(spellInfo(id)) end
        add(NAME_EN[b])
        add(GNAME_EN[b])
        local d = spellData(b)
        add(d.normal)
        add(d.greater)
        blessNameCache[b] = t
        return t
    end

    -- Last readable expiry per unit + blessing. Forever can hide aura data in
    -- combat ("secret" values); the remembered expiry keeps timers counting.
    local auraMemo = {}
    local memoKey
    do
        local lastGuid = {} -- [unit] = GUID read before it went secret
        memoKey = function(unit)
            local ok, g = pcall(UnitGUID, unit)
            if ok and readable(g) and type(g) == "string" then
                lastGuid[unit] = g
                return g
            end
            return lastGuid[unit] or unit
        end
    end
    -- Remaining seconds of blessing b on unit; true = up (time unknown); nil = missing.
    -- auraMemo[unit][b] = { exp = expiry or false (no timer), id = aura instance,
    -- lost = removal seen } or { missing = true } (last read: not on them).
    -- While combat or an encounter hides aura data, the blessing is only red
    -- once it's known gone: timer ran out, removal seen, or missing beforehand.
    local function auraRem(unit, b)
        if not (unit and b and b > 0) then return end
        local names = blessNames(b)
        local now = GetTime()
        local hidden, found, best, id
        local seen = 0
        for i = 1, 40 do
            local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, "HELPFUL")
            if not ok or not readable(a) then hidden = true break end
            if type(a) ~= "table" then break end
            seen = seen + 1
            local n = a.name
            if not readable(n) then
                hidden = true
            elseif names[n] then
                found = true
                if readable(a.auraInstanceID) then id = a.auraInstanceID end
                -- remembered so a blessing cast while auras are hidden gets a timer
                local sid, dur = a.spellId, a.duration
                if readable(sid) and readable(dur) and type(dur) == "number" and dur > 0 then
                    M.blessDur[sid] = dur
                end
                local exp = a.expirationTime
                if readable(exp) and type(exp) == "number" and exp > 0 then
                    local rem = exp - now
                    if not best or rem < best then best = rem end
                end
            end
        end
        -- An empty list can be the client hiding them; a readable list with
        -- auras on it but not this blessing means it's really gone.
        if not hidden and seen == 0 and InCombatLockdown() then
            hidden = true
        end
        if not hidden and seen == 0 and C_RestrictedActions and C_RestrictedActions.IsAddOnRestrictionActive and Enum.AddOnRestrictionType then
            for _, t in ipairs({ Enum.AddOnRestrictionType.Combat, Enum.AddOnRestrictionType.Encounter }) do
                local ok, on = pcall(C_RestrictedActions.IsAddOnRestrictionActive, t)
                if ok and readable(on) and on then hidden = true end
            end
        end
        local key = memoKey(unit)
        local m = auraMemo[key]
        if not m then
            m = {}
            auraMemo[key] = m
        end
        if found then
            m[b] = { exp = best and now + best or false, id = id }
            return best or true
        end
        local e = m[b]
        if hidden then
            if not e then return true end -- never seen either way: don't flag it
            if e.missing or e.lost then return end
            if e.exp == false then return true end
            if e.exp > now then return e.exp - now end
            return -- its timer ran out
        end
        m[b] = { missing = true }
    end

    local function inSpellRange(spell, unit)
        if not (spell and unit) then return true end
        local f = (C_Spell and C_Spell.IsSpellInRange) or IsSpellInRange
        if not f then return true end
        local ok, r = pcall(f, spell, unit)
        if ok and r ~= nil then
            if not readable(r) then return true end -- secret: can't tell
            return r == true or r == 1
        end
        -- No answer (offline, or too far away to see): use the group range check
        if UnitIsUnit(unit, "player") then return true end
        local ok2, inRange, checked = pcall(UnitInRange, unit)
        if ok2 and readable(inRange) and readable(checked) and checked then
            return inRange and true or false
        end
        return false
    end

    local function remScore(rem)
        if rem == nil then return -1 end -- missing = most urgent
        if type(rem) ~= "number" then return math.huge end
        return rem
    end

    -- Everyone you buff: class-assign members (unless they have a personal
    -- assign from you) and your personal assigns. cOnly limits it to one class.
    local function myTargets(cOnly)
        local out = {}
        if not (isPally and me) then return out end
        local a = assign[me] or {}
        for c = 1, MAXC do
            if not cOnly or cOnly == c then
                local g = tonumber(a[c]) or 0
                if not (CLASSVALID[g] and knownRank(g)) then g = 0 end
                for _, m in ipairs(classMembers(c)) do
                    local n = getNormal(me, c, m.name)
                    if n > 0 and VALID[n] and knownRank(n) then
                        out[#out + 1] = { unit = m.unit, b = n, c = c, indiv = true }
                    elseif g > 0 then
                        out[#out + 1] = { unit = m.unit, b = g, c = c }
                    end
                end
            end
        end
        return out
    end

    -- Cell state: "need" (all missing), "partial", "ok" (all up) or "idle"; plus lowest timer.
    local function classState(cOnly)
        local nMiss, nOk, minRem = 0, 0, nil
        for _, t in ipairs(myTargets(cOnly)) do
            if usable(t.unit) then
                local rem = auraRem(t.unit, t.b)
                if rem == nil then
                    nMiss = nMiss + 1
                else
                    nOk = nOk + 1
                    if type(rem) == "number" and (not minRem or rem < minRem) then minRem = rem end
                end
            end
        end
        if nMiss + nOk == 0 then return "idle" end
        if nOk == 0 then return "need" end
        if nMiss > 0 then return "partial", minRem end
        return "ok", minRem
    end

    -- Auto is red while anyone is missing a blessing from you.
    local function countAutoNeed()
        local n = 0
        for _, t in ipairs(myTargets()) do
            if usable(t.unit) and auraRem(t.unit, t.b) == nil then n = n + 1 end
        end
        return n
    end

    -- Cast queues for Auto (cOnly nil) or one class cell. Left-click: Greater
    -- when known, "Prefer Greater" is on and you carry Symbol of Kings, else the
    -- normal blessing. Right-click: Greater whenever known. Personal assigns are
    -- always the normal blessing. A Greater entry lists every class member as a
    -- possible target (first alive one is used). Order: in range, then missing,
    -- then lowest time left.
    local function buildQueue(cOnly)
        local lists, groups = { L = {}, R = {} }, { L = {}, R = {} }
        local reagent = symbolCount() > 0
        for _, t in ipairs(myTargets(cOnly)) do
            if usable(t.unit) then
                local score = remScore(auraRem(t.unit, t.b))
                local nSpell = normalSpell(t.b)
                local gSpell = (not t.indiv) and greaterKnown(t.b) or nil
                local spells = {
                    L = (gSpell and db.greater and reagent and gSpell) or nSpell or gSpell,
                    R = gSpell or nSpell,
                }
                for side, spell in pairs(spells) do
                    local member = { unit = t.unit, score = score, near = inSpellRange(spell, t.unit) }
                    local list = lists[side]
                    -- Out of range: left out while the queue can still be rebuilt
                    -- (out of combat, every 2 s); the secure click can't test range.
                    if not member.near and not InCombatLockdown() then
                        -- skipped
                    elseif spell == gSpell then
                        local key = t.c .. ":" .. t.b
                        local e = groups[side][key]
                        if not e then
                            e = { spell = spell, members = {} }
                            groups[side][key] = e
                            list[#list + 1] = e
                        end
                        e.members[#e.members + 1] = member
                    else
                        list[#list + 1] = { spell = spell, members = { member } }
                    end
                end
            end
        end
        local function better(x, y)
            if x.near ~= y.near then return x.near end
            if x.score ~= y.score then return x.score < y.score end
            return x.unit < y.unit
        end
        for _, list in pairs(lists) do
            for _, e in ipairs(list) do
                table.sort(e.members, better)
                e.near, e.score, e.unit = e.members[1].near, e.members[1].score, e.members[1].unit
            end
            table.sort(list, function(x, y)
                if better(x, y) then return true end
                if better(y, x) then return false end
                return x.spell < y.spell
            end)
        end
        return lists.L, lists.R
    end

    -- Write a queue into a secure button's attributes (out of combat only).
    -- The step index is kept while the queue is unchanged, so repeated clicks
    -- move on to the next target instead of retrying the same one.
    local function applyQueue(btn, L, R)
        L, R = L or {}, R or {}
        local parts = {}
        for _, list in ipairs({ L, R }) do
            for _, e in ipairs(list) do
                parts[#parts + 1] = e.spell
                for _, m in ipairs(e.members) do parts[#parts + 1] = m.unit end
                parts[#parts + 1] = ";"
            end
            parts[#parts + 1] = "|"
        end
        local sig = table.concat(parts, ",")
        if btn.ffSig == sig then return end
        btn.ffSig = sig
        for side, list in pairs({ L = L, R = R }) do
            local pfx = "ff" .. side
            btn:SetAttribute(pfx .. "n", #list)
            btn:SetAttribute(pfx .. "i", 0)
            for i, e in ipairs(list) do
                btn:SetAttribute(pfx .. "s" .. i, e.spell)
                btn:SetAttribute(pfx .. "k" .. i, #e.members)
                for j, m in ipairs(e.members) do
                    btn:SetAttribute(pfx .. "u" .. i .. "_" .. j, m.unit)
                end
            end
        end
    end

    -- Secure OnClick (runs in combat): pick the next queue entry with a living,
    -- friendly target and point the button's "unit" / "spell" at it.
    local QUEUE_SNIPPET = [[
        if self:GetAttribute("ffskip") then
            self:SetAttribute("ffskip", nil)
            return false
        end
        local pfx = button == "RightButton" and "ffR" or "ffL"
        local n = self:GetAttribute(pfx .. "n") or 0
        local i = self:GetAttribute(pfx .. "i") or 0
        for step = 1, n do
            i = i % n + 1
            local k = self:GetAttribute(pfx .. "k" .. i) or 0
            for j = 1, k do
                local u = self:GetAttribute(pfx .. "u" .. i .. "_" .. j)
                if u and SecureCmdOptionParse("[@" .. u .. ",help,nodead] 1") then
                    self:SetAttribute(pfx .. "i", i)
                    self:SetAttribute("unit", u)
                    self:SetAttribute("spell", self:GetAttribute(pfx .. "s" .. i))
                    return
                end
            end
        end
        return false
    ]]
    -- Secure OnEnter (runs in combat): show this cell's player pop-out, hide the others.
    local POP_ENTER = ([[
        local slot = self:GetAttribute("ffslot")
        for j = 1, %d do
            local p = self:GetFrameRef("ffpop" .. j)
            if p and j ~= slot then p:Hide() end
        end
        local pop = self:GetFrameRef("ffpop" .. slot)
        if pop and (self:GetAttribute("ffpopn") or 0) > 0 then
            pop:Show()
            pop:RegisterAutoHide(0.5)
            pop:AddToAutoHide(self)
        end
    ]]):format(MAXC)

    local function classIconPath(c)
        local cls = CLASS[c]
        if not cls then return "Interface\\Icons\\INV_Misc_QuestionMark" end
        return "Interface\\Icons\\ClassIcon_" .. cls:sub(1, 1) .. cls:sub(2):lower()
    end

    -- Classes you buff that are in the group (class assign or personal assigns).
    local function helperRows()
        refreshIdentity()
        if not (isPally and me) then return {} end
        scanSelf()
        rosterDirty = true
        local rows = {}
        for c = 1, MAXC do
            if #myTargets(c) > 0 then rows[#rows + 1] = { c = c } end
        end
        return rows
    end

    local function titleH()
        return db.showTitle and UI.TITLE_H or 0
    end

    local function helperIsLocked()
        return db.helperLocked ~= false
    end

    -- h: the helper (default) or the preview's stand-in frame.
    local function applyAssignLockColor(h)
        h = h or helper
        local ab = h and h.assignBtn
        if not ab then return end
        local c = helperIsLocked() and C.bad or C.good -- red locked, green unlocked
        if ab.cog then ab.cog:SetVertexColor(c[1], c[2], c[3], 1) end
        if ab.dot then ab.dot:SetColorTexture(c[1], c[2], c[3], 1) end
        if ab.label then ab.label:SetTextColor(c[1], c[2], c[3]) end
    end

    -- Out of combat only (the helper holds secure buttons).
    local function applyHelperLock(h)
        h = h or helper
        if not h or InCombatLockdown() then return end
        local locked = helperIsLocked()
        h.unlocked = not locked
        -- Drag via empty frame area only when unlocked and frameless.
        -- Do not call UI.Display SetUnlocked — it paints a border over frameless chrome.
        h:EnableMouse(not locked and not db.showTitle)
        applyAssignLockColor(h)
    end

    local function applyHelperChrome(h)
        h = h or helper
        if not h then return end
        local titled = db.showTitle and true or false
        h.bar:SetShown(titled)
        if titled then
            FF.SetBg(h, C.bg)
            FF.SetBorder(h, C.border)
        else
            FF.SetBg(h, { 0, 0, 0, 0 })
            FF.SetBorder(h, { 0, 0, 0, 0 })
        end
        applyHelperLock(h)
    end

    -- Immediate drag (OnMouseDown) avoids the RegisterForDrag threshold that jumps
    -- the frame away from the cursor — the old PallyPower lag. Out of combat only.
    local dragOriginX, dragOriginY
    local function helperStopDrag()
        if not helper or not helper._ffDragging then return false end
        helper._ffDragging = false
        helper:StopMovingOrSizing()
        FF.SavePosition(helper, "BlessingsHelper")
        local x, y = GetCursorPosition()
        helper._ffDragged = dragOriginX and (math.abs(x - dragOriginX) > 3 or math.abs(y - dragOriginY) > 3) or false
        dragOriginX, dragOriginY = nil, nil
        return helper._ffDragged
    end
    local function bindHelperDrag(frame, opts)
        opts = opts or {}
        frame:RegisterForDrag() -- clear any inherited drag scripts
        frame:SetScript("OnDragStart", nil)
        frame:SetScript("OnDragStop", nil)
        frame:SetScript("OnMouseDown", function(_, button)
            if button ~= "LeftButton" or not helper then return end
            helper._ffDragged = false
            if helperIsLocked() or InCombatLockdown() then return end
            if frame.ffQueue then frame:SetAttribute("ffskip", nil) end
            if opts.shift and not IsShiftKeyDown() then return end
            dragOriginX, dragOriginY = GetCursorPosition()
            helper._ffDragging = true
            helper:StartMoving()
        end)
        frame:SetScript("OnMouseUp", function(_, button)
            if button ~= "LeftButton" then return end
            -- A drag must not also cast: the secure click snippet skips one click.
            if helperStopDrag() and frame.ffQueue and not InCombatLockdown() then
                frame:SetAttribute("ffskip", true)
            end
        end)
    end

    local formatRem = function(sec)
        if type(sec) ~= "number" or sec < 0 then return "" end
        local fmt = db.timerFormat or "m:ss"
        local m, s = math.floor(sec / 60), math.floor(sec % 60)
        if fmt == "m" then
            return tostring(m) .. "m"
        elseif fmt == "h:mm:ss" then
            local h = math.floor(sec / 3600)
            m = math.floor(sec % 3600 / 60)
            if h > 0 then return ("%d:%02d:%02d"):format(h, m, s) end
            return ("%d:%02d"):format(m, s)
        elseif fmt == "compact" then
            return FF.Clock(sec)
        end
        -- Full m:ss (default) — wide enough at UI scale ~0.71
        return ("%d:%02d"):format(m, s)
    end

    -- Insecure paint (safe in combat): colours, icon tint and timer text only.
    local paintActive = function(b, state, remNum)
        -- state: "need" (all missing/red) | "partial" (some missing/orange+timer) | "ok" (all buffed/green) | "idle"
        local useBorder, useTimer, useFill = db.activeBorder, db.activeTimer, db.activeFill
        local function setTimer(text, color)
            if not b.timer then return end
            b.timer:SetText(text or "")
            if color then b.timer:SetTextColor(color[1], color[2], color[3]) end
        end
        local function tintBless(color)
            if not b.blessTex then return end
            if db.activeIcon and db.activeColorIcon and color then
                b.blessTex:SetVertexColor(color[1], color[2], color[3], 1)
                if b.colorOverlay then
                    b.colorOverlay:SetColorTexture(color[1], color[2], color[3], 0.4)
                    b.colorOverlay:Show()
                end
            else
                b.blessTex:SetVertexColor(1, 1, 1, 1)
                if b.colorOverlay then b.colorOverlay:Hide() end
            end
        end
        if state == "need" then
            FF.SetBg(b, useFill and { C.bad[1] * 0.35, C.bad[2] * 0.35, C.bad[3] * 0.35, 1 } or C.row)
            FF.SetBorder(b, useBorder and C.bad or C.border)
            setTimer("")
            tintBless(C.bad)
        elseif state == "partial" then
            FF.SetBg(b, useFill and { C.warn[1] * 0.3, C.warn[2] * 0.3, C.warn[3] * 0.3, 1 } or C.row)
            FF.SetBorder(b, useBorder and C.warn or C.border)
            if useTimer and remNum then
                setTimer(formatRem(remNum), C.warn)
            else
                setTimer("")
            end
            tintBless(C.warn)
        elseif state == "ok" then
            FF.SetBg(b, useFill and { C.good[1] * 0.25, C.good[2] * 0.25, C.good[3] * 0.25, 1 } or C.row)
            FF.SetBorder(b, useBorder and C.good or C.border)
            if useTimer and remNum then
                setTimer(formatRem(remNum), C.good)
            else
                setTimer("")
            end
            tintBless(C.good)
        else
            FF.SetBg(b, C.row)
            FF.SetBorder(b, C.border)
            setTimer("")
            tintBless(nil)
        end
    end

    -- Pop-out player row: icon / colour / timer (insecure, safe in combat).
    local function paintPopButton(pb)
        if not (pb.tname and pb.class) then return end
        local own = getNormal(me, pb.class, pb.tname)
        local g = tonumber((assign[me] or {})[pb.class]) or 0
        local showB = own > 0 and own or g
        if showB > 0 and VALID[showB] then
            pb.blessTex:SetTexture(icon(showB))
            pb.blessTex:Show()
            if pb.unit and usable(pb.unit) then
                local rem = auraRem(pb.unit, showB)
                paintActive(pb, rem == nil and "need" or "ok", type(rem) == "number" and rem or nil)
            else
                paintActive(pb, "idle")
            end
        else
            pb.blessTex:Hide()
            paintActive(pb, "idle")
        end
    end
    local function paintPop(pop)
        for _, pb in ipairs(pop.buttons) do
            if pb:IsShown() then paintPopButton(pb) end
        end
    end

    local function makeQueueButton(name, parent)
        local b = CreateFrame("Button", name, parent, "SecureActionButtonTemplate")
        b:RegisterForClicks("AnyUp")
        b:SetAttribute("useOnKeyDown", false) -- one click = one cast (and one queue step)
        b:SetAttribute("type", "spell")
        b.ffQueue = true
        return b
    end

    -- Look of a player pop-out row and a class cell (shared with the preview).
    PV.popLook = function(pb)
        pb:SetSize(72, HCELL_H)
        FF.Skin(pb, "row")
        pb.blessTex = iconIn(pb, 1)
        pb.blessTex:ClearAllPoints()
        pb.blessTex:SetPoint("RIGHT", -2, 0)
        pb.blessTex:SetSize(HCELL_H - 4, HCELL_H - 4)
        pb.timer = FF.Text(pb, "small")
        pb.timer:SetJustifyH("RIGHT")
        pb.timer:SetWidth(36)
        pb.timer:SetPoint("RIGHT", pb.blessTex, "LEFT", -2, 0)
        -- Clip frame sized to the name slot; text is left-only so it cuts off (no "...").
        pb.nameClip, pb.name = clipLabel(pb, "small")
        pb.nameClip:SetPoint("LEFT", 3, 0)
        pb.nameClip:SetPoint("RIGHT", pb.timer, "LEFT", -2, 0)
        pb.nameClip:SetHeight(HCELL_H)
    end
    PV.cellLook = function(b)
        b:SetSize(HCELL_W, HCELL_H)
        FF.Skin(b, "row")
        b.classTex = iconIn(b, 1)
        b.classTex:ClearAllPoints()
        b.classTex:SetPoint("LEFT", 1, 0)
        b.classTex:SetSize(HCELL_H - 4, HCELL_H - 4)
        b.blessTex = iconIn(b, 1)
        b.blessTex:ClearAllPoints()
        b.blessTex:SetPoint("LEFT", b.classTex, "RIGHT", 1, 0)
        b.blessTex:SetSize(HCELL_H - 4, HCELL_H - 4)
        -- Coloured wash over the blessing icon (green = buffed, red = missing).
        b.colorOverlay = b:CreateTexture(nil, "OVERLAY", nil, 7)
        b.colorOverlay:SetAllPoints(b.blessTex)
        b.colorOverlay:SetColorTexture(1, 1, 1, 0.45)
        b.colorOverlay:Hide()
        b.timer = FF.Text(b, "small")
        b.timer:SetPoint("LEFT", b.blessTex, "RIGHT", 2, 0)
        b.timer:SetPoint("RIGHT", -1, 0)
        b.timer:SetJustifyH("CENTER")
    end
    -- Auto Buff ("auto") or Assignments cog ("assign") button.
    PV.ctrlLook = function(b, kind)
        b:SetSize(HCELL_W, HCELL_H)
        if kind ~= "auto" then
            b:EnableMouse(true)
            b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        end
        FF.Skin(b, "row")
        if kind == "auto" then
            b.label = FF.Text(b, "small")
            b.label:SetPoint("CENTER")
            b.label:SetJustifyH("CENTER")
            b.label:SetText("Auto")
        else
            b.cog = b:CreateTexture(nil, "ARTWORK")
            b.cog:SetSize(16, 16)
            b.cog:SetPoint("CENTER")
            b.cog:SetTexture("Interface\\Buttons\\UI-OptionsButton")
        end
    end

    local function makePopButton(pop, i, k)
        local pb = CreateFrame("Button", "FreshFixesBlessPop" .. i .. "P" .. k, pop, "SecureActionButtonTemplate")
        pb:RegisterForClicks("AnyUp")
        pb:SetAttribute("useOnKeyDown", false)
        pb:SetAttribute("type", "ffnoop")
        -- Shift-right-click clears the personal assign (PreClick) instead of casting.
        pb:SetAttribute("shift-type2", "ffnoop")
        pb:EnableMouseWheel(true)
        PV.popLook(pb)
        -- Personal-assign edits are plain data (also fine in combat); the
        -- buttons' targets/spells follow at the next out-of-combat layout.
        pb:SetScript("OnMouseWheel", function(_, delta)
            if not pb.tname or not pb.class or not me then return end
            cycleNormal(me, pb.class, pb.tname, delta > 0 and -1 or 1, true)
            paintPopButton(pb)
            refreshHelper()
        end)
        pb:SetScript("PreClick", function(_, button)
            if button == "RightButton" and IsShiftKeyDown() and pb.tname and pb.class and me then
                setNormal(me, pb.class, pb.tname, 0)
            end
        end)
        pb:SetScript("PostClick", function(self) M.NoteClick(self) refreshHelper() end)
        pb:SetScript("OnEnter", function(self)
            if not db.helperTips or not (pb.tname and pb.class) then return end
            local own = getNormal(me, pb.class, pb.tname)
            local g = tonumber((assign[me] or {})[pb.class]) or 0
            local tip = dispName(pb.tname, pb.unit)
            if own > 0 then tip = tip .. "\nPersonal: " .. blessLabel(own) end
            if g > 0 then tip = tip .. "\nClass: " .. blessLabel(g) end
            tip = tip .. "\nLeft-click: cast (Greater with Symbol of Kings) · Right-click: normal blessing"
                .. "\nScroll: cycle personal blessing · Shift-right-click: clear personal"
            FF.Tip(self, tip, "Player")
        end)
        pb:SetScript("OnLeave", FF.HideTip)
        pb:Hide()
        return pb
    end

    -- Out of combat only.
    local function buildHelper()
        -- Frameless display: title bar optional (off by default).
        helper = UI.Display("BlessingsHelper", HCELL_W, HCELL_H, { "CENTER" })
        helper:SetFrameStrata("MEDIUM")
        helper:SetToplevel(true)
        -- Replace Display's lagged RegisterForDrag with immediate mouse drag.
        bindHelperDrag(helper)
        helper.bar = CreateFrame("Frame", nil, helper)
        helper.bar:SetPoint("TOPLEFT", 1, -1)
        helper.bar:SetPoint("TOPRIGHT", -1, -1)
        helper.bar:SetHeight(UI.TITLE_H)
        FF.Skin(helper.bar, "panel", false)
        helper.bar:EnableMouse(true)
        bindHelperDrag(helper.bar)
        helper.title = FF.Text(helper.bar, "small")
        helper.title:SetPoint("LEFT", 5, 0)
        helper.title:SetText("Buffs")
        helper.close = UI.CloseButton(helper.bar, function()
            if InCombatLockdown() then return end
            db.helper = false
            helper:Hide()
        end)
        helper.close:SetSize(UI.TITLE_H, UI.TITLE_H)
        helper.close:SetPoint("RIGHT", 0, 0)
        helper.empty = FF.Text(helper, "small")
        helper.empty:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
        -- Secure header that runs the click / hover snippets.
        local hdr = CreateFrame("Frame", nil, helper, "SecureHandlerBaseTemplate")
        helper.hdr = hdr

        -- Auto Buff: each click casts the next queued blessing (works in combat).
        local auto = makeQueueButton("FreshFixesBlessAuto", helper)
        PV.ctrlLook(auto, "auto")
        -- Out of combat: rebuild the queue at click time, so range is current
        auto:SetScript("PreClick", function(self)
            if not InCombatLockdown() then applyQueue(self, buildQueue(nil)) end
        end)
        auto:SetScript("PostClick", function(self) M.NoteClick(self) refreshHelper() end)
        auto:SetScript("OnEnter", function(self)
            if not db.helperTips then return end
            FF.Tip(self,
                "Each click casts the next blessing you owe: missing first, then the oldest.\nLeft-click: Greater when you have Symbol of Kings (and Prefer Greater is on), otherwise Normal.\nRight-click: Greater whenever known.\nWorks in combat (targets are refreshed out of combat).",
                "Auto Buff")
        end)
        auto:SetScript("OnLeave", FF.HideTip)
        SecureHandlerWrapScript(auto, "OnClick", hdr, QUEUE_SNIPPET)
        bindHelperDrag(auto)
        helper.autoBtn = auto

        -- Assignments control (cog, insecure): left = toggle panel, right = lock/unlock (green/red).
        local ab = CreateFrame("Button", nil, helper)
        PV.ctrlLook(ab, "assign")
        ab:SetScript("OnClick", function(_, btn)
            if btn == "RightButton" then
                if InCombatLockdown() then return end -- the helper can't move in combat anyway
                db.helperLocked = not helperIsLocked()
                applyHelperLock()
                if GameTooltip and GameTooltip:IsOwned(ab) then
                    ab:GetScript("OnEnter")(ab)
                end
            else
                -- Ignore left-click if this press was a drag.
                if helper._ffDragged then helper._ffDragged = false; return end
                M.TogglePanel()
            end
        end)
        ab:SetScript("OnEnter", function(self)
            if not db.helperTips then return end
            local lockTip = helperIsLocked()
                and "Right-click to unlock (green) and drag the helper"
                or "Right-click to lock (red)"
            FF.Tip(self, "Left-click: toggle blessing assignments\n" .. lockTip, "Assignments")
        end)
        ab:SetScript("OnLeave", FF.HideTip)
        bindHelperDrag(ab)
        helper.assignBtn = ab

        -- Player pop-outs (one per class row), then the class cells.
        local pops = {}
        for i = 1, MAXC do
            local pop = CreateFrame("Frame", nil, helper, "SecureFrameTemplate")
            pop:SetFrameStrata("DIALOG")
            pop:SetSize(1, 1)
            pop.buttons = {}
            for k = 1, MAXPERCLASS do
                pop.buttons[k] = makePopButton(pop, i, k)
            end
            pop:Hide()
            pops[i] = pop
        end
        for i = 1, MAXC do
            local b = makeQueueButton("FreshFixesBlessCell" .. i, helper)
            PV.cellLook(b)
            b.pop = pops[i]
            b:SetAttribute("ffslot", i)
            b:SetAttribute("ffpopn", 0)
            for j = 1, MAXC do
                SecureHandlerSetFrameRef(b, "ffpop" .. j, pops[j])
            end
            -- Insecure part of the hover: freshen the pop-out the secure snippet just showed.
            b:SetScript("OnEnter", function(self)
                if self.pop:IsShown() then paintPop(self.pop) end
            end)
            b:SetScript("PostClick", function(self) M.NoteClick(self) refreshHelper() end)
            SecureHandlerWrapScript(b, "OnClick", helper.hdr, QUEUE_SNIPPET)
            SecureHandlerWrapScript(b, "OnEnter", helper.hdr, POP_ENTER)
            -- Shift-drag cells so a normal click still casts.
            bindHelperDrag(b, { shift = true })
            b:Hide()
            hCells[i] = b
        end
        applyHelperChrome()
    end

    local ICON_SZ = HCELL_H - 4
    local TIMER_ROW = 12 -- above/below icon row

    local function timerSide()
        local p = db.timerPos
        if p == "left" or p == "right" or p == "above" or p == "below" then return p end
        -- Default: right when vertical, below when horizontal.
        return (db.layout ~= "horizontal") and "right" or "below"
    end

    local function iconsW()
        local w = ICON_SZ
        if db.activeIcon then w = w + 1 + ICON_SZ end
        return w
    end

    local function minColW()
        local side = timerSide()
        local iw = 1 + iconsW() + 1
        if db.activeTimer and (side == "left" or side == "right") then
            -- Need room for icons + a readable timer slot.
            return math.max(48, iw + 20)
        end
        return math.max(28, iw)
    end

    local function cellW()
        local w = tonumber(db.colWidth) or 80
        if w < minColW() then w = minColW() end
        if w > 140 then w = 140 end
        return w
    end

    local function cellH()
        local side = timerSide()
        if db.activeTimer and (side == "above" or side == "below") then return HCELL_H + TIMER_ROW end
        return HCELL_H
    end

    local function placeIconPair(b, x, y, fromTop)
        b.classTex:ClearAllPoints()
        b.classTex:SetSize(ICON_SZ, ICON_SZ)
        if fromTop then
            b.classTex:SetPoint("TOPLEFT", x, y)
        else
            b.classTex:SetPoint("LEFT", x, y)
        end
        if db.activeIcon then
            b.blessTex:ClearAllPoints()
            b.blessTex:SetSize(ICON_SZ, ICON_SZ)
            b.blessTex:SetPoint("LEFT", b.classTex, "RIGHT", 1, 0)
        end
    end

    -- Out of combat only (sizes a secure button).
    local function layoutCell(b)
        local showIcon = db.activeIcon and true or false
        local showTimer = db.activeTimer and true or false
        local cw, ch = cellW(), cellH()
        local side = timerSide()

        b.classTex:ClearAllPoints()
        b.classTex:SetSize(ICON_SZ, ICON_SZ)
        b.blessTex:SetShown(showIcon)
        if showIcon then
            b.blessTex:ClearAllPoints()
            b.blessTex:SetSize(ICON_SZ, ICON_SZ)
            if b.colorOverlay then
                b.colorOverlay:ClearAllPoints()
                b.colorOverlay:SetAllPoints(b.blessTex)
            end
        elseif b.colorOverlay then
            b.colorOverlay:Hide()
        end
        b.timer:SetShown(showTimer)
        b.timer:ClearAllPoints()
        b.timer:SetJustifyH("CENTER")

        if not showTimer then
            placeIconPair(b, 1, 0, false)
            b:SetSize(cw, ch)
            return
        end

        local iw = iconsW()
        if side == "below" then
            local x = math.floor((cw - iw) / 2)
            local iy = -math.floor((HCELL_H - ICON_SZ) / 2)
            placeIconPair(b, x, iy, true)
            b.timer:SetPoint("BOTTOMLEFT", 1, 1)
            b.timer:SetPoint("BOTTOMRIGHT", -1, 1)
        elseif side == "above" then
            local x = math.floor((cw - iw) / 2)
            b.timer:SetPoint("TOPLEFT", 1, -1)
            b.timer:SetPoint("TOPRIGHT", -1, -1)
            b.classTex:ClearAllPoints()
            b.classTex:SetSize(ICON_SZ, ICON_SZ)
            b.classTex:SetPoint("BOTTOMLEFT", x, math.floor((HCELL_H - ICON_SZ) / 2))
            if showIcon then
                b.blessTex:ClearAllPoints()
                b.blessTex:SetSize(ICON_SZ, ICON_SZ)
                b.blessTex:SetPoint("LEFT", b.classTex, "RIGHT", 1, 0)
            end
        elseif side == "left" then
            -- Timer in left slot (centered), icons on the right.
            local ix = cw - 1 - iw
            placeIconPair(b, ix, 0, false)
            b.timer:SetPoint("LEFT", 1, 0)
            b.timer:SetPoint("RIGHT", b.classTex, "LEFT", -2, 0)
        else
            -- right (default vertical): icons left, timer centered in remaining width.
            placeIconPair(b, 1, 0, false)
            local anchor = showIcon and b.blessTex or b.classTex
            b.timer:SetPoint("LEFT", anchor, "RIGHT", 2, 0)
            b.timer:SetPoint("RIGHT", -1, 0)
        end
        b:SetSize(cw, ch)
    end

    -- Out of combat only: wire a class cell's pop-out (targets, spells, labels).
    local function hidePop(cell)
        cell:SetAttribute("ffpopn", 0)
        cell.pop:Hide()
        for _, pb in ipairs(cell.pop.buttons) do
            pb.class, pb.tname, pb.unit = nil, nil, nil
            pb:Hide()
        end
    end
    local function layoutPop(cell, c)
        local pop = cell.pop
        local members = classMembers(c)
        local n = math.min(#members, MAXPERCLASS)
        local pw = tonumber(db.playerWidth) or 90
        if pw < 60 then pw = 60 elseif pw > 160 then pw = 160 end
        pop:ClearAllPoints()
        if db.popSide == "right" then
            pop:SetPoint("TOPLEFT", cell, "TOPRIGHT", GAP, 0)
        else
            pop:SetPoint("TOPRIGHT", cell, "TOPLEFT", -GAP, 0)
        end
        pop:SetSize(pw, math.max(1, n * HCELL_H + math.max(0, n - 1) * GAP))
        local reagent = symbolCount() > 0
        local g = tonumber((assign[me] or {})[c]) or 0
        local gSpell = CLASSVALID[g] and greaterKnown(g) or nil
        for k, pb in ipairs(pop.buttons) do
            local m = k <= n and members[k] or nil
            if m then
                pb.class, pb.tname, pb.unit = c, m.name, m.unit
                pb:SetSize(pw, HCELL_H)
                pb:ClearAllPoints()
                pb:SetPoint("TOPLEFT", 0, -((k - 1) * (HCELL_H + GAP)))
                pb.name:SetText(dispName(m.name, m.unit))
                local own = getNormal(me, c, m.name)
                local eff = own > 0 and own or g
                local nSpell = VALID[eff] and normalSpell(eff) or nil
                local left = (gSpell and db.greater and reagent and gSpell) or nSpell or gSpell
                pb:SetAttribute("unit", m.unit)
                pb:SetAttribute("type", left and "spell" or "ffnoop")
                pb:SetAttribute("spell", left)
                pb:SetAttribute("type2", nSpell and "spell" or "ffnoop")
                pb:SetAttribute("spell2", nSpell)
                pb:Show()
            else
                pb.class, pb.tname, pb.unit = nil, nil, nil
                pb:SetAttribute("type", "ffnoop")
                pb:SetAttribute("type2", "ffnoop")
                pb:SetAttribute("unit", nil)
                pb:SetAttribute("spell", nil)
                pb:SetAttribute("spell2", nil)
                pb:Hide()
            end
        end
        cell:SetAttribute("ffpopn", n)
        if n == 0 then pop:Hide() end
    end

    local function applyAssignLook(h)
        h = h or helper
        local ab = h and h.assignBtn
        if not ab then return end
        FF.Skin(ab, "row")
        if ab.cog then ab.cog:Show() end
        if ab.dot then ab.dot:Hide() end
        if ab.label then ab.label:SetText("") end
        applyAssignLockColor(h)
    end

    -- Insecure repaint from live data: runs in and out of combat.
    local function paintHelper()
        if not (helper and helper:IsShown()) then return end
        local auto = helper.autoBtn
        if auto:IsShown() then
            paintActive(auto, countAutoNeed() > 0 and "need" or "ok")
        end
        local a = me and assign[me] or {}
        for _, b in ipairs(hCells) do
            if b:IsShown() and b.classId then
                local g = tonumber(a[b.classId]) or 0
                if db.activeIcon then
                    if CLASSVALID[g] then
                        b.blessTex:SetTexture(icon(g))
                        b.blessTex:Show()
                    else
                        b.blessTex:Hide()
                    end
                end
                local state, rem = classState(b.classId)
                paintActive(b, state, rem)
                if b.pop:IsShown() then paintPop(b.pop) end
            end
        end
    end

    -- Out of combat only: rows, sizes, positions and every secure attribute.
    -- pv: the preview's insecure stand-in (sample rows; no queues, attributes or pop-outs).
    local function layoutHelper(pv)
        local H = pv or helper
        local cells = pv and pv.cells or hCells
        local rows = pv and pv.rows or (isPally and helperRows() or {})
        local vertical = db.layout ~= "horizontal"
        local edge = db.showTitle and 4 or 0
        local top = titleH() + (db.showTitle and 2 or 0)
        local cw, ch = cellW(), cellH()
        local showAuto = db.autoBtn ~= false and (isPally or pv ~= nil)
        local showAssign = db.assignBtn ~= false
        local showTop = showAuto or showAssign
        local ctrls = {}
        if db.ctrlOrder ~= "auto_assign" then
            if showAssign then ctrls[#ctrls + 1] = "assign" end
            if showAuto then ctrls[#ctrls + 1] = "auto" end
        else
            if showAuto then ctrls[#ctrls + 1] = "auto" end
            if showAssign then ctrls[#ctrls + 1] = "assign" end
        end
        local ctrlH = showTop and HCELL_H or 0
        local ctrlGap = (showTop and #rows > 0) and GAP or 0

        local auto, ab = H.autoBtn, H.assignBtn
        auto:Hide()
        ab:Hide()
        if not pv then -- sample data never reaches the secure buttons
            if showAuto then
                applyQueue(auto, buildQueue(nil))
            else
                applyQueue(auto)
            end
        end
        local half = math.max(24, math.floor((cw - GAP) / 2))
        local widths = (#ctrls == 2) and { half, cw - half - GAP } or { cw }
        local x = edge
        for i, key in ipairs(ctrls) do
            local f = key == "auto" and auto or ab
            f:SetSize(widths[i], HCELL_H)
            f:ClearAllPoints()
            f:SetPoint("TOPLEFT", x, -top)
            f:Show()
            x = x + widths[i] + GAP
        end

        for i, row in ipairs(rows) do
            local b = cells[i]
            local bx, by
            if vertical then
                bx, by = edge, top + ctrlH + ctrlGap + (i - 1) * (ch + GAP)
            else
                bx, by = edge + (showTop and (cw + GAP) or 0) + (i - 1) * (cw + GAP), top
            end
            layoutCell(b)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", bx, -by)
            b.classId = row.c
            FF.SetIcon(b.classTex, classIconPath(row.c))
            if not pv then
                applyQueue(b, buildQueue(row.c))
                layoutPop(b, row.c)
            end
            b:Show()
        end
        for i = #rows + 1, #cells do
            local b = cells[i]
            if not pv then
                applyQueue(b)
                hidePop(b)
            end
            b.classId = nil
            b:Hide()
        end

        local n = #rows
        if vertical then
            local body = ctrlH + ctrlGap + (n > 0 and (n * ch + (n - 1) * GAP) or 0)
            if body == 0 then body = HCELL_H end
            H:SetSize(cw + edge * 2, top + body + edge)
        else
            local body = (showTop and cw or 0) + ctrlGap + (n > 0 and (n * cw + (n - 1) * GAP) or 0)
            if body == 0 then body = cw end
            H:SetSize(body + edge * 2, top + math.max(ch, ctrlH) + edge)
        end
        H.empty:ClearAllPoints()
        H.empty:SetPoint("TOPLEFT", edge, -(top + ctrlH + ctrlGap))
        H.empty:SetText((isPally and n == 0 and not showTop) and "No assignments" or "")
        H:Show()
    end

    local helperPending = false
    local function doRefreshHelper()
        helperPending = false
        if InCombatLockdown() then
            -- Secure frames are locked: repaint only, lay out after combat.
            layoutPending = true
            paintHelper()
            return
        end
        layoutPending = false
        if PV.data then -- preview owns the screen; PV.stop lays the real helper out again
            PV.layout()
            return
        end
        -- Helper (and assignments control) shows whenever the module wants it —
        -- not only for paladins, so leads can open the panel from the cog.
        if not db.helper then
            if helper then helper:Hide() end
            return
        end
        if not helper then buildHelper() end
        if helper._ffDragging or (helper.IsMoving and helper:IsMoving()) then return end
        applyHelperChrome()
        applyAssignLook()
        layoutHelper()
        paintHelper()
    end

    refreshHelper = function()
        if helperPending then return end
        helperPending = true
        C_Timer.After(0.3, doRefreshHelper)
    end

    M.Refresh = changed

    ---------------------------------------------------------------------------
    -- Raid-frame missing-blessing icons (centre of each unit frame).
    -- Shows the blessing YOU assigned that they still lack (individual override,
    -- else class assign). Insecure overlays; pool grown out of combat.
    ---------------------------------------------------------------------------
    local raidIconPool, raidIconLit = {}, {} -- lit[name] = { frames = {}, bless = n }
    local RAID_ICON_POOL = 48
    local raidIconPending = false

    local function makeRaidMissIcon()
        local o = CreateFrame("Frame", nil, UIParent)
        o:Hide()
        o:EnableMouse(false)
        o.tex = o:CreateTexture(nil, "OVERLAY", nil, 7)
        o.tex:SetAllPoints()
        o.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        o.tex:SetAlpha(0.95)
        -- Put the indicator on unit frame f in the chosen style and position.
        function o:Place(f, size, tex)
            local style, point = db.raidMissingStyle or "icon", db.raidMissingPoint or "CENTER"
            local c = db.raidMissingColor or { r = 1, g = 0.2, b = 0.2 }
            self:SetFrameStrata(f:GetFrameStrata())
            self:SetFrameLevel(math.min(10000, f:GetFrameLevel() + 25))
            self:ClearAllPoints()
            if style == "tint" then
                self:SetAllPoints(f)
                self.tex:SetTexCoord(0, 1, 0, 1)
                self.tex:SetColorTexture(c.r, c.g, c.b, 0.35)
            else
                self:SetSize(size, size)
                local x = point:find("LEFT") and 2 or point:find("RIGHT") and -2 or 0
                local y = point:find("TOP") and -2 or point:find("BOTTOM") and 2 or 0
                self:SetPoint(point, f, point, x, y)
                if style == "square" then
                    self.tex:SetTexCoord(0, 1, 0, 1)
                    self.tex:SetColorTexture(c.r, c.g, c.b, 1)
                else
                    self.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                    if tex then self.tex:SetTexture(tex) end
                end
            end
            self:Show()
        end
        return o
    end

    local function fillRaidIconPool()
        if InCombatLockdown() then return end
        while #raidIconPool < RAID_ICON_POOL do
            raidIconPool[#raidIconPool + 1] = makeRaidMissIcon()
        end
    end

    local function releaseRaidIcons(name)
        local a = raidIconLit[name]
        if not a then return end
        for _, o in ipairs(a.frames) do
            o:Hide()
            o:ClearAllPoints()
            raidIconPool[#raidIconPool + 1] = o
        end
        raidIconLit[name] = nil
    end

    local function clearAllRaidIcons()
        for name in pairs(raidIconLit) do releaseRaidIcons(name) end
    end

    -- A unit frame's unit: Blizzard/oUF keep it in a field, secure group
    -- buttons (most raid-frame add-ons) in the "unit" attribute
    local function frameUnit(f)
        local u = f and (f.displayedUnit or f.unit)
        if not u and f and f.GetAttribute then
            local ok, a = pcall(f.GetAttribute, f, "unit")
            u = ok and a or nil
        end
        if type(u) == "string" and readable(u) then return u end
    end

    -- Visible group unit frames, gathered once per pass (the full frame walk is
    -- only a fallback when no known raid-frame names are found).
    local function collectUnitFrames()
        local found, seen = {}, {}
        local function try(f)
            if f and not seen[f] and f.IsVisible and f:IsVisible() and frameUnit(f) then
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
        if #found == 0 then
            local f = EnumerateFrames()
            local n = 0
            while f and n < 20000 do
                n = n + 1
                if not f:IsForbidden() and (rawget(f, "unit") ~= nil or (f.GetAttribute and f:GetAttribute("unit"))) then
                    local name = f:GetName()
                    local u = frameUnit(f)
                    if u and (u:find("^raid%d") or u:find("^party%d") or u == "player")
                        and not (name and name:find("NamePlate")) then
                        try(f)
                    end
                end
                f = EnumerateFrames(f)
            end
        end
        return found
    end
    local function framesForUnit(unit, list)
        local found = {}
        for _, f in ipairs(list) do
            local ok, same = pcall(UnitIsUnit, frameUnit(f), unit)
            if ok and readable(same) and same then found[#found + 1] = f end
        end
        return found
    end

    -- Blessing id this player is missing from your assigns, or nil if ok / N/A.
    local function missingBlessFor(name, unit)
        if not (me and isPally and name and unit) or not usable(unit) then return end
        local c = CLASSID[unitClass(unit) or ""]
        if not c then return end
        local need = blessingFor(me, c, name)
        if VALID[need] and knownRank(need) and auraRem(unit, need) == nil then
            return need
        end
    end

    local function doRaidMissingIcons()
        if not (db.raidMissingIcon and isPally and me and IsInGroup()) then
            clearAllRaidIcons()
            return
        end
        fillRaidIconPool()
        local size = tonumber(db.raidMissingIconSize) or 18
        if size < 6 then size = 6 elseif size > 36 then size = 36 end
        local keep, frameList = {}, nil
        for name, unit in pairs(getRoster()) do
            local b = missingBlessFor(name, unit)
            if b then
                keep[name] = true
                local prev = raidIconLit[name]
                if prev and prev.bless ~= b then
                    releaseRaidIcons(name)
                    prev = nil
                end
                frameList = frameList or collectUnitFrames()
                local frames = framesForUnit(unit, frameList)
                if not prev then
                    local a = { frames = {}, bless = b }
                    local tex = icon(b)
                    for _, f in ipairs(frames) do
                        local o = table.remove(raidIconPool)
                        if not o then break end
                        o:Place(f, size, tex)
                        a.frames[#a.frames + 1] = o
                    end
                    raidIconLit[name] = a
                else
                    -- Refresh size / anchor / texture in case frames moved.
                    local tex = icon(b)
                    for i, o in ipairs(prev.frames) do
                        local f = frames[i]
                        if f then
                            o:Place(f, size, tex)
                        else
                            o:Hide()
                        end
                    end
                    -- Extra frames appeared (e.g. layout change).
                    for i = #prev.frames + 1, #frames do
                        local o = table.remove(raidIconPool)
                        if not o then break end
                        local f = frames[i]
                        o:Place(f, size, tex)
                        prev.frames[#prev.frames + 1] = o
                    end
                end
            end
        end
        for name in pairs(raidIconLit) do
            if not keep[name] then releaseRaidIcons(name) end
        end
    end

    refreshRaidMissingIcons = function()
        if raidIconPending then return end
        raidIconPending = true
        C_Timer.After(0.2, function()
            raidIconPending = false
            doRaidMissingIcons()
        end)
    end

    ---------------------------------------------------------------------------
    -- Preview (settings page button). The real assignment panel is drawn from
    -- PV.data (sample paladins / raid); the buff helper is shown as an insecure
    -- stand-in laid out by layoutHelper with the same settings, because its
    -- secure buttons must never get sample units or spells. Out of combat only;
    -- combat ends it (PLAYER_REGEN_DISABLED), as do 30 s or a second press.
    ---------------------------------------------------------------------------
    do
        local PREVIEW_SECONDS = 30
        local timer, stand, pop, pvIcons
        -- Sample raid by class (1 Warrior .. 9 Shaman); paladins come from the list.
        local SAMPLE_RAID = {
            { "Thorgar", "Brakka", "Hildra" }, { "Vexa", "Sorrel" }, { "Elowen", "Marisol" },
            { "Fenwick", "Oakhelm" }, {}, { "Rhyssa", "Tamlin" },
            { "Quillon", "Ysolde", "Merrin" }, { "Morvayne", "Skarn" }, {},
        }
        -- Helper cell state per class: all missing / some missing / all buffed (+ lowest timer).
        local STATES = {
            { "need" }, { "partial", 412 }, { "ok", 1385 }, { "ok", 902 }, { "partial", 58 },
            { "need" }, { "ok", 1720 }, { "partial", 233 }, { "ok", 1500 },
        }
        local function say(what)
            FF.print("Blessings preview: " .. what)
        end

        local function sampleData()
            local first = (isPally and me) or "Aurelian"
            local S = {
                list = { first, "Bryndis", "Caelum" }, units = {}, assign = {}, members = {},
                pals = { [first] = { spec = 1 }, Bryndis = { spec = 2, free = true }, Caelum = { spec = 3 } },
                normal = { Brakka = 6 }, -- your personal Sanctuary on a tank
            }
            for _, n in ipairs(S.list) do S.assign[n] = {} end
            for c = 1, MAXC do
                -- You: Might on melee, Wisdom on casters; then Kings; then Light.
                S.assign[first][c] = (c == 1 or c == 2 or c == 6) and 2 or 1
                S.assign.Bryndis[c] = 3
                S.assign.Caelum[c] = 5
                local names = c == 5 and S.list or SAMPLE_RAID[c]
                S.members[c] = {}
                for _, n in ipairs(names) do S.members[c][#S.members[c] + 1] = { name = n } end
            end
            return S
        end

        -- Insecure pop-out of a stand-in class cell (sample players).
        local function showPop(cell)
            local S, c = PV.data, cell.classId
            if not (S and c) then return end
            if not pop then
                pop = CreateFrame("Frame", nil, stand)
                pop:SetFrameStrata("DIALOG")
                pop.buttons = {}
                pop:SetScript("OnUpdate", function(self, elapsed)
                    if self:IsMouseOver() or (self.owner and self.owner:IsMouseOver()) then
                        self.away = 0
                    else
                        self.away = (self.away or 0) + elapsed
                        if self.away > 0.5 then self:Hide() end
                    end
                end)
            end
            local members = S.members[c]
            local n = math.min(#members, MAXPERCLASS)
            local pw = tonumber(db.playerWidth) or 90
            if pw < 60 then pw = 60 elseif pw > 160 then pw = 160 end
            pop.owner, pop.away = cell, 0
            pop:ClearAllPoints()
            if db.popSide == "right" then
                pop:SetPoint("TOPLEFT", cell, "TOPRIGHT", GAP, 0)
            else
                pop:SetPoint("TOPRIGHT", cell, "TOPLEFT", -GAP, 0)
            end
            pop:SetSize(pw, math.max(1, n * HCELL_H + math.max(0, n - 1) * GAP))
            local st = STATES[c]
            for k = 1, math.max(n, #pop.buttons) do
                local pb = pop.buttons[k]
                if not pb and k <= n then
                    pb = CreateFrame("Button", nil, pop)
                    PV.popLook(pb)
                    pb:SetScript("OnClick", function()
                        say("this would cast " .. (pb.bless and blessLabel(pb.bless) or "?") .. " on " .. (pb.tname or "?") .. ".")
                    end)
                    pop.buttons[k] = pb
                end
                if k <= n then
                    local m = members[k]
                    pb.tname = m.name
                    pb.bless = S.normal[m.name] or S.assign[S.list[1]][c]
                    pb:SetSize(pw, HCELL_H)
                    pb:ClearAllPoints()
                    pb:SetPoint("TOPLEFT", 0, -((k - 1) * (HCELL_H + GAP)))
                    pb.name:SetText(dispName(m.name))
                    pb.blessTex:SetTexture(icon(pb.bless))
                    pb.blessTex:Show()
                    if st[1] == "need" or (st[1] == "partial" and k == 1) then
                        paintActive(pb, "need")
                    else
                        paintActive(pb, "ok", (st[2] or 900) + (k - 1) * 97)
                    end
                    pb:Show()
                elseif pb then
                    pb:Hide()
                end
            end
            pop:Show()
        end

        -- Drag like the helper (unlocked only; cells need Shift), then move the
        -- real helper to the same spot and save it, as its own drag does.
        local function bindDrag(frame, shift)
            frame:SetScript("OnMouseDown", function(_, button)
                if button ~= "LeftButton" then return end
                stand.dragged = false
                if helperIsLocked() or InCombatLockdown() or (shift and not IsShiftKeyDown()) then return end
                stand.moving = true
                stand.x0, stand.y0 = GetCursorPosition()
                stand:StartMoving()
            end)
            frame:SetScript("OnMouseUp", function(_, button)
                if button ~= "LeftButton" or not stand.moving then return end
                stand.moving = false
                stand:StopMovingOrSizing()
                local x, y = GetCursorPosition()
                stand.dragged = math.abs(x - stand.x0) > 3 or math.abs(y - stand.y0) > 3
                if helper and not InCombatLockdown() then
                    local p, _, rp, px, py = stand:GetPoint()
                    helper:ClearAllPoints()
                    helper:SetPoint(p, UIParent, rp, px, py)
                    FF.SavePosition(helper, "BlessingsHelper")
                end
            end)
        end

        local function buildStand()
            local f = CreateFrame("Frame", nil, UIParent)
            stand = f
            f:SetFrameStrata("MEDIUM")
            f:SetToplevel(true)
            f:SetClampedToScreen(true)
            f:SetMovable(true)
            FF.Skin(f, "bg")
            f.bar = CreateFrame("Frame", nil, f)
            f.bar:SetPoint("TOPLEFT", 1, -1)
            f.bar:SetPoint("TOPRIGHT", -1, -1)
            f.bar:SetHeight(UI.TITLE_H)
            FF.Skin(f.bar, "panel", false)
            f.bar:EnableMouse(true)
            f.title = FF.Text(f.bar, "small")
            f.title:SetPoint("LEFT", 5, 0)
            f.title:SetText("Buffs (preview)")
            f.close = UI.CloseButton(f.bar, function() M.Preview() end)
            f.close:SetSize(UI.TITLE_H, UI.TITLE_H)
            f.close:SetPoint("RIGHT", 0, 0)
            f.empty = FF.Text(f, "small")
            f.autoBtn = CreateFrame("Button", nil, f)
            PV.ctrlLook(f.autoBtn, "auto")
            f.autoBtn:SetScript("OnClick", function()
                if not f.dragged then say("Auto would cast the next missing blessing.") end
            end)
            f.assignBtn = CreateFrame("Button", nil, f)
            PV.ctrlLook(f.assignBtn, "assign")
            f.assignBtn:SetScript("OnClick", function(_, btn)
                if f.dragged then return end
                if btn == "RightButton" then
                    -- The real lock (same control as on the helper), so the preview can be moved.
                    db.helperLocked = not helperIsLocked()
                    applyHelperLock(f)
                    say(helperIsLocked() and "helper locked." or "helper unlocked: drag to move it.")
                else
                    say("the cog opens the assignment panel.")
                end
            end)
            f.cells = {}
            for i = 1, MAXC do
                local b = CreateFrame("Button", nil, f)
                PV.cellLook(b)
                b:SetScript("OnClick", function()
                    if f.dragged or not b.classId then return end
                    local cls = CLASS[b.classId]
                    say("this would cast " .. blessLabel(PV.data.assign[PV.data.list[1]][b.classId]) .. " on "
                        .. cls:sub(1, 1) .. cls:sub(2):lower() .. "s.")
                end)
                b:SetScript("OnEnter", showPop)
                bindDrag(b, true)
                b:Hide()
                f.cells[i] = b
            end
            bindDrag(f)
            bindDrag(f.bar)
            bindDrag(f.autoBtn)
            bindDrag(f.assignBtn)
            return f
        end

        -- Stand-in helper from the current settings; also re-run by
        -- doRefreshHelper, so settings changed during the preview show at once.
        PV.layout = function()
            local S = PV.data
            if not S or InCombatLockdown() then return end
            if not db.helper then
                if stand then stand:Hide() end
                if pop then pop:Hide() end
                return
            end
            if not helper then buildHelper() end
            helper:Hide()
            if not stand then buildStand() end
            if stand.moving then return end
            local p, _, rp, x, y = helper:GetPoint()
            stand:ClearAllPoints()
            stand:SetPoint(p or "CENTER", UIParent, rp or "CENTER", x or 0, y or 0)
            stand.rows = {}
            for c = 1, MAXC do
                if #S.members[c] > 0 then stand.rows[#stand.rows + 1] = { c = c } end
            end
            applyHelperChrome(stand)
            applyAssignLook(stand)
            layoutHelper(stand)
            if stand.autoBtn:IsShown() then paintActive(stand.autoBtn, "need") end
            local mine = S.assign[S.list[1]]
            for _, b in ipairs(stand.cells) do
                if b:IsShown() and b.classId then
                    if db.activeIcon then
                        b.blessTex:SetTexture(icon(mine[b.classId]))
                        b.blessTex:Show()
                    end
                    paintActive(b, STATES[b.classId][1], STATES[b.classId][2])
                end
            end
            if pop and pop:IsShown() then
                if pop.owner:IsShown() and pop.owner.classId then showPop(pop.owner) else pop:Hide() end
            end
        end

        -- Missing-blessing icon on whatever party/raid/player frames are on screen.
        local function showRaidIcons()
            if not db.raidMissingIcon then return end
            local frames = collectUnitFrames()
            if #frames == 0 then
                say("no party/raid frames on screen to show the missing-blessing icon on.")
                return
            end
            local size = tonumber(db.raidMissingIconSize) or 18
            if size < 6 then size = 6 elseif size > 36 then size = 36 end
            pvIcons = pvIcons or {}
            for i, f in ipairs(frames) do
                if i > RAID_ICON_POOL then break end
                local o = pvIcons[i] or makeRaidMissIcon()
                pvIcons[i] = o
                o:Place(f, size, icon(i % 3 == 0 and 3 or i % 2 == 0 and 1 or 2))
            end
        end

        -- Back to the real display (also on PLAYER_REGEN_DISABLED, before lockdown).
        PV.stop = function()
            if timer then
                timer:Cancel()
                timer = nil
            end
            if not PV.data then return end
            PV.data = nil
            if pop then pop:Hide() end
            if stand then
                if stand.moving then
                    stand.moving = false
                    stand:StopMovingOrSizing()
                end
                stand:Hide()
            end
            for _, o in ipairs(pvIcons or {}) do
                o:Hide()
                o:ClearAllPoints()
            end
            if panel then
                -- db.panel is true only if the panel was open (or opened) for real.
                if db.panel then refreshPanel() else panel:Hide() end
            end
            if not InCombatLockdown() then doRefreshHelper() end
            changed()
        end

        function M.Preview()
            if PV.data then
                PV.stop()
                say("cleared.")
                return
            end
            if InCombatLockdown() then
                say("not in combat (the buff helper has secure buttons).")
                return
            end
            refreshIdentity()
            PV.data = sampleData()
            if not panel then buildPanel() end
            panel:Show()
            refreshPanel()
            if not db.helper then
                say('the buff helper is off. Turn on "Show buff helper on screen" to see it too.')
            end
            PV.layout()
            showRaidIcons()
            timer = C_Timer.NewTimer(PREVIEW_SECONDS, function()
                timer = nil
                if PV.data then
                    PV.stop()
                    say("cleared.")
                end
            end)
            say(("sample paladins and raid for %d s, press Preview again to hide. Nothing is sent or saved."):format(PREVIEW_SECONDS))
        end
    end

    ---------------------------------------------------------------------------
    -- Events
    ---------------------------------------------------------------------------
    -- Raid aura changes come in bursts: one redraw per 0.2 s at most
    local auraPending
    local function flushAura()
        auraPending = false
        if helper and helper:IsShown() then
            refreshHelper()
        end
        if db.raidMissingIcon then
            refreshRaidMissingIcons()
        end
    end
    local function onAura(_, unit, info)
        if type(unit) ~= "string" or not readable(unit) then return end
        if not (unit == "player" or unit:find("^raid") or unit:find("^party")) then return end
        -- a remembered blessing removed (readable even while names are hidden)
        local gone = readable(info) and type(info) == "table" and info.removedAuraInstanceIDs
        local m = gone and readable(gone) and auraMemo[memoKey(unit)]
        if m then
            for _, rid in ipairs(gone) do
                for _, e in pairs(m) do
                    if readable(rid) and e.id == rid then e.lost = true end
                end
            end
        end
        local added = readable(info) and type(info) == "table" and info.addedAuras
        local mc = added and readable(added) and auraMemo[memoKey(unit)]
        if mc then
            for _, a in ipairs(added) do
                local aid = readable(a) and type(a) == "table" and a.auraInstanceID
                if aid and readable(aid) then
                    for _, e in pairs(mc) do
                        if e.wantId then e.id, e.wantId = aid, nil break end
                    end
                end
            end
        end
        if auraPending then return end
        auraPending = true
        C_Timer.After(0.2, flushAura)
    end
    -- A blessing cast from the helper while aura data is hidden (combat):
    -- remember it on the target (Greater: their whole class) so it shows as
    -- up, with a timer when its duration is known. The next UNIT_AURA gives
    -- it the aura instance, so its removal turns it red again.
    do
        local click -- { unit, t } of the last helper button click
        function M.NoteClick(btn)
            local u = btn:GetAttribute("unit")
            click = type(u) == "string" and { unit = u, t = GetTime() } or nil
        end
        local byId
        FF.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
            if unit ~= "player" or not click or GetTime() - click.t > 2 then return end
            if not readable(spellID) then return end
            if not byId then
                byId = {}
                for b = 1, 7 do
                    for _, id in ipairs(RANKS[b] or {}) do byId[id] = { b = b } end
                    for _, id in ipairs(GREATER[b] or {}) do byId[id] = { b = b, greater = true } end
                end
            end
            local hit = byId[spellID]
            if not hit then return end
            local target = click.unit
            click = nil
            local units = { target }
            if hit.greater then
                local c = CLASSID[unitClass(target) or ""]
                if c then
                    units = {}
                    for _, m in ipairs(classMembers(c)) do units[#units + 1] = m.unit end
                end
            end
            local dur = M.blessDur[spellID]
            local now = GetTime()
            for _, u in ipairs(units) do
                local key = memoKey(u)
                local m = auraMemo[key] or {}
                auraMemo[key] = m
                local old = m[hit.b]
                m[hit.b] = { exp = dur and now + dur or false, id = old and not old.lost and old.id or nil,
                    wantId = u == target or nil }
            end
            refreshHelper()
        end)
    end
    local wasInGroup = false
    local function onRoster()
        rosterDirty = true
        refreshLeaders()
        local inGroup = IsInGroup()
        FF.Listen("UNIT_AURA", onAura, isPally and true or false)
        if inGroup and not wasInGroup then
            C_Timer.After(2, function()
                if IsInGroup() then
                    sendSelf()
                    send("REQ")
                end
            end)
        elseif not inGroup then
            for n in pairs(pals) do if n ~= me then pals[n] = nil end end
            wipe(leaders)
            wipe(auraMemo)
            last = nil
            clearAllRaidIcons()
        end
        wasInGroup = inGroup
        changed()
        refreshRaidMissingIcons()
    end
    FF.On("GROUP_ROSTER_UPDATE", onRoster)
    -- Last chance before lockdown: write fresh targets into the secure buttons.
    FF.On("PLAYER_REGEN_DISABLED", function()
        if PV.data then PV.stop() end
        if db.helper or helper then doRefreshHelper() end
    end)
    -- Lockdown over: apply anything that was queued during combat.
    FF.On("PLAYER_REGEN_ENABLED", function()
        fillRaidIconPool()
        if layoutPending or db.helper or helper then doRefreshHelper() end
        changed()
        refreshRaidMissingIcons()
    end)
    FF.On("SPELLS_CHANGED", function()
        wipe(spellCache)
        wipe(blessNameCache)
        refreshHelper()
        if isPally and IsInGroup() then sendSelfSoon() end
    end)
    FF.On("FF_READY", function()
        refreshIdentity()
        refreshLeaders()
        scanSelf()
        onRoster()
        if db.panel then M.TogglePanel(true) end
        refreshHelper()
        fillRaidIconPool()
        refreshRaidMissingIcons()
    end)

    -- Timers: repaint every tick (also in combat); full layout every 2 s out of combat.
    local helperTick = 0
    C_Timer.NewTicker(1, function()
        if db.raidMissingIcon and isPally and IsInGroup() then
            doRaidMissingIcons()
        end
        if not (helper and helper:IsShown() and db.helper) then return end
        helperTick = helperTick + 1
        if InCombatLockdown() or helperTick % 2 ~= 0 then
            paintHelper()
        else
            doRefreshHelper()
        end
    end)

    FF.Command("bless", function(arg)
        arg = (arg or ""):lower()
        if arg == "auto" or arg == "smart" then M.Auto()
        elseif arg == "clear" then M.Clear()
        elseif arg == "buffs" then
            db.helper = not db.helper
            refreshHelper()
        else M.TogglePanel() end
    end, "assignment panel ('bless auto', 'bless buffs', 'bless clear')")

    FF.Settings("Blessings", function(L)
        L:Header("Paladin blessings")
        L:Desc("Two windows: Open panel to set assignments (syncs with PallyPower). Buff helper stays on screen so you can click to cast. If PallyPower itself is installed this module stays out of the way.")
        L:Buttons({
            { "Open panel", function() M.TogglePanel(true) end, "/ff bless — set who buffs which class" },
        })
        L:Toggle("Show nicknames in the assignment list", db, "showNick", {
            onChange = function()
                if refreshPanel then refreshPanel() end
                refreshHelper()
            end,
            tip = "On: nickname only (panel names under class icons + helper player rows). Off: character first name.",
        })
        L:Header("Buff helper")
        L:Toggle("Show buff helper on screen", db, "helper", {
            onChange = refreshHelper,
            tip = "Shows for everyone with the module on. Paladins get click-to-cast cells for classes in the group; the assignments control toggles the panel. Shift-drag a cell to move when the title is hidden.",
        })
        L:Select("Layout", db, "layout", {
            { "vertical", "Vertical" },
            { "horizontal", "Horizontal" },
        }, { onChange = refreshHelper })
        L:Slider("Column width", db, "colWidth", 36, 140, 2, {
            onChange = refreshHelper,
            fmt = function(v) return v .. " px" end,
            tip = "Width of each helper cell. Timer text is centered in its slot (beside or above/below the icons).",
        })
        L:Slider("Player row width", db, "playerWidth", 60, 160, 2, {
            onChange = refreshHelper,
            fmt = function(v) return v .. " px" end,
            tip = "Width of the hover-expanded individual player rows. Long names cut off; the timer always stays fully visible.",
        })
        L:Select("Player list opens on the", db, "popSide", { { "left", "Left" }, { "right", "Right" } }, {
            onChange = refreshHelper, tip = "Which side of a class cell its list of players opens on." })
        L:Toggle("Tooltips on the buff helper", db, "helperTips", {
            tip = "Hover help on the Auto, Assignments and player buttons." })
        L:Header("Raid frames")
        L:Toggle("Show missing blessings on raid frames", db, "raidMissingIcon", {
            onChange = function()
                if db.raidMissingIcon then
                    fillRaidIconPool()
                    refreshRaidMissingIcons()
                else
                    clearAllRaidIcons()
                end
            end,
            tip = "Marks each player's raid/party frame while they lack the blessing you're assigned to give them.",
        })
        local function redraw()
            clearAllRaidIcons() -- re-placed in the new style on the next pass
            refreshRaidMissingIcons()
        end
        local raidOn = function() return db.raidMissingIcon end
        L:Select("Show as", db, "raidMissingStyle", {
            { "icon", "Blessing icon" }, { "square", "Colour square" }, { "tint", "Colour over the whole frame" },
        }, { dep = raidOn, onChange = redraw })
        L:Select("Position", db, "raidMissingPoint", {
            { "CENTER", "Centre" }, { "TOPLEFT", "Top left" }, { "TOP", "Top" }, { "TOPRIGHT", "Top right" },
            { "LEFT", "Left" }, { "RIGHT", "Right" }, { "BOTTOMLEFT", "Bottom left" }, { "BOTTOM", "Bottom" },
            { "BOTTOMRIGHT", "Bottom right" },
        }, { dep = function() return db.raidMissingIcon and db.raidMissingStyle ~= "tint" end, onChange = redraw })
        L:Slider("Size", db, "raidMissingIconSize", 6, 36, 2, {
            dep = function() return db.raidMissingIcon and db.raidMissingStyle ~= "tint" end,
            onChange = redraw,
            fmt = function(v) return v .. " px" end,
        })
        L:Color("Colour", db, "raidMissingColor", { r = 1, g = 0.2, b = 0.2 }, {
            dep = function() return db.raidMissingIcon and db.raidMissingStyle ~= "icon" end, onChange = redraw,
        })

        L:Header("Active buff indicator")
        L:Desc("Red = everyone missing. Orange = some missing (keeps lowest timer). Green = all buffed.")
        L:Toggle("Border colour", db, "activeBorder", {
            onChange = refreshHelper, tip = "Red / orange / green border by missing vs buffed.",
        })
        L:Toggle("Remaining timer", db, "activeTimer", {
            onChange = refreshHelper, tip = "Lowest remaining time on green/orange cells.",
        })
        L:Select("Timer position", db, "timerPos", {
            { "right", "Right of icons" },
            { "left", "Left of icons" },
            { "below", "Below icons" },
            { "above", "Above icons" },
        }, { onChange = refreshHelper, dep = function() return db.activeTimer end,
            tip = "Where the countdown sits relative to the class / blessing icons." })
        L:Select("Timer format", db, "timerFormat", {
            { "m:ss", "Minutes:seconds (12:05)" },
            { "m", "Minutes only (12m)" },
            { "h:mm:ss", "Full timestamp (1:02:05)" },
            { "compact", "Compact (1h02m / 12:05)" },
        }, { onChange = refreshHelper, dep = function() return db.activeTimer end,
            tip = "Widen Column width if a long format clips." })
        L:Toggle("Background fill", db, "activeFill", {
            onChange = refreshHelper, tip = "Tint the whole cell red / orange / green.",
        })
        L:Toggle("Blessing icon", db, "activeIcon", {
            onChange = refreshHelper, tip = "Show the assigned blessing next to the class icon.",
        })
        L:Toggle("Colour blessing icon", db, "activeColorIcon", {
            onChange = refreshHelper,
            dep = function() return db.activeIcon end,
            tip = "Green = all buffed, orange = some missing, red = all missing. Needs Blessing icon on.",
        })
        L:Toggle("Show title bar", db, "showTitle", {
            onChange = refreshHelper,
            tip = "Off by default. When on, drag the title to move and use the close button.",
        })
        L:Header("Auto + Assign")
        L:Toggle("Show Auto Buff", db, "autoBtn", {
            onChange = refreshHelper,
            tip = "Shares the first row 50/50 with Assign. Each click casts the next blessing you owe (missing first), also in combat. Left = Greater with Symbol of Kings, else Normal; right = Greater when known.",
        })
        L:Toggle("Show Assign (cog)", db, "assignBtn", {
            onChange = refreshHelper,
            tip = "Shares the first row 50/50 with Auto. Left-click toggles the assignment panel. Right-click locks (red) or unlocks (green) the helper.",
        })
        L:Select("Button order", db, "ctrlOrder", {
            { "assign_auto", "Assign, then Auto" },
            { "auto_assign", "Auto, then Assign" },
        }, {
            onChange = refreshHelper,
            tip = "Left-to-right order on the shared first row.",
            dep = function() return db.autoBtn ~= false or db.assignBtn ~= false end,
        })
        L:Toggle("Prefer Greater Blessing when casting", db, "greater", {
            onChange = refreshHelper,
            tip = "Left-click on Auto, class cells and player rows casts the Greater Blessing when you know it and carry Symbol of Kings; off = always the normal blessing. Right-click on Auto / class cells always uses Greater when known.",
        })
        L:Toggle("Free assignment (anyone may set my blessings)", db, "free", { onChange = function()
            scanSelf(); last = nil; sendSelfSoon()
        end })
    end)
end)
