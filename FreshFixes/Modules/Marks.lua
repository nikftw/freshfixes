local _, FF = ...
local M = FF.Module("Marks")

-- Marker wheels (built in from EasyMarks Forever): a ring of the eight raid
-- markers around the unit's portrait.
--  * Out of combat: double-click a mob (model, nameplate or a unit frame) to
--    open the wheel on it; Ctrl+double-click the ground for world markers.
--  * In combat: the keybindings (target mouseover and open, toggle the
--    target wheel, toggle the world wheel) or double-clicking the target
--    frame. Combat wheels mark the current target; everything that opens,
--    marks or closes them runs as secure snippets.

-- Keybinding labels (Options > Keybindings > Fresh Fixes) exist even while
-- the module is off; the buttons are only made when it's on.
BINDING_HEADER_FRESHFIXES = "Fresh Fixes"
_G["BINDING_NAME_CLICK FreshFixesMarksMouseover:LeftButton"] = "Marker wheel: target mouseover and open (works in combat)"
_G["BINDING_NAME_CLICK FreshFixesMarksToggle:LeftButton"] = "Marker wheel: toggle on current target (works in combat)"
_G["BINDING_NAME_CLICK FreshFixesMarksWorldToggle:LeftButton"] = "Marker wheel: toggle world markers (works in combat)"

