local _, FF = ...
local M = FF.Module("Resurrect")

-- Res tracker + announcer (like the summon helper). A small stack of bars
-- shows who is resurrecting whom, with the cast time left. By default only
-- inside dungeons and raids (nothing runs elsewhere). When you start a res it can
-- be announced in raid/party chat and whispered to the target, and your
-- Fresh Fixes tells the group who you're casting on so every bar is right.
-- Comms tag "Y":  S<target>:<cast ms> (started) · X (stopped)
FF.Init("Resurrect", function()
    local readable = FF.readable
    local db = FF.DB("resurrect", {
        track = true, openWorld = false, maxBars = 8,
        width = 200, scale = 1, showTitle = false,
        announce = true, channel = "auto", message = "Resurrecting %t",
        whisper = true, whisperText = "Resurrecting you - accept when it pops up.",
    })
    local ROW = 18

    local spellName = C_Spell.GetSpellName
    -- Forever chat API; the global SendChatMessage is only a deprecation shim
    local sendChat = C_ChatInfo and C_ChatInfo.SendChatMessage or SendChatMessage

    -- Resurrection casts, every rank up to level 60 (wowhead.com/forever).
    -- Soulstone Resurrection is left out: it's cast on a living player.
    local RES = {}
    for _, id in ipairs({
        2006, 2010, 10880, 10881, 20770, -- Resurrection (Priest)
        7328, 10322, 10324, 20772, 20773, -- Redemption (Paladin)
        2008, 20609, 20610, 20776, 20777, -- Ancestral Spirit (Shaman)
        20484, 20739, 20742, 20747, 20748, -- Rebirth (Druid)
    }) do
        RES[id] = true
    end
    -- Same spells by (localized) name, for any rank Forever adds
    local RES_NAME = {}
    for id in pairs(RES) do
        local n = spellName(id)
        if n then
            RES_NAME[n] = true
        end
    end
    local function isRes(id)
        if not id or not readable(id) then
            return false
        end
        if RES[id] then
            return true
        end
        local n = spellName(id)
        return n and readable(n) and RES_NAME[n] or false
    end

    -- Group members by their own token. In a group the player also fires as
    -- raidN/partyN: only "player" counts for us (else our bar gets re-guessed).
    local function isGroupUnit(u)
        if type(u) ~= "string" then
            return false
        end
        if u == "player" then
            return true
        end
        return (u:find("^raid%d+$") or u:find("^party%d$")) and not UnitIsUnit(u, "player") or false
    end

    -- "First Surname" (UnitName gives the two apart)
    local function fullName(u)
        local d = FF.UnitIdentity(u)
        return d and d:match("^[^%-]+")
    end
    local function short(name)
        return name and name:match("^%S+")
    end

    local casts = {} -- [caster unit name] = { caster, class, target, startT, endT, guid, done, stopT }
    local display, rows = nil, {}
    local sample -- sample casts while the settings Preview is on

    ---------------------------------------------------------------------------
    -- Display
    ---------------------------------------------------------------------------
    -- Flat, borderless, rows flush to the edges. Optional 18px title row.
    local function build()
        display = FF.UI.Display("Resurrect", db.width, ROW, { "CENTER", 0, 200 })
        for _, e in ipairs(display.ffEdges or {}) do
            e:Hide()
        end
        display.ffBg:Hide() -- rows and the title bar carry their own backgrounds
        display.bar = CreateFrame("Frame", nil, display)
        display.bar:SetPoint("TOPLEFT")
        display.bar:SetPoint("TOPRIGHT")
        display.bar:SetHeight(ROW)
        FF.Skin(display.bar, "panel", false)
        display.bar.line = display.bar:CreateTexture(nil, "BORDER")
        display.bar.line:SetPoint("BOTTOMLEFT")
        display.bar.line:SetPoint("BOTTOMRIGHT")
        display.bar.line:SetHeight(1)
        display.bar.line:SetColorTexture(FF.C.border[1], FF.C.border[2], FF.C.border[3], 1)
        display.title = FF.Text(display.bar, "small")
        display.title:SetPoint("LEFT", 5, 0)
        display.title:SetPoint("RIGHT", -5, 0)
        display.title:SetJustifyH("LEFT")
        local acc = 0
        display:SetScript("OnUpdate", function(_, dt)
            acc = acc + dt
            if acc > 0.1 then
                acc = 0
                M.Refresh()
            end
        end)
        display:SetScale(db.scale)
        display:Hide()
    end

    local function row(i)
        local r = rows[i]
        if not r then
            r = CreateFrame("Frame", nil, display)
            FF.Skin(r, "bg", false)
            r.fill = r:CreateTexture(nil, "ARTWORK")
            r.fill:SetPoint("TOPLEFT")
            r.fill:SetPoint("BOTTOMLEFT")
            r.text = FF.Text(r, "small")
            r.text:SetPoint("LEFT", 5, 0)
            r.text:SetPoint("RIGHT", -40, 0)
            r.text:SetJustifyH("LEFT")
            r.text:SetWordWrap(false)
            r.time = FF.Text(r, "small")
            r.time:SetPoint("RIGHT", -5, 0)
            rows[i] = r
        end
        return r
    end


    -- Dungeons and raids only (unless open world is on); nothing runs elsewhere
    local function windowOpen()
        return db.openWorld or FF.InGroupContent()
    end

    function M.Refresh()
        if not display then
            return
        end
        local now = GetTime()
        local list = {}
        if sample then
            -- preview bars run on a loop; the "done" one stays
            for _, c in ipairs(sample) do
                if not c.done and now > c.endT then
                    c.startT, c.endT = now, now + (c.endT - c.startT)
                end
                list[#list + 1] = c
            end
        else
            for key, c in pairs(casts) do
                -- done: shown 2s. Stopped without success, or never heard from
                -- again (events hidden mid-encounter): dropped.
                if c.done and now > c.done + 2 or not c.done and (c.stopT and now > c.stopT + 1 or now > c.endT + 2) then
                    casts[key] = nil
                elseif c.done or not c.stopT then
                    list[#list + 1] = c
                end
            end
        end
        table.sort(list, function(a, b)
            return a.endT < b.endT
        end)
        display:SetWidth(db.width)
        display:SetScale(db.scale)
        if not (sample or windowOpen()) or #list == 0 then
            if display.unlocked then -- only the bar to drag
                for _, r in ipairs(rows) do
                    r:Hide()
                end
                display.title:SetText("Resurrections - drag me")
                display.bar:Show()
                display:SetHeight(ROW)
            else
                display:Hide()
            end
            return
        end
        local titled = db.showTitle or display.unlocked
        display.bar:SetShown(titled)
        display.title:SetText(display.unlocked and "Resurrections - drag me" or "Resurrections")
        local rowH = FF.PixelHeight(display, ROW)
        display.bar:SetHeight(rowH)
        -- Place the title and rows from the top of the window. Anchoring a
        -- row to the title bar let the first row cover it.
        local y, n = 0, math.min(#list, db.maxBars)
        if titled then
            display.bar:ClearAllPoints()
            display.bar:SetPoint("TOPLEFT", 0, 0)
            display.bar:SetPoint("TOPRIGHT", 0, 0)
            display.bar:SetFrameLevel(display:GetFrameLevel() + 5)
            y = -rowH
        end
        for i = 1, n do
            local c, r = list[i], row(i)
            r:ClearAllPoints()
            r:SetHeight(rowH)
            r:SetPoint("TOPLEFT", 0, y)
            r:SetPoint("TOPRIGHT", 0, y)
            local total = math.max(0.1, c.endT - c.startT)
            local pct = c.done and 1 or math.max(0, math.min(1, (now - c.startT) / total))
            r.fill:SetWidth(math.max(1, db.width * pct))
            r.fill:SetColorTexture(1, 1, 1, c.done and 0.16 or 0.1) -- neutral bar
            r.text:SetText(FF.ClassColor(c.class, short(c.caster)) .. " > " .. FF.ClassColor(c.targetClass, short(c.target) or "?"))
            r.time:SetText(c.done and "done" or ("%d"):format(math.ceil(math.max(0, c.endT - now))))
            r:Show()
            y = y - rowH
        end
        for i = n + 1, #rows do
            rows[i]:Hide()
        end
        display:SetHeight(math.max(rowH, -y))
        display:Show()
    end

    local function wake()
        if not db.track then
            return
        end
        if not display then
            build()
        end
        M.Refresh()
        display:Show()
    end

    ---------------------------------------------------------------------------
    -- Cast tracking
    ---------------------------------------------------------------------------
    local tracker = CreateFrame("Frame")
    local myAnnounced

    -- target = display name; whisperTo = full name (with realm when known)
    local function announce(target, whisperTo)
        if not db.announce or not IsInGroup() then
            return
        end
        local channel = db.channel
        if channel == "auto" or channel == "RAID" then
            channel = IsInRaid() and "RAID" or "PARTY"
        end
        local msg = db.message:gsub("%%t", target or "someone")
        pcall(sendChat, msg, channel)
        if db.whisper and (whisperTo or target) then
            pcall(sendChat, db.whisperText, "WHISPER", nil, whisperTo or target)
        end
    end

    -- Who a res is actually cast on. Ours: UNIT_SPELLCAST_SENT names the cast
    -- target (mouseover / @target macros included). Others: the game doesn't
    -- say, so their target if it's dead, else a dead group member with an
    -- incoming res that no bar shows yet (INCOMING_RESURRECT_CHANGED fills
    -- it in later when the cast start came first).
    local sentTarget, sentGUID -- name and cast from our last SENT res
    -- by full name, or by first name when only one member has it
    local function unitFor(name)
        local found, n = nil, 0
        for _, u in ipairs(FF.GroupUnits()) do
            local full = fullName(u)
            if full and full == name then
                return u
            elseif full and short(full) == name then
                found, n = u, n + 1
            end
        end
        return n == 1 and found or nil
    end
    local function taken()
        local t = {}
        for _, c in pairs(casts) do
            if c.target and not c.stopT then
                t[c.target] = true
            end
        end
        return t
    end
    local function incoming(u)
        local has = UnitHasIncomingResurrection and UnitHasIncomingResurrection(u)
        return readable(has) and has and true or false
    end
    local function guessTarget(unit)
        local t = unit .. "target"
        -- a group member: not the boss corpse they still have targeted
        if UnitExists(t) and UnitIsPlayer(t) and (UnitInParty(t) or UnitInRaid(t)) and UnitIsDeadOrGhost(t) then
            local n = fullName(t)
            if n then
                return n, select(2, UnitClass(t))
            end
        end
        local busy = taken()
        for _, u in ipairs(FF.GroupUnits()) do
            local n = fullName(u)
            if n and not busy[n] and UnitIsDeadOrGhost(u) and incoming(u) then
                return n, select(2, UnitClass(u))
            end
        end
    end

    -- Our cast stopped. SUCCEEDED can arrive just after STOP, so wait a
    -- moment before telling the group it was cancelled.
    local function ownStopped(caster, c)
        C_Timer.After(0.5, function()
            if casts[caster] == c and not c.done then
                casts[caster] = nil
                if c.told and IsInGroup() then
                    FF.SendNow("Y", "X", "GROUP")
                end
            end
        end)
    end

    tracker:SetScript("OnEvent", function(_, event, unit, a2, a3, a4)
        if event == "UNIT_SPELLCAST_SENT" then
            -- unit, target name, castGUID, spellID
            if isRes(a4) then
                sentTarget = readable(a2) and a2 ~= "" and a2 or nil
                sentGUID = readable(a3) and a3 or nil
            end
            return
        end
        if event == "INCOMING_RESURRECT_CHANGED" then
            -- a res landed on someone: give it to a bar that has no target yet
            if not isGroupUnit(unit) or not UnitIsDeadOrGhost(unit) or not incoming(unit) then
                return
            end
            local n = fullName(unit)
            if not n or taken()[n] then
                return
            end
            local best
            for _, c in pairs(casts) do
                if not c.target and not c.done and not c.stopT and (not best or c.startT > best.startT) then
                    best = c
                end
            end
            if best then
                best.target = n
                local cls = select(2, UnitClass(unit))
                best.targetClass = readable(cls) and cls or nil
            end
            return
        end
        -- unit, castGUID, spellID (secret while spellcasts are restricted)
        local guid, spellID = a2, a3
        if not isGroupUnit(unit) or not isRes(spellID) then
            return
        end
        guid = readable(guid) and guid or nil
        local caster = fullName(unit)
        if not caster then
            return
        end
        local mine = unit == "player"
        local c = casts[caster]
        if event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_CHANNEL_START" then
            local startMS, endMS
            if event == "UNIT_SPELLCAST_START" then
                startMS, endMS = select(4, UnitCastingInfo(unit))
            else
                startMS, endMS = select(4, UnitChannelInfo(unit))
            end
            local target, targetClass, whisperTo
            if mine and sentTarget and (not sentGUID or not guid or sentGUID == guid) then
                whisperTo = sentTarget
                target = sentTarget:match("^[^%-]+")
                local tu = unitFor(target)
                target = tu and fullName(tu) or target
                targetClass = tu and select(2, UnitClass(tu))
            else
                target, targetClass = guessTarget(unit)
            end
            if mine then
                sentTarget, sentGUID = nil, nil
            end
            if not readable(targetClass) then
                targetClass = nil
            end
            local now = GetTime()
            local s = (readable(startMS) and startMS) and startMS / 1000 or now
            local e = (readable(endMS) and endMS) and endMS / 1000 or now + 10
            local class = select(2, UnitClass(unit))
            c = { caster = caster, class = readable(class) and class or nil, target = target, targetClass = targetClass,
                startT = s, endT = e, guid = guid }
            casts[caster] = c
            if mine and myAnnounced ~= (guid or s) then
                myAnnounced = guid or s
                announce(target, whisperTo)
                if IsInGroup() and target then -- refused in a boss fight: then it's not sent later either
                    c.told = FF.SendNow("Y", ("S%s:%d"):format(target, math.floor((e - s) * 1000)), "GROUP") ~= "locked"
                end
            end
            if db.track and windowOpen() then
                wake()
            end
            return
        end
        -- only the cast this bar is for (spamming the button fails other casts)
        if not c or c.done or (guid and c.guid and guid ~= c.guid) then
            return
        end
        if event == "UNIT_SPELLCAST_SUCCEEDED" then
            c.done = GetTime()
        elseif not c.stopT then -- STOP / CHANNEL_STOP: also after an interrupt or failure
            c.stopT = GetTime()
            if mine then
                ownStopped(caster, c)
            end
        end
    end)

    -- A caster told us who they're resurrecting: fix (or add) their bar
    FF.OnComm("Y", function(payload, channel, who, key)
        if FF.SameChar(key, FF.UnitKey("player")) or channel == "GUILD" or channel == "WHISPER" or not db.track or not windowOpen() then
            return
        end
        local from = FF.UnitByKey(key)
        local caster = from and fullName(from) or who:match("^[^%-]+")
        if payload == "X" then
            if casts[caster] and not casts[caster].done then
                casts[caster] = nil
            end
            return
        end
        local target, ms = payload:match("^S([^:]+):(%d+)$")
        if not target then
            return
        end
        local tu = unitFor(target)
        target = tu and fullName(tu) or target
        local tc = tu and select(2, UnitClass(tu))
        tc = readable(tc) and tc or nil
        local c = casts[caster]
        if c and not c.done and not c.stopT then
            c.target, c.targetClass = target, tc or c.targetClass
        else
            local class = from and select(2, UnitClass(from))
            local now = GetTime()
            casts[caster] = { caster = caster, class = readable(class) and class or nil, target = target,
                targetClass = tc, startT = now, endT = now + tonumber(ms) / 1000 }
        end
        wake()
    end)

    local function listen()
        tracker:UnregisterAllEvents()
        if (db.track or db.announce) and windowOpen() then
            -- STOP / CHANNEL_STOP also fire after an interrupt or failure
            for _, ev in ipairs({ "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_SUCCEEDED",
                "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_CHANNEL_STOP", "INCOMING_RESURRECT_CHANGED" }) do
                tracker:RegisterEvent(ev)
            end
            tracker:RegisterUnitEvent("UNIT_SPELLCAST_SENT", "player")
        end
    end

    FF.On("FF_READY", listen)
    FF.On("FF_ZONE", function()
        wipe(casts)
        listen()
    end)

    ---------------------------------------------------------------------------
    -- Settings
    ---------------------------------------------------------------------------
    local function toggleMove()
        if not display then
            build()
        end
        display.unlocked = not display.unlocked
        display:SetUnlocked(display.unlocked)
        if display.unlocked then
            display.title:SetText("Resurrections - drag me")
            display.bar:Show()
            display:SetSize(db.width, ROW)
            display:Show()
        else
            M.Refresh()
        end
    end

    -- Settings Preview: the bars filled with sample casts. Sample casts live
    -- apart from the real ones; nothing is announced or sent.
    do
        local timer
        local function stop()
            if timer then
                timer:Cancel()
                timer = nil
            end
            sample = nil
            M.Refresh()
        end
        function M.Preview()
            if sample then
                stop()
                FF.print("Resurrect preview cleared.")
                return
            end
            if not db.track then
                FF.print("Turn on \"Show who is resurrecting whom\" first, then press Preview.")
                return
            end
            if not display then
                build()
            end
            local now = GetTime()
            local function cast(caster, class, target, targetClass, total, part)
                return { caster = caster, class = class, target = target, targetClass = targetClass,
                    startT = now - part * total, endT = now + (1 - part) * total }
            end
            sample = {
                cast("Uther", "PALADIN", "Varian", "WARRIOR", 10, 0.2),
                cast("Anduin", "PRIEST", "Jaina", "MAGE", 10, 0.6),
                cast("Thrall", "SHAMAN", "Valeera", "ROGUE", 10, 0.85),
                cast("Malfurion", "DRUID", "Rexxar", "HUNTER", 2, 1),
            }
            sample[4].done = math.huge -- shows "done" for the whole preview
            M.Refresh()
            timer = C_Timer.NewTimer(30, function()
                timer = nil
                stop()
                FF.print("Resurrect preview cleared.")
            end)
            FF.print("Resurrect preview for 30s, press Preview again to hide.")
        end
    end

    FF.Settings("Resurrect", function(L)
        L:Header("Tracker")
        L:Toggle("Show who is resurrecting whom", db, "track", { onChange = function()
            listen()
            if not db.track then
                wipe(casts)
                M.Refresh()
            end
        end })
        local on = function() return db.track, 'Turn on "Show who is resurrecting whom" first.' end
        L:Toggle("Also work in the open world", db, "openWorld", { onChange = listen,
            tip = "Off: bars and announcements only inside dungeons and raids" })
        L:Slider("Most bars", db, "maxBars", 1, 20, 1, { dep = on })
        L:Slider("Width", db, "width", 100, 300, 10, { dep = on, onChange = M.Refresh })
        L:Toggle("Show the title row", db, "showTitle", { dep = on, onChange = function()
            if display then
                M.Refresh()
            end
        end })
        L:Slider("Scale", db, "scale", 0.5, 2, 0.05, { dep = on, onChange = M.Refresh })
        L:Buttons({ { "Unlock / lock window", toggleMove } }, { dep = on })

        L:Header("Announce my resurrections")
        L:Toggle("Announce when I start a res", db, "announce", { onChange = listen })
        local a = function() return db.announce end
        L:Select("Channel", db, "channel", {
            { "auto", "Raid or party" }, { "RAID", "Raid" }, { "PARTY", "Party" }, { "SAY", "Say" },
        }, { dep = a })
        L:Input("Message (%t = target)", db, "message", { dep = a, width = 300 })
        L:Toggle("Whisper the player", db, "whisper", { dep = a })
        L:Input("Whisper text", db, "whisperText", { dep = function() return db.announce and db.whisper end, width = 300, indent = 12 })
    end)
end)
