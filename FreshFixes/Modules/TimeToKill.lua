local _, FF = ...
local M = FF.Module("TimeToKill")

-- Time to Kill: a movable text with an estimate of how long the boss (or your
-- target) has left to live.
--
-- Readable health (trash, open world): least-squares line through the health
-- samples of the last few seconds (the "linear regression" method of the
-- TimeToDie / Hekili style estimators), so it follows changes in raid DPS.
-- Until there are enough samples: average rate since the first sample.
--
-- Secret health (boss encounters on Forever): addons may not do any maths on
-- the health, and every formatter / curve Evaluate refuses secret input from
-- addon code (SecretArguments = "AllowedWhenUntainted"). What does work is
-- UnitHealthPercent(unit, false, curve): the client evaluates our curve with
-- the health fraction (0..1) itself. Assuming constant raid DPS since the
-- pull, time left = t * p / (1 - p) (t = fight time, p = fraction left), so
-- every update rebuilds step curves over p whose breakpoints sit where that
-- formula crosses whole seconds: one curve gives the minutes, one the seconds
-- (or one the total seconds). The secret results only go to
-- FontString:SetFormattedText and a colour curve result to SetTextColor (both
-- accept secrets). The colour curve also makes the text invisible while the
-- estimate is over 99:59 (unit still near full health).
FF.Init("TimeToKill", function()
    local C = FF.C
    local readable = FF.readable
    local floor = math.floor

    local db = FF.DB("timetokill", {
        locked = true,
        format = "clock", -- clock | seconds | ttk | name
        font = "default",
        size = 24,
        color = { r = 1, g = 1, b = 1 },
        outline = "OUTLINE",
        shadow = false,
        justify = "CENTER",
        unitMode = "boss", -- boss = boss1-5 first, else target | target
        bossOnly = false,
        combatOnly = true,
        minSeconds = 5,
        linger = 3,
        window = 10,
        warn = false,
        warnSeconds = 10,
        warnColor = { r = 1, g = 0.3, b = 0.3 },
    })

    local CAP = 5999 -- 99:59
    local TICK = 0.5

    -- Seconds where the secret curves change value (a curve holds at most 256
    -- points): every second up to 1 min, 5 s up to 5 min, 15 s up to 15 min,
    -- 30 s up to 30 min, then every minute.
    local BREAKS = {}
    for _, r in ipairs({ { 0, 59, 1 }, { 60, 295, 5 }, { 300, 885, 15 }, { 900, 1770, 30 }, { 1800, CAP - 1, 60 } }) do
        for s = r[1], r[2], r[3] do
            BREAKS[#BREAKS + 1] = s
        end
    end
    BREAKS[#BREAKS + 1] = CAP

    local FONTS = {
        { "default", "Fresh Fixes font" },
        { "Fonts\\FRIZQT__.TTF", "Friz Quadrata" },
        { "Fonts\\ARIALN.TTF", "Arial Narrow" },
        { "Fonts\\MORPHEUS.TTF", "Morpheus" },
        { "Fonts\\SKURRI.TTF", "Skurri" },
        { "Fonts\\2002.TTF", "2002" },
    }

    -- Display ----------------------------------------------------------------
    local frame = CreateFrame("Frame", "FreshFixesTimeToKill", UIParent)
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    FF.RestorePosition(frame, "TimeToKill", "CENTER", 0, 200)
    frame:Hide()
    local text = frame:CreateFontString(nil, "OVERLAY")

    local mover = CreateFrame("Frame", nil, frame)
    mover:SetAllPoints()
    mover:EnableMouse(true)
    mover:RegisterForDrag("LeftButton")
    mover:SetScript("OnDragStart", function()
        frame:StartMoving()
    end)
    mover:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        FF.SavePosition(frame, "TimeToKill")
    end)
    local shade = mover:CreateTexture(nil, "BACKGROUND")
    shade:SetAllPoints()
    shade:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.25)
    local moverLabel = FF.Text(mover, "small")
    moverLabel:SetPoint("BOTTOM", mover, "TOP", 0, 2)
    moverLabel:SetText("Time to Kill - drag me")
    mover:Hide()

    local active = false -- showing a real estimate
    local preview -- { start, timer } while the preview runs

    local function render(name, m, s, total)
        local f = db.format
        if f == "seconds" then
            text:SetFormattedText("%ds", total)
        elseif f == "ttk" then
            text:SetFormattedText("TTK %d:%02d", m, s)
        elseif f == "name" then
            text:SetFormattedText("%s %d:%02d", name, m, s)
        else
            text:SetFormattedText("%d:%02d", m, s)
        end
    end

    -- Plain (readable) value
    local function renderPlain(name, sec)
        sec = floor(sec)
        render(name, floor(sec / 60), sec % 60, sec)
        local c = (db.warn and sec < db.warnSeconds) and db.warnColor or db.color
        text:SetTextColor(c.r, c.g, c.b, 1)
    end

    local function applyStyle()
        local size = db.size
        local font = db.font == "default" and FF.FONT or db.font
        local flags = db.outline or ""
        if not text:SetFont(font, size, flags) then
            text:SetFont(FF.FONT, size, flags)
        end
        text:SetShadowColor(0, 0, 0, 1)
        text:SetShadowOffset(db.shadow and 1 or 0, db.shadow and -1 or 0)
        text:ClearAllPoints()
        text:SetPoint(db.justify, frame, db.justify, 0, 0)
        text:SetJustifyH(db.justify)
        frame:SetSize(size * 4, size * 1.5)
    end

    -- Nothing real to show: the sample while unlocked, else hidden.
    local function idle()
        active = false
        if preview then
            return
        end
        if not db.locked then
            renderPlain("Ragnaros", 83)
            frame:Show()
        else
            frame:Hide()
        end
    end

    local function applyLock()
        mover:SetShown(not db.locked)
        if not active then
            idle()
        end
    end

    function M.Apply()
        applyStyle()
        applyLock()
    end

    -- Secret path curves -----------------------------------------------------
    local curves
    if C_CurveUtil and C_CurveUtil.CreateCurve and UnitHealthPercent and Enum.LuaCurveType then
        curves = {}
        for _, key in ipairs({ "min", "sec", "total", "color" }) do
            local c = key == "color" and C_CurveUtil.CreateColorCurve() or C_CurveUtil.CreateCurve()
            c:SetType(Enum.LuaCurveType.Step) -- value of the last point at or below p
            curves[key] = c
        end
    end
    local CLEAR = CreateColor(0, 0, 0, 0)

    local function asColor(c)
        return CreateColor(c.r, c.g, c.b, 1)
    end

    -- t = fight seconds so far; time left at fraction p is t * p / (1 - p)
    local function rebuild(t)
        local total = db.format == "seconds"
        local a, b = total and curves.total or curves.min, curves.sec
        a:ClearPoints()
        if not total then
            b:ClearPoints()
        end
        for i = 1, #BREAKS do
            local s = BREAKS[i]
            local x = s / (t + s)
            if total then
                a:AddPoint(x, s)
            else
                a:AddPoint(x, floor(s / 60))
                b:AddPoint(x, s % 60)
            end
        end
        local cc = curves.color
        cc:ClearPoints()
        if db.warn then
            cc:AddPoint(0, asColor(db.warnColor))
            cc:AddPoint(db.warnSeconds / (t + db.warnSeconds), asColor(db.color))
        else
            cc:AddPoint(0, asColor(db.color))
        end
        cc:AddPoint((CAP + 1) / (t + CAP + 1), CLEAR)
    end

    local function drawSecret(unit, name)
        if db.format == "seconds" then
            render(name, 0, 0, UnitHealthPercent(unit, false, curves.total))
        else
            render(name, UnitHealthPercent(unit, false, curves.min), UnitHealthPercent(unit, false, curves.sec), 0)
        end
        local c = UnitHealthPercent(unit, false, curves.color)
        text:SetTextColor(c:GetRGBA())
    end

    -- Units ------------------------------------------------------------------
    local function yes(v)
        return readable(v) and v and true or false
    end

    local function alive(u)
        return yes(UnitExists(u)) and not yes(UnitIsDead(u))
    end

    local function isBoss(u)
        if u:find("^boss") or yes(UnitIsUnit(u, "boss1")) then
            return true
        end
        local cls = UnitClassification(u)
        return (readable(cls) and cls == "worldboss") or (UnitIsBossMob and yes(UnitIsBossMob(u))) or false
    end

    local function pickUnit()
        if db.unitMode == "boss" then
            for i = 1, 5 do
                local u = "boss" .. i
                if alive(u) then
                    return u
                end
            end
        end
        if alive("target") and yes(UnitCanAttack("player", "target")) then
            return "target"
        end
    end

    local function nameOf(u)
        local name = UnitName(u)
        if readable(name) and type(name) ~= "string" then
            return ""
        end
        return name
    end

    -- Tracking ---------------------------------------------------------------
    local encStart, combatStart
    local lateStart -- reloaded mid-fight: the real start isn't known
    local track = { reset = true }
    local st, sf = {}, {} -- sample times, health fractions
    local lastGood = 0

    local function resetTrack(unit, guid, now)
        track.unit, track.guid, track.reset = unit, guid, false
        track.t0, track.f0 = nil, nil
        wipe(st)
        wipe(sf)
        local start = isBoss(unit) and encStart or combatStart or now
        track.start = math.min(start, now)
    end

    local function estimate(now, f)
        local n = #st
        if n >= 3 and st[n] - st[1] >= 2 then
            local sx, sy, sxx, sxy = 0, 0, 0, 0
            for i = 1, n do
                local x, y = st[i] - now, sf[i]
                sx, sy, sxx, sxy = sx + x, sy + y, sxx + x * x, sxy + x * y
            end
            local d = n * sxx - sx * sx
            if d > 0 then
                local slope = (n * sxy - sx * sy) / d
                if slope < 0 then
                    return f / -slope
                end
            end
            return nil -- not losing health right now
        end
        if track.t0 and now > track.t0 and track.f0 > f then
            return f * (now - track.t0) / (track.f0 - f)
        end
    end

    local function good(now)
        active, lastGood = true, now
        frame:Show()
    end

    local function nothing(now)
        if active and now - lastGood <= db.linger then
            return -- keep the last value a little longer
        end
        if active or not db.locked then
            idle()
        end
    end

    local function update()
        local now = GetTime()
        local unit = pickUnit()
        local fighting = InCombatLockdown() or yes(UnitAffectingCombat("player"))
        if not unit or (db.combatOnly and not fighting) or (db.bossOnly and not isBoss(unit)) then
            track.unit = nil
            nothing(now)
            return
        end
        local guid = UnitGUID(unit)
        if not readable(guid) then
            guid = nil
        end
        if track.reset or unit ~= track.unit or (guid and guid ~= track.guid) then
            resetTrack(unit, guid, now)
        end
        local elapsed = now - track.start
        local hp, max = UnitHealth(unit), UnitHealthMax(unit)
        if readable(hp) and readable(max) then
            if not (max and max > 0) then
                nothing(now)
                return
            end
            local f = hp / max
            st[#st + 1], sf[#sf + 1] = now, f
            while st[1] and now - st[1] > db.window do
                table.remove(st, 1)
                table.remove(sf, 1)
            end
            if not track.t0 then
                track.t0, track.f0 = now, f
            end
            local rem = elapsed >= db.minSeconds and estimate(now, f)
            if not rem or rem > CAP then
                nothing(now)
                return
            end
            renderPlain(nameOf(unit), rem)
            good(now)
        elseif curves and not lateStart and elapsed >= db.minSeconds and elapsed > 0 then
            rebuild(elapsed)
            if pcall(drawSecret, unit, nameOf(unit)) then
                good(now)
            else
                nothing(now)
            end
        else
            nothing(now)
        end
    end

    -- Preview: a sample value ticking down for 30 s with the current settings.
    local function drawPreview()
        local left = (db.warn and db.warnSeconds + 15 or 83) - (GetTime() - preview.start)
        renderPlain("Ragnaros", math.max(0, left))
        frame:Show()
    end

    local function stopPreview()
        if not preview then
            return
        end
        preview.timer:Cancel()
        preview = nil
        idle()
        update()
    end

    function M.Preview()
        if preview then
            stopPreview()
            FF.print("Time to Kill preview cleared")
            return
        end
        preview = { start = GetTime(), timer = C_Timer.NewTimer(30, stopPreview) }
        drawPreview()
        FF.print("Time to Kill preview for 30s, press Preview again to hide")
    end

    C_Timer.NewTicker(TICK, function()
        if preview then
            drawPreview()
        else
            update()
        end
    end)

    -- Fight start: the encounter (bosses) or entering combat
    if InCombatLockdown() then
        combatStart, lateStart = GetTime(), true
    end
    FF.On("ENCOUNTER_START", function()
        encStart, track.reset, lateStart = GetTime(), true, nil
    end)
    FF.On("ENCOUNTER_END", function()
        encStart = nil
    end)
    FF.On("PLAYER_REGEN_DISABLED", function()
        combatStart, track.reset, lateStart = GetTime(), true, nil
        stopPreview()
    end)
    FF.On("PLAYER_REGEN_ENABLED", function()
        combatStart = nil
    end)
    FF.On("PLAYER_TARGET_CHANGED", function()
        if track.unit == "target" then
            track.reset = true
        end
    end)

    local function toggleLock()
        db.locked = not db.locked
        applyLock()
        FF.print(db.locked and "Time to Kill locked" or "Time to Kill unlocked - drag the text, then lock it again")
    end

    FF.Command("ttk", function(arg)
        arg = (arg or ""):lower()
        if arg == "" or arg == "lock" or arg == "unlock" then
            if arg == "" or (arg == "lock") ~= db.locked then
                toggleLock()
            end
        else
            FF.print("ttk - lock / unlock the Time to Kill text (also: ttk lock, ttk unlock)")
        end
    end, "lock/unlock the Time to Kill text")

    M.Apply()

    FF.Settings("TimeToKill", function(L)
        local function secs(v)
            return v .. "s"
        end
        L:Header("Time to Kill")
        L:Desc("Estimated time until the boss or your target dies. On trash it follows the damage of the last few seconds; on bosses (where Forever hides exact health) it assumes the raid keeps the same damage as since the pull.")
        L:Buttons({ { "Unlock / lock text", toggleLock, "Shows the text with a sample value so you can drag it" } })
        L:Select("Format", db, "format", {
            { "clock", "1:23" },
            { "seconds", "83s" },
            { "ttk", "TTK 1:23" },
            { "name", "Boss name 1:23" },
        }, { onChange = M.Apply })

        L:Header("Text")
        L:Select("Font", db, "font", FONTS, { onChange = M.Apply })
        L:Slider("Size", db, "size", 10, 64, 1, { onChange = M.Apply })
        L:Select("Outline", db, "outline", {
            { "", "None" },
            { "OUTLINE", "Outline" },
            { "THICKOUTLINE", "Thick outline" },
        }, { onChange = M.Apply })
        L:Toggle("Shadow", db, "shadow", { onChange = M.Apply })
        L:Select("Justify", db, "justify", {
            { "LEFT", "Left" },
            { "CENTER", "Centre" },
            { "RIGHT", "Right" },
        }, { onChange = M.Apply })
        L:Color("Colour", db, "color", db.color, { onChange = M.Apply })
        L:Toggle("Different colour when nearly dead", db, "warn", { onChange = M.Apply })
        L:Slider("Under", db, "warnSeconds", 3, 60, 1, { indent = 12, fmt = secs, dep = function() return db.warn end })
        L:Color("Warning colour", db, "warnColor", db.warnColor, { indent = 12, onChange = M.Apply, dep = function() return db.warn end })

        L:Header("When to show")
        L:Select("Unit", db, "unitMode", {
            { "boss", "Boss first, else target" },
            { "target", "Target only" },
        })
        L:Toggle("Only on bosses", db, "bossOnly")
        L:Toggle("Only in combat", db, "combatOnly")
        L:Slider("Minimum seconds before showing", db, "minSeconds", 1, 30, 1, { fmt = secs })
        L:Slider("Keep last value after it ends", db, "linger", 0, 15, 1, { fmt = secs,
            tip = "After combat ends or the unit dies or is lost" })
        L:Slider("Sample window (trash)", db, "window", 5, 30, 1, { fmt = secs,
            tip = "How many seconds of health changes the estimate follows when health is readable. Shorter reacts faster, longer is steadier." })
    end)
end)
