local _, FF = ...
local M = FF.Module("BagFiller")

-- Bag Filler: fills every empty bag slot by splitting single items off stacks
-- (Warplate of Burden, item 278452: +10 Strength while carrying a full
-- inventory), and puts the stacks back together afterwards.
--
-- One move at a time: the next one is worked out from the bags as they are
-- once the game has finished the last (both slots unlocked and changed). It
-- slows down when the game refuses a move, waits while you hold something on
-- the cursor, and stops in combat.
FF.Init("BagFiller", function()
    local readable = FF.readable
    local Bags = C_Container
    local db = FF.DB("bagfiller", { reagents = true })

    local REAGENT_BAG = Enum.BagIndex and Enum.BagIndex.ReagentBag or 5
    local LAST_BAG = NUM_BAG_SLOTS or 4
    local AMMO, CONSUMABLE, FOOD = 6, 0, 5 -- item classes, and food & drink
    local FASTEST, SLOWEST = 0.1, 2 -- seconds between moves
    local TIMEOUT = 3 -- a move the game never answered
    local GIVE_UP = 6 -- refused moves in a row

    -- What the game says when it can't keep up or refuses a move
    local REFUSED = {}
    for _, name in ipairs({ "ERR_ITEM_LOCKED", "ERR_OBJECT_IS_BUSY", "ERR_INTERNAL_BAG_ERROR", "ERR_SPLIT_FAILED",
        "ERR_CANT_STACK", "ERR_ITEM_CANT_STACK", "ERR_WRONG_BAG_TYPE", "ERR_GENERIC_THROTTLE", "ERR_CLIENT_LOCKED_OUT" }) do
        if type(_G[name]) == "string" then
            REFUSED[_G[name]] = true
        end
    end

    local job -- { mode, moves, delay, nextAt, fails, bad, flight }
    local driver = CreateFrame("Frame")
    driver:Hide()

    -- Reading the bags -------------------------------------------------------
    local function slotInfo(bag, slot)
        local i = Bags.GetContainerItemInfo(bag, slot)
        if i and readable(i.itemID) and readable(i.stackCount) and readable(i.isLocked) then
            return i
        end
    end

    -- Backpack and bags, plus the reagent bag when there is one
    local function bagList()
        local list = {}
        for bag = 0, LAST_BAG do
            list[#list + 1] = bag
        end
        if REAGENT_BAG > LAST_BAG and (Bags.GetContainerNumSlots(REAGENT_BAG) or 0) > 0 then
            list[#list + 1] = REAGENT_BAG
        end
        return list
    end

    -- Every stack; the second value says some item is still loading
    local function stacks()
        local out, loading = {}, false
        for _, bag in ipairs(bagList()) do
            for slot = 1, Bags.GetContainerNumSlots(bag) or 0 do
                local i = slotInfo(bag, slot)
                if i then
                    local name, _, _, _, _, _, _, max, _, _, price, class, sub, _, _, _, reagent = C_Item.GetItemInfo(i.itemID)
                    if name then
                        out[#out + 1] = {
                            bag = bag, slot = slot, id = i.itemID, count = i.stackCount or 1, locked = i.isLocked,
                            bound = i.isBound, max = max or 1, price = not i.hasNoValue and price or 0,
                            supply = class == AMMO or class == CONSUMABLE and sub == FOOD,
                            reagent = reagent,
                        }
                    else
                        loading = true
                        pcall(C_Item.RequestLoadItemDataByID, i.itemID)
                    end
                end
            end
        end
        return out, loading
    end

    -- What goes into a bag: "reagent", a family number (quiver, soul bag...)
    -- or 0 for anything
    local function kindOf(bag)
        if bag == REAGENT_BAG then
            return "reagent"
        end
        local _, family = Bags.GetContainerNumFreeSlots(bag)
        return bag > 0 and type(family) == "number" and family or 0
    end
    local function fits(s, kind)
        if kind == "reagent" then
            return s.reagent
        elseif kind == 0 then
            return true
        end
        local family = C_Item.GetItemFamily(s.id)
        return family and readable(family) and bit.band(family, kind) ~= 0
    end

    -- The next move --------------------------------------------------------
    -- Ammo, food and water first, then items that can't be sold, then the
    -- cheapest; the biggest stack of equals
    local function rank(s)
        return s.supply and 1 or s.price <= 0 and 2 or 3
    end
    local function better(a, b)
        local ra, rb = rank(a), rank(b)
        if ra ~= rb then
            return ra < rb
        elseif a.price ~= b.price then
            return a.price < b.price
        end
        return a.count > b.count
    end

    -- Bags that only take some items go first, while there's a choice
    local function nextFill(all)
        local order = {}
        for _, bag in ipairs(bagList()) do
            local kind = kindOf(bag)
            if kind ~= "reagent" or db.reagents then
                order[#order + 1] = { bag = bag, kind = kind, at = kind == "reagent" and 1 or kind ~= 0 and 2 or 3 }
            end
        end
        table.sort(order, function(a, b)
            if a.at ~= b.at then
                return a.at < b.at
            end
            return a.bag < b.bag
        end)
        local empty, move, busy = 0, nil, false
        for _, o in ipairs(order) do
            for slot = 1, Bags.GetContainerNumSlots(o.bag) or 0 do
                if not Bags.GetContainerItemInfo(o.bag, slot) then
                    empty = empty + 1
                    if not move and not o.tried then
                        o.tried = true -- the same answer for the whole bag
                        local best
                        for _, s in ipairs(all) do
                            if s.count > 1 and fits(s, o.kind) and not ((job.bad[s.id .. ":" .. o.kind] or 0) >= 2) then
                                if s.locked then
                                    busy = true
                                elseif not best or better(s, best) then
                                    best = s
                                end
                            end
                        end
                        if best then
                            move = { from = best, bag = o.bag, slot = slot, split = true, key = best.id .. ":" .. o.kind }
                        end
                    end
                end
            end
        end
        return move, busy, empty
    end

    -- Smallest part stack into the biggest one of the same item
    local function nextStack(all)
        local groups, order, busy = {}, {}, false
        for _, s in ipairs(all) do
            if s.max > 1 and s.count < s.max then
                local key = s.id .. (s.bound and ":bound" or "")
                if (job.bad[key] or 0) < 2 then
                    if not groups[key] then
                        groups[key] = { key = key }
                        order[#order + 1] = groups[key]
                    end
                    table.insert(groups[key], s)
                end
            end
        end
        for _, g in ipairs(order) do
            if #g > 1 then
                local big, small, locked = g[1], g[#g], false
                for i, s in ipairs(g) do
                    locked = locked or s.locked
                    if s.count > big.count then
                        big = s
                    end
                    local back = g[#g + 1 - i] -- from the end, so equals never pick the same one
                    if back.count < small.count then
                        small = back
                    end
                end
                if locked then
                    busy = true
                elseif big ~= small then
                    return { from = small, bag = big.bag, slot = big.slot, key = g.key }
                end
            end
        end
        return nil, busy
    end

    -- Running ----------------------------------------------------------------
    local wake, onError
    local function stop(why)
        if not job then
            return
        end
        local f = job.flight
        if f and f.waiting and GetCursorInfo() == "item" then
            ClearCursor() -- what we picked up goes back to its stack
        end
        local n, mode = job.moves, job.mode
        job = nil
        driver:Hide()
        FF.Listen("ITEM_UNLOCKED", wake, false)
        FF.Listen("BAG_UPDATE_DELAYED", wake, false)
        FF.Listen("UI_ERROR_MESSAGE", onError, false)
        local did = mode == "fill" and ("filled %d slot%s"):format(n, n == 1 and "" or "s")
            or ("merged %d stack%s"):format(n, n == 1 and "" or "s")
        FF.print("Bag Filler: " .. did .. (why and ". " .. why or "."))
    end

    local function refused()
        local f = job.flight
        job.flight = nil
        job.fails = job.fails + 1
        job.bad[f.key] = (job.bad[f.key] or 0) + (f.throttled and 0 or 1)
        job.delay = math.min(SLOWEST, job.delay * 2)
        job.nextAt = GetTime() + job.delay
        if job.fails >= GIVE_UP then
            stop("Stopped: the game keeps refusing to move items. Try again in a moment.")
        end
    end

    -- Put what's on the cursor in the target slot
    local function place(f)
        local there = Bags.GetContainerItemInfo(f.bag, f.slot)
        if f.split and there then -- looted into it meanwhile
            ClearCursor()
            f.waiting, f.error = nil, true
            return
        end
        f.waiting = nil
        Bags.PickupContainerItem(f.bag, f.slot)
        if GetCursorInfo() == "item" then
            ClearCursor()
            f.error = true
        end
    end

    local function start(move)
        local s = move.from
        local f = { key = move.key, id = s.id, split = move.split, bag = move.bag, slot = move.slot, fromBag = s.bag,
            fromSlot = s.slot, count = s.count, t = GetTime(), waiting = true }
        job.flight = f
        if move.split then
            Bags.SplitContainerItem(s.bag, s.slot, 1)
        else
            Bags.PickupContainerItem(s.bag, s.slot)
        end
        if GetCursorInfo() == "item" then
            place(f)
        end
    end

    -- Is the move under way finished? true = nothing in the air any more
    local function land()
        local f, now = job.flight, GetTime()
        if f.waiting then -- picked up, but not on the cursor yet
            local kind, id = GetCursorInfo()
            if kind == "item" and id == f.id then
                place(f)
            elseif f.error or now - f.t > 1 then
                f.waiting = nil
                refused()
            end
            return false
        end
        local from, to = slotInfo(f.fromBag, f.fromSlot), slotInfo(f.bag, f.slot)
        if from and from.isLocked or to and to.isLocked then
            if now - f.t > TIMEOUT * 3 then
                stop("Stopped: the game didn't finish the last move.")
            end
            return false
        end
        if to and (not from or from.itemID ~= f.id or from.stackCount ~= f.count) then
            job.flight = nil
            job.moves = job.moves + 1
            job.fails = 0
            job.delay = math.max(FASTEST, job.delay * 0.7)
            job.nextAt = now + job.delay
            return true
        end
        if f.error or now - f.t > TIMEOUT then
            refused()
        end
        return false
    end

    local function step()
        if InCombatLockdown() then
            stop("Stopped: you're in combat.")
            return
        elseif UnitIsDeadOrGhost("player") then
            stop("Stopped: you're dead.")
            return
        end
        if job.flight then
            land()
            return
        end
        local now = GetTime()
        if now < job.nextAt then
            return
        end
        job.nextAt = now + 0.1
        if GetCursorInfo() or (SpellIsTargeting and SpellIsTargeting()) then
            return -- your cursor is busy: carry on when it's free
        end
        local all, loading = stacks()
        local move, busy, empty
        if job.mode == "fill" then
            move, busy, empty = nextFill(all)
        else
            move, busy = nextStack(all)
        end
        if move then
            job.idle = nil
            start(move)
            return
        end
        if busy or loading and not (empty == 0) then
            job.idle = job.idle or now
            if now - job.idle < 5 then
                return -- items still moving or loading
            end
        end
        if empty and empty > 0 then
            stop(("%d still empty: no stacks left to split for %s."):format(empty, empty == 1 and "it" or "them"))
        else
            stop(job.mode == "fill" and "Your bags are full. /ff restack puts the stacks back together." or nil)
        end
    end

    function wake()
        if job and job.flight then
            step()
        end
    end
    function onError(_, _, msg)
        local f = job and job.flight
        if f and readable(msg) and msg and REFUSED[msg] then
            f.error = true
            -- too fast, not a bad pair of slots
            f.throttled = msg ~= ERR_CANT_STACK and msg ~= ERR_ITEM_CANT_STACK and msg ~= ERR_WRONG_BAG_TYPE
                and msg ~= ERR_SPLIT_FAILED
        end
    end
    driver:SetScript("OnUpdate", step)

    local function run(mode)
        if job then
            local same = job.mode == mode
            stop("Stopped.")
            if same then
                return
            end
        end
        if InCombatLockdown() then
            FF.print("Bag Filler doesn't work in combat.")
            return
        elseif GetCursorInfo() then
            FF.print("Put down what's on your cursor first.")
            return
        end
        job = { mode = mode, moves = 0, delay = FASTEST, nextAt = 0, fails = 0, bad = {} }
        FF.Listen("ITEM_UNLOCKED", wake, true)
        FF.Listen("BAG_UPDATE_DELAYED", wake, true)
        FF.Listen("UI_ERROR_MESSAGE", onError, true)
        driver:Show()
    end
    local function fill()
        run("fill")
    end
    local function restack()
        run("stack")
    end
    M.Fill, M.Restack = fill, restack
    FF.On("PLAYER_REGEN_DISABLED", function()
        stop("Stopped: you're in combat.")
    end)

    FF.Command("fill", fill, "fill empty bag slots with single items (again: stop)")
    FF.Command("restack", restack, "put split stacks back together (again: stop)")

    FF.Settings("BagFiller", function(L)
        L:Header("Bag Filler")
        L:Desc("For Warplate of Burden (+10 Strength while carrying a full inventory). Fill puts one item in every empty bag slot, split off your stacks: ammo, food and water first, then items that can't be sold, then the cheapest. Restack puts them back together. Only out of combat. With full bags you can't loot anything new.")
        L:Buttons({
            { "Fill bags", fill, "Also /ff fill, for a macro. Press again to stop." },
            { "Restack", restack, "Also /ff restack, for a macro. Press again to stop. Merges the smallest stacks into the biggest one of the same item; nothing else moves." },
        })
        L:Toggle("Fill the reagent bag too", db, "reagents", { tip = "If you have one: only filled with crafting reagents you carry a stack of." })
    end)
end)
