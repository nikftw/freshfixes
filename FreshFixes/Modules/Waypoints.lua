local _, FF = ...
local M = FF.Module("Waypoints")

-- Built-in waypoint (no other addon needed). Follows RestedXP's guide arrow
-- (the current step's "goto"), places Blizzard's map waypoint there and
-- super-tracks it. The game then gives us an on-screen navigation frame
-- at that spot; we draw a map pin on it with the distance, and an arrow around the screen edge while it is off screen.
-- Also: /ff way [zone] <x> <y> [name] for a manual waypoint.
FF.Init("Waypoints", function()
    local readable = FF.readable
    local MEDIA = FF.MEDIA
    local db = FF.DB("waypoints", {
        enabled = true, marker = true, markerSize = 28, distance = true, eta = false, textSize = 12,
        arrow = true, arrowSize = 40, edge = 38, hideBlizzard = true, fadeNear = true, arrive = 5,
    })

    local current       -- { mapID, x, y, name, source = "rxp" | "manual" }
    local ticker, frame
    local placing       -- our own SetUserWaypoint is running
    local ownPin        -- the player put a map pin where ours was: leave it alone
    local dismissed     -- guide step the player cleared: wait for the next one

    ---------------------------------------------------------------------------
    -- Waypoint placement (Blizzard user waypoint + super tracking)
    ---------------------------------------------------------------------------
    local function setWaypoint(mapID, x, y, name, source)
        if not (mapID and x and y) or x < 0 or x > 100 or y < 0 or y > 100 then
            return false
        end
        local okMap, can = pcall(C_Map.CanSetUserWaypointOnMap, mapID)
        if not (okMap and can) then
            return false
        end
        local point = UiMapPoint and UiMapPoint.CreateFromCoordinates(mapID, x / 100, y / 100)
            or { uiMapID = mapID, position = CreateVector2D(x / 100, y / 100) }
        placing = true
        local ok, wasSet = pcall(C_Map.SetUserWaypoint, point)
        placing = nil
        if not ok or wasSet == false then
            return false
        end
        ownPin = nil
        pcall(C_SuperTrack.SetSuperTrackedUserWaypoint, true)
        current = { mapID = mapID, x = x, y = y, name = name, source = source }
        M.Watch(true)
        M.Show()
        return true
    end

    local function clearWaypoint()
        if not current then
            return
        end
        current = nil
        M.Watch(false)
        pcall(C_Map.ClearUserWaypoint)
        if frame then
            frame:Hide()
        end
    end
    M.Set, M.Clear = setWaypoint, clearWaypoint

    local function same(p, mapID, x, y)
        return p and p.mapID == mapID and math.abs(p.x - x) < 0.05 and math.abs(p.y - y) < 0.05
    end

    ---------------------------------------------------------------------------
    -- RestedXP guide arrow
    ---------------------------------------------------------------------------
    local function arrowElement()
        local af = _G.RXPG_ARROW
        if not af or not af:IsShown() then
            return
        end
        local el = af.element
        if type(el) == "table" and tonumber(el.zone) and tonumber(el.x) and tonumber(el.y) then
            return el
        end
    end

    local function tick()
        if not db.enabled or (current and current.source == "manual") then
            return
        end
        if ownPin then
            if C_Map.HasUserWaypoint() then
                return
            end
            ownPin = nil
        end
        local el = arrowElement()
        if not el then
            if current and current.source == "rxp" then
                clearWaypoint()
            end
            return
        end
        local mapID, x, y = tonumber(el.zone), tonumber(el.x), tonumber(el.y)
        if same(current, mapID, x, y) or same(dismissed, mapID, x, y) then
            return
        end
        dismissed = nil
        if not setWaypoint(mapID, x, y, nil, "rxp") then
            clearWaypoint() -- not the finished step's marker
        end
    end

    -- Poll the guide arrow only while it's on screen
    local hookedArrow
    local function start()
        if ticker then
            ticker:Cancel()
            ticker = nil
        end
        local arrow = _G.RXPG_ARROW
        if db.enabled and arrow then
            if not hookedArrow then
                hookedArrow = true
                arrow:HookScript("OnShow", function()
                    start()
                end)
                arrow:HookScript("OnHide", function()
                    start()
                end)
            end
            if arrow:IsShown() then
                ticker = C_Timer.NewTicker(1, tick)
            end
            tick()
        elseif not db.enabled and current and current.source == "rxp" then
            clearWaypoint()
        end
    end

    ---------------------------------------------------------------------------
    -- On-screen marker and edge arrow
    ---------------------------------------------------------------------------
    local function colour()
        local c = db.color or { r = 1, g = 0.82, b = 0.2 }
        return c.r, c.g, c.b
    end

    local function navFrame()
        return C_Navigation.GetFrame()
    end

    local function yards()
        local d = C_Navigation.GetDistance()
        if readable(d) and type(d) == "number" and d > 0 then
            return d
        end
    end

    -- Blizzard's own marker: hidden while ours is up, given back afterwards.
    -- SuperTrackedFrame is a plain (unprotected) frame; we only Hide it and
    -- hand it back the way its own code does (shown while a navigation frame
    -- exists), so its event handling and state are left alone.
    local hidBlizzard
    local function hideBlizzard()
        local st = _G.SuperTrackedFrame
        if not st then
            return
        end
        if db.hideBlizzard and current and frame and frame:IsShown() and (db.marker or db.arrow) then
            if st:IsShown() then
                st:Hide()
                hidBlizzard = true
            end
        elseif hidBlizzard then
            hidBlizzard = nil
            st:SetShown(C_Navigation.GetFrame() ~= nil)
        end
    end

    -- "120 yd  ·  45s": ETA from your current speed (mounts and buffs
    -- included); left out while you're standing still
    local function distText(dist)
        if not dist then
            return
        end
        local parts = {}
        if db.distance then
            parts[1] = ("%d yd"):format(math.floor(dist))
        end
        if db.eta then
            local speed = GetUnitSpeed("player")
            if readable(speed) and type(speed) == "number" and speed > 0 then
                local t = math.floor(dist / speed + 0.5)
                parts[#parts + 1] = t >= 60 and ("%dm %02ds"):format(math.floor(t / 60), t % 60) or (t .. "s")
            end
        end
        return #parts > 0 and table.concat(parts, "  ·  ") or nil
    end

    -- edge arrow pointing at angle ang (radians, 0 = right)
    local function drawArrow(self, ang, dist, r, g, b)
        local w, h = UIParent:GetSize()
        local rx, ry = w * db.edge / 100, h * db.edge / 100
        self.arrow:ClearAllPoints()
        self.arrow:SetPoint("CENTER", UIParent, "CENTER", math.cos(ang) * rx, math.sin(ang) * ry)
        self.arrow:SetSize(db.arrowSize, db.arrowSize)
        self.arrow.tex:SetRotation(ang - math.pi / 2)
        self.arrow.edge:SetRotation(ang - math.pi / 2)
        self.arrow.tex:SetVertexColor(r, g, b)
        M.Label(self.arrow, distText(dist))
        self.arrow:Show()
    end

    -- map pin standing on the spot nx, ny (UIParent units)
    local function drawPin(self, nx, ny, dist, name, r, g, b)
        local p = self.pin
        p:ClearAllPoints()
        p:SetPoint("BOTTOM", UIParent, "BOTTOMLEFT", nx, ny)
        local sz = db.markerSize
        p.tex:SetSize(sz, sz)
        p.edge:SetSize(sz, sz)
        p.beam:SetSize(sz * 0.5, sz * 2)
        p.glow:SetSize(sz * 1.6, sz * 0.6)
        p.tex:SetVertexColor(r, g, b)
        p.beam:SetVertexColor(r, g, b, 0.7)
        p.glow:SetVertexColor(r, g, b)
        p.name:SetText(name or "")
        M.Label(p, distText(dist))
        local a = 1
        if db.fadeNear and dist and dist < 40 then
            a = 0.35 + 0.65 * (dist - db.arrive) / math.max(1, 40 - db.arrive)
        end
        p:SetAlpha(a)
        p:Show()
    end

    -- Settings page Preview: a sample pin on screen and a sample edge arrow,
    -- each only if turned on. Never placed on the map or super-tracked.
    local preview
    local function drawPreview(self)
        local r, g, b = colour()
        local w, h = UIParent:GetSize()
        self.pin:SetShown(db.marker)
        if db.marker then
            drawPin(self, w * 0.18, h * 0.55, 120, "Sample waypoint", r, g, b)
        end
        self.arrow:SetShown(db.arrow)
        if db.arrow then
            drawArrow(self, math.rad(25), 340, r, g, b)
        end
    end

    local function update(self)
        if preview then
            drawPreview(self)
            return
        end
        local nav = current and navFrame()
        if not nav then
            self.pin:Hide()
            self.arrow:Hide()
            return
        end
        local nx, ny = nav:GetCenter()
        -- same test as Blizzard's marker: no screen position, nothing to draw
        if not nx or not C_Navigation.HasValidScreenPosition() then
            self.pin:Hide()
            self.arrow:Hide()
            return
        end
        -- navigation frame centre in UIParent units
        local scale = nav:GetEffectiveScale() / UIParent:GetEffectiveScale()
        nx, ny = nx * scale, ny * scale
        local w, h = UIParent:GetSize()
        local dist = yards()
        local near = dist and dist <= db.arrive
        local margin = math.min(w, h) * 0.06
        -- the game pins the navigation frame to the screen edge when the spot
        -- is off screen (or behind the camera) and says so
        local clamped = C_Navigation.WasClampedToScreen()
            or nx < margin or nx > w - margin or ny < margin or ny > h - margin

        local r, g, b = colour()
        if near then
            self.pin:Hide()
            self.arrow:Hide()
            return
        end
        if clamped and db.arrow then
            self.pin:Hide()
            drawArrow(self, math.atan2(ny - h / 2, nx - w / 2), dist, r, g, b)
        elseif not clamped and db.marker then
            self.arrow:Hide()
            drawPin(self, nx, ny, dist, current.name, r, g, b)
        else
            self.pin:Hide()
            self.arrow:Hide()
        end
    end

    local function build()
        frame = CreateFrame("Frame", nil, UIParent)
        frame:SetAllPoints(UIParent)
        frame:SetFrameStrata("BACKGROUND")

        -- distance in a small dark pill
        local function label(parent)
            local bg = parent:CreateTexture(nil, "BORDER")
            bg:SetColorTexture(0, 0, 0, 0.6)
            parent.pill = bg
            parent.dist = parent:CreateFontString(nil, "OVERLAY")
            bg:SetPoint("TOPLEFT", parent.dist, "TOPLEFT", -4, 2)
            bg:SetPoint("BOTTOMRIGHT", parent.dist, "BOTTOMRIGHT", 4, -2)
        end

        -- pin: ground glow + light beam, outlined pin above them
        local pin = CreateFrame("Frame", nil, frame)
        pin:SetSize(200, 80)
        pin.glow = pin:CreateTexture(nil, "BACKGROUND")
        pin.glow:SetTexture(MEDIA .. "glow")
        pin.glow:SetBlendMode("ADD")
        pin.glow:SetPoint("CENTER", pin, "BOTTOM", 0, 0)
        pin.beam = pin:CreateTexture(nil, "BACKGROUND", nil, 1)
        pin.beam:SetTexture(MEDIA .. "beam")
        pin.beam:SetBlendMode("ADD")
        pin.beam:SetPoint("BOTTOM", 0, 0)
        pin.edge = pin:CreateTexture(nil, "ARTWORK")
        pin.edge:SetTexture(MEDIA .. "pin_edge")
        pin.edge:SetVertexColor(0, 0, 0, 0.85)
        pin.edge:SetPoint("BOTTOM", pin.beam, "TOP", 0, -4)
        pin.tex = pin:CreateTexture(nil, "ARTWORK", nil, 1)
        pin.tex:SetTexture(MEDIA .. "pin")
        pin.tex:SetPoint("CENTER", pin.edge)
        label(pin)
        pin.dist:SetPoint("BOTTOM", pin.tex, "TOP", 0, 4)
        pin.name = pin:CreateFontString(nil, "OVERLAY")
        pin.name:SetPoint("BOTTOM", pin.dist, "TOP", 0, 5)
        pin.name:SetWidth(260)
        pin.name:SetWordWrap(true)
        local pulse = pin:CreateAnimationGroup()
        pulse:SetLooping("BOUNCE")
        local a = pulse:CreateAnimation("Alpha")
        a:SetTarget(pin.glow)
        a:SetFromAlpha(0.9)
        a:SetToAlpha(0.35)
        a:SetDuration(1.1)
        a:SetSmoothing("IN_OUT")
        pulse:Play()
        frame.pin = pin

        local arrow = CreateFrame("Frame", nil, frame)
        arrow.edge = arrow:CreateTexture(nil, "ARTWORK")
        arrow.edge:SetAllPoints()
        arrow.edge:SetTexture(MEDIA .. "arrow_edge")
        arrow.edge:SetVertexColor(0, 0, 0, 0.85)
        arrow.tex = arrow:CreateTexture(nil, "ARTWORK", nil, 1)
        arrow.tex:SetAllPoints()
        arrow.tex:SetTexture(MEDIA .. "arrow")
        label(arrow)
        arrow.dist:SetPoint("TOP", arrow, "BOTTOM", 0, -4)
        frame.arrow = arrow

        local acc = 0
        frame:SetScript("OnUpdate", function(self, dt)
            acc = acc + dt
            if acc >= 0.02 then
                acc = 0
                update(self)
            end
        end)
        frame:SetScript("OnShow", hideBlizzard)
        frame:SetScript("OnHide", hideBlizzard)
        if _G.SuperTrackedFrame then
            hooksecurefunc(SuperTrackedFrame, "Show", hideBlizzard)
            hooksecurefunc(SuperTrackedFrame, "SetShown", hideBlizzard)
        end
    end

    function M.Label(p, text)
        p.dist:SetText(text or "")
        p.pill:SetShown(text ~= nil)
    end

    function M.Style()
        if not frame then
            return
        end
        local fs = db.textSize
        frame.pin.name:SetFont(FF.FONT, fs, "OUTLINE")
        frame.pin.dist:SetFont(FF.FONT, math.max(8, fs - 1), "OUTLINE")
        frame.arrow.dist:SetFont(FF.FONT, math.max(8, fs - 1), "OUTLINE")
        hideBlizzard()
    end

    function M.Show()
        if not frame then
            build()
        end
        M.Style()
        frame:Show()
    end

    do
        local timer
        local function stopPreview()
            if timer then
                timer:Cancel()
                timer = nil
            end
            preview = nil
            if frame then -- back to the real waypoint, if one is placed and tracked
                frame:SetShown(current ~= nil and M.Tracked())
            end
            FF.print("Waypoint preview cleared.")
        end
        function M.Preview()
            if preview then
                stopPreview()
                return
            end
            if not (db.marker or db.arrow) then
                FF.print("Waypoints: nothing to preview - turn on the marker or the edge arrow.")
                return
            end
            preview = true
            M.Show()
            timer = C_Timer.NewTimer(30, stopPreview)
            FF.print("Waypoint preview for 30s (sample marker and edge arrow), press Preview again to hide.")
        end
    end

    -- Someone else (map click, quest tracking) took over the super tracking
    -- (your corpse outranks a waypoint: the game then points at the corpse)
    function M.Tracked()
        return C_SuperTrack.IsSuperTrackingUserWaypoint()
            and C_SuperTrack.GetHighestPrioritySuperTrackingType() == Enum.SuperTrackingType.UserWaypoint
    end
    local function trackingChanged()
        if current and not M.Tracked() then
            if frame then
                frame:Hide()
            end
        elseif current and frame then
            frame:Show()
        end
    end
    local function waypointChanged()
        if placing or not current then
            return
        end
        local p = C_Map.GetUserWaypoint()
        local gone = not C_Map.HasUserWaypoint()
        if gone or (p and not same(current, p.uiMapID, p.position.x * 100, p.position.y * 100)) then
            -- the player removed it, or put a pin of their own instead
            if gone and current.source == "rxp" then
                dismissed = current
            end
            ownPin = not gone or nil
            current = nil
            M.Watch(false)
            if frame then
                frame:Hide()
            end
        end
    end
    -- Arrived at a /ff way point: drop it and go back to following the guide
    -- (otherwise the manual point would block the guide until 'way clear')
    local function arrived(_, isWaypoint)
        if not isWaypoint and current and current.source == "manual" then
            clearWaypoint()
            start()
        end
    end
    -- only while one of our waypoints is placed
    function M.Watch(on)
        FF.Listen("SUPER_TRACKING_CHANGED", trackingChanged, on)
        FF.Listen("USER_WAYPOINT_UPDATED", waypointChanged, on)
        FF.Listen("NAVIGATION_DESTINATION_REACHED", arrived, on)
    end

    FF.On("FF_READY", function()
        C_Timer.After(3, start) -- RXP builds its arrow after login
    end)
    FF.On("ADDON_LOADED", function(_, name)
        if name == "RXPGuides" then
            C_Timer.After(2, start)
        end
    end)

    ---------------------------------------------------------------------------
    -- /ff way
    ---------------------------------------------------------------------------
    -- TomTom-style: [zone name | #mapID] x y [description], "x, y" and
    -- "x,y" accepted, and a pasted "/way ..." line works too. /way itself is
    -- left to TomTom (or whichever addon owns it).
    local TYPE_RANK = { [3] = 1, [2] = 2, [4] = 3, [6] = 4, [5] = 5, [1] = 6 } -- zone, continent, dungeon, orphan, micro, world
    local mapIndex
    local function norm(s)
        return (s:lower():gsub("[%s%p]", ""))
    end
    -- every map name this client knows, built on first use
    local function maps()
        if mapIndex then
            return mapIndex
        end
        mapIndex = {}
        for id = 1, 5000 do
            local info = C_Map.GetMapInfo(id)
            local name = info and info.name
            if readable(name) and type(name) == "string" then
                local key, rank = norm(name), TYPE_RANK[info.mapType] or 9
                local cur = mapIndex[key]
                if key ~= "" and (not cur or rank < cur.rank) then
                    mapIndex[key] = { id = id, rank = rank, key = key }
                end
            end
        end
        return mapIndex
    end
    local function findMap(text)
        local id = tonumber(text:match("^#(%d+)$"))
        if id then
            return id
        end
        local key = norm(text)
        if key == "" then
            return
        end
        local index = maps()
        if index[key] then
            return index[key].id
        end
        -- partial name ("orgri", "stranglethorn"): best map type, then shortest name
        local best
        for k, e in pairs(index) do
            if k:find(key, 1, true) and (not best or e.rank < best.rank
                or (e.rank == best.rank and #k < #best.key)) then
                best = e
            end
        end
        return best and best.id
    end
    local function coord(s)
        local v = s and (s:match("^%d+%.?%d*$") or s:match("^%.%d+$")) and tonumber(s)
        if v and v <= 100 then
            return v
        end
    end
    local function parseWay(text)
        text = text:gsub("^%s*/[Ww][Aa][Yy]%s+", "")
        local t = {}
        for w in text:gsub(",", " "):gmatch("%S+") do
            t[#t + 1] = w
        end
        for i = 1, #t - 1 do
            local x, y = coord(t[i]), coord(t[i + 1])
            if x and y then
                return x, y, i > 1 and table.concat(t, " ", 1, i - 1) or nil,
                    i + 2 <= #t and table.concat(t, " ", i + 2) or nil
            end
        end
    end

    FF.Command("way", function(rest)
        local word = rest:lower()
        if word == "" or word:find("^clear") or word:find("^reset") or word:find("^remove") then
            clearWaypoint()
            dismissed, ownPin = nil, nil
            start()
            return
        end
        local x, y, zone, name = parseWay(rest)
        if not x then
            FF.print("Usage: /ff way [zone] <x> <y> [name]  or  /ff way clear")
            return
        end
        local mapID
        if zone then
            mapID = findMap(zone)
            if not mapID then
                FF.print("Unknown zone: " .. zone)
                return
            end
        else
            mapID = C_Map.GetBestMapForUnit("player")
        end
        if not (mapID and setWaypoint(mapID, x, y, name, "manual")) then
            FF.print("Can't place a waypoint on this map.")
        end
    end, "waypoint: 'way [zone] <x> <y> [name]' (TomTom style), 'way clear' back to the guide")

    ---------------------------------------------------------------------------
    -- Settings
    ---------------------------------------------------------------------------

    FF.Settings("Waypoints", function(L)
        L:Desc("Built-in waypoint: follows RestedXP's guide arrow and pins the current step in the world, with an arrow at the screen edge when it's off screen. /ff way [zone] <x> <y> places one by hand (TomTom-style).")
        local status = L:Custom(26, function(f)
            f.text = FF.Text(f, "small")
            f.text:SetPoint("TOPLEFT", 12, -2)
            f.text:SetJustifyH("LEFT")
        end)
        L:Track({
            Refresh = function()
                local rxp = _G.RXPG_ARROW ~= nil
                status.text:SetText("RestedXP guides: " .. (rxp and (FF.Hex(FF.C.good) .. "found|r")
                    or (FF.Hex(FF.C.muted) .. "not loaded - manual waypoints only|r")))
            end,
        })
        L:Header("Guide")
        L:Toggle("Follow the RestedXP guide", db, "enabled", { onChange = start })
        L:Buttons({
            { "Point at the current step", function()
                if not (db.enabled and arrowElement()) then
                    FF.print(db.enabled and "No RestedXP guide step to point at right now."
                        or "Turn on Follow the RestedXP guide first.")
                    return
                end
                dismissed, ownPin = nil, nil
                clearWaypoint() -- re-placed (and super-tracked again) by start()
                start()
            end },
            { "Clear waypoint", function()
                if current and current.source == "rxp" then
                    dismissed = current
                end
                clearWaypoint()
            end, "The guide's marker comes back at its next step" },
        })

        L:Header("Marker")
        L:Toggle("Show the marker in the world", db, "marker", { onChange = M.Style })
        local mk = function() return db.marker end
        L:Slider("Marker size", db, "markerSize", 12, 64, 1, { dep = mk, indent = 12 })
        L:Toggle("Fade when getting close", db, "fadeNear", { dep = mk, indent = 12 })
        L:Toggle("Show distance", db, "distance")
        L:Toggle("Show ETA", db, "eta", { tip = "Time to arrive at your current speed (hidden while standing still)" })
        L:Slider("Text size", db, "textSize", 8, 20, 1, { onChange = M.Style })
        L:Slider("Hide when within", db, "arrive", 0, 30, 1, { fmt = function(v) return v .. " yd" end })
        L:Color("Colour", db, "color", { r = 1, g = 0.82, b = 0.2 })

        L:Header("Off-screen arrow")
        L:Toggle("Edge arrow when off screen", db, "arrow", { onChange = M.Style })
        local ar = function() return db.arrow end
        L:Slider("Arrow size", db, "arrowSize", 20, 80, 2, { dep = ar, indent = 12 })
        L:Slider("Distance from centre", db, "edge", 15, 48, 1, { dep = ar, indent = 12, fmt = function(v) return v .. "%" end })

        L:Header("Blizzard")
        L:Toggle("Hide Blizzard's own waypoint marker", db, "hideBlizzard", { onChange = M.Style,
            tip = "While a Fresh Fixes waypoint is shown" })
    end)
end)
