local _, FF = ...
local M = FF.Module("Gear")

-- Gear check: one button on the General page (and /ff gear) inspects
-- everyone in your raid or party and lists missing enchants and empty
-- slots. It uses the game's own inspect (NotifyInspect -> INSPECT_READY ->
-- GetInventoryItemLink), one player at a time, so nobody needs Fresh Fixes.
-- Players out of inspect range are retried; it pauses in combat and while
-- Blizzard's Inspect window is open.
--
-- Enchant slots follow Forever's game data: Enchanting recipes exist for
-- neck, back, chest, wrist, hands, feet, weapons, shields and off-hand
-- items; head, legs and shoulders take enchants that come on items
-- (arcanums, armor kits, signets / mantles); a hunter's bow, gun or
-- crossbow takes a scope. Rings, waist and trinkets have none.
FF.Init("Profiles", function()
    local readable = FF.readable

    -- Gear used to be its own module with options. Those settings and its
    -- on/off switch are gone; drop them, also from saved profiles.
    FreshFixesDB.gear = nil
    FF.core.modules.Gear = nil
    for _, p in pairs(FreshFixesDB.profiles or {}) do
        if type(p) == "table" then
            p.gear = nil
            if type(p.core) == "table" and type(p.core.modules) == "table" then
                p.core.modules.Gear = nil
            end
        end
    end

    local SLOT_NAMES = {
        [1] = "Head", [2] = "Neck", [3] = "Shoulder", [4] = "Shirt", [5] = "Chest", [6] = "Waist", [7] = "Legs",
        [8] = "Feet", [9] = "Wrist", [10] = "Hands", [11] = "Ring 1", [12] = "Ring 2", [13] = "Trinket 1",
        [14] = "Trinket 2", [15] = "Back", [16] = "Main hand", [17] = "Off hand", [18] = "Ranged",
    }
    -- Slots that should carry a permanent enchant (ranged: hunters' bows, guns, crossbows only)
    local ENCHANT = {
        [1] = true, [2] = true, [3] = true, [15] = true, [5] = true, [9] = true, [10] = true,
        [7] = true, [8] = true, [16] = true, [17] = true, [18] = true,
    }
    local SCOPED = { [2] = true, [3] = true, [18] = true } -- weapon subclasses: bow, gun, crossbow

    local getInstant = C_Item.GetItemInfoInstant
    local function itemInfo(link)
        local _, _, _, equipLoc, _, classID, subclassID = getInstant(link)
        return equipLoc, classID, subclassID
    end

    local function needsEnchant(slot, link, class)
        if not ENCHANT[slot] then
            return false
        end
        if slot == 18 then
            local _, classID, subclassID = itemInfo(link)
            return class == "HUNTER" and classID == 2 and SCOPED[subclassID] or false
        end
        return true
    end

    -- item:<id>:<enchant>:... (temporary enchants like oils are not part of the link)
    local function hasEnchant(link)
        local enchant = link:match("item:%-?%d+:(%d*)")
        return enchant and enchant ~= "" and enchant ~= "0"
    end

    local function itemLevel(unit)
        local ilvl
        if unit == "player" then
            local _, equipped = GetAverageItemLevel()
            ilvl = equipped
        elseif C_PaperDollInfo and C_PaperDollInfo.GetInspectItemLevel then
            ilvl = C_PaperDollInfo.GetInspectItemLevel(unit)
        end
        return readable(ilvl) and type(ilvl) == "number" and math.floor(ilvl + 0.5) or 0
    end

    -- Reads a unit's equipped gear (the player, or the unit just inspected).
    -- Returns { ilvl, enchants = {slots}, empty = {slots}, items = {[slot] = itemID} },
    -- or nil while item data is still loading (final: take what is there).
    local function scan(unit, class, final)
        local r = { enchants = {}, empty = {}, items = {} }
        local mh = GetInventoryItemLink(unit, 16)
        if not readable(mh) then
            return
        end
        local twoHand = mh and itemInfo(mh) == "INVTYPE_2HWEAPON"
        local loading, found = false, 0
        for slot = 1, 18 do
            if slot ~= 4 then
                local link, id = GetInventoryItemLink(unit, slot), GetInventoryItemID(unit, slot)
                if not (readable(link) and readable(id)) then
                    return
                end
                if link then
                    found = found + 1
                    r.items[slot] = tonumber(link:match("item:(%d+)")) or id
                    if needsEnchant(slot, link, class) and not hasEnchant(link) then
                        r.enchants[#r.enchants + 1] = slot
                    end
                elseif id then
                    -- equipped, but the link isn't cached yet
                    found = found + 1
                    r.items[slot] = id
                    loading = true
                    if C_Item.RequestLoadItemDataByID then
                        C_Item.RequestLoadItemDataByID(id)
                    end
                else
                    local optional = (slot == 17 and twoHand) or (slot == 18 and class ~= "HUNTER")
                    if not optional then
                        r.empty[#r.empty + 1] = slot
                    end
                end
            end
        end
        if not final and (loading or found == 0) then
            return
        end
        r.ilvl = itemLevel(unit)
        return r
    end

    local function names(slots)
        local out = {}
        for i, s in ipairs(slots) do
            out[i] = SLOT_NAMES[s] or tostring(s)
        end
        return table.concat(out, ", ")
    end

    local function problems(r)
        local out = {}
        if #r.enchants > 0 then
            out[#out + 1] = "Enchant: " .. names(r.enchants)
        end
        if #r.empty > 0 then
            out[#out + 1] = "Empty: " .. names(r.empty)
        end
        return out
    end

    ---------------------------------------------------------------------------
    -- Inspect queue
    ---------------------------------------------------------------------------
    local TICK, GAP, TIMEOUT, MAX_TIME, MAX_TRIES, RETRY = 0.5, 1.5, 4, 120, 3, 3
    local members = {} -- { unit, guid, name, class, status, tries, nextTry, r }
    local pending, ticker, lastNotify, deadline, inspected, wasCombat = nil, nil, 0, 0, false, false
    local win
    local refresh

    local STATUS = {
        waiting = "waiting", inspecting = "inspecting...", range = "out of range",
        offline = "offline", noreply = "no reply", gone = "left the group",
    }

    -- The member's current unit token (raid indices shift when the roster changes)
    local function unitFor(m)
        if not m.guid then
            return UnitExists(m.unit) and m.unit or nil
        end
        local g = UnitGUID(m.unit)
        if readable(g) and g == m.guid then
            return m.unit
        end
        for _, u in ipairs(FF.GroupUnits()) do
            g = UnitGUID(u)
            if readable(g) and g == m.guid then
                m.unit = u
                return u
            end
        end
    end

    -- Inspect range (28 yd). If the client won't say, just try.
    local function inRange(unit)
        local ok, near = pcall(CheckInteractDistance, unit, 1)
        if ok and readable(near) and near ~= nil then
            return near and true or false
        end
        return true
    end

    local function blizzardInspecting()
        return InspectFrame and InspectFrame:IsShown()
    end

    local onReady -- INSPECT_READY handler, below

    local function stop()
        if ticker then
            ticker:Cancel()
            ticker = nil
        end
        pending = nil
        if onReady then
            FF.Listen("INSPECT_READY", onReady, false)
        end
        if inspected and not blizzardInspecting() then
            ClearInspectPlayer()
        end
        inspected = false
        if refresh then
            refresh()
        end
    end

    local function read(p, tries)
        if pending ~= p then
            return
        end
        local r = scan(p.unit, p.m.class, tries >= 4)
        if r then
            p.m.r, p.m.status = r, "done"
            pending = nil
            refresh()
        elseif tries >= 6 then
            -- the game is hiding this player's gear: try again later
            p.m.tries = p.m.tries + 1
            p.m.status, p.m.nextTry = "noreply", GetTime() + RETRY
            pending = nil
            refresh()
        else
            C_Timer.After(0.4, function()
                read(p, tries + 1)
            end)
        end
    end

    onReady = function(_, guid)
        local p = pending
        if not p or p.ready then
            return
        end
        if p.m.guid and readable(guid) and guid ~= p.m.guid then
            return -- someone else's inspect (another addon)
        end
        p.ready = true
        read(p, 0)
    end

    local function busy(m)
        return m.status == "waiting" or m.status == "inspecting" or m.status == "range"
            or (m.status == "noreply" and m.tries < MAX_TRIES)
    end

    local function step()
        local now = GetTime()
        if not (win and win:IsShown()) or now > deadline then
            stop()
            return
        end
        local combat = InCombatLockdown()
        if combat and pending then
            pending.m.status = "waiting"
            pending = nil
        end
        if combat ~= wasCombat then
            wasCombat = combat
            refresh()
        end
        if combat then
            return
        end
        if blizzardInspecting() then
            return
        end
        if pending then
            if not pending.ready and now - pending.sent > TIMEOUT then
                local m = pending.m
                m.tries = m.tries + 1
                m.status, m.nextTry = "noreply", now + RETRY
                pending = nil
                refresh()
            end
            return
        end
        if now - lastNotify < GAP then
            return
        end
        local left, changed = false, false
        for _, m in ipairs(members) do
            if busy(m) then
                left = true
                if now >= (m.nextTry or 0) then
                    local unit = unitFor(m)
                    if not unit then
                        m.status, changed = "gone", true
                    elseif not UnitIsConnected(unit) then
                        m.status, changed = "offline", true
                    elseif not (CanInspect(unit) and UnitIsVisible(unit) and inRange(unit)) then
                        changed = changed or m.status ~= "range"
                        m.status, m.nextTry = "range", now + RETRY
                    else
                        NotifyInspect(unit)
                        inspected, lastNotify = true, now
                        pending = { m = m, unit = unit, sent = now }
                        m.status = "inspecting"
                        refresh()
                        return
                    end
                end
            end
        end
        if changed then
            refresh()
        end
        if not left then
            stop()
        end
    end

    ---------------------------------------------------------------------------
    -- Results window
    ---------------------------------------------------------------------------
    -- Paper-doll order for the slot icons
    local ORDER = { 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 12, 13, 14, 16, 17, 18 }
    local SLOT_KEY = {
        [1] = "HeadSlot", [2] = "NeckSlot", [3] = "ShoulderSlot", [15] = "BackSlot", [5] = "ChestSlot",
        [9] = "WristSlot", [10] = "HandsSlot", [6] = "WaistSlot", [7] = "LegsSlot", [8] = "FeetSlot",
        [11] = "Finger0Slot", [12] = "Finger1Slot", [13] = "Trinket0Slot", [14] = "Trinket1Slot",
        [16] = "MainHandSlot", [17] = "SecondaryHandSlot", [18] = "RangedSlot",
    }
    local emptyIcon = {}
    local function slotIcon(slot, id)
        if id then
            return C_Item.GetItemIconByID(id) or 134400
        end
        if emptyIcon[slot] == nil then
            local _, tex = GetInventorySlotInfo(SLOT_KEY[slot])
            emptyIcon[slot] = tex or 134400
        end
        return emptyIcon[slot]
    end

    local function lookup(list)
        local t = {}
        for _, v in ipairs(list) do
            t[v] = true
        end
        return t
    end

    local function rank(m)
        if not m.r then
            return 3
        end
        return m.issues > 0 and 1 or 2
    end

    -- Players with issues first, then the rest by item level, then anyone not
    -- inspected yet. Each row: name, an icon per slot (E = missing enchant,
    -- X = empty slot), item level.
    refresh = function()
        if not win or not win:IsShown() then
            return
        end
        local list, done, withIssues = {}, 0, 0
        for _, m in ipairs(members) do
            if m.r then
                done = done + 1
                m.issues = #m.r.enchants + #m.r.empty
                if m.issues > 0 then
                    withIssues = withIssues + 1
                end
            end
            list[#list + 1] = m
        end
        table.sort(list, function(a, b)
            local ra, rb = rank(a), rank(b)
            if ra ~= rb then
                return ra < rb
            end
            local ia, ib = a.r and a.r.ilvl or 0, b.r and b.r.ilvl or 0
            if ia ~= ib then
                return ia > ib
            end
            return a.name < b.name
        end)
        local muted = FF.Hex(FF.C.muted)
        local rows = {}
        for _, m in ipairs(list) do
            local r = m.r
            if r then
                local ench, empty = lookup(r.enchants), lookup(r.empty)
                local badges = {}
                for _, slot in ipairs(ORDER) do
                    local id = r.items[slot]
                    badges[#badges + 1] = {
                        icon = slotIcon(slot, id),
                        text = empty[slot] and "|cffff5050X|r" or (ench[slot] and "|cffff5050E|r" or ""),
                        dim = not id,
                    }
                end
                local p = problems(r)
                rows[#rows + 1] = {
                    text = FF.ClassColor(m.class, m.name) .. (m.issues > 0 and ("  |cffff6060" .. m.issues .. "|r") or ""),
                    right = tostring(r.ilvl),
                    badges = badges,
                    tooltip = m.name .. "\nItem level " .. r.ilvl .. (#p > 0 and ("\n" .. table.concat(p, "\n")) or "\nNo issues"),
                }
            else
                local status = STATUS[m.status] or m.status
                rows[#rows + 1] = {
                    text = FF.ClassColor(m.class, m.name) .. "  " .. muted .. status .. "|r",
                    tooltip = m.name .. "\nNot checked: " .. status
                        .. (ticker and "" or "\nPress Check raid gear again to retry"),
                }
            end
        end
        local state = ""
        if ticker then
            state = InCombatLockdown() and " - paused in combat" or " - checking..."
        end
        win.title:SetText(("Gear Check  %s%d/%d checked, %d with issues%s|r")
            :format(muted, done, #members, withIssues, state))
        win:SetRows(rows)
    end

    local function makeWin()
        if not win then
            win = FF.ListWindow("Gear", "Gear Check", 120 + #ORDER * 18 + 34, 41)
            win.rightWidth = 24 -- item levels line up, so the slot icons do too
            win:HookScript("OnHide", stop)
        end
    end

    local function start()
        stop()
        wipe(members)
        for _, u in ipairs(FF.GroupUnits()) do
            local display = FF.UnitIdentity(u)
            local name = display and display:match("^[^%-]+") or UnitName(u)
            local guid, me = UnitGUID(u), UnitIsUnit(u, "player")
            local _, class = UnitClass(u)
            local m = {
                unit = u,
                guid = readable(guid) and guid or nil,
                name = readable(name) and type(name) == "string" and name or "?",
                class = readable(class) and class or nil,
                status = "waiting", tries = 0, nextTry = 0,
            }
            if readable(me) and me then
                m.unit = "player"
                m.r = scan("player", m.class, true)
                m.status = m.r and "done" or "waiting"
            end
            members[#members + 1] = m
        end
        makeWin()
        win:Show()
        deadline, lastNotify, wasCombat = GetTime() + MAX_TIME, 0, InCombatLockdown()
        FF.Listen("INSPECT_READY", onReady, true)
        ticker = C_Timer.NewTicker(TICK, step)
        refresh()
        step()
    end

    function M.Section(L)
        L:Header("Gear check")
        L:Desc("Inspects everyone in your raid or party (they don't need Fresh Fixes) and lists missing enchants and empty slots. "
            .. "Takes about a second and a half per player; anyone out of range is retried, and it pauses in combat.")
        L:Buttons({
            { "Check raid gear", start, "Inspect your group and open the results window (/ff gear)" },
        })
    end

    FF.Command("gear", function()
        start()
    end, "inspect your raid or party for missing enchants and empty slots")
end)
