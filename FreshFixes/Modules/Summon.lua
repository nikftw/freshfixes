local _, FF = ...
local M = FF.Module("Summon")

-- Warlock helper: announce Ritual of Summoning to the group (and optionally
-- whisper the target), plus a queue of group members who typed "123" /
-- "summon" in party/raid chat or a whisper.
-- Listeners only exist while needed: warlock, the feature on, and (unless
-- allowed) not inside a raid instance. Otherwise nothing is registered.
FF.Init("Summon", function()
    local readable = FF.readable
    local db = FF.DB("summon", {
        announce = true, whisper = true, queue = false, channel = "auto", inRaids = false,
        message = "Summoning %t - please click the portal!",
        messageNoTarget = "Summoning portal is up - please click it!",
        whisperText = "Summoning you now - accept when it pops up.",
        keywords = "123, summon, sum, summ, summon pls, summon please, sum pls, summon plz",
        expiry = 15, removeArrived = true, showTitle = true, width = 200,
    })
    local RITUAL_ID = 698 -- Ritual of Summoning (one rank, warlock spellbook)
    local isWarlock = select(2, UnitClass("player")) == "WARLOCK"

    local spellName = C_Spell.GetSpellName
    local ritualName = spellName(RITUAL_ID) or "Ritual of Summoning"

    -- C_ChatInfo.SendChatMessage replaces the deprecated global on Forever.
    -- Skip during boss fights (the lockdown flag itself can be up for a whole
    -- raid map while chat still works); never error.
    local function send(msg, channel, target)
        if C_InstanceEncounter.IsEncounterInProgress() then
            return
        end
        pcall(C_ChatInfo.SendChatMessage or SendChatMessage, msg, channel, nil, target)
    end

    local function known(id)
        local isKnown = C_SpellBook and C_SpellBook.IsSpellKnown or IsSpellKnown
        local ok, r = pcall(isKnown, id)
        return ok and readable(r) and r or false
    end

    local queue = {} -- [key] = { name, time (first asked), seen (last asked) }
    local win
    local previewRows -- sample rows while the settings Preview is on

    local function myZone()
        local z = GetRealZoneText()
        return readable(z) and z or nil
    end

    -- Zone of a group member: raid roster first (covers non-guildies), then
    -- the guild roster. nil when unknown.
    local function zoneOf(key, u)
        local i = u and tonumber(u:match("^raid(%d+)$"))
        if i then
            local zone = select(7, GetRaidRosterInfo(i))
            if readable(zone) and type(zone) == "string" and zone ~= "" then
                return zone
            end
        end
        local r = FF.GuildMember(key)
        local zone = r and r.zone
        if readable(zone) and type(zone) == "string" and zone ~= "" then
            return zone
        end
    end

    -- Close enough to be drawn (same zone, roughly 100 yards)
    local function nearby(u)
        local v = u and UnitIsVisible(u)
        return readable(v) and v or false
    end

    local function refresh()
        if previewRows and win then
            win:SetRows(previewRows)
            win:Show()
            return
        end
        if not (isWarlock and db.queue) or not next(queue) then
            if win then
                win:Hide()
            end
            return
        end
        if not win then
            win = FF.ListWindow("Summon", "Summon queue", db.width, 20, true)
            win:SetTitleShown(db.showTitle)
        end
        local rows, here = {}, myZone()
        local list = {}
        for key, q in pairs(queue) do
            list[#list + 1] = { key = key, q = q }
        end
        table.sort(list, function(a, b)
            return a.q.time < b.q.time
        end)
        for _, e in ipairs(list) do
            local u = FF.UnitByKey(e.key)
            local zone = zoneOf(e.key, u)
            local class = u and select(2, UnitClass(u))
            rows[#rows + 1] = {
                text = FF.ClassColor(class, e.q.name),
                right = (nearby(u) or (zone and zone == here)) and "|cff00ff00here|r" or zone or "?",
                tooltip = e.q.name .. "\n" .. (zone or "Zone unknown") .. "\nClick to remove",
                onClick = function()
                    queue[e.key] = nil
                    refresh()
                end,
            }
        end
        win:SetRows(rows)
        win:Show()
    end

    local wordsFor, wordSet -- cached until the keyword setting changes
    local function words()
        local s = db.keywords or ""
        if s ~= wordsFor then
            wordsFor, wordSet = s, {}
            for k in s:gmatch("[^,]+") do
                k = k:match("^%s*(.-)%s*$"):lower()
                if k ~= "" then
                    wordSet[k] = true
                end
            end
        end
        return wordSet
    end

    -- Party / raid chat and whispers. Text and sender are secret during chat
    -- lockdown (encounters): those are skipped. Only group members queue.
    local function onChat(_, _, msg, author)
        if not (readable(msg) and readable(author)) or type(msg) ~= "string" then
            return
        end
        local l = msg:lower():match("^%s*(.-)[%s!%.%?]*$")
        if not words()[l] then
            return
        end
        local _, key = FF.Identity(author)
        key = FF.CanonicalKey(key)
        local u = key and FF.UnitByKey(key)
        if not u or UnitIsUnit(u, "player") then
            return
        end
        key = FF.UnitKey(u) or key
        for k in pairs(queue) do -- same person under another realm spelling
            if k ~= key and FF.SameChar(k, key) then
                queue[k] = nil
            end
        end
        local display = FF.UnitIdentity(u) or author
        local now = GetTime() -- keep the place in line, restart the expiry
        queue[key] = { name = display:match("^[^%-]+"), time = queue[key] and queue[key].time or now, seen = now }
        refresh()
    end
    local chat = CreateFrame("Frame")
    chat:SetScript("OnEvent", onChat)

    -- Drop stale requests and people who left or arrived (only while the queue listens).
    local function sweep()
        if not next(queue) then
            return
        end
        FF.RequestGuildRoster() -- keep guild zones fresh (throttled)
        local now, here = GetTime(), myZone()
        for key, q in pairs(queue) do
            local u = FF.UnitByKey(key)
            local zone = u and zoneOf(key, u)
            if now - (q.seen or q.time) > db.expiry * 60 or not u
                or (db.removeArrived and (nearby(u) or (zone and zone == here))) then
                queue[key] = nil
            end
        end
        if win and win:IsShown() then -- closed with the x: stays closed until someone asks
            refresh()
        end
    end

    local lastAnnounce = 0
    local casts = CreateFrame("Frame")
    casts:SetScript("OnEvent", function(_, _, _, _, spellID)
        if not readable(spellID) then
            return
        end
        -- By name only for our own spellbook spell, so clicking another
        -- warlock's portal (a same-named channel) is not announced.
        if spellID ~= RITUAL_ID and not (spellName(spellID) == ritualName and known(spellID)) then
            return
        end
        -- START and CHANNEL_START both fire for one ritual: announce once
        if GetTime() - lastAnnounce < 8 or not IsInGroup() then
            return
        end
        lastAnnounce = GetTime()
        local target, whisperTo
        if UnitExists("target") and UnitIsPlayer("target") and not UnitIsUnit("target", "player")
            and (UnitInParty("target") or UnitInRaid("target")) then
            local display = FF.UnitIdentity("target") -- "First Surname-Realm"
            local name = display and display:match("^[^%-]+") or UnitName("target")
            local full = GetUnitName("target", true)
            target = readable(name) and type(name) == "string" and name or nil
            whisperTo = readable(full) and full or target
            local key = FF.UnitKey("target")
            if key then
                for k in pairs(queue) do
                    if FF.SameChar(k, key) then
                        queue[k] = nil
                    end
                end
                refresh()
            end
        end
        if not db.announce then
            return
        end
        local channel = db.channel
        if channel == "auto" or channel == "RAID" then
            channel = IsInRaid() and "RAID" or "PARTY"
        end
        if target then
            send((db.message:gsub("%%t", (target:gsub("%%", "%%%%")))), channel)
            if db.whisper and whisperTo then
                send(db.whisperText, "WHISPER", whisperTo)
            end
        else
            send(db.messageNoTarget, channel)
        end
    end)

    ---------------------------------------------------------------------------
    -- Listeners: (re)registered only when something needs them
    ---------------------------------------------------------------------------
    local sweeper
    local function listen()
        local active = isWarlock and (db.inRaids or not FF.InRaidInstance())
        casts:UnregisterAllEvents()
        chat:UnregisterAllEvents()
        if active and (db.announce or db.queue) then -- the queue drops who I summon
            casts:RegisterUnitEvent("UNIT_SPELLCAST_START", "player")
            casts:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_START", "player")
        end
        local q = active and db.queue
        if q then
            for _, ev in ipairs({ "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER", "CHAT_MSG_RAID", "CHAT_MSG_RAID_LEADER", "CHAT_MSG_WHISPER" }) do
                chat:RegisterEvent(ev)
            end
            sweeper = sweeper or C_Timer.NewTicker(20, sweep)
        else
            if sweeper then
                sweeper:Cancel()
                sweeper = nil
            end
            wipe(queue)
            refresh()
        end
    end
    listen()
    if isWarlock then
        FF.On("FF_ZONE", listen) -- re-check when entering / leaving raid instances
    end

    -- Settings Preview: the queue window filled with sample requests. Sample
    -- rows live apart from the real queue; nothing is sent or summoned.
    do
        local timer
        local function stop()
            if timer then
                timer:Cancel()
                timer = nil
            end
            previewRows = nil
            refresh()
        end
        function M.Preview()
            if previewRows then
                stop()
                FF.print("Summon queue preview cleared.")
                return
            end
            if not (isWarlock and db.queue) then
                FF.print("Turn on \"Show the summon request queue\" first (warlocks only), then press Preview.")
                return
            end
            if not win then
                win = FF.ListWindow("Summon", "Summon queue", db.width, 20, true)
                win:SetTitleShown(db.showTitle)
            end
            local here = "|cff00ff00here|r"
            local sample = {
                { "Thrall", "SHAMAN", "Orgrimmar" }, { "Jaina", "MAGE", "Theramore Isle" },
                { "Tirion", "PALADIN", here }, { "Rexxar", "HUNTER", "Feralas" }, { "Valeera", "ROGUE", "?" },
            }
            previewRows = {}
            for _, e in ipairs(sample) do
                local name, zone = e[1], e[3]
                previewRows[#previewRows + 1] = {
                    text = FF.ClassColor(e[2], name),
                    right = zone,
                    tooltip = name .. "\n" .. (zone == "?" and "Zone unknown" or zone == here and "In your zone" or zone)
                        .. "\nClick to remove",
                    onClick = function()
                        FF.print("Preview: this would remove " .. name .. " from the summon queue.")
                    end,
                }
            end
            refresh()
            timer = C_Timer.NewTimer(30, function()
                timer = nil
                stop()
                FF.print("Summon queue preview cleared.")
            end)
            FF.print("Summon queue preview for 30s, press Preview again to hide.")
        end
    end

    FF.Settings("Summon", function(L)
        local on = function() return db.announce end
        L:Header("Where")
        L:Toggle("Also work inside raid instances", db, "inRaids", { onChange = listen,
            tip = "Off: inside a raid instance the summon helper goes completely quiet" })
        L:Header("Announce Ritual of Summoning")
        L:Toggle("Announce when I summon", db, "announce", { onChange = listen })
        L:Select("Channel", db, "channel", {
            { "auto", "Raid or party" }, { "RAID", "Raid" }, { "PARTY", "Party" }, { "SAY", "Say" }, { "YELL", "Yell" },
        }, { dep = on })
        L:Input("Message (%t = target)", db, "message", { dep = on, width = 300 })
        L:Input("Message with no target", db, "messageNoTarget", { dep = on, width = 300 })
        L:Toggle("Whisper the player being summoned", db, "whisper", { dep = on })
        L:Input("Whisper text", db, "whisperText", { dep = function() return db.announce and db.whisper end, width = 300, indent = 12 })

        L:Header("Summon queue")
        L:Toggle("Show the summon request queue", db, "queue", { onChange = listen, tip = "Only warlocks see it. Listens to party/raid chat and whispers from group members only while on." })
        local q = function() return db.queue end
        L:Input("Trigger words", db, "keywords", { dep = q, width = 300, tip = "Comma separated. The whole message must match one." })
        L:Slider("Forget requests after", db, "expiry", 1, 60, 1, { dep = q, fmt = function(v) return v .. " min" end })
        L:Toggle("Remove people who reach my zone", db, "removeArrived", { dep = q })
        L:Slider("Width", db, "width", 100, 300, 10, { dep = q, onChange = function()
            if win then
                win:SetWidth(db.width)
                refresh()
            end
        end })
        L:TitleToggle(db, function() return win end, { dep = q })
        L:Buttons({ { "Clear queue", function() FF.Run("sum clear") end } }, { dep = q })
    end)

    FF.Command("sum", function(rest)
        if rest:lower() == "clear" then
            wipe(queue)
            refresh()
            FF.print("Summon queue cleared")
        else
            FF.print("/ff sum clear - clear the summon queue. Options in /ff")
        end
    end, "summon queue")
end)
