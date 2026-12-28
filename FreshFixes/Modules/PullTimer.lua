local _, FF = ...
local M = FF.Module("PullTimer")

-- Pull Timer: /pull <seconds> starts a countdown for the whole group.
--
-- Sent with the game's own group countdown (C_PartyInfo.DoCountdown), the one
-- BigWigs uses for /pull too, so everyone sees it: Fresh Fixes in the player's
-- chosen style, BigWigs and DBM in theirs, everyone else as Blizzard's.
-- Blizzard's own timer still gets the event; ours only hides it when it could
-- read the time itself (the payload can be secret during encounters).
FF.Init("PullTimer", function()
    local readable = FF.readable
    local TYPE = Enum.StartTimerType and Enum.StartTimerType.PlayerCountdown
    local MAX = Constants.PartyCountdownConstants and Constants.PartyCountdownConstants.MaxCountdownSeconds or 3600

    local db = FF.DB("pulltimer", {
        style = "bar", -- bar | numbers | both | blizzard
        seconds = 10, -- /pull without a number
        standDown = true, -- leave it to DBM / BigWigs
        width = 260,
        height = 24,
        barColor = { r = 0.85, g = 0.3, b = 0.2 },
        size = 90,
        numberColor = { r = 1, g = 0.82, b = 0 },
        last = 5, -- style "both": big numbers from here on
        tick = 5, -- count sound for the last seconds, 0 = off
    })

    -- Display ----------------------------------------------------------------
    local bar = CreateFrame("StatusBar", "FreshFixesPullBar", UIParent)
    bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
    bar:SetClampedToScreen(true)
    FF.Skin(bar, "bg")
    bar.icon = bar:CreateTexture(nil, "ARTWORK")
    bar.icon:SetTexture("Interface\\Icons\\Ability_Warrior_Charge")
    bar.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    bar.icon:SetPoint("RIGHT", bar, "LEFT", -2, 0)
    bar.label = FF.Text(bar)
    bar.label:SetPoint("LEFT", 6, 0)
    bar.label:SetPoint("RIGHT", -50, 0)
    bar.label:SetJustifyH("LEFT")
    bar.label:SetWordWrap(false)
    bar.time = FF.Text(bar)
    bar.time:SetPoint("RIGHT", -6, 0)
    bar:Hide()
    FF.RestorePosition(bar, "PullTimerBar", "CENTER", 0, 180)

    local big = CreateFrame("Frame", "FreshFixesPullNumbers", UIParent)
    big:SetClampedToScreen(true)
    big.text = big:CreateFontString(nil, "OVERLAY")
    big.text:SetPoint("CENTER")
    big:Hide()
    FF.RestorePosition(big, "PullTimerNumbers", "CENTER", 0, 260)

    local function style()
        bar:SetSize(db.width, db.height)
        bar.icon:SetSize(db.height, db.height)
        bar:SetStatusBarColor(db.barColor.r, db.barColor.g, db.barColor.b, 1)
        big:SetSize(db.size * 3, db.size * 1.2)
        big.text:SetFont(FF.FONT, db.size, "THICKOUTLINE")
        big.text:SetTextColor(db.numberColor.r, db.numberColor.g, db.numberColor.b, 1)
    end

    -- Another boss mod that shows its own pull timer
    local function bossMod()
        return C_AddOns.IsAddOnLoaded("BigWigs") or C_AddOns.IsAddOnLoaded("DBM-Core")
    end
    local function ours()
        return db.style ~= "blizzard" and not (db.standDown and bossMod())
    end

    -- Countdown --------------------------------------------------------------
    local endTime, shown -- shown = last whole second drawn
    local ticked -- last second that made a sound
    local previewing
    local driver = CreateFrame("Frame")
    driver:Hide()

    local function stop()
        endTime, shown, ticked, previewing = nil, nil, nil, nil
        driver:Hide()
        bar:Hide()
        big:Hide()
    end

    driver:SetScript("OnUpdate", function()
        local left = endTime - GetTime()
        if left <= -1.5 then
            stop()
            return
        end
        bar:SetValue(math.max(0, left))
        local n = math.max(0, math.ceil(left))
        if n == shown then
            return
        end
        shown = n
        bar.time:SetText(n == 0 and "" or n >= 60 and FF.Clock(n) or n)
        big.text:SetText(n == 0 and "Pull!" or n >= 60 and FF.Clock(n) or n)
        big:SetShown(db.style == "numbers" or db.style == "both" and n <= db.last)
        if n == 0 then
            bar.label:SetText("Pull!")
        end
        if db.tick > 0 and n <= db.tick and n ~= ticked then
            ticked = n
            FF.PlaySound(n == 0 and "UI_COUNTDOWN_FINISHED" or "UI_COUNTDOWN_TIMER")
        end
    end)

    local function start(left, total, who)
        endTime, shown, ticked, previewing = GetTime() + left, nil, nil, nil
        bar:SetMinMaxValues(0, math.max(total, left))
        bar:SetValue(left)
        bar.label:SetText(who and "Pull (" .. who .. ")" or "Pull")
        bar:SetShown(db.style ~= "numbers")
        driver:Show()
    end

    FF.On("START_PLAYER_COUNTDOWN", function(_, _, left, total, _, name)
        if not (readable(left) and readable(total)) or not ours() then
            stop() -- (an earlier one of ours)
            return -- Blizzard's timer or the boss mod shows it
        end
        if left > 0 then
            start(left, total, readable(name) and name or nil)
        else
            stop()
        end
    end)
    FF.On("CANCEL_PLAYER_COUNTDOWN", stop)
    FF.On("ENCOUNTER_START", stop)

    if TimerTracker_StartTimerOfType then
        -- Only Hide(): changing the timer's fields would taint Blizzard's code
        hooksecurefunc("TimerTracker_StartTimerOfType", function(self, timerType, left)
            if self ~= TimerTracker or timerType ~= TYPE or not readable(left) or not ours() then
                return
            end
            for _, t in pairs(self.timerList) do
                if t.type == TYPE then
                    t:Hide()
                end
            end
        end)
    end

    -- Sending ----------------------------------------------------------------
    local function pull(arg)
        arg = strtrim(arg or ""):lower()
        local sec = arg == "" and db.seconds or (arg == "stop" or arg == "cancel") and 0 or tonumber(arg)
        if not sec or sec < 0 or sec > MAX then
            FF.print("/pull 10 starts a 10 second pull timer, /pull 0 cancels it")
            return
        end
        if IsInRaid() and not (UnitIsGroupLeader("player") or UnitIsGroupAssistant("player")) then
            FF.print("Only the raid leader or an assistant can start a pull timer")
            return
        end
        if C_InstanceEncounter.IsEncounterInProgress() then
            FF.print("Pull timers don't work during a boss fight")
            return
        end
        if C_PartyInfo.DoCountdown(math.floor(sec)) == false then
            FF.print("The game refused the pull timer")
        end
    end

    -- /pull, unless something else already has it (then that keeps working)
    local function taken()
        for key in pairs(SlashCmdList) do
            local i = 1
            while type(key) == "string" and _G["SLASH_" .. key .. i] do
                if tostring(_G["SLASH_" .. key .. i]):lower() == "/pull" then
                    return true
                end
                i = i + 1
            end
        end
    end
    if not bossMod() and not taken() then
        SLASH_FRESHFIXESPULL1 = "/pull"
        SlashCmdList.FRESHFIXESPULL = pull
    end
    FF.Command("pull", pull, "start a pull timer for the group: pull 10 (pull 0 cancels)")

    -- Blizzard's look is previewed on a tracker of our own: its real one must
    -- not be started from add-on code
    local sample
    local function stopSample()
        local on
        for _, t in pairs(sample and sample.timerList or {}) do
            if not t.isFree then
                on = true
                FreeTimerTrackerTimer(t)
                t:Hide()
            end
        end
        return on
    end
    function M.Preview()
        if stopSample() then
            return
        end
        if endTime then
            if previewing then
                stop()
            else
                FF.print("A pull timer is running")
            end
        elseif db.style ~= "blizzard" then
            start(db.last + 5, db.last + 5, "preview")
            previewing = true
        elseif TimerTracker_StartTimerOfType then
            if not sample then
                sample = CreateFrame("Frame", "FreshFixesTimerTracker", UIParent)
                sample:SetAllPoints()
                sample.timerList = {}
            end
            TimerTracker_StartTimerOfType(sample, TYPE, 12, 12, false)
        end
    end

    function M.Apply()
        style()
        if endTime then
            shown = nil
            bar:SetShown(db.style ~= "numbers") -- (Blizzard's takes over at the next pull)
        end
    end
    style()

    FF.Settings("PullTimer", function(L)
        local function secs(v)
            return v .. "s"
        end
        local function hasBar()
            return db.style == "bar" or db.style == "both", "Set Style to Bar or Bar and big numbers first."
        end
        local function hasNumbers()
            return db.style == "numbers" or db.style == "both", "Set Style to Big numbers or Bar and big numbers first."
        end
        local function custom()
            return db.style ~= "blizzard", "Not used with Blizzard's countdown."
        end
        L:Header("Pull Timer")
        L:Desc("Type /pull 10 to start a 10 second countdown for the whole group, /pull 0 to cancel it. In a raid only the leader and assistants can. Everyone sees it, also without Fresh Fixes.")
        L:Buttons({
            { "Move", function() FF.MoveMode(true) end, "Drag the bar and the numbers where you want them" },
            { "Start pull", function() pull("") end, "Starts a real pull timer for your group" },
            { "Cancel pull", function() pull("0") end },
        })
        L:Slider("Length of /pull without a number", db, "seconds", 3, 60, 1, { fmt = secs })

        L:Header("How you see it")
        L:Select("Style", db, "style", {
            { "bar", "Bar" },
            { "numbers", "Big numbers" },
            { "both", "Bar and big numbers" },
            { "blizzard", "Blizzard's countdown" },
        }, { onChange = M.Apply })
        L:Toggle("Leave it to DBM or BigWigs when loaded", db, "standDown", { dep = custom,
            tip = "They show their own pull timer. Turn this off to see this one as well." })
        L:Slider("Count sound for the last seconds", db, "tick", 0, 10, 1, { dep = custom, fmt = function(v)
            return v == 0 and "Off" or secs(v)
        end })

        L:Header("Bar")
        L:Slider("Width", db, "width", 120, 600, 5, { onChange = M.Apply, dep = hasBar })
        L:Slider("Height", db, "height", 14, 60, 1, { onChange = M.Apply, dep = hasBar })
        L:Color("Bar colour", db, "barColor", db.barColor, { onChange = M.Apply, dep = hasBar })

        L:Header("Big numbers")
        L:Slider("Size", db, "size", 30, 200, 2, { onChange = M.Apply, dep = hasNumbers })
        L:Slider("With the bar, show for the last", db, "last", 3, 30, 1, { fmt = secs, dep = function()
            return db.style == "both", "Set Style to Bar and big numbers first."
        end })
        L:Color("Number colour", db, "numberColor", db.numberColor, { onChange = M.Apply, dep = hasNumbers })
    end)
end)
