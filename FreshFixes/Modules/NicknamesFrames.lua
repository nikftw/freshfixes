local _, FF = ...
local M = FF.Module("Nicknames")

-- Nicknames on third-party unit frames. Each integration only runs when
-- that addon is loaded.
--   ElvUI : tags [ff:name], [ff:name:veryshort|short|medium|long], [ff:target]
--   Grid2 : status "Fresh Fixes Nickname" (assign it to a text indicator)
--   VuhDo : bar names replaced with nicknames
--   EllesmereUI (EUI) : raid + unit frames, through the provider EUI asks with
--           the unit (EasyNicknameAPI.GetNicknameForUnitForSurface), so the full
--           name is matched. Chains to a real provider if one is installed.
---------------------------------------------------------------------------
-- Grid2. Grid2 creates its statuses from its saved settings while it loads,
-- so ours must exist by then: register the moment Grid2 loads (as RG Aliases
-- does), not when our modules start at login - that was too late, and the
-- indicator stayed empty.
---------------------------------------------------------------------------
local grid2Status, grid2Hooked
local function grid2Name(unit)
    if not unit or not FF.readable(unit) or not UnitExists(unit) then
        return
    end
    return (M.For and M.For(unit, "grid2")) or UnitName(unit)
end

local function hookGrid2()
    local Grid2 = _G.Grid2
    if grid2Hooked or not (Grid2 and Grid2.statusPrototype) then
        return
    end
    grid2Hooked = true
    local KEY = "Fresh Fixes Nickname"
    local status = Grid2.statusPrototype:new(KEY)
    status.IsActive = Grid2.statusLibrary.IsActive
    function status:GetText(unit)
        return grid2Name(unit)
    end
    function status:UNIT_NAME_UPDATE(_, unit)
        self:UpdateIndicators(unit)
    end
    -- roster units only, like Grid2's own name status (older Grid2: any unit)
    function status:OnEnable()
        if self.RegisterRosterUnitEvent then
            self:RegisterRosterUnitEvent("UNIT_NAME_UPDATE")
        else
            self:RegisterEvent("UNIT_NAME_UPDATE")
        end
    end
    function status:OnDisable()
        if self.UnregisterRosterUnitEvent then
            self:UnregisterRosterUnitEvent("UNIT_NAME_UPDATE")
        else
            self:UnregisterEvent("UNIT_NAME_UPDATE")
        end
    end
    Grid2.setupFunc[KEY] = function(baseKey, dbx)
        Grid2:RegisterStatus(status, { "text" }, baseKey, dbx)
        return status
    end
    Grid2:DbSetStatusDefaultValue(KEY, { type = KEY, color1 = { r = 0.4, g = 0.8, b = 1, a = 1 } })
    grid2Status = status
end

