local _, FF = ...
local M = FF.Module("ItemSwaps")

-- Item Swaps settings: the Slots, Look and Rules tabs.
FF.Init("ItemSwaps", function()
    if M.standalone then
        return
    end
    local UI, C = FF.UI, FF.C
    local SLOT, TRINKETS, LOOK_KEYS, DEFAULTS = M.SLOT, M.TRINKETS, M.LOOK_KEYS, M.DEFAULTS
    local TILES = { 13, 14, 8, 16, 17, 18 }
    local W, DW = 176, 220 -- sliders, dropdowns

    local slot = 13 -- the slot being edited
    local openRule -- the rule being edited
    local shownPage -- { frame, refresh } of the Slots tab

    -- Pages change after the click that asked for it is done
    local queued
    function M.RebuildPage()
        if not queued then
            queued = true
            C_Timer.After(0, function()
                queued = false
                FF.RebuildSettings("ItemSwaps")
            end)
        end
    end
    -- What you wear, or whether the bars are locked, changed
    function M.RefreshPage()
        if shownPage and shownPage.frame:IsVisible() then
            shownPage.refresh()
        end
    end
    function M.OpenPage(tab)
        local win = _G.FreshFixesOptionsWindow
        if win and win:IsShown() and not tab then
            win:Hide()
        else
            FF.ShowOptions("ItemSwaps", tab)
        end
    end

    -- Settings as tables the page can read and write
    local function proxy(get, set)
        return setmetatable({}, {
            __index = function(_, k) return get(k) end,
            __newindex = function(_, k, v) set(k, v) end,
        })
    end
    local function percent(t)
        return proxy(function(k) return math.floor((t[k] or 1) * 100 + 0.5) end, function(k, v) t[k] = v / 100 end)
    end
    local shared = proxy(function(k) return M.DB()[k] end, function(k, v)
        M.DB()[k] = v
        M.ApplyLayoutSoon()
    end)
    local function inverted(t)
        return proxy(function(k) return not t[k] end, function(k, v) t[k] = not v end)
    end

    local function pctText(v) return ("%d%%"):format(v) end
    local function pxText(v) return ("%d px"):format(v) end

    local function itemLabel(id)
        local icon = M.ItemIcon(id)
        return (icon and ("|T%s:16:16:0:0:64:64:5:59:5:59|t "):format(icon) or "") .. M.ItemName(id)
    end

    -- Trinkets (or every item) you wear or carry: worn first. Hidden ones are
    -- left out, unless it's the current pick.
    local function owned(all, current)
        local list, seen = {}, {}
        local function add(id)
            if id and not seen[id] and (id == current or not M.DB().blacklist[id]) then
                seen[id] = true
                list[#list + 1] = id
            end
        end
        for _, s in ipairs(all and M.SLOTS or TRINKETS) do
            add(GetInventoryItemID("player", s))
        end
        for _, e in ipairs(M.ScanBag(not all and 13 or nil)) do
            add(e.itemID)
        end
        add(current)
        return list
    end

    ---------------------------------------------------------------------------
    -- Slots
    ---------------------------------------------------------------------------
    local function wornText(id)
        local link = GetInventoryItemLink("player", id)
        return link and link:match("%[(.-)%]") or "Empty"
    end

    -- Carrot and rose never share a slot: taking one's slot sends the other to
    -- the other trinket. Moving or turning one off while mounted puts the old
    -- trinket back first, then re-checks once it's landed.
    local function mountItem(id, key, other)
        return proxy(function() return M.DB()[key] == id end, function(_, v)
            local db = M.DB()
            if not v and db[key] ~= id then
                return
            end
            M.MountRestore[key]()
            db[key] = v and id or false
            if v and db[other] == id then
                M.MountRestore[other]()
                db[other] = id == 13 and 14 or 13
            end
            C_Timer.After(0.5, M.CarrotUpdate)
        end)
    end

    local function slotSettings(L, id)
        local d = SLOT[id]
        local function own() return M.DB().slots[id] end
        -- fallback: what it is while never set
        local function sv(fallback, after)
            return proxy(function(k)
                local v = M.SV(id, k)
                if v == nil then
                    return fallback
                end
                return v
            end, function(k, v)
                own()[k] = v
                M.ApplyLayoutSoon()
                if after then
                    after()
                end
            end)
        end
        local yes, no = sv(true, M.UpdateAll), sv(false, M.UpdateAll)

        L:Roomy()
        if d.trinket then
            L:Header(d.name)
            L:Toggle("Proc timers", no, "procs", { tip = "Shows how long a proc lasts, then its internal cooldown." })
            L:Toggle("Auto-swap on cooldown", no, "autoSwap", {
                tip = "Out of combat, swaps to the secondary trinket while the main one is on cooldown, and back." })
            local pick = proxy(function(k) return M.DB()[k] or false end, function(k, v) M.DB()[k] = v or nil end)
            for _, p in ipairs({ { "Main", "cdMain" .. id }, { "Secondary", "cdAlt" .. id } }) do
                L:Select(p[1], pick, p[2], function()
                    local list = { { false, "None" } }
                    for _, item in ipairs(owned(false, M.DB()[p[2]])) do
                        list[#list + 1] = { item, itemLabel(item), item = item }
                    end
                    return list
                end, { width = DW, indent = 18, dep = function()
                    return M.SV(id, "autoSwap"), "Turn on \"Auto-swap on cooldown\" first."
                end })
            end
            -- only one of them per slot: the other is dimmed
            local function unless(key, other, name)
                return function()
                    local db = M.DB()
                    return db[key] == id or db[other] ~= id, ("Turn off \"%s\" first."):format(name)
                end
            end
            L:Toggle("Mount carrot", mountItem(id, "carrot", "rose"), "on",
                { icon = M.ItemIcon(11122) or 134400, tip = "Puts Carrot on a Stick in this slot while you are mounted.",
                    dep = unless("carrot", "rose", "Desert rose") })
            L:Toggle("Desert rose", mountItem(id, "rose", "carrot"), "on",
                { icon = M.ItemIcon(274648) or 134400, tip = "Puts The Desert Rose in this slot while you are mounted in a desert zone.",
                    dep = unless("rose", "carrot", "Mount carrot") })
        elseif d.weapon then
            L:Header(d.name)
            L:Toggle("Only usable weapons", yes, "usableOnly", { tip = "Leaves weapons your character can't use out of the picker." })
            if id == 16 then
                L:Toggle("Show two-handers", yes, "twoHand", { tip = "Lists two-handed weapons in the picker." })
            elseif id == 17 then
                L:Toggle("Dim with a two-hander", yes, "dim", { tip = "Dims this button while you hold a two-handed weapon." })
                L:Toggle("Put off hand back", yes, "restore", { tip = "Equips your last off hand again when you take off a two-hander." })
            end
            L:Toggle("Pinned combat swaps", yes, "showPins", {
                tip = "Small buttons that swap weapons even in combat. Shift-click a weapon in the picker to pin it." })
        end

        L:Header((d.weapon or d.trinket) and "Its button" or d.name)
        L:Select("Sits on", proxy(function() return M.SV(id, "bar") or d.bar end, function(_, v)
            own().bar = v
            M.ApplyLayoutSoon()
        end), "bar", { { "OWN", "Its own bar" }, { "WEAPONS", "The weapon bar" }, { "TRINKETS", "The trinket bar" } }, { width = DW })
        L:Select("Left-click", sv(nil, M.ApplyClickModes), "clickMode", { { "swap", "Swap" }, { "use", "Use" } },
            { width = DW, tip = "Right-click does the other one." })
        L:Select("Picker opens", sv(), "flyout",
            { { "UP", "Up" }, { "DOWN", "Down" }, { "LEFT", "Left" }, { "RIGHT", "Right" } }, { width = DW })
        L:Toggle("Only in combat", proxy(function() return M.SV(id, "showMode") == "combat" end, function(_, v)
            own().showMode = v and "combat" or "always"
            M.ApplyLayoutSoon()
        end), "on", { tip = "Hides this button while you are out of combat." })
        L:Toggle("Different look from the rest", proxy(function() return own().own end, function(_, v)
            own().own = v
            if v then -- start from what it looks like now
                for k in pairs(LOOK_KEYS) do
                    if own()[k] == nil then
                        own()[k] = M.DB()[k]
                    end
                end
            end
            M.ApplyLayoutSoon()
        end), "own", { tip = "Gives this button its own size, opacity and text instead of the Look tab's." })
        local mine = proxy(function(k) return M.SV(id, k) end, function(k, v)
            if own().own then
                own()[k] = v
                M.ApplyLayoutSoon()
            end
        end)
        local function o(fmt)
            return { width = W, fmt = fmt, indent = 18, dep = function()
                return own().own, "Turn on \"Different look from the rest\" first."
            end }
        end
        L:Slider("Size", mine, "size", 20, 64, 1, o(pxText))
        L:Slider("Opacity", percent(mine), "alpha", 20, 100, 1, o(pctText))
        L:Slider("Opacity out of combat", percent(mine), "oocAlpha", 0, 100, 1, o(pctText))
        L:Slider("Icon zoom", mine, "zoom", 0, 30, 1, o(pctText))
        L:Slider("Border", mine, "borderSize", 0, 6, 1, o(pxText))
        L:Slider("Number size", mine, "fontSize", 8, 30, 1, o(pxText))
    end

    local function slotsTab(L)
        local parent, tiles = L.parent, {}
        local panes, pane = {}, nil -- [slot] = { frame, layout }
        local top, updateUnlock

        L:Custom(48, function(f)
            local lock = UI.Button(f, "Unlock bars", 150, 30, function()
                M.SetLocked(not M.DB().locked)
            end, "Drag the bars to move them, scroll on them to change their size, right-click to lock.")
            lock:SetPoint("TOPLEFT", 12, -6)
            FF.SetBorder(lock, C.accent)
            lock:HookScript("OnLeave", function(self)
                FF.SetBorder(self, C.accent)
            end)
            local reset = UI.Button(f, "Reset positions", 130, 30, function()
                M.DB().pos, M.DB().barPos = nil, {}
                M.ApplyPosition()
            end, "Moves every Item Swaps bar back to where it started.")
            reset:SetPoint("LEFT", lock, "RIGHT", 8, 0)
            function updateUnlock()
                lock:SetLabel(M.DB().locked and "Unlock bars" or "Lock bars")
            end
        end)

        -- Opens a slot's settings under the tiles, built the first time
        local function show(id)
            slot = id
            if pane then
                pane.frame:Hide()
            end
            pane = panes[id]
            if not pane then
                local f = CreateFrame("Frame", nil, parent)
                f:SetPoint("TOPLEFT", 0, -top)
                f:SetSize(L.width, 1)
                pane = { frame = f, layout = UI.Layout(f, L.width) }
                panes[id] = pane
                slotSettings(pane.layout, id)
                pane.layout:CloseCard()
                f:SetHeight(pane.layout.y)
                for _, l in ipairs(pane.layout.labels) do -- for the search
                    L.labels[#L.labels + 1] = { text = l.text, y = top + l.y, isHeader = l.isHeader, header = SLOT[id].name }
                end
            end
            pane.frame:Show()
            pane.layout:Refresh()
            L.y = top + pane.layout.y
            parent:SetHeight(L.y + 12)
            for _, t in ipairs(tiles) do
                t:Paint()
            end
            local scroll = parent:GetParent()
            if scroll and scroll.Update then
                scroll.Update()
            end
        end

        local GAP, TILE_H = 8, 56
        L:Custom(2 * (TILE_H + GAP) + 6, function(f, width)
            local w = math.floor((width - 12 - 2 * GAP) / 3)
            for i, id in ipairs(TILES) do
                local t = CreateFrame("Button", nil, f)
                t:SetSize(w, TILE_H)
                t:SetPoint("TOPLEFT", 6 + (i - 1) % 3 * (w + GAP), -math.floor((i - 1) / 3) * (TILE_H + GAP))
                FF.Skin(t, "card", C.cardBd)
                local icon = t:CreateTexture(nil, "ARTWORK")
                icon:SetSize(32, 32)
                icon:SetPoint("LEFT", 12, 0)
                icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                local name, worn = FF.Text(t), FF.Text(t, "small")
                name:SetPoint("TOPLEFT", icon, "TOPRIGHT", 10, 1)
                name:SetText(SLOT[id].name)
                worn:SetPoint("BOTTOMLEFT", icon, "BOTTOMRIGHT", 10, 0)
                worn:SetPoint("RIGHT", -56, 0)
                worn:SetJustifyH("LEFT")
                worn:SetWordWrap(false)
                worn:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
                local toggle = UI.Toggle(t, function()
                    return M.DB().slots[id].on
                end, function(v)
                    M.DB().slots[id].on = v
                    M.ApplyLayoutSoon()
                    M.UpdateAll()
                    t:Paint()
                end, "Shows this slot on your bars.")
                toggle:SetPoint("RIGHT", -12, 0)
                function t:Paint(hover)
                    local open, on, a, c = slot == id, M.DB().slots[id].on, C.accent, C.card
                    FF.SetBg(self, open and { c[1] + (a[1] - c[1]) * 0.18, c[2] + (a[2] - c[2]) * 0.18, c[3] + (a[3] - c[3]) * 0.18, 1 }
                        or hover and C.hover or c)
                    FF.SetBorder(self, (open or hover) and a or C.cardBd)
                    local tex = GetInventoryItemTexture("player", id)
                    icon:SetTexture(tex or SLOT[id].tex)
                    icon:SetDesaturated(not (tex and on))
                    icon:SetAlpha(on and 1 or 0.5)
                    local n = on and C.text or C.muted
                    name:SetTextColor(n[1], n[2], n[3])
                    worn:SetText(wornText(id))
                    toggle:Refresh()
                end
                t:SetScript("OnEnter", function(self) self:Paint(true) end)
                t:SetScript("OnLeave", function(self) self:Paint() end)
                t:SetScript("OnClick", function() show(id) end)
                tiles[i] = t
            end
        end)
        top = L.y
        show(slot)

        local function refresh()
            updateUnlock()
            for _, t in ipairs(tiles) do
                t:Paint()
            end
        end
        refresh()
        shownPage = { frame = parent, refresh = refresh }
        L.refreshers[#L.refreshers + 1] = { Refresh = function()
            refresh()
            pane.layout:Refresh()
        end }
    end

    ---------------------------------------------------------------------------
    -- Look
    ---------------------------------------------------------------------------
    local function profileLabel(name, users)
        local st = M.Root().chars[name]
        local class = type(st) == "table" and st.class
        local label = class and FF.ClassColor(class, name) or name
        if (users[name] or 0) > 1 then
            label = label .. FF.Hex(C.muted) .. "  (" .. users[name] .. " characters)|r"
        end
        return label
    end

    -- A menu of the other profiles on a button
    local function otherProfiles(btn, fn)
        local names, users = M.ProfileList()
        local list = {}
        for _, n in ipairs(names) do
            if n ~= M.Profile() then
                list[#list + 1] = { n, profileLabel(n, users) }
            end
        end
        if #list == 0 then
            M.Print("There is no other profile.")
            return
        end
        UI.OpenMenu(btn, list, fn)
    end

    local function lookTab(L)
        local pct = percent(shared)
        L:Roomy()
        L:Header("Visibility")
        L:Where("Where to show", M.DB().where, { width = DW, onChange = M.ApplyLayoutSoon })
        L:Toggle("Only in combat", proxy(function() return M.DB().showMode == "combat" end, function(_, v)
            M.DB().showMode = v and "combat" or "always"
            for _, s in pairs(M.DB().slots) do
                s.showMode = nil -- every slot
            end
            M.ApplyLayoutSoon()
        end), "on", { tip = "Hides every button while you are out of combat. The Slots tab can do this for one slot." })
        L:Slider("Opacity", pct, "alpha", 20, 100, 1, { width = W, fmt = pctText })
        L:Slider("Opacity out of combat", pct, "oocAlpha", 0, 100, 1, { width = W, fmt = pctText,
            tip = "A share of the opacity above. Hovering a bar brings it back." })

        L:Header("Buttons")
        L:Select("Layout", shared, "vertical", { { false, "Row" }, { true, "Column" } }, { width = DW })
        L:Slider("Size", shared, "size", 20, 64, 1, { width = W, fmt = pxText })
        L:Slider("Spacing", shared, "spacing", 0, 20, 1, { width = W, fmt = pxText })
        L:Slider("Icon zoom", shared, "zoom", 0, 30, 1, { width = W, fmt = pctText })
        L:Slider("Border", shared, "borderSize", 0, 6, 1, { width = W, fmt = pxText })
        L:Color("Border color", shared, "borderColor", DEFAULTS.borderColor, { alpha = true, reset = true })

        L:Header("Cooldowns")
        L:Toggle("Show numbers", shared, "cdText")
        L:Slider("Number size", shared, "fontSize", 8, 30, 1, { width = W, fmt = pxText })
        L:Select("Font", shared, "font", function()
            local list, have = {}, false
            for _, f in ipairs(M.GetFontList()) do
                local name = type(f) == "table" and (f.name or f[1]) or f
                list[#list + 1] = { name, name }
                have = have or name == M.DB().font
            end
            if not have then
                list[#list + 1] = { M.DB().font, M.DB().font }
            end
            return list
        end, { width = DW })
        L:Select("Outline", shared, "outline",
            { { "NONE", "None" }, { "OUTLINE", "Outline" }, { "THICK", "Thick" }, { "SLUG", "Slug" } }, { width = DW })
        L:Color("Swipe color", shared, "swipeColor", DEFAULTS.swipeColor, { alpha = true, reset = true })
        L:Toggle("Grey out icon", shared, "desat", { tip = "Takes the color out of an icon while it is on cooldown.", onChange = M.UpdateAll })

        L:Header("Picker")
        L:Toggle("Open on hover", shared, "hoverOpen", { tip = "Opens the picker as soon as the mouse is on a slot." })
        L:Slider("Close delay", proxy(function()
            return math.floor((M.DB().hoverClose or 0.15) * 100 + 0.5)
        end, function(_, v)
            M.DB().hoverClose = v / 100
        end), "hoverClose", 0, 100, 1, { width = W, indent = 18, fmt = function(v) return ("%.2f s"):format(v / 100) end,
            tip = "How long the picker stays after the mouse leaves.",
            dep = function() return M.DB().hoverOpen, "Turn on \"Open on hover\" first." end })
        L:Toggle("Show item tooltips", inverted(shared), "noTooltip", { tip = "On the bars and in the picker." })
        L:Select("Hidden items", proxy(function()
            local n = 0
            for _ in pairs(M.DB().blacklist) do
                n = n + 1
            end
            return n == 0 and "None" or n == 1 and "1 item" or n .. " items"
        end, function(_, id)
            local b = M.DB().blacklist
            b[id] = not b[id] or nil
        end), "items", function()
            local ids, seen = {}, {}
            for id in pairs(M.DB().blacklist) do
                ids[#ids + 1], seen[id] = id, true
            end
            table.sort(ids)
            for _, id in ipairs(owned(true)) do
                if not seen[id] then
                    ids[#ids + 1] = id
                end
            end
            local list = {}
            for i, id in ipairs(ids) do
                list[i] = { id, itemLabel(id), item = id, tick = function() return M.DB().blacklist[id] end }
            end
            return list
        end, { width = DW, tip = "Ticked items are left out of the picker. Alt-click an item in the picker also hides it." })

        L:Header("General")
        L:Toggle("Minimap button", inverted(shared), "minimapHide", { onChange = function() M.UpdateMinimapButton() end })
        L:Toggle("Class-colored window", shared, "classWindow", { tip = "Tints this settings window in your class color.",
            onChange = function() M.PaintWindow() end })
        L:Select("Profile", proxy(function() return M.Profile() end, function(_, v)
            if v ~= M.Profile() then
                M.UseProfile(v)
            end
        end), "name", function()
            local names, users = M.ProfileList()
            local list = {}
            for i, n in ipairs(names) do
                list[i] = { n, profileLabel(n, users) }
            end
            return list
        end, { width = DW, tip = "Each character starts with its own Item Swaps profile. Pick another character's to share it." })
        L:Buttons({
            { "Copy from...", function(btn)
                otherProfiles(btn, function(n)
                    M.Confirm(('Overwrite profile "%s" with a copy of "%s"?'):format(M.Profile(), n), function() M.CopyProfile(n) end)
                end)
            end, "Replaces this profile with a copy of another one." },
            { "Reset to defaults", function()
                M.Confirm(('Reset profile "%s" to the default settings?'):format(M.Profile()), M.ResetProfile)
            end, "Puts every setting in this profile back to default." },
            { "Delete...", function(btn)
                otherProfiles(btn, function(n)
                    M.Confirm(('Delete profile "%s"? Characters using it go back to their own profile.'):format(n),
                        function() M.DeleteProfile(n) end)
                end)
            end, "Deletes another profile." },
        })
    end

    ---------------------------------------------------------------------------
    -- Rules
    ---------------------------------------------------------------------------
    local TRIGGER_TIPS = {
        combat = "When you enter combat. Negative seconds fire that long before a BigWigs pull timer ends.",
        leave = "When you leave combat.",
        ["end"] = "When this boss has been killed in the current instance. Enter its encounter ID or name.",
        enc = "When this boss encounter starts. Enter its encounter ID or name.",
        target = "When an NPC with this ID shows up during a pull.",
        kills = "When you've killed this NPC this many times in the current instance.",
        hp = "When an NPC drops under this health %. Leave the ID empty for any NPC.",
        phase = "When BigWigs reports this boss stage. Needs BigWigs.",
        emote = "When a boss emote, yell or say contains this text.",
        bar = "When a BigWigs timer bar's name contains this text. Needs BigWigs.",
        zone = "While you're in this zone or sub-zone.",
        pos = "When you're near this map position.",
        key = "When you type /tb fire <name>. Handy in a macro.",
    }

    local function summary(r)
        local c = r.when[1]
        local trig = c and (M.TRIGGER_NAME[c.t] or c.t) or "No trigger"
        if #r.when > 1 then
            trig = trig .. " +" .. (#r.when - 1)
        end
        return trig .. "  ›  " .. (r.item and M.ItemName(r.item) or "no trinket")
    end

    -- A text box with a hint in it while empty
    local function field(f, w, get, set, hintText, tip)
        local box = UI.Input(f, w, 20, get, set)
        local hint = FF.Text(box, "small")
        hint:SetPoint("LEFT", 6, 0)
        hint:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
        hint:SetText(hintText)
        local function show()
            hint:SetShown(box.edit:GetText() == "")
        end
        box.edit:SetScript("OnTextChanged", show)
        show()
        if tip then
            box.edit:SetScript("OnEnter", function(self) FF.Tip(self, tip) end)
            box.edit:SetScript("OnLeave", function() FF.HideTip() end)
        end
        return box
    end

    -- One trigger's own fields, left to right after its type
    local function triggerFields(f, c, last, edited)
        local function place(w)
            w:SetPoint("LEFT", last, "RIGHT", 6, 0)
            last = w
        end
        local function text(w, hint)
            place(field(f, w, function() return c.x or "" end, function(v)
                c.x = v
                edited()
            end, hint))
        end
        local function number(w, key, hint, tip)
            place(field(f, w, function() return c[key] or "" end, function(v)
                c[key] = tonumber(v)
                edited()
            end, hint, tip))
        end
        local function button(label, tip, fn) -- fn returns true if it filled something in
            place(UI.Button(f, label, 56, 20, function()
                if fn() then
                    edited()
                    M.RebuildPage()
                end
            end, tip))
        end
        local function npc(hint)
            number(80, "n", hint, "The NPC's ID")
            button("Target", "Fills in the ID of the NPC you are targeting.", function()
                local id = M.NpcOf("target")
                if not id then
                    M.Print("Target an NPC first.")
                    return
                end
                c.n = id
                return true
            end)
        end
        local t = c.t
        if t == "end" or t == "enc" then
            text(220, "encounter ID or boss name")
        elseif t == "target" then
            npc("NPC ID")
        elseif t == "kills" then
            c.c = c.c or 1
            npc("NPC ID")
            number(44, "c", "times", "How many kills")
        elseif t == "hp" then
            c.p = c.p or 50
            npc("any NPC")
            number(44, "p", "%", "Health %")
        elseif t == "phase" then
            c.n = c.n or 2
            number(60, "n", "stage", "The stage's number")
        elseif t == "emote" or t == "bar" then
            text(220, "text to look for")
        elseif t == "key" then
            text(220, "name  (/tb fire name)")
        elseif t == "zone" then
            text(160, "zone or sub-zone")
            button("Here", "Fills in the zone you are standing in.", function()
                local sub = GetSubZoneText and GetSubZoneText() or ""
                c.x = sub ~= "" and sub or GetZoneText() or ""
                return true
            end)
        elseif t == "pos" then
            number(50, "n", "map", "Map ID")
            number(44, "px", "x", "X, in %")
            number(44, "py", "y", "Y, in %")
            number(50, "p", "within", "How close, in % of the map (3 if empty)")
            button("Here", "Fills in where you are standing.", function()
                local map, mx, my = M.MyPosition()
                if not map then
                    M.Print("Can't read your position here.")
                    return
                end
                c.n, c.px, c.py = map, math.floor(mx * 10 + 0.5) / 10, math.floor(my * 10 + 0.5) / 10
                return true
            end)
        end
    end

    local function triggerRow(f, width, r, i, edited)
        local c = r.when[i]
        local kinds = {}
        for k, t in ipairs(M.TRIGGERS) do
            kinds[k] = { t[1], t[2] }
        end
        local kind = UI.Dropdown(f, 150, kinds, function() return c.t end, function(v)
            if v == c.t then
                return
            end
            local s = c.s
            wipe(c)
            c.t, c.s = v, s
            c.n = v == "phase" and 2 or nil
            c.c = v == "kills" and 1 or nil
            c.p = v == "hp" and 50 or nil
            edited()
            M.RebuildPage()
        end)
        kind:SetPoint("LEFT", 14, 0)
        kind:HookScript("OnEnter", function(self) FF.Tip(self, TRIGGER_TIPS[c.t]) end)
        kind:HookScript("OnLeave", function() FF.HideTip() end)
        triggerFields(f, c, kind, edited)
        local x = UI.CloseButton(f, function()
            table.remove(r.when, i)
            edited()
            M.RebuildPage()
        end)
        x:SetPoint("LEFT", width - 14 - x:GetWidth(), 0)
        local sec = field(f, 52, function()
            return (tonumber(c.s) or 0) ~= 0 and c.s or ""
        end, function(v)
            c.s = tonumber(v)
            edited()
        end, "+ sec", "Seconds to add: 5 means 5 seconds after it happens.")
        sec:SetPoint("RIGHT", x, "LEFT", -6, 0)
    end

    local function ruleEditor(L, r, edited)
        L:Input("Name", proxy(function() return r.name end, function(_, v)
            v = strtrim(v or "")
            if v ~= "" then
                r.name = v
            end
        end), "name", { width = DW, onChange = edited })

        L.labels[#L.labels + 1] = { text = "When", y = L.y, header = L.header }
        L:Custom(28, function(f)
            local fs = FF.Text(f, "small")
            fs:SetPoint("BOTTOMLEFT", 14, 4)
            fs:SetText("WHEN ALL OF THESE HAPPEN")
            fs:SetTextColor(C.accent[1], C.accent[2], C.accent[3])
        end)
        for i = 1, #r.when do
            L:Custom(34, function(f, width)
                triggerRow(f, width, r, i, edited)
            end)
        end
        if #r.when < 6 then
            L:Buttons({ { #r.when == 0 and "Add a trigger" or "And another trigger", function()
                r.when[#r.when + 1] = { t = "combat" }
                edited()
                M.RebuildPage()
            end, "The rule fires only when all of its triggers are true." } })
        end
        L:Space(6)

        L:Input("Wait first", proxy(function()
            return (tonumber(r.delay) or 0) ~= 0 and r.delay or ""
        end, function(_, v)
            r.delay = tonumber(v) or 0
        end), "delay", { width = 70, onChange = edited, tip = "Seconds to wait after every trigger is met." })
        L:Select("Put on", proxy(function() return r.item or false end, function(_, v) r.item = v or nil end), "item", function()
            local list, have = {}, false
            for _, it in ipairs(M.OwnedTrinkets()) do
                list[#list + 1] = { it.id, itemLabel(it.id), item = it.id }
                have = have or it.id == r.item
            end
            if not have then -- one you don't have with you, or none yet
                list[#list + 1] = { r.item or false, r.item and itemLabel(r.item) or "Pick a trinket", item = r.item }
            end
            return list
        end, { width = DW, onChange = edited })
        L:Select("In", proxy(function() return r.slot == 14 and 14 or 13 end, function(_, v) r.slot = v end), "slot",
            { { 13, "Trinket 1" }, { 14, "Trinket 2" } }, { width = DW, onChange = edited })
        L:Select("Switch back", proxy(function() return r.back or "STAY" end, function(_, v) r.back = v end), "back",
            { { "STAY", "Never" }, { "USED", "After you use it" }, { "SECS", "After some seconds" }, { "LEAVE", "When combat ends" } },
            { width = DW, onChange = edited, tip = "When the trinket it replaced goes back on." })
        L:Input("Seconds", proxy(function() return r.backSecs or 10 end, function(_, v)
            r.backSecs = math.max(1, tonumber(v) or 10)
        end), "secs", { width = 70, indent = 18, onChange = edited, dep = function()
            return r.back == "SECS", "Only with Switch back: After some seconds."
        end })
        L:Toggle("Say it in chat", proxy(function() return r.say ~= false end, function(_, v) r.say = v end), "say",
            { onChange = edited, tip = "Prints a line in chat when this rule swaps a trinket." })
        L:Buttons({
            { "Test now", function() M.FireRule(r, true) end, "Does this rule's swap right away." },
            { "Delete rule", function()
                M.Confirm(('Delete the rule "%s"?'):format(r.name or "Rule"), function()
                    M.DeleteRule(r)
                    M.RebuildPage()
                end)
            end, "This can't be undone." },
        })
    end

    local function rulesTab(L)
        local rules = M.Rules()
        L:Roomy()
        L:Custom(48, function(f)
            local b = UI.Button(f, "Add rule", 150, 30, function()
                openRule = { name = "Rule " .. (#rules + 1), on = true, when = { { t = "end" } }, delay = 0,
                    slot = 13, back = "STAY", backSecs = 10, say = true }
                rules[#rules + 1] = openRule
                M.RulesEdited()
                M.RebuildPage()
            end, "Puts a trinket on by itself when something happens.")
            b:SetPoint("TOPLEFT", 12, -6)
            FF.SetBorder(b, C.accent)
            b:HookScript("OnLeave", function(self)
                FF.SetBorder(self, C.accent)
            end)
        end)
        if #rules == 0 then
            L:Desc("No rules yet.")
        end
        for _, r in ipairs(rules) do
            r.when = r.when or {}
            local paint
            local function edited()
                M.RulesEdited()
                paint()
            end
            L:CloseCard()
            L.cardTop = L.y
            L.header = r.name or "Rule"
            L.labels[#L.labels + 1] = { text = L.header, y = L.y, isHeader = true }
            L:Custom(52, function(f, width)
                local head = CreateFrame("Button", nil, f)
                head:SetPoint("TOPLEFT", 7, -1)
                head:SetSize(width - 14, 54)
                if openRule == r then -- a blue band, set apart from the options under it
                    local a, c = C.accent, C.card
                    local band = head:CreateTexture(nil, "BACKGROUND", nil, -2)
                    band:SetAllPoints()
                    band:SetColorTexture(c[1] + (a[1] - c[1]) * 0.18, c[2] + (a[2] - c[2]) * 0.18, c[3] + (a[3] - c[3]) * 0.18, 1)
                    local line = head:CreateTexture(nil, "BORDER")
                    line:SetPoint("BOTTOMLEFT")
                    line:SetPoint("BOTTOMRIGHT")
                    line:SetHeight(2)
                    line:SetColorTexture(a[1], a[2], a[3], 1)
                end
                local hl = head:CreateTexture(nil, "BACKGROUND")
                hl:SetAllPoints()
                hl:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.12)
                hl:Hide()
                head:SetScript("OnEnter", function() hl:Show() end)
                head:SetScript("OnLeave", function() hl:Hide() end)
                head:SetScript("OnClick", function()
                    openRule = openRule ~= r and r or nil
                    M.RebuildPage()
                end)
                local icon = head:CreateTexture(nil, "ARTWORK")
                icon:SetSize(32, 32)
                icon:SetPoint("LEFT", 8, 0)
                icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                local name, sub = FF.Text(head), FF.Text(head, "small")
                name:SetPoint("TOPLEFT", icon, "TOPRIGHT", 10, 1)
                sub:SetPoint("BOTTOMLEFT", icon, "BOTTOMRIGHT", 10, 0)
                sub:SetPoint("RIGHT", -60, 0)
                sub:SetJustifyH("LEFT")
                sub:SetWordWrap(false)
                sub:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
                function paint()
                    local on = r.on ~= false
                    icon:SetTexture(M.ItemIcon(r.item) or 134400)
                    icon:SetDesaturated(not on)
                    name:SetText(r.name or "Rule")
                    local c = on and C.text or C.muted
                    name:SetTextColor(c[1], c[2], c[3])
                    sub:SetText(summary(r))
                end
                paint()
                local toggle = UI.Toggle(head, function() return r.on ~= false end, function(v)
                    r.on = v
                    edited()
                end, "Turns this rule on or off.")
                toggle:SetPoint("RIGHT", -12, 0)
            end)
            if openRule == r then
                L:Space(12)
                ruleEditor(L, r, edited)
            end
            L:CloseCard()
            L.y = L.y - 6
        end
    end

    ---------------------------------------------------------------------------
    -- The settings window itself, in your class color
    ---------------------------------------------------------------------------
    local window, tinted
    function M.PaintWindow()
        local db = M.DB()
        if not window then
            return
        end
        if db.classWindow or tinted then
            local _, class = UnitClass("player")
            local c = C_ClassColor and C_ClassColor.GetClassColor and C_ClassColor.GetClassColor(class)
                or RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
            tinted = db.classWindow and c and true or false
            FF.SetBg(window, tinted and { 0.05 + c.r * 0.1, 0.05 + c.g * 0.1, 0.05 + c.b * 0.1, 1 } or { C.bg[1], C.bg[2], C.bg[3], 1 })
            FF.SetBorder(window, tinted and { c.r, c.g, c.b, 1 } or C.border)
        end
    end
    FF.On("FF_OPTIONS", function(_, win)
        window = win
        M.PaintWindow()
    end)

    FF.Settings("ItemSwaps", function(L, tab)
        if tab == 1 then
            slotsTab(L)
        elseif tab == 2 then
            lookTab(L)
        else
            rulesTab(L)
        end
    end, { "Slots", "Look", "Rules" })
end)