FF.Init("Marks", function()
    local db = FF.DB("marks", { interval = 0.35, scale = 1, timeout = 5 })

    -- Every texture is the game's own: marker icons, portrait mask, ring
    local RING = "Interface\\Common\\RingBorder"
    -- World-marker IDs differ from the matching unit-marker artwork IDs.
    local WORLD_MARKER_IDS = { 5, 6, 3, 2, 7, 1, 4, 8 }

    local cursorWheel, combatWheel, worldWheel
    local toggleButton
    local lastClick, lastWorldClick, opened, started, worldStarted, restrictedStarted
    local noticeAt, targetRevision = -10, 0
    local worldSupported
    local targetHooked = false
    local events = CreateFrame("Frame")

    local function num(v, lo, hi, def)
        v = tonumber(v)
        if not v or v ~= v then return def end
        return math.max(lo, math.min(hi, v))
    end
    local function interval() return num(db.interval, 0.15, 0.8, 0.35) end
    local function timeout() return num(db.timeout, 2, 15, 5) end

    ---------------------------------------------------------------------------
    -- Safe reads: secret values are never compared, used as keys or parsed
    ---------------------------------------------------------------------------
    local function Accessible(value)
        return not issecretvalue or not issecretvalue(value)
    end

    local function Flag(fn, ...)
        if type(fn) ~= "function" then return nil end
        local ok, value = pcall(fn, ...)
        if ok and Accessible(value) and type(value) == "boolean" then return value end
    end

    local function ReadableFrame(frame)
        if not Accessible(frame) or frame == nil then return false end
        local ok, forbidden = pcall(function() return frame.IsForbidden and frame:IsForbidden() end)
        return ok and Accessible(forbidden) and not forbidden
    end

    local function FrameField(frame, name)
        if not ReadableFrame(frame) then return nil end
        local ok, value = pcall(function() return frame[name] end)
        if ok and Accessible(value) then return value end
    end

    local function ParentFrame(frame)
        if not ReadableFrame(frame) then return nil end
        local ok, parent = pcall(function() return frame:GetParent() end)
        if ok and ReadableFrame(parent) then return parent end
    end

    local function Exists(unit)
        if not Accessible(unit) or type(unit) ~= "string" then return false end
        local ok, value = pcall(UnitExists, unit)
        return ok and Accessible(value) and value and true or false
    end

    local function GUID(unit)
        if not Exists(unit) then return nil end
        local ok, value = pcall(UnitGUID, unit)
        if ok and Accessible(value) and type(value) == "string" then return value end
    end

    local function SameUnit(a, b)
        if not Exists(a) or not Exists(b) then return false end
        local ok, value = pcall(UnitIsUnit, a, b)
        return ok and Accessible(value) and value and true or false
    end

    local function FrameUnit(frame)
        for _, field in ipairs({ "namePlateUnitToken", "unit", "displayedUnit" }) do
            local unit = FrameField(frame, field)
            if Exists(unit) then return unit end
        end
        if not ReadableFrame(frame) then return nil end
        local ok, unit = pcall(function() return frame:GetAttribute("unit") end)
        if ok and Exists(unit) then return unit end
    end

    -- An action button aimed at a unit (a potion on yourself), not a unit frame
    local function UsesUnit(frame)
        if not frame.GetAttribute then return false end
        for _, a in ipairs({ "type1", "*type1", "type" }) do
            local ok, t = pcall(frame.GetAttribute, frame, a)
            if ok and Accessible(t) and type(t) == "string" then return t ~= "target" end
        end
        return false
    end

    local function GetFoci()
        if GetMouseFoci then
            local ok, foci = pcall(GetMouseFoci)
            if ok and Accessible(foci) and type(foci) == "table" then return foci end
        elseif GetMouseFocus then
            local ok, focus = pcall(GetMouseFocus)
            if ok and ReadableFrame(focus) then return { focus } end
            if ok and Accessible(focus) and focus == nil then return {} end
        end
        -- An unavailable query is not evidence that the cursor is over the world.
        return nil
    end

    local function DescendsFrom(frame, ancestor)
        for _ = 1, 20 do
            if not ReadableFrame(frame) then return false end
            if frame == ancestor then return true end
            frame = ParentFrame(frame)
        end
        return false
    end

    local function OverWheel()
        for _, focus in ipairs(GetFoci() or {}) do
            if DescendsFrom(focus, cursorWheel) or DescendsFrom(focus, combatWheel)
                or DescendsFrom(focus, worldWheel) then return true end
        end
        return false
    end

    local function WorldUnderMouse()
        local foci = GetFoci()
        if not foci then return false end
        if #foci == 0 then return true end
        for _, focus in ipairs(foci) do
            local frame, inWorld = focus, false
            for _ = 1, 20 do
                if not ReadableFrame(frame) then break end
                if frame == WorldFrame then inWorld = true; break end
                local token = FrameUnit(frame)
                if token and token:match("^nameplate%d+$") then
                    inWorld = true; break
                end
                frame = ParentFrame(frame)
            end
            if not inWorld then return false end
        end
        return true
    end

    -- Only the world, a nameplate or a frame showing a unit counts: an
    -- unrelated panel must never mark the player's stale current target.
    local function ClickedUnit()
        local foci = GetFoci()
        if not foci then return nil end
        local unit
        for _, focus in ipairs(foci) do
            local frame, accepted = focus, false
            for _ = 1, 20 do
                if not ReadableFrame(frame) then break end
                if frame == WorldFrame then accepted = true; break end
                local candidate = FrameUnit(frame)
                if candidate and UsesUnit(frame) then return nil end
                if candidate then unit, accepted = unit or candidate, true; break end
                frame = ParentFrame(frame)
            end
            if not accepted then return nil end
        end
        if unit then return unit end
        if Exists("mouseover") then return "mouseover" end
    end

    -- mouseover is gone as soon as the cursor moves onto the wheel
    local function StableUnit(unit)
        for _, candidate in ipairs({ "target", "focus", "player", "pet" }) do
            if SameUnit(unit, candidate) then return candidate end
        end
        if unit ~= "mouseover" and Exists(unit) then return unit end
        if C_NamePlate and C_NamePlate.GetNamePlates then
            local ok, plates = pcall(C_NamePlate.GetNamePlates)
            if not ok or not Accessible(plates) or type(plates) ~= "table" then return nil end
            for _, plate in ipairs(plates) do
                local token = FrameUnit(plate) or FrameUnit(FrameField(plate, "UnitFrame"))
                if token and SameUnit(unit, token) then return token end
            end
        end
    end

    ---------------------------------------------------------------------------
    -- Wheels
    ---------------------------------------------------------------------------
    local function CloseCursor()
        if InCombatLockdown() then return end
        if cursorWheel then cursorWheel:Hide() end
        opened, lastClick = nil, nil
    end

    local function CloseWorld()
        if InCombatLockdown() then return end
        if worldWheel then worldWheel:Hide() end
        lastWorldClick = nil
    end

    local function ValidOpening()
        return opened and GUID(opened.unit) == opened.guid
    end

    local POST_MARK = [[
        if not down then control:Hide() end
    ]]

    -- Protected-button double clicks can run secure snippets in combat
    local TARGET_DOUBLE_PRE = [[
        if button == "LeftButton" and control:GetAttribute("enabled")
            and SecureCmdOptionParse("[combat] yes; no") == "yes" then
            return nil, true
        end
    ]]
    local TARGET_DOUBLE_POST = [[
        if not UnitExists("target") then return end
        control:GetFrameRef("cursor"):Hide()
        control:GetFrameRef("world"):Hide()
        local wheel = control:GetFrameRef("wheel")
        wheel:Hide()
        wheel:ClearAllPoints()
        wheel:SetPoint("CENTER", "$cursor", "BOTTOMLEFT", 0, 0)
        wheel:Show()
    ]]
    -- The binding targets the mouseover natively, then opens the wheel
    local MOUSEOVER_OPEN_PRE = [[
        if button ~= "LeftButton" or down or not control:GetAttribute("enabled")
            or not UnitExists("mouseover") then
            return false
        end
        return nil, true
    ]]

    local function InstallTargetDoubleClick()
        if targetHooked or not toggleButton or InCombatLockdown() then return end
        local frame = _G.TargetFrame
        if not frame or (frame.IsForbidden and frame:IsForbidden()) then return end
        if not frame.HasScript or not frame:HasScript("OnDoubleClick") then return end
        if not frame.IsProtected or not frame:IsProtected() then return end
        -- Wraps Blizzard's handler; its normal click behaviour stays
        local ok = pcall(toggleButton.WrapScript, toggleButton, frame, "OnDoubleClick", TARGET_DOUBLE_PRE, TARGET_DOUBLE_POST)
        if ok then targetHooked = true end
    end

    local function RefreshPortrait(wheel, unit)
        if not wheel or not wheel.portrait then return end
        unit = unit or "target"
        if Exists(unit) and SetPortraitTexture then
            local ok = pcall(SetPortraitTexture, wheel.portrait, unit)
            if ok then return end
        end
        wheel.portrait:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
    end

    local function ResetIcons(wheel)
        wheel.animating = false
        for _, button in ipairs(wheel.buttons) do
            if button.icon then
                button.visualSize, button.desiredSize = 24, 24
                button.icon:SetSize(24, 24)
                button.icon:SetDrawLayer("ARTWORK", 0)
            end
        end
    end

    local function AnimateIcons(wheel, elapsed)
        if not wheel.animating then return end
        local moving = false
        for _, button in ipairs(wheel.buttons) do
            if button.icon then
                local size = button.visualSize
                local wanted = button.desiredSize
                if math.abs(size - wanted) > 0.1 then
                    size = size + (wanted - size) * math.min(1, elapsed * 24)
                    moving = true
                else
                    size = wanted
                end
                button.visualSize = size
                -- Only the artwork grows; the secure button stays the same
                button.icon:SetSize(size, size)
            end
        end
        wheel.animating = moving
    end

    local function MakeWheel(name, isCursor, isWorld)
        local wheel = CreateFrame("Frame", name, UIParent, "SecureHandlerStateTemplate")
        wheel:Hide()
        wheel:SetSize(160, 160)
        wheel:SetPoint("CENTER", UIParent, "CENTER", 0, 110)
        wheel:SetFrameStrata("DIALOG")
        wheel:SetClampedToScreen(true)
        wheel:EnableMouse(true)
        wheel.buttons = {}
        -- Icons sit above the portrait so an enlarged one overlaps the rim
        local artwork = CreateFrame("Frame", nil, wheel)
        artwork:SetAllPoints(wheel)
        artwork:SetFrameLevel(wheel:GetFrameLevel() + 4)
        artwork:EnableMouse(false)

        local function AddMarker(index, x, y)
            local button = CreateFrame("Button", name .. "Marker" .. index, wheel, "SecureActionButtonTemplate")
            button:SetSize(index == 0 and 64 or 30, index == 0 and 64 or 30)
            button:SetPoint("CENTER", wheel, "CENTER", x, y)
            button:RegisterForClicks("AnyUp")
            button:SetAttribute("useOnKeyDown", false)
            button:SetAttribute("type1", isWorld and "worldmarker" or "raidtarget")
            -- Ctrl is still held from the opening gesture: any modifier works
            button:SetAttribute("*type1", isWorld and "worldmarker" or "raidtarget")
            local actionMarker = index
            if isWorld then actionMarker = WORLD_MARKER_IDS[index] end
            -- The world centre (no marker) clears every ground marker
            button:SetAttribute("marker", actionMarker)
            button:SetAttribute("action", index == 0 and "clear" or "set")
            if not isWorld then button:SetAttribute("unit", "target") end
            button:SetAttribute("checkselfcast", false)
            button:SetAttribute("checkfocuscast", false)
            local image = (index > 0 and artwork or button):CreateTexture(nil, "ARTWORK")
            image:SetPoint("CENTER", button, "CENTER", 0, 0)
            if index > 0 then
                image:SetSize(24, 24)
                image:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcon_" .. index)
                button.icon = image
                button.visualSize, button.desiredSize = 24, 24
            else
                image:SetSize(66, 66)
                image:SetTexture(isWorld and "Interface\\Buttons\\UI-GroupLoot-Pass-Up" or "Interface\\Icons\\INV_Misc_QuestionMark")
                local mask = button:CreateMaskTexture(nil, "ARTWORK")
                mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
                mask:SetAllPoints(image)
                image:AddMaskTexture(mask)
                if isWorld then wheel.clearIcon = image else wheel.portrait = image end
                local rim = button:CreateTexture(nil, "OVERLAY")
                rim:SetPoint("CENTER", button, "CENTER", 0, 0)
                rim:SetSize(72, 72)
                rim:SetTexture(RING)
            end
            button:SetScript("OnEnter", function(self)
                if self.icon then
                    self.desiredSize = 48
                    self.icon:SetDrawLayer("OVERLAY", 7)
                    wheel.animating = true
                end
            end)
            button:SetScript("OnLeave", function(self)
                if self.icon then
                    self.desiredSize = 24
                    self.icon:SetDrawLayer("ARTWORK", 0)
                    wheel.animating = true
                end
            end)
            if isCursor then
                button:SetScript("PreClick", function(self)
                    -- In combat this wheel is already hidden by its state driver
                    if InCombatLockdown() then return end
                    local valid = ValidOpening()
                    self:SetAttribute("type1", valid and "raidtarget" or nil)
                    self:SetAttribute("*type1", valid and "raidtarget" or nil)
                    if not valid then FF.print("That unit changed or disappeared. Double-click it again.") end
                end)
            end
            if isWorld and index > 0 then
                button:SetScript("PostClick", function(_, mouseButton, down)
                    -- Only reports; never retries a protected action
                    if mouseButton == "LeftButton" and not down and Flag(SpellIsTargeting) == false then
                        if Flag(IsInGroup) == false then
                            FF.print("World markers need a party or raid.")
                        else
                            FF.print("Ground placement didn't start: you may need lead or assist.")
                        end
                    end
                end)
            end
            -- Close in the secure environment, combat included
            wheel:WrapScript(button, "OnClick", "return nil, true", POST_MARK)
            wheel.buttons[#wheel.buttons + 1] = button
        end
        -- Star at twelve o'clock, then clockwise
        for position = 1, 8 do
            local angle = math.rad(90 - (position - 1) * 45)
            AddMarker(position, 54 * math.cos(angle), 54 * math.sin(angle))
        end
        AddMarker(0, 0, 0)

        -- Right-click anywhere on the wheel closes it
        local close = CreateFrame("Button", name .. "Close", wheel, "SecureHandlerClickTemplate")
        close:SetAllPoints(wheel)
        close:SetFrameLevel(wheel:GetFrameLevel())
        close:RegisterForClicks("RightButtonUp")
        close:SetFrameRef("wheel", wheel)
        close:SetAttribute("_onclick", [[self:GetFrameRef("wheel"):Hide()]])
        for _, button in ipairs(wheel.buttons) do button:SetFrameLevel(wheel:GetFrameLevel() + 2) end
        wheel:Hide()
        return wheel
    end

    local function ApplyScale()
        if InCombatLockdown() or not cursorWheel then return end
        local s = num(db.scale, 0.6, 1.8, 1)
        cursorWheel:SetScale(s)
        combatWheel:SetScale(s)
        worldWheel:SetScale(s)
    end
    M.ApplyScale = ApplyScale

    local function PositionAtCursor(wheel)
        local scale = wheel:GetEffectiveScale()
        local x, y = GetCursorPosition()
        local halfW, halfH = wheel:GetWidth() / 2, wheel:GetHeight() / 2
        local screenW = UIParent:GetWidth() * UIParent:GetEffectiveScale() / scale
        local screenH = UIParent:GetHeight() * UIParent:GetEffectiveScale() / scale
        x = math.max(halfW, math.min(x / scale, screenW - halfW))
        y = math.max(halfH, math.min(y / scale, screenH - halfH))
        wheel:ClearAllPoints()
        wheel:SetPoint("CENTER", UIParent, "BOTTOMLEFT",
            x, y) -- offsets count in the wheel's own scale
    end

    local function OpenWorld()
        if InCombatLockdown() or not worldWheel then return end
        if not worldSupported then FF.print("World markers aren't available on this client."); return end
        CloseCursor()
        combatWheel:Hide()
        lastWorldClick = nil
        PositionAtCursor(worldWheel)
        worldWheel:Show()
    end

    local function SelectedTargetInput(unit)
        if not Exists("target") then return false end
        if unit == "target" or SameUnit(unit, "target") then return true end
        -- World / nameplate clicks normally select the target natively
        local ok, inWorld = pcall(WorldUnderMouse)
        return ok and inWorld
    end

    local function OpenSelectedTarget(unit)
        if InCombatLockdown() or not SelectedTargetInput(unit) then return end
        CloseCursor()
        CloseWorld()
        combatWheel:Hide()
        restrictedStarted = GetTime()
        PositionAtCursor(combatWheel)
        combatWheel:Show()
    end

    local function OpenCursor(unit)
        if InCombatLockdown() then return end
        local guid = GUID(unit)
        if not guid then
            OpenSelectedTarget(unit)
            return
        end
        local stable = StableUnit(unit)
        if not stable then
            FF.print("Click to target that mob first, then double-click it again.")
            return
        end
        if GUID(stable) ~= guid then return end
        combatWheel:Hide()
        CloseWorld()
        opened = { unit = stable, guid = guid }
        RefreshPortrait(cursorWheel, stable)
        started = GetTime()
        for _, button in ipairs(cursorWheel.buttons) do
            button:SetAttribute("unit", stable)
            button:SetAttribute("type1", "raidtarget")
            button:SetAttribute("*type1", "raidtarget")
        end
        PositionAtCursor(cursorWheel)
        cursorWheel:Show()
    end

    -- Double-click detection on ordinary mouse-up events (out of combat only)
    local function MouseUp(button)
        if InCombatLockdown() then lastClick, lastWorldClick = nil, nil; return end
        -- Clicks on a wheel never start another double click
        if OverWheel() then lastClick, lastWorldClick = nil, nil; return end
        -- A placement reticle or targeted spell click isn't a gesture
        if SpellIsTargeting and Flag(SpellIsTargeting) ~= false then lastClick, lastWorldClick = nil, nil; return end
        if button ~= "LeftButton" then
            lastClick, lastWorldClick = nil, nil
            CloseCursor()
            CloseWorld()
            return
        end
        local within = interval()
        if IsControlKeyDown and IsControlKeyDown() then
            lastClick = nil
            local ok, inWorld = pcall(WorldUnderMouse)
            if not ok or not inWorld then lastWorldClick = nil; return end
            local now, x, y = GetTime(), GetCursorPosition()
            if lastWorldClick and now - lastWorldClick.time <= within
                and (x - lastWorldClick.x) ^ 2 + (y - lastWorldClick.y) ^ 2 <= 24 ^ 2 then
                lastWorldClick = nil
                OpenWorld()
            else
                lastWorldClick = { time = now, x = x, y = y }
            end
            return
        end
        lastWorldClick = nil
        CloseWorld()
        local ok, unit = pcall(ClickedUnit)
        if not ok or not unit then lastClick = nil; CloseCursor(); return end
        local guid = GUID(unit)
        local now, x, y = GetTime(), GetCursorPosition()
        -- Unreadable identity: pair the clicks by time and place and use the
        -- current-target wheel (a target change cancels the pair)
        if not guid then
            if not SelectedTargetInput(unit) then
                lastClick = nil
                if now - noticeAt > 5 then
                    noticeAt = now
                    FF.print("Select the mob, then double-click its model, nameplate or target frame.")
                end
                return
            end
            if lastClick and lastClick.restricted and lastClick.unit == unit
                and lastClick.targetRevision == targetRevision
                and now - lastClick.time <= within
                and (x - lastClick.x) ^ 2 + (y - lastClick.y) ^ 2 <= 24 ^ 2 then
                lastClick = nil
                OpenSelectedTarget(unit)
            else
                CloseCursor()
                lastClick = { restricted = true, unit = unit, targetRevision = targetRevision,
                    time = now, x = x, y = y }
            end
            return
        end
        if lastClick and lastClick.guid == guid and now - lastClick.time <= within
            and (x - lastClick.x) ^ 2 + (y - lastClick.y) ^ 2 <= 24 ^ 2 then
            lastClick = nil
            OpenCursor(unit)
        else
            CloseCursor()
            lastClick = { guid = guid, time = now, x = x, y = y }
        end
    end

    ---------------------------------------------------------------------------
    -- Setup (out of combat: secure frames and state drivers)
    ---------------------------------------------------------------------------
    local function build()
        cursorWheel = MakeWheel("FreshFixesMarksCursorWheel", true)
        combatWheel = MakeWheel("FreshFixesMarksCombatWheel", false)
        worldSupported = type(PlaceRaidMarker) == "function" and type(ClearRaidMarker) == "function"
        if IsRaidMarkerSystemEnabled and Flag(IsRaidMarkerSystemEnabled) ~= true then worldSupported = false end
        worldWheel = MakeWheel("FreshFixesMarksWorldWheel", false, true)
        ApplyScale()
        cursorWheel:SetAttribute("_onstate-combat", [[if newstate == 1 then self:Hide() end]])
        RegisterStateDriver(cursorWheel, "combat", "[combat] 1; 0")
        cursorWheel:SetScript("OnHide", function() opened = nil; ResetIcons(cursorWheel) end)
        combatWheel:SetScript("OnHide", function() restrictedStarted = nil; ResetIcons(combatWheel) end)
        combatWheel:SetScript("OnShow", function()
            restrictedStarted = GetTime()
            RefreshPortrait(combatWheel, "target")
        end)
        combatWheel:SetScript("OnUpdate", function(_, elapsed)
            AnimateIcons(combatWheel, elapsed)
            if restrictedStarted and not InCombatLockdown() then
                if not Exists("target") or (GetTime() - restrictedStarted > timeout() and not OverWheel()) then
                    combatWheel:Hide()
                end
            end
        end)
        worldWheel:SetScript("OnShow", function()
            worldStarted = GetTime()
            lastClick, lastWorldClick = nil, nil
        end)
        worldWheel:SetScript("OnHide", function() lastWorldClick = nil; ResetIcons(worldWheel) end)
        worldWheel:SetScript("OnUpdate", function(_, elapsed)
            AnimateIcons(worldWheel, elapsed)
            if not InCombatLockdown() and worldStarted and GetTime() - worldStarted > timeout() and not OverWheel() then
                CloseWorld()
            end
        end)
        cursorWheel:SetScript("OnUpdate", function(_, elapsed)
            AnimateIcons(cursorWheel, elapsed)
            if InCombatLockdown() then return end
            if not ValidOpening() or (GetTime() - started > timeout() and not OverWheel()) then CloseCursor() end
        end)

        -- Keybinding buttons: no screen area, they catch no world clicks
        local toggle = CreateFrame("Button", "FreshFixesMarksToggle", UIParent, "SecureHandlerClickTemplate")
        toggleButton = toggle
        toggle:SetSize(0, 0)
        toggle:RegisterForClicks("AnyUp")
        toggle:SetFrameRef("wheel", combatWheel)
        toggle:SetFrameRef("cursor", cursorWheel)
        toggle:SetFrameRef("world", worldWheel)
        toggle:SetAttribute("enabled", true)
        toggle:SetAttribute("_onclick", [[
            if not self:GetAttribute("enabled") then return end
            self:GetFrameRef("cursor"):Hide()
            self:GetFrameRef("world"):Hide()
            local wheel = self:GetFrameRef("wheel")
            if wheel:IsShown() then
                wheel:Hide()
            elseif UnitExists("target") then
                wheel:ClearAllPoints()
                wheel:SetPoint("CENTER", "$cursor", "BOTTOMLEFT", 0, 0)
                wheel:Show()
            end
        ]])
        local mouseover = CreateFrame("Button", "FreshFixesMarksMouseover", UIParent, "SecureActionButtonTemplate")
        mouseover:SetSize(0, 0)
        mouseover:RegisterForClicks("AnyUp")
        mouseover:SetAttribute("useOnKeyDown", false) -- target on release, like a click
        mouseover:SetAttribute("type1", "target")
        mouseover:SetAttribute("*type1", "target")
        mouseover:SetAttribute("unit", "mouseover")
        toggle:WrapScript(mouseover, "OnClick", MOUSEOVER_OPEN_PRE, TARGET_DOUBLE_POST)
        local worldToggle = CreateFrame("Button", "FreshFixesMarksWorldToggle", UIParent, "SecureHandlerClickTemplate")
        worldToggle:SetSize(0, 0)
        worldToggle:RegisterForClicks("AnyUp")
        worldToggle:SetAttribute("enabled", worldSupported)
        worldToggle:SetFrameRef("world", worldWheel)
        worldToggle:SetFrameRef("cursor", cursorWheel)
        worldToggle:SetFrameRef("unitwheel", combatWheel)
        worldToggle:SetAttribute("_onclick", [[
            if not self:GetAttribute("enabled") then return end
            self:GetFrameRef("cursor"):Hide()
            self:GetFrameRef("unitwheel"):Hide()
            local wheel = self:GetFrameRef("world")
            if wheel:IsShown() then
                wheel:Hide()
            else
                wheel:ClearAllPoints()
                wheel:SetPoint("CENTER", "$cursor", "BOTTOMLEFT", 0, 0)
                wheel:Show()
            end
        ]])
        pcall(events.RegisterEvent, events, "GLOBAL_MOUSE_UP")
        InstallTargetDoubleClick()
    end

    events:RegisterEvent("PLAYER_REGEN_DISABLED")
    events:RegisterEvent("PLAYER_REGEN_ENABLED")
    events:RegisterEvent("PLAYER_LEAVING_WORLD")
    events:RegisterEvent("PLAYER_TARGET_CHANGED")
    events:RegisterEvent("ADDON_LOADED") -- Blizzard's target frame may load later
    events:SetScript("OnEvent", function(_, event, arg)
        if event == "GLOBAL_MOUSE_UP" then
            MouseUp(arg)
        elseif event == "PLAYER_REGEN_ENABLED" then
            if not cursorWheel then
                build()
            else
                CloseCursor()
                ApplyScale() -- changed in combat
                InstallTargetDoubleClick()
            end
        elseif event == "PLAYER_REGEN_DISABLED" then
            lastClick, lastWorldClick = nil, nil
        elseif event == "PLAYER_TARGET_CHANGED" then
            targetRevision = targetRevision + 1
            if lastClick and lastClick.restricted then lastClick = nil end
            if combatWheel and combatWheel:IsShown() then RefreshPortrait(combatWheel, "target") end
        elseif event == "PLAYER_LEAVING_WORLD" then
            CloseCursor()
            CloseWorld()
            if combatWheel and not InCombatLockdown() then combatWheel:Hide() end
        elseif event == "ADDON_LOADED" then
            InstallTargetDoubleClick()
            if targetHooked then events:UnregisterEvent("ADDON_LOADED") end
        end
    end)
    -- Secure frames can't be set up in combat: a /reload mid-fight waits
    if not InCombatLockdown() then
        build()
    end

    ---------------------------------------------------------------------------
    -- /ff marks, settings
    ---------------------------------------------------------------------------
    FF.Command("marks", function(arg)
        if not cursorWheel then
            FF.print("Marker wheels load when combat ends.")
            return
        end
        if InCombatLockdown() then
            FF.print("In combat use the marker wheel keybindings.")
            return
        end
        arg = (arg or ""):lower()
        CloseCursor()
        if arg == "world" then
            if worldWheel:IsShown() then CloseWorld() else OpenWorld() end
            return
        end
        CloseWorld()
        if combatWheel:IsShown() then
            combatWheel:Hide()
        elseif Exists("target") then
            PositionAtCursor(combatWheel)
            combatWheel:Show()
        else
            FF.print("Select a target first.")
        end
    end, "toggle the marker wheel on your target; /ff marks world for ground markers")

    FF.Settings("Marks", function(L)
        L:Header("Marker Wheels")
        L:Desc("Double-click a mob (its model, nameplate or frame) to open a wheel of raid markers around it."
            .. " Ctrl+double-click the ground for world markers; the centre clears them all (on a mob's wheel it removes the mob's marker). Right-click closes a wheel.")
        L:Desc("In combat double clicks on the world can't open it: double-click Blizzard's target frame, or bind"
            .. " \"Marker wheel\" keys under Options > Keybindings > Fresh Fixes. Those wheels mark your current target.")
        L:Slider("Wheel size", db, "scale", 0.6, 1.8, 0.05, { onChange = ApplyScale })
        L:Slider("Double-click speed (seconds)", db, "interval", 0.15, 0.8, 0.05,
            { tip = "Longest gap between the two clicks" })
        L:Slider("Close after (seconds)", db, "timeout", 2, 15, 1,
            { tip = "An unused wheel closes itself after this long (out of combat)" })
        L:Buttons({
            { "Open on target", function() FF.Run("marks") end },
            { "Open world markers", function() FF.Run("marks world") end },
        })
    end)
end)
