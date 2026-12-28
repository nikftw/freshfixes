local _, FF = ...
local M = FF.Module("Map")

-- World map frame tweaks (Leatrix Maps style): scale, no fade while moving,
-- drag the windowed map. Reveal and icons live in MapReveal.lua.
-- Taint: only C frame methods (SetScale/SetPoint/StartMoving) on the map and
-- hooksecurefunc/HookScript; never Blizzard's panel functions or map state.
FF.Init("Map", function()
    local db = FF.DB("map", { scale = 1, noFade = true, unlock = false })
    M.mapdb = db
    local handle

    local function maximized()
        return WorldMapFrame.IsMaximized and WorldMapFrame:IsMaximized()
    end

    -- The map isn't a protected frame here; if it ever is (a secure child),
    -- leave it alone in combat.
    local function canTouch()
        return WorldMapFrame and not (InCombatLockdown() and WorldMapFrame:IsProtected())
    end

    -- Scale and position of the map. Blizzard's panel manager anchors the
    -- windowed map each time it opens (offsets divided by the scale), so a scale
    -- set ahead of time lands in the right spot; a change while it's anchored
    -- converts the offsets to keep it there. The maximized map is sized to the
    -- screen by Blizzard, so it stays at scale 1.
    local function place()
        if not canTouch() then
            return
        end
        local f = WorldMapFrame
        local max = maximized()
        local want = max and 1 or db.scale or 1
        local old = f:GetScale()
        if math.abs(old - want) > 0.001 then
            local point, rel, relPoint, x, y = f:GetPoint(1)
            f:SetScale(want)
            if point and f:GetNumPoints() == 1 and x and y then
                f:ClearAllPoints()
                f:SetPoint(point, rel, relPoint, x * old / want, y * old / want)
            end
        end
        if not max and db.unlock and db.pos then
            f:ClearAllPoints()
            f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", db.pos.x / want, db.pos.y / want)
        end
        if handle then
            handle:SetShown(db.unlock and not max)
        end
    end

    -- Leatrix Maps "unlock map frame": drag the windowed map by its title bar.
    -- Our own handle over the title text (Blizzard's TitleContainer isn't
    -- mouse-enabled and runs under the maximize button), shown while unlocked.
    local function makeHandle()
        local border = WorldMapFrame.BorderFrame
        local title = border and border.TitleContainer
        if not title then
            return
        end
        handle = CreateFrame("Frame", nil, border)
        handle:SetPoint("TOPLEFT", title, "TOPLEFT")
        handle:SetPoint("BOTTOMRIGHT", title, "BOTTOMRIGHT", -40, 0) -- clear of maximize/close
        handle:SetFrameLevel(title:GetFrameLevel())
        handle:EnableMouse(true)
        handle:RegisterForDrag("LeftButton")
        handle:SetScript("OnDragStart", function(self)
            if db.unlock and not maximized() and canTouch() then
                self.moving = true
                WorldMapFrame:StartMoving()
            end
        end)
        handle:SetScript("OnDragStop", function(self)
            if not self.moving then
                return
            end
            self.moving = nil
            local f = WorldMapFrame
            f:StopMovingOrSizing()
            f:SetUserPlaced(false) -- we keep the spot; don't let layout-cache fight the panel manager
            local s, left, top = f:GetScale(), f:GetLeft(), f:GetTop()
            if left and top then
                db.pos = { x = left * s, y = top * s }
            end
        end)
        handle:Hide()
    end

    local function setupWorldMap()
        if not WorldMapFrame or M.hooked then
            return
        end
        M.hooked = true
        WorldMapFrame:SetMovable(true)
        WorldMapFrame:SetClampedToScreen(true)
        makeHandle()
        -- The panel manager has anchored the map by the time OnShow runs
        WorldMapFrame:HookScript("OnShow", place)
        -- Maximize / minimize re-anchor the map
        if WorldMapFrame.SynchronizeDisplayState then
            hooksecurefunc(WorldMapFrame, "SynchronizeDisplayState", place)
        end
        -- Another panel opened or closed: the manager lays them all out again
        if UpdateUIPanelPositions then
            hooksecurefunc("UpdateUIPanelPositions", function()
                if WorldMapFrame:IsShown() then
                    place()
                end
            end)
        end
        place()
    end

    local function applyFade()
        pcall(SetCVar, "mapFade", db.noFade and "0" or "1")
    end

    FF.On("FF_READY", function()
        setupWorldMap()
        applyFade()
    end)
    FF.On("PLAYER_REGEN_ENABLED", function()
        if WorldMapFrame and WorldMapFrame:IsProtected() then
            place() -- catch up on anything skipped in combat
        end
    end)

    M.applyFade = applyFade
    M.applyScale = place
    M.setUnlock = function()
        if not db.unlock then
            db.pos = nil -- locked: back to Blizzard's spot
            if WorldMapFrame and WorldMapFrame:IsShown() then
                FF.print("Map locked - it returns to its normal spot next time it opens.")
            end
        end
        place()
    end
end)