-- Only once the Nicknames module was turned on (it's off by default) and
-- its Grid2 option wasn't turned off
local function grid2Wanted()
    local saved = FreshFixesDB or {}
    local modules = saved.core and saved.core.modules
    if not (modules and modules.Nicknames == true) then
        return false
    end
    return not (saved.nicknames and saved.nicknames.grid2 == false)
end

do
    EventUtil.ContinueOnAddOnLoaded("Grid2", function()
        if grid2Wanted() then
            pcall(hookGrid2)
        end
    end)
end

local function refreshGrid2()
    if grid2Status and grid2Status.UpdateAllUnits then
        pcall(grid2Status.UpdateAllUnits, grid2Status)
    end
end

FF.Init("Nicknames", function()
    local readable = FF.readable
    local hooked = {}

    local function nameFor(unit)
        if not unit or not readable(unit) or not UnitExists(unit) then
            return
        end
        return M.For(unit, "elvui") or UnitName(unit)
    end

    -- a secret name (an enemy in combat) goes to ElvUI whole: no string work on it
    local function cut(s, n)
        if not s or not readable(s) then
            return s
        end
        if string.utf8sub then
            return string.utf8sub(s, 1, n)
        end
        return s:sub(1, n)
    end

    ---------------------------------------------------------------------------
    -- ElvUI
    ---------------------------------------------------------------------------
    local LENGTHS = { veryshort = 5, short = 10, medium = 15, long = 20 }

    local function hookElvUI()
        if hooked.elvui or not ElvUI then
            return
        end
        local E = unpack(ElvUI)
        if not (E and E.AddTag) then
            return
        end
        hooked.elvui = true
        local events = "UNIT_NAME_UPDATE INSTANCE_ENCOUNTER_ENGAGE_UNIT"
        E:AddTag("ff:name", events, function(unit)
            return nameFor(unit)
        end)
        for len, n in pairs(LENGTHS) do
            E:AddTag("ff:name:" .. len, events, function(unit)
                return cut(nameFor(unit), n)
            end)
        end
        E:AddTag("ff:target", "UNIT_TARGET", function(unit)
            return nameFor(unit .. "target")
        end)
        if E.AddTagInfo then
            local cat = "Fresh Fixes"
            pcall(E.AddTagInfo, E, "ff:name", cat, "Nickname, or the unit's name")
            for len, n in pairs(LENGTHS) do
                pcall(E.AddTagInfo, E, "ff:name:" .. len, cat, ("Nickname, max %d letters"):format(n))
            end
            pcall(E.AddTagInfo, E, "ff:target", cat, "Target's nickname")
        end
    end

    local function refreshElvUI()
        local oUF = ElvUF or (ElvUI and ElvUI[1] and ElvUI[1].oUF)
        if hooked.elvui and oUF and oUF.Tags and oUF.Tags.RefreshMethods then
            pcall(oUF.Tags.RefreshMethods, oUF.Tags, "ff:name")
            pcall(oUF.Tags.RefreshMethods, oUF.Tags, "ff:target")
            for len in pairs(LENGTHS) do
                pcall(oUF.Tags.RefreshMethods, oUF.Tags, "ff:name:" .. len)
            end
        end
    end

    ---------------------------------------------------------------------------
    -- VuhDo
    ---------------------------------------------------------------------------
    -- VuhDo writes a bar's name text in VUHDO_customizeText(button). Right
    -- after it, swap the character's name in that text (class, tags, life and
    -- aggro markers around it are kept). Names VuhDo cut short (Max chars)
    -- or made secret are left alone.
    local function swap(txt, old, new)
        local s, e = txt:find(old, 1, true)
        if s then
            return txt:sub(1, s - 1) .. new .. txt:sub(e + 1)
        end
    end

    local function nickVuhDoText(fs, real, full, nick)
        local txt = fs and fs.GetText and fs:GetText()
        if type(txt) ~= "string" or not readable(txt) or txt == "" then
            return
        end
        local new = (full and swap(txt, full, nick)) or swap(txt, real, nick)
        if new and new ~= txt then
            fs:SetText(new)
        end
    end

    local function hookVuhDo()
        if hooked.vuhdo or not (VUHDO_customizeText and VUHDO_getHealthBar and VUHDO_getBarText) then
            return
        end
        hooked.vuhdo = true
        hooksecurefunc("VUHDO_customizeText", function(button)
            local unit = button and button.GetAttribute and button:GetAttribute("unit")
            if VUHDO_getDisplayUnit then -- vehicles: VuhDo shows the pet unit
                local ok, shown = pcall(VUHDO_getDisplayUnit, button)
                unit = ok and shown or unit
            end
            local nick = type(unit) == "string" and M.For(unit, "vuhdo")
            if not nick then
                return
            end
            local real, surname = UnitName(unit)
            if type(real) ~= "string" or not readable(real) or real == "" then
                return
            end
            -- "Name-Surname" when VuhDo's name suffix option is on
            local sep = VUHDO_NAME_SUFFIX_SEPARATOR
            local full = type(surname) == "string" and readable(surname) and surname ~= ""
                and type(sep) == "string" and (real .. sep .. surname) or nil
            local bar = VUHDO_getHealthBar(button, 1)
            if not bar then
                return
            end
            nickVuhDoText(VUHDO_getBarText(bar), real, full, nick)
            if VUHDO_getBarTextSolo then
                nickVuhDoText(VUHDO_getBarTextSolo(bar), real, full, nick)
            end
        end)
    end

    local function refreshVuhDo()
        if hooked.vuhdo and VUHDO_updateAllRaidBars then
            pcall(VUHDO_updateAllRaidBars)
        end
    end

    ---------------------------------------------------------------------------
    -- EllesmereUI
    ---------------------------------------------------------------------------
    local euiCallbacks = {} -- EUI's name refreshers
    local function ellesmereLoaded()
        return C_AddOns.IsAddOnLoaded("EllesmereUIRaidFrames") or C_AddOns.IsAddOnLoaded("EllesmereUIUnitFrames")
    end

    local function hookEllesmere()
        if hooked.ellesmere or not ellesmereLoaded() then
            return
        end
        hooked.ellesmere = true
        local api = EasyNicknameAPI or {}
        EasyNicknameAPI = api
        -- returns nick, true when we have one; otherwise EUI carries on as normal
        local previous = api.GetNicknameForUnitForSurface
        api.GetNicknameForUnitForSurface = function(unit, surface)
            local nick = M.For(unit, "ellesmere")
            if nick then
                return nick, true
            end
            if previous then
                return previous(unit, surface)
            end
            return nil, false
        end
        if not api.RegisterCallback then
            api.RegisterCallback = function(_, fn, owner) -- EUI: "SurfaceNicknamesChanged"
                euiCallbacks[owner or fn] = fn
            end
        end
    end

    -- EUI only registers its "SurfaceNicknamesChanged" callback when the
    -- MethodInternal add-on loads, so also run the name refreshers its
    -- raid / unit frame modules give their nickname providers (module tables
    -- are in EllesmereUI._ModuleNS; they only repaint the name text).
    local function refreshEllesmere()
        for _, fn in pairs(euiCallbacks) do
            pcall(fn)
        end
        local mods = EllesmereUI and type(EllesmereUI._ModuleNS) == "table" and EllesmereUI._ModuleNS
        if not (hooked.ellesmere and mods) then
            return
        end
        for _, ns in pairs(mods) do
            if type(ns) == "table" then
                if type(ns.RefreshAllNames) == "function" then
                    pcall(ns.RefreshAllNames)
                end
                if type(ns.RefreshAllUnitNames) == "function" then
                    pcall(ns.RefreshAllUnitNames)
                end
            end
        end
    end

    ---------------------------------------------------------------------------
    local function hookAll()
        local db = M.db or {}
        if db.elvui ~= false then
            pcall(hookElvUI)
        end
        if db.grid2 ~= false then
            pcall(hookGrid2)
        end
        if db.vuhdo ~= false then
            pcall(hookVuhDo)
        end
        if db.ellesmere ~= false then
            pcall(hookEllesmere)
        end
    end

    -- The list and the switches as one string, to tell a real change from a
    -- roster update (the add-ons repaint names on roster changes themselves).
    local lastSeen
    local function signature()
        local db = M.db or {}
        local out = {}
        for key, nick in pairs(db.map or {}) do
            out[#out + 1] = key .. "=" .. nick
        end
        table.sort(out)
        for _, k in ipairs({ "elvui", "grid2", "vuhdo", "ellesmere" }) do
            out[#out + 1] = k .. tostring(db[k])
        end
        return table.concat(out, "\n")
    end

    -- Called by Nicknames.lua when the list or a setting may have changed.
    M.RefreshAddons = function()
        hookAll() -- an integration switched on since login (EUI applies live)
        local now = signature()
        if now == lastSeen then
            return
        end
        lastSeen = now
        refreshElvUI()
        refreshGrid2()
        refreshVuhDo()
        refreshEllesmere()
    end

    FF.On("FF_READY", hookAll)
    FF.On("ADDON_LOADED", function(_, name)
        if name == "ElvUI" or name == "Grid2" or name == "VuhDo"
            or name == "EllesmereUIRaidFrames" or name == "EllesmereUIUnitFrames" then
            hookAll()
        end
    end)
end)
