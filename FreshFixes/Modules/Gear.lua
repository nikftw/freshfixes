local _, FF = ...
local M = FF.Module("Gear")

-- Gear check: one button on the Profiles page (and /ff gear) inspects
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
    -- Returns { ilvl, enchants = {slots}, empty = {slots}, items = {[slot] = itemID},
    -- links = {[slot] = itemLink} }, or nil while item data is still loading
    -- (final: take what is there).
    local function scan(unit, class, final)
        local r = { enchants = {}, empty = {}, items = {}, links = {} }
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
                    r.links[slot] = link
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
        if found == 0 and unit ~= "player" or loading and not final then
            return -- nothing at all: their gear hasn't arrived, not a naked player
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
        p.unit = unitFor(p.m) or p.unit -- the roster may have moved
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
        if combat or blizzardInspecting() then
            deadline = deadline + TICK -- paused: doesn't use up the time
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
    -- Paper-doll order for the slot icons, in three groups: armor, jewelry, weapons
    local ORDER = { 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 12, 13, 14, 16, 17, 18 }
    local GROUP_START = { [11] = true, [16] = true }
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
            local _, tex = C_PaperDollInfo.GetInventorySlotInfo(SLOT_KEY[slot])
            emptyIcon[slot] = tex or 134400
        end
        return emptyIcon[slot]
    end

    -- The item level of one item, from its link (nil until the item is cached)
    local getLevel = C_Item.GetDetailedItemLevelInfo
    local function linkLevel(link)
        if not (link and getLevel) then
            return
        end
        local lvl = getLevel(link)
        if readable(lvl) and type(lvl) == "number" and lvl > 0 then
            return math.floor(lvl + 0.5)
        end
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

    -- Row layout: name | slot icons (item level on each) | overall item level.
    -- Two columns of rows, so a 40-player raid still fits on screen.
    local ICON, GAP, GROUP_GAP, EDGE, ROW_H = 22, 3, 10, 2, 30
    local NAME_W, ILVL_W, PER_COLUMN = 110, 28, 20
    local ICONS_W = #ORDER * ICON + (#ORDER - 3) * GAP + 2 * GROUP_GAP
    local ICONS_RIGHT = 4 + ILVL_W + 10 -- space for the overall item level
    local COL_W = 8 + NAME_W + 8 + ICONS_W + ICONS_RIGHT

    local function iconEnter(b)
        local e = b.entry
        if not e then
            return
        end
        GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
        if e.player and e.id then
            GameTooltip:SetInventoryItem("player", e.slot)
        elseif e.link then
            GameTooltip:SetHyperlink(e.link)
        elseif e.id then
            GameTooltip:SetItemByID(e.id)
        else
            GameTooltip:SetText(SLOT_NAMES[e.slot] or "", 1, 1, 1)
        end
        local bad, warn, muted = FF.C.bad, FF.C.warn, FF.C.muted
        if e.problem == "empty" then
            GameTooltip:AddLine("Empty slot", bad[1], bad[2], bad[3])
        elseif e.problem == "enchant" then
            GameTooltip:AddLine("Missing enchant", warn[1], warn[2], warn[3])
        elseif not e.id then
            GameTooltip:AddLine("Empty (not needed)", muted[1], muted[2], muted[3])
        end
        GameTooltip:Show()
    end

    local function iconLeave()
        GameTooltip:Hide()
    end

    local function makeIcon(row)
        local b = CreateFrame("Frame", nil, row)
        b:EnableMouse(true)
        b.tex = b:CreateTexture(nil, "ARTWORK")
        b.tex:SetAllPoints()
        b.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        b.tint = b:CreateTexture(nil, "ARTWORK", nil, 1)
        b.tint:SetAllPoints()
        -- dark strip behind the item level so it reads on any icon
        b.shade = b:CreateTexture(nil, "ARTWORK", nil, 2)
        b.shade:SetPoint("BOTTOMLEFT")
        b.shade:SetPoint("BOTTOMRIGHT")
        b.shade:SetHeight(10)
        b.shade:SetColorTexture(0, 0, 0, 0.55)
        b.edges = {}
        local sides = { { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }
        for i, s in ipairs(sides) do
            local t = b:CreateTexture(nil, "OVERLAY")
            t:SetPoint(s[1])
            t:SetPoint(s[2])
            if i <= 2 then
                t:SetHeight(EDGE)
            else
                t:SetWidth(EDGE)
            end
            b.edges[i] = t
        end
        b.ilvl = b:CreateFontString(nil, "OVERLAY")
        b.ilvl:SetDrawLayer("OVERLAY", 7)
        b.ilvl:SetFont(FF.FONT, 10, "OUTLINE")
        b.ilvl:SetPoint("BOTTOM", 1, 0)
        b:SetScript("OnEnter", iconEnter)
        b:SetScript("OnLeave", iconLeave)
        return b
    end

    local function setEdges(b, c, a)
        for _, t in ipairs(b.edges) do
            t:SetColorTexture(c[1], c[2], c[3], a)
        end
    end

    -- Slot icons for one row (entries = nil: a player not checked yet)
    local function showIcons(row, entries)
        row.ffGear = row.ffGear or {}
        local icons = row.ffGear
        for i = (entries and #entries or 0) + 1, #icons do
            icons[i]:Hide()
            icons[i].entry = nil
        end
        if not entries then
            return
        end
        local size = FF.PixelHeight(win, ICON)
        local x, y = COL_W - ICONS_RIGHT - ICONS_W, -math.floor((ROW_H - ICON) / 2)
        for i, e in ipairs(entries) do
            local b = icons[i] or makeIcon(row)
            icons[i] = b
            if i > 1 then
                x = x + ICON + (GROUP_START[e.slot] and GROUP_GAP or GAP)
            end
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", row, "TOPLEFT", x, y)
            b:SetSize(size, size)
            b.entry = e
            FF.SetIcon(b.tex, slotIcon(e.slot, e.id))
            b.tex:SetDesaturated(not e.id)
            b.tex:SetAlpha(e.id and 1 or 0.45)
            local c = e.problem == "empty" and FF.C.bad or (e.problem == "enchant" and FF.C.warn)
            if c then
                b.tint:SetColorTexture(c[1], c[2], c[3], e.problem == "empty" and 0.35 or 0.15)
                b.tint:Show()
                setEdges(b, c, 1)
            else
                b.tint:Hide()
                setEdges(b, { 0, 0, 0 }, 0.7)
            end
            b.ilvl:SetText(e.ilvl and tostring(e.ilvl) or "")
            b.shade:SetShown(e.ilvl ~= nil)
            b:Show()
        end
        row.text:SetPoint("RIGHT", icons[1], "LEFT", -6, 0)
    end

    -- Players with issues first, then the rest by item level, then anyone not
    -- inspected yet. Each row: name, an icon per slot with its item level
    -- (red = empty slot, yellow = missing enchant; hover for the item), and
    -- the player's item level.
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
        local muted, bad, warn = FF.Hex(FF.C.muted), FF.Hex(FF.C.bad), FF.Hex(FF.C.warn)
        local rows = {}
        for _, m in ipairs(list) do
            local r = m.r
            if r then
                local ench, empty = lookup(r.enchants), lookup(r.empty)
                local entries = {}
                for _, slot in ipairs(ORDER) do
                    local link = r.links and r.links[slot]
                    entries[#entries + 1] = {
                        slot = slot, id = r.items[slot], link = link, ilvl = linkLevel(link),
                        player = m.unit == "player",
                        problem = empty[slot] and "empty" or (ench[slot] and "enchant") or nil,
                    }
                end
                local p = problems(r)
                rows[#rows + 1] = {
                    text = FF.ClassColor(m.class, m.name) .. (m.issues > 0 and ("  " .. bad .. m.issues .. "|r") or ""),
                    right = tostring(r.ilvl),
                    gear = entries,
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
        win.title:SetText(("Gear Check  %s%d/%d checked, %d with issues%s|r    %sred|r%s = empty slot,|r %syellow|r%s = missing enchant|r")
            :format(muted, done, #members, withIssues, state, bad, muted, warn, muted))
        local per = math.max(PER_COLUMN, math.ceil(#rows / 2))
        if win.perColumn ~= per then
            win:SetGrid(per, 2, COL_W)
        end
        win:SetRows(rows)
        for _, row in ipairs(win.rows) do
            if row:IsShown() and row.data then
                showIcons(row, row.data.gear)
            end
        end
    end

    local function makeWin()
        if not win then
            win = FF.ListWindow("Gear", "Gear Check", COL_W, PER_COLUMN * 2)
            win.rowH = ROW_H
            win.rightWidth = ILVL_W -- item levels line up, so the slot icons do too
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
