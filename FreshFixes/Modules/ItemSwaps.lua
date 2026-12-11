local _, FF = ...
local M = FF.Module("ItemSwaps")

-- Bars mirroring your weapon, trinket and boot slots. Click a slot to open a
-- picker of what's in your bags for it; pick one to equip it. Right-click uses
-- the item. Swaps chosen in combat are queued and done the moment combat ends,
-- except for pinned weapons, which have secure buttons that work mid-fight.
-- From Jolite's Item Swaps addon (EasyTrinketBar), whose settings carry over.
-- Rules are in ItemSwapsRules.lua, the settings page in ItemSwapsPage.lua.
FF.Init("ItemSwaps", function()
    -- Switched over from the Item Swaps addon: its settings are copied, and
    -- these bars stay off while it still runs so there are never two sets.
    local saved = FF.DB("itemswaps")
    if C_AddOns.IsAddOnLoaded("EasyTrinketBar") then
        local function copy(v)
            if type(v) ~= "table" then return v end
            local c = {}
            for k, x in pairs(v) do c[k] = copy(x) end
            return c
        end
        local function take()
            if type(EasyTrinketBarDB) == "table" then saved._data = copy(EasyTrinketBarDB) end
        end
        local function switch(keep)
            if not keep then take() end
            C_AddOns.DisableAddOn("EasyTrinketBar")
            ReloadUI()
        end
        M.standalone = true
        FF.Settings("ItemSwaps", function(L)
            L:Header("The Item Swaps addon is still on")
            L:Desc("Turn it off and Fresh Fixes takes over with the same settings.")
            local buttons = { { "Switch over", function() switch() end,
                "Copies every profile, position, rule and setting, turns the old addon off and reloads the UI" } }
            if saved._data then
                buttons[2] = { "Keep Fresh Fixes' settings", function() switch(true) end,
                    "Turns the old addon off and goes on with the settings Fresh Fixes already has" }
            end
            L:Buttons(buttons)
        end)
        return
    end
    saved._data = saved._data or {}
    local SLOTS    = { 16, 17, 18, 13, 14, 8 }  -- in bar order
    local TRINKETS = { 13, 14 }
    local SLOT = {
        [16] = { name = "Main hand", inv = "MainHandSlot",      bar = "WEAPONS",  weapon = true },
        [17] = { name = "Off hand",  inv = "SecondaryHandSlot", bar = "WEAPONS",  weapon = true },
        [18] = { name = "Ranged",    inv = "RangedSlot",        bar = "WEAPONS",  weapon = true },
        [13] = { name = "Trinket 1", inv = "Trinket0Slot",      bar = "TRINKETS", trinket = true },
        [14] = { name = "Trinket 2", inv = "Trinket1Slot",      bar = "TRINKETS", trinket = true },
        [8]  = { name = "Boots",     inv = "FeetSlot",          bar = "OWN" },
    }
    for _, d in pairs(SLOT) do  -- the empty-slot picture
        local ok, _, tex = pcall(GetInventorySlotInfo, d.inv)
        d.tex = ok and tex or "Interface\\PaperDoll\\UI-PaperDoll-Slot-Ranged"
    end
    local DEFAULTS = {
        size     = 45,          -- button size (px)
        spacing  = 1,           -- gap between buttons
        vertical = false,       -- stack the two slots vertically
        flyout   = "UP",        -- picker direction: UP / DOWN / LEFT / RIGHT
        clickMode = "swap",     -- "swap": left = pick, right = use | "use": left = use, right = pick
        alpha    = 1,           -- bar opacity
        cdText   = true,        -- cooldown countdown numbers
        procs    = true,        -- show proc buff duration, then its internal cooldown
        desat    = true,        -- grey out the icon while it's on cooldown
        hoverOpen = false,      -- open the trinket picker just by hovering a slot
        hoverClose = 0.2,       -- Hover open: seconds before the picker closes once the mouse leaves
        noTooltip = true,       -- no item tooltip when hovering the bar or picker
        minimapHide  = false,   -- hide the minimap button
        minimapAngle = 220,     -- where it sits around the minimap, in degrees
        showMode = "always",    -- "always" or "combat" (bar only shown in combat)
        oocAlpha = 1,           -- out-of-combat fade, as a share of Opacity
        autoSwap = true,        -- swap on-use trinkets out while on cooldown
        cdMain13 = nil,         -- auto-swap pair per slot (itemIDs): Main and Secondary
        cdAlt13  = nil,
        cdMain14 = nil,
        cdAlt14  = nil,
        blacklist = {},         -- [itemID] = true: hidden from the picker and trinket dropdowns
        font     = "Game Font", -- cooldown text font (built-in or LibSharedMedia name)
        outline  = "SLUG",      -- NONE / OUTLINE / THICK / SLUG
        fontSize = 14,          -- cooldown text size, 8-30
        swipeColor = { r = 0, g = 0, b = 0, a = 0.8 }, -- cooldown swipe
        borderSize  = 1,        -- px, 0-6
        borderColor = { r = 0, g = 0, b = 0, a = 1 },
        zoom     = 8,           -- icon crop in % per edge, 0-30
        carrot   = 13,          -- false | 13 | 14: slot to put Carrot on a Stick in while mounted
        rose     = 14,          -- false | 13 | 14: slot for The Desert Rose while mounted in desert zones
        slots    = {},          -- [slot] = { on, bar, own, ...settings just for that slot }
        pins     = {},          -- [weapon slot] = { itemID, ... }: combat swap buttons
        where    = {},          -- where the bars don't show (FF.ShowsHere)
        barPos   = {},          -- [bar] = position, for every bar but the trinket one (pos)
        classWindow = false,    -- tint the options window with your class color
        locked   = true,
        pos      = nil,         -- { point, relPoint, x, y }; nil = DefaultPos()
    }

    -------------------------------------------------------------------------------
    --  Profiles
    --  FreshFixesDB.itemswaps._data = {   ("_": never part of a Fresh Fixes profile)
    --      profiles = { [name] = settings },        -- every key in DEFAULTS
    --      chars    = { ["Name-Realm"] = state },   -- state.profile = profile in use,
    --                                               -- plus the per-character keys below
    --      rules    = { ["Name-Realm"] = {...} },   -- Advanced rules (ItemSwapsRules.lua)
    --  }
    --  Each character starts on its own profile, named after it. Several
    --  characters can share one by picking it in the options window.
    -------------------------------------------------------------------------------
    -- What's in your bags and on you right now belongs to the character, never
    -- to a (possibly shared) profile: reads and writes of these keys on db go to
    -- the character's state instead.
    local CHAR_KEYS = { carrotSwap = true, roseSwap = true, lastWorn = true, lastOff = true, offDue = true }
    local root, me, charState

    local function DeepCopy(v)
        if type(v) ~= "table" then return v end
        local t = {}
        for k, x in pairs(v) do t[k] = DeepCopy(x) end
        return t
    end

    -- Your full name, e.g. "Jolite Two" (first name + surname on WoW Forever).
    local function CharKey()
        local first, surname = (UnitNameUnmodified or UnitName)("player")
        first = first or "?"
        if type(surname) == "string" and surname ~= "" then
            local sep = Constants and Constants.CharacterNameSeparatorConsts
                and Constants.CharacterNameSeparatorConsts.CHARACTERNAME_SURNAME_SEPARATOR or " "
            return first .. sep .. surname
        end
        return first
    end
    -- What CharKey used to be: "Name-Realm". Renamed to the full name on load.
    local function OldCharKey()
        return (UnitName("player") or "?") .. "-" .. ((GetRealmName and GetRealmName()) or "")
    end

    -- Fill in missing settings and run the old upgrades on a profile table.
    local function UpgradeProfile(p)
        for k, v in pairs(DEFAULTS) do
            if p[k] == nil then p[k] = DeepCopy(v) end
        end
        -- v2: left-click opens the picker by default.
        if (p.v or 1) < 2 then p.clickMode = "swap"; p.v = 2 end
        -- v3: cooldown text defaults to the game font.
        if p.v < 3 then p.font = "Game Font"; p.v = 3 end
        p.autoMain, p.backup13, p.backup14 = nil, nil, nil  -- old auto-swap settings
        -- Slots: the trinkets start on and the rest off, as it was before.
        for id, d in pairs(SLOT) do
            p.slots[id] = p.slots[id] or { on = d.trinket or false }
            if d.trinket and p.slots[id].autoSwap == nil then p.slots[id].autoSwap = p.autoSwap end
        end
        p.uptime = nil                                       -- uptime report was removed
        p.dimOpen = nil
        return p
    end

    local charMeta = {
        __index = function(_, k) if CHAR_KEYS[k] then return charState[k] end end,
        __newindex = function(t, k, v)
            if CHAR_KEYS[k] then charState[k] = v else rawset(t, k, v) end
        end,
    }
    local function BindProfile(name)
        root.profiles[name] = root.profiles[name] or {}
        local p = root.profiles[name]
        for k in pairs(CHAR_KEYS) do rawset(p, k, nil) end
        charState.profile = name
        return setmetatable(UpgradeProfile(p), charMeta)
    end

    -- Returns this character's profile.
    local function LoadProfiles()
        root = saved._data
        me = CharKey()
        root.chars = type(root.chars) == "table" and root.chars or {}
        if type(root.profiles) ~= "table" then
            -- v4: settings used to be account-wide. They become the profile of
            -- whichever character logs in first; everyone else starts fresh.
            local old = {}
            for k, v in pairs(root) do
                if k ~= "rules" and k ~= "chars" then old[k] = v end
            end
            for k in pairs(old) do root[k] = nil end
            root.profiles = {}
            if next(old) then
                local st = { profile = me }
                for k in pairs(CHAR_KEYS) do st[k] = old[k]; old[k] = nil end
                root.chars[me] = st
                root.profiles[me] = old
            end
        end
        -- Profiles first made under the old "Name-Realm" key take the full name.
        local old = OldCharKey()
        if old ~= me then
            if root.chars[old] and not root.chars[me] then root.chars[me], root.chars[old] = root.chars[old], nil end
            if root.profiles[old] and not root.profiles[me] then
                root.profiles[me], root.profiles[old] = root.profiles[old], nil
                for _, st in pairs(root.chars) do
                    if type(st) == "table" and st.profile == old then st.profile = me end
                end
            end
        end
        charState = type(root.chars[me]) == "table" and root.chars[me] or {}
        root.chars[me] = charState
        charState.class = select(2, UnitClass("player")) or charState.class
        local name = charState.profile
        if not (name and root.profiles[name]) then name = me end
        return BindProfile(name)
    end

    -- Profiles in alphabetical order, with how many characters use each.
    local function ProfileList()
        local users = {}
        for _, st in pairs(root.chars) do
            if type(st) == "table" and st.profile then
                users[st.profile] = (users[st.profile] or 0) + 1
            end
        end
        local list = {}
        for name in pairs(root.profiles) do list[#list + 1] = name end
        table.sort(list)
        return list, users
    end

    local db
    local bars, flyout = {}     -- bars: ["TRINKETS" / "WEAPONS" / slotID] = frame
    local buttons = {}          -- [slotID] = button
    local pending = {}          -- [slotID] = itemLink queued for after combat

    -- A slot's setting: its own if it has one, else the shared one. The look
    -- settings only count as its own while the slot's Look is set to Own.
    local LOOK_KEYS = { size = true, alpha = true, oocAlpha = true, zoom = true, borderSize = true, fontSize = true }
    local function SV(slotID, key)
        local s = db and slotID and db.slots[slotID]
        if s and s[key] ~= nil and (s.own or not LOOK_KEYS[key]) then return s[key] end
        if db then return db[key] end
        return DEFAULTS[key]
    end

    -- The settings page shows what you wear: keep it current (ItemSwapsPage.lua)
    local function RefreshOptions()
        if M.RefreshPage then M.RefreshPage() end
    end

    -------------------------------------------------------------------------------
    --  API shims (retail C_ namespaces with legacy fallbacks)
    -------------------------------------------------------------------------------
    local C_Container = C_Container
    local GetContainerNumSlots   = C_Container and C_Container.GetContainerNumSlots or GetContainerNumSlots
    local GetContainerItemLink   = C_Container and C_Container.GetContainerItemLink or GetContainerItemLink
    local GetContainerItemCD     = C_Container and C_Container.GetContainerItemCooldown or GetContainerItemCooldown
    local GetItemInfoInstant     = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local EquipItemByName        = (C_Item and C_Item.EquipItemByName) or EquipItemByName
    local GetDetailedItemLevel   = (C_Item and C_Item.GetDetailedItemLevelInfo) or GetDetailedItemLevelInfo
    local NUM_BAGS               = NUM_BAG_SLOTS or 4

    local function GetContainerItemIcon(bag, slot)
        if C_Container and C_Container.GetContainerItemInfo then
            local info = C_Container.GetContainerItemInfo(bag, slot)
            return info and info.iconFileID
        end
        return (GetContainerItemInfo(bag, slot))
    end

    local function Print(msg)
        FF.print(msg)
    end

    local function SetCD(cd, start, duration, enable)
        -- pcall: guards against restricted/secret values on newer clients.
        local shown = false
        local ok = pcall(function()
            if enable and enable ~= 0 and duration and duration > 1.5 then
                cd:SetCooldown(start, duration)
                shown = true
            else
                cd:Clear()
            end
        end)
        if not ok then cd:Clear(); shown = false end
        return shown
    end

    -------------------------------------------------------------------------------
    --  Proc trinkets: buff duration while it's up, then the internal cooldown.
    --  Data from wowsims/forever (assets/database/db.json + spells_auto_gen.go).
    --  icd counts from the moment of the proc, like the game's own.
    -------------------------------------------------------------------------------
    local PROCS = {
        [11302]  = { buff = 10368,   dur = 15 },             -- Uther's Strength
        [11810]  = { buff = 15595,   dur = 10, icd = 30 },   -- Force of Will
        [14557]  = { buff = 18946,   dur = 30, icd = 60 },   -- The Lion Horn of Stormwind
        [17774]  = { buff = 21970,   dur = 60, icd = 120 },  -- Mark of the Chosen
        [19288]  = { buff = 23684,   dur = 15 },             -- Darkmoon Card: Blue Dragon
        [22268]  = { buff = 1318930, dur = 10 },             -- Draconic Infused Emblem
        [249473] = { buff = 1249119, dur = 15 },             -- Dormant Heart of the Mountain
    }
    local procAt   = {}  -- [itemID] = GetTime() the buff went up
    local procUp   = {}  -- [itemID] = true while the buff is on you

    local function Usable(v)
        return v ~= nil and not (issecretvalue and issecretvalue(v))
    end

    -- Returns true if the player has the aura, plus its start time when readable.
    local function FindBuff(spellID)
        local found, start
        pcall(function()
            local a
            if C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
                a = C_UnitAuras.GetPlayerAuraBySpellID(spellID)
            end
            if a then
                found = true
                local e, d = a.expirationTime, a.duration
                if Usable(e) and Usable(d) and e > 0 and d > 0 then start = e - d end
                return
            end
            -- Fallback: walk the player's buffs (older API shape).
            for i = 1, 40 do
                local name, _, _, _, d, e, _, _, _, id = UnitBuff("player", i)
                if not name then break end
                if Usable(id) and id == spellID then
                    found = true
                    if Usable(e) and Usable(d) and e > 0 and d > 0 then start = e - d end
                    return
                end
            end
        end)
        return found, start
    end

    -- Applies the proc state to a button's cooldown. Returns true if it drew something.
    local function ShowProc(btn, itemID)
        local p = itemID and PROCS[itemID]
        local at = p and procAt[itemID]
        if not (p and at and db and SV(btn.slotID, "procs")) then return false end
        local now = GetTime()
        if procUp[itemID] and now < at + p.dur then
            btn.cd:SetReverse(true)
            btn.cd:SetSwipeColor(1, 1, 1, 0.25)
            btn.cd:SetCooldown(at, p.dur)
            btn.procMode = "buff"
            return true
        elseif p.icd and now < at + p.icd then
            btn.cd:SetCooldown(at, p.icd)
            btn.procMode = "icd"
            return true
        end
        return false
    end

    -------------------------------------------------------------------------------
    --  Visual helpers
    -------------------------------------------------------------------------------
    local styled = {}   -- every icon button, so border/zoom changes reach all of them

    -- "Game Font" is whatever the UI's own font currently is, read live, so a
    -- font replacement (another addon, or a swapped Fonts folder) is followed.
    local function GameFontPath()
        for _, obj in ipairs({ GameFontNormal, GameFontHighlight, SystemFont_Shadow_Med1 }) do
            local path = obj and obj.GetFont and obj:GetFont()
            if type(path) == "string" and path ~= "" then return path end
        end
        return STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
    end

    -- Fonts: a few built-ins plus anything registered with LibSharedMedia.
    local BUILTIN_FONTS = {
        { "Game Font",     GameFontPath },
        { "Expressway",    "Interface\\AddOns\\EllesmereUI\\media\\fonts\\Expressway.TTF" },
        { "Expressway",    "Interface\\AddOns\\LiteTweaks\\Fonts\\Expressway.ttf" },
        { "Friz Quadrata", "Fonts\\FRIZQT__.TTF" },
        { "Arial Narrow",  "Fonts\\ARIALN.TTF" },
        { "Morpheus",      "Fonts\\MORPHEUS.TTF" },
        { "Skurri",        "Fonts\\SKURRI.TTF" },
    }
    local OUTLINES = { NONE = "", OUTLINE = "OUTLINE", THICK = "THICKOUTLINE", SLUG = "OUTLINE, SLUG" }

    -- A font size nudged so it lands on a whole number of screen pixels at the
    -- given frame's scale: in-between sizes draw blurry.
    local function SnapSize(frame, size)
        local _, h = GetPhysicalScreenSize()
        local k = ((frame or UIParent):GetEffectiveScale() or 1) * ((h and h > 0) and h or 768) / 768
        if k <= 0 then return size end
        return math.max(1, math.floor(size * k + 0.5)) / k
    end

    local fontList, fontProbe, fontMissRebuilt = nil, nil, {}
    local function FontWorks(path)
        fontProbe = fontProbe or UIParent:CreateFontString(nil, "OVERLAY")
        local ok, res = pcall(fontProbe.SetFont, fontProbe, path, 12, "")
        return ok and res and true or false
    end

    local function GetFontList(rebuild)
        if fontList and not rebuild then return fontList end
        local list, seen = {}, {}
        local function add(name, path)
            if type(name) == "string" and type(path) == "string" and not seen[name] and FontWorks(path) then
                seen[name] = true
                list[#list + 1] = { name = name, path = path }
            end
        end
        for _, f in ipairs(BUILTIN_FONTS) do
            add(f[1], type(f[2]) == "function" and f[2]() or f[2])
        end
        local lsm = LibStub and LibStub("LibSharedMedia-3.0", true)
        if lsm then
            local extra = {}
            for name, path in pairs(lsm:HashTable("font") or {}) do extra[#extra + 1] = { name, path } end
            table.sort(extra, function(a, b) return a[1]:lower() < b[1]:lower() end)
            for _, f in ipairs(extra) do add(f[1], f[2]) end
        end
        fontList = list
        return list
    end

    local function FontPath(name)
        if name == "Game Font" then return GameFontPath() end
        for _, f in ipairs(GetFontList()) do
            if f.name == name then return f.path end
        end
        -- Maybe a LibSharedMedia font registered after we first looked: rescan once.
        if not fontMissRebuilt[name] then
            fontMissRebuilt[name] = true
            for _, f in ipairs(GetFontList(true)) do
                if f.name == name then return f.path end
            end
        end
        local first = GetFontList()[1]
        return first and first.path or STANDARD_TEXT_FONT
    end

    -- Cooldown countdown numbers: chosen font + outline, sized to the button.
    local function ApplyCDFont(btn)
        local cd = btn.cd
        if not cd then return end
        local fs = cd.GetCountdownFontString and cd:GetCountdownFontString()
        if not fs then
            for _, r in ipairs({ cd:GetRegions() }) do
                if r.GetObjectType and r:GetObjectType() == "FontString" then fs = r break end
            end
        end
        if not fs then return end
        local size = SnapSize(btn, SV(btn.slotID, "fontSize"))
        local path = FontPath(db and db.font or DEFAULTS.font)
        local flags = OUTLINES[db and db.outline or "OUTLINE"] or "OUTLINE"
        local ok, res = pcall(fs.SetFont, fs, path, size, flags)
        if not (ok and res) then -- e.g. a client without the SLUG flag
            flags = "OUTLINE"
            if not fs:SetFont(path, size, flags) then fs:SetFont(STANDARD_TEXT_FONT, size, flags) end
        end
        -- Without an outline, a soft shadow keeps the numbers readable.
        if flags == "" then
            fs:SetShadowColor(0, 0, 0, 1); fs:SetShadowOffset(1, -1)
        else
            fs:SetShadowOffset(0, 0)
        end
    end

    -- Border colour + thickness and icon zoom, from the saved settings.
    local function ApplyIconStyle(btn)
        local bs = SV(btn.slotID, "borderSize") or 1
        local bc = db and db.borderColor or DEFAULTS.borderColor
        if btn.highlighted then
            btn.bg:SetColorTexture(0.91, 0.91, 0.91, 1)
        else
            btn.bg:SetColorTexture(bc.r, bc.g, bc.b, bc.a or 1)
        end
        btn.inner:ClearAllPoints()
        btn.inner:SetPoint("TOPLEFT", bs, -bs)
        btn.inner:SetPoint("BOTTOMRIGHT", -bs, bs)
        btn.icon:ClearAllPoints()
        btn.icon:SetPoint("TOPLEFT", bs, -bs)
        btn.icon:SetPoint("BOTTOMRIGHT", -bs, bs)
        local z = (SV(btn.slotID, "zoom") or 8) / 100
        btn.icon:SetTexCoord(z, 1 - z, z, 1 - z)
        local sc = db and db.swipeColor or DEFAULTS.swipeColor
        btn.cd:SetSwipeColor(sc.r, sc.g, sc.b, sc.a or 0.6)
        ApplyCDFont(btn)
    end

    local function ApplyIconStyleAll()
        for _, b in ipairs(styled) do ApplyIconStyle(b) end
    end

    local function StyleIconButton(btn)
        -- Frame colour shows around the inset icon; white while its picker is open.
        btn.bg = btn:CreateTexture(nil, "BACKGROUND")
        btn.bg:SetAllPoints()
        btn.SetHighlighted = function(self, on)
            self.highlighted = on
            ApplyIconStyle(self)
        end

        btn.inner = btn:CreateTexture(nil, "BACKGROUND", nil, 1)
        btn.inner:SetColorTexture(0.05, 0.05, 0.05, 1)

        btn.icon = btn:CreateTexture(nil, "ARTWORK")

        btn.cd = CreateFrame("Cooldown", nil, btn, "CooldownFrameTemplate")
        btn.cd:SetAllPoints(btn.icon)
        btn.cd:SetDrawEdge(false)
        btn.cd:SetSwipeColor(0, 0, 0, 0.6)
        btn.cd:SetHideCountdownNumbers(false)
        btn.cd:SetScript("OnCooldownDone", function()
            if btn.updating then return end  -- Clear() inside an update can fire this
            if btn.OnCDDone then
                btn.updating = true
                pcall(btn.OnCDDone, btn)
                btn.updating = nil
            elseif btn.icon:GetTexture() then
                btn.icon:SetDesaturated(false)
            end
        end)

        local hl = btn:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints(btn.icon)
        hl:SetColorTexture(1, 1, 1, 0.15)

        styled[#styled + 1] = btn
        ApplyIconStyle(btn)
    end

    -------------------------------------------------------------------------------
    --  Bag scan
    -------------------------------------------------------------------------------
    local FITS = {
        [8]  = { INVTYPE_FEET = true },
        [13] = { INVTYPE_TRINKET = true },
        [14] = { INVTYPE_TRINKET = true },
        [16] = { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true, INVTYPE_2HWEAPON = true },
        [17] = { INVTYPE_WEAPON = true, INVTYPE_WEAPONOFFHAND = true, INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true },
        [18] = { INVTYPE_RANGED = true, INVTYPE_RANGEDRIGHT = true, INVTYPE_THROWN = true, INVTYPE_RELIC = true },
    }
    local function Fits(slotID, itemID, equipLoc)
        if not FITS[slotID][equipLoc] then return false end
        if SLOT[slotID].trinket then return true end
        if slotID == 17 and equipLoc == "INVTYPE_WEAPON" and CanDualWield and not CanDualWield() then return false end
        if equipLoc == "INVTYPE_2HWEAPON" and SV(16, "twoHand") == false then return false end
        if SV(slotID, "usableOnly") ~= false and C_PlayerInfo and C_PlayerInfo.CanUseItem then
            local ok, can = pcall(C_PlayerInfo.CanUseItem, itemID)
            if ok and can == false then return false end
        end
        return true
    end
    local function IsTwoHand(itemID)
        return itemID and select(4, GetItemInfoInstant(itemID)) == "INVTYPE_2HWEAPON" or false
    end

    -- Items in your bags that go in a slot (nil: in any of our slots), best first.
    local function ScanBag(slotID)
        local list = {}
        for bag = 0, NUM_BAGS do
            for slot = 1, (GetContainerNumSlots(bag) or 0) do
                local link = GetContainerItemLink(bag, slot)
                if link then
                    local itemID, _, _, equipLoc, icon = GetItemInfoInstant(link)
                    local fits = false
                    if slotID then
                        fits = Fits(slotID, itemID, equipLoc)
                    else
                        for _, id in ipairs(SLOTS) do fits = fits or Fits(id, itemID, equipLoc) end
                    end
                    if fits then
                        list[#list + 1] = {
                            bag = bag, slot = slot, link = link, itemID = itemID,
                            icon = GetContainerItemIcon(bag, slot) or icon,
                            ilvl = GetDetailedItemLevel and GetDetailedItemLevel(link) or 0,
                            name = link:match("%[(.-)%]") or "",
                        }
                    end
                end
            end
        end
        table.sort(list, function(a, b)
            if (a.ilvl or 0) ~= (b.ilvl or 0) then return (a.ilvl or 0) > (b.ilvl or 0) end
            return a.name < b.name
        end)
        return list
    end
    local function ScanBagTrinkets() return ScanBag(13) end

    -------------------------------------------------------------------------------
    --  Equipping (queued while in combat)
    -------------------------------------------------------------------------------
    local function UpdateButton(btn) end -- forward decl (defined below)

    local function InCombat()
        return InCombatLockdown() or UnitAffectingCombat("player")
    end

    local function Equip(slotID, link)
        if InCombat() then
            pending[slotID] = link
            Print(("Queued %s for after combat."):format(link))
            UpdateButton(buttons[slotID])
            return
        end
        pending[slotID] = nil
        EquipItemByName(link, slotID)
    end

    -- Do queued swaps once combat is over. The equip can still be refused for a
    -- moment right as combat drops, so each swap stays queued until the slot
    -- actually holds the item, retrying a few times before giving up.
    local FLUSH_TRIES, FLUSH_DELAY = 8, 0.5
    local function FlushPending(attempt)
        attempt = attempt or 1
        if not next(pending) then return end
        if InCombat() then
            -- Still flagged in combat; try again shortly (REGEN_ENABLED may have
            -- fired before UnitAffectingCombat cleared).
            if attempt < FLUSH_TRIES then
                C_Timer.After(FLUSH_DELAY, function() FlushPending(attempt + 1) end)
            end
            return
        end
        local remaining = false
        for slotID, link in pairs(pending) do
            local wantID = GetItemInfoInstant(link)
            if GetInventoryItemID("player", slotID) == wantID then
                pending[slotID] = nil
            elseif attempt >= FLUSH_TRIES then
                pending[slotID] = nil
                Print(("Couldn't equip %s — swap it manually."):format(link))
            else
                EquipItemByName(link, slotID)
                remaining = true
            end
        end
        if remaining then
            C_Timer.After(FLUSH_DELAY, function() FlushPending(attempt + 1) end)
        end
        for _, s in ipairs(SLOTS) do UpdateButton(buttons[s]) end
    end

    -------------------------------------------------------------------------------
    --  Mount swaps: Carrot on a Stick whenever mounted, The Desert Rose when
    --  mounted in an open-world desert zone. Each puts the old trinket back after.
    -------------------------------------------------------------------------------
    local CARROT_ID = 11122
    local ROSE_ID   = 274648
    local GetItemCount = (C_Item and C_Item.GetItemCount) or GetItemCount

    -- Desert zones per the WoW Forever game data (open world only).
    local DESERT_ZONES = {
        ["Badlands"] = true, ["Blasted Lands"] = true, ["Desolace"] = true,
        ["Durotar"] = true, ["Silithus"] = true, ["Tanaris"] = true,
        ["The Barrens"] = true, ["Thousand Needles"] = true,
    }

    local function InDesert()
        if IsInInstance() then return false end
        if DESERT_ZONES[GetRealZoneText() or ""] or DESERT_ZONES[GetZoneText() or ""] then
            return true
        end
        -- Fallback: walk up the map hierarchy (sub-zone -> zone).
        if C_Map and C_Map.GetBestMapForUnit then
            local id = C_Map.GetBestMapForUnit("player")
            for _ = 1, 6 do
                local info = id and id > 0 and C_Map.GetMapInfo(id)
                if not info then break end
                if DESERT_ZONES[info.name] then return true end
                id = info.parentMapID
            end
        end
        return false
    end

    local MOUNT_SWAPS = {
        { item = CARROT_ID, slotKey = "carrot", swapKey = "carrotSwap", want = function() return true end },
        { item = ROSE_ID,   slotKey = "rose",   swapKey = "roseSwap",   want = InDesert },
    }
    local CARROT_SWAP, ROSE_SWAP = MOUNT_SWAPS[1], MOUNT_SWAPS[2]

    -- Put back the trinket a swap replaced, if the swapped-in item is still in
    -- that slot (if you swapped something else in yourself, that wins). One equip
    -- call: the game queues it itself if it can't happen right away, and calling
    -- again would only cancel that queue.
    local function SwapRestore(s)
        local sw = db[s.swapKey]
        if not sw then return end
        local inSlot = GetInventoryItemID("player", sw.slot)
        -- Right after login the inventory can read as empty: keep the record
        -- (it's saved across logouts) and try again on the next tick.
        if not inSlot then return end
        -- Equipping is protected in combat (the game blocks it rather than
        -- queueing it): keep the record and let the ticker retry after the fight.
        if InCombat() then return end
        db[s.swapKey] = nil
        local wantID = sw.link and GetItemInfoInstant(sw.link)
        if wantID and inSlot == s.item then
            EquipItemByName(wantID, sw.slot)
        end
    end
    local function CarrotRestore() SwapRestore(CARROT_SWAP) end
    local function RoseRestore() SwapRestore(ROSE_SWAP) end

    local function IsRiding()
        return IsMounted() and not (UnitOnTaxi and UnitOnTaxi("player"))
    end

    -- False during login and loading screens, when equipment reads aren't
    -- reliable and equips can be dropped; true a moment after entering the world.
    local mountReady = false

    -- The last non-mount trinket worn in each slot (saved), so a stuck carrot can
    -- still be taken off if the swap record was ever lost.
    local function IsMountItem(id)
        for _, s in ipairs(MOUNT_SWAPS) do if s.item == id then return true end end
    end
    local function RememberWorn(slot)
        local id = GetInventoryItemID("player", slot)
        if id and not IsMountItem(id) then
            db.lastWorn = db.lastWorn or {}
            db.lastWorn[slot] = GetInventoryItemLink("player", slot)
        end
    end

    local fallbackTried = {}  -- [item] = true once we've tried, until you ride again
    local function FallbackRestore(s)
        if fallbackTried[s.item] or db[s.swapKey] or not db[s.slotKey] or InCombat() then return end
        for _, slot in ipairs(TRINKETS) do
            local link = GetInventoryItemID("player", slot) == s.item and db.lastWorn and db.lastWorn[slot]
            local id = link and GetItemInfoInstant(link)
            if id and (GetItemCount(id) or 0) > 0 then
                fallbackTried[s.item] = true
                EquipItemByName(id, slot)
            end
        end
    end

    local function CarrotUpdate() -- handles every mount swap
        if not (db and mountReady) then return end
        -- Dead or a ghost: gear can't be changed and the game won't queue it, so
        -- wait. The ticker keeps checking and swaps back once you're alive.
        if UnitIsDeadOrGhost("player") then return end
        local riding = IsRiding()
        if riding then wipe(fallbackTried) end
        for _, s in ipairs(MOUNT_SWAPS) do
            local slot = db[s.slotKey]
            if not (riding and slot and s.want()) then
                if db[s.swapKey] then SwapRestore(s) else FallbackRestore(s) end
            elseif not db[s.swapKey] and not InCombat()
                and GetInventoryItemID("player", 13) ~= s.item
                and GetInventoryItemID("player", 14) ~= s.item
                and (GetItemCount(s.item) or 0) > 0 then
                fallbackTried[s.item] = nil
                db[s.swapKey] = { slot = slot, link = GetInventoryItemLink("player", slot) }
                EquipItemByName(s.item, slot)
            end
        end
    end

    -- The mount events can fire before IsMounted() changes, so also poll: re-run
    -- whenever riding flips, or when a swap is due to be undone (that happens once).
    local lastRiding
    C_Timer.NewTicker(0.5, function()
        if not (db and mountReady) then return end
        local riding = IsRiding()
        local waiting = false
        for _, s in ipairs(MOUNT_SWAPS) do
            if db[s.swapKey] and not (riding and db[s.slotKey] and s.want()) then
                waiting = true
            end
        end
        if riding ~= lastRiding or waiting then
            lastRiding = riding
            CarrotUpdate()
        end
    end)

    -------------------------------------------------------------------------------
    --  Auto-swap: each slot can have a Main and a Secondary trinket. When the one
    --  you're wearing has been used and its buff has run out, the other goes on
    --  if it's ready (so Main -> Secondary -> Main, alternating; never onto a
    --  trinket that's still on cooldown);
    --  Main comes back as soon as it's within 30s of ready (equipping
    --  locks a trinket for 30s, so it's usable the moment its cooldown ends).
    --  Trinkets can't be swapped in combat, so this happens between fights.
    -------------------------------------------------------------------------------
    local SWAP_LEAD = 30
    local GetItemSpell = (C_Item and C_Item.GetItemSpell) or GetItemSpell
    local GetItemCD = (C_Container and C_Container.GetItemCooldown) or GetItemCooldown
    local autoSwapAt = {}  -- [slot] = GetTime() of our last swap, so it isn't repeated mid-equip

    local function CDLeft(start, dur, en)
        local left = 0
        pcall(function()
            if en and en ~= 0 and dur and dur > 1.5 and start and start > 0 then
                left = start + dur - GetTime()
            end
        end)
        return math.max(0, left)
    end

    local function BagLink(itemID)
        for _, e in ipairs(ScanBag()) do
            if e.itemID == itemID then return e.link end
        end
    end

    local function MountSwapIn(slot)
        for _, s in ipairs(MOUNT_SWAPS) do
            local sw = db[s.swapKey]
            if (sw and sw.slot == slot) or GetInventoryItemID("player", slot) == s.item then
                return true
            end
        end
    end

    -- When we swap a trinket out we remember when its cooldown ends, in case the
    -- game doesn't report cooldowns for trinkets sitting in your bags.
    local readyAt = {}  -- [itemID] = GetTime() its cooldown ends

    -- Seconds of cooldown left on a trinket in your bags.
    local function BagCDLeft(itemID)
        local known = readyAt[itemID] and (readyAt[itemID] - GetTime()) or 0
        return math.max(CDLeft(GetItemCD(itemID)), known, 0)
    end

    -- True while the buff from a trinket's use (or proc) is still on you. The
    -- buff from an on-use trinket has the same spell ID as its Use: effect.
    local function BuffRunning(itemID)
        local p = PROCS[itemID]
        if p and procUp[itemID] then return true end
        local ok, _, spellID = pcall(GetItemSpell, itemID)
        if ok and spellID and Usable(spellID) and FindBuff(spellID) then return true end
        return false
    end

    local function AutoSwapTick()
        if not db or InCombat() then return end
        local now = GetTime()
        for _, slot in ipairs(TRINKETS) do
            local cur = GetInventoryItemID("player", slot)
            local main, alt = db["cdMain" .. slot], db["cdAlt" .. slot]
            if not SV(slot, "autoSwap") or not (main and alt) or main == alt or pending[slot] or MountSwapIn(slot)
                or (autoSwapAt[slot] and now - autoSwapAt[slot] < 3)
                or (cur and BuffRunning(cur)) then
                -- not set up, busy, or the worn trinket's buff is still running
                -- (let it run its full duration); look again next tick
            elseif cur == main or cur == alt then
                local other = (cur == main) and alt or main
                local curLeft = CDLeft(GetInventoryItemCooldown("player", slot))
                -- Only ever swap to a trinket that's ready (or will be by the time
                -- the 30s equip lock ends). If both are on cooldown, stay put.
                local otherReady = BagCDLeft(other) <= SWAP_LEAD
                local want
                if cur == alt and otherReady then
                    want = main  -- Main is (nearly) ready: always prefer it
                elseif cur == main and otherReady and curLeft > SWAP_LEAD + 5 then
                    want = alt   -- Main is on cooldown and Secondary is ready
                end
                local link = want and BagLink(want)
                if link then
                    if curLeft > 0 then readyAt[cur] = now + curLeft end
                    autoSwapAt[slot] = now
                    Equip(slot, link)
                end
            end
        end
    end
    C_Timer.NewTicker(1, AutoSwapTick)

    -- Off hand: a two-hander takes it off. Once you're back on a one-hander, the
    -- one you were holding goes back on.
    local function OffhandCheck()
        if not (db and mountReady) then return end
        local mh, oh = GetInventoryItemID("player", 16), GetInventoryItemID("player", 17)
        if oh then
            db.lastOff, db.offDue = oh, nil
        elseif IsTwoHand(mh) then
            db.offDue = db.lastOff
        elseif mh and not InCombat() then
            local due = db.offDue
            db.lastOff, db.offDue = nil, nil
            local link = due and db.slots[17].on and SV(17, "restore") ~= false and not pending[17] and BagLink(due)
            if link then Equip(17, link) end
        end
    end

    -------------------------------------------------------------------------------
    --  Flyout picker (non-secure: works in and out of combat)
    -------------------------------------------------------------------------------
    local flyButtons = {}
    local FLY_MAX_PER_LINE = 8
    local LayoutFlyout  -- defined below

    -- Pinned weapons: secure buttons stacked beside their slot, on the picker's
    -- side, so a click swaps to them even in a fight. Shift-click pins, a
    -- right-click on the pin removes it.
    local LayoutPins
    local function TogglePin(slotID, itemID)
        if InCombatLockdown() then Print("Can't change pins in combat.") return end
        local list = db.pins[slotID] or {}
        db.pins[slotID] = list
        for i, id in ipairs(list) do
            if id == itemID then
                table.remove(list, i)
                LayoutPins(buttons[slotID])
                return
            end
        end
        if #list >= 5 then Print("You can pin up to 5 weapons per slot.") return end
        list[#list + 1] = itemID
        if SV(slotID, "showPins") == false then Print("Pinned. Turn on Pinned combat swaps for this slot to see it.") end
        LayoutPins(buttons[slotID])
    end

    local function CreatePin(btn, i)
        local p = CreateFrame("Button", "FreshFixesSwapPin" .. btn.slotID .. "_" .. i, btn, "SecureActionButtonTemplate")
        p.slotID = btn.slotID
        p:RegisterForClicks("AnyUp")
        p:SetAttribute("useOnKeyDown", false)
        p:SetAttribute("type1", "macro")
        StyleIconButton(p)
        p.cd:SetHideCountdownNumbers(true)
        p:HookScript("OnClick", function(self, mouse)
            if mouse == "RightButton" and self.itemID then TogglePin(self.slotID, self.itemID) end
        end)
        p:SetScript("OnEnter", function(self)
            if db.noTooltip or not self.itemID then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetItemByID(self.itemID)
            GameTooltip:AddLine("Click: equip (works in combat)   Right-click: unpin", 0.55, 0.55, 0.55)
            GameTooltip:Show()
        end)
        p:SetScript("OnLeave", GameTooltip_Hide)
        return p
    end

    function LayoutPins(btn)
        if not (btn and SLOT[btn.slotID].weapon) then return end
        btn.pins = btn.pins or {}
        local worn = GetInventoryItemID("player", btn.slotID)
        if not InCombatLockdown() then  -- secure buttons: only change them out of combat
            local slotID, n = btn.slotID, 0
            local size = math.max(18, math.floor(SV(slotID, "size") * 0.72 + 0.5))
            local gap, dir = math.max(1, db.spacing), SV(slotID, "flyout")
            if SV(slotID, "showPins") ~= false then
                for _, id in ipairs(db.pins[slotID] or {}) do
                    if (GetItemCount(id) or 0) > 0 then
                        n = n + 1
                        local p = btn.pins[n] or CreatePin(btn, n)
                        btn.pins[n] = p
                        if p.itemID ~= id then
                            p.itemID = id
                            p:SetAttribute("macrotext1", "/equipslot " .. slotID .. " item:" .. id)
                            p.icon:SetTexture((select(5, GetItemInfoInstant(id))))
                        end
                        p:SetSize(size, size)
                        p:ClearAllPoints()
                        local away = gap + (n - 1) * (size + gap)
                        if dir == "UP" then p:SetPoint("BOTTOM", btn, "TOP", 0, away)
                        elseif dir == "DOWN" then p:SetPoint("TOP", btn, "BOTTOM", 0, -away)
                        elseif dir == "RIGHT" then p:SetPoint("LEFT", btn, "RIGHT", away, 0)
                        else p:SetPoint("RIGHT", btn, "LEFT", -away, 0) end
                        p:Show()
                    end
                end
            end
            for i = n + 1, #btn.pins do btn.pins[i]:Hide() end
            btn.pinLen = n > 0 and n * (size + gap) or 0  -- the picker opens past them
        end
        for _, p in ipairs(btn.pins) do  -- the one you're wearing is outlined
            local on = p.itemID == worn and worn ~= nil
            if (p.highlighted or false) ~= on then p:SetHighlighted(on) end
        end
    end

    -- While Alt is held over a picker icon it's tinted red: Alt-click hides it.
    local function AltTint(self)
        self.ban:SetShown(IsAltKeyDown() and self.entry ~= nil)
    end

    local function GetFlyButton(i)
        local b = flyButtons[i]
        if b then return b end
        b = CreateFrame("Button", nil, flyout)
        StyleIconButton(b)
        b:RegisterForClicks("LeftButtonUp")
        b.ban = b:CreateTexture(nil, "OVERLAY", nil, 7)
        b.ban:SetAllPoints(b.icon)
        b.ban:SetColorTexture(0.75, 0.1, 0.1, 0.5)
        b.ban:Hide()
        b:SetScript("OnClick", function(self)
            if self.entry and IsAltKeyDown() then
                -- Alt-click: blacklist it. The picker stays open, minus that one.
                db.blacklist[self.entry.itemID] = true
                GameTooltip:Hide()
                self.ban:Hide()
                if flyout.owner then LayoutFlyout(flyout.owner) end
                RefreshOptions()
                return
            end
            if self.entry and flyout.owner and IsShiftKeyDown() and SLOT[flyout.owner.slotID].weapon then
                TogglePin(flyout.owner.slotID, self.entry.itemID)
                LayoutFlyout(flyout.owner)
                return
            end
            if self.entry and flyout.owner then
                Equip(flyout.owner.slotID, self.entry.link)
            end
            flyout:Hide()
        end)
        b:SetScript("OnEnter", function(self)
            self:SetScript("OnUpdate", AltTint)
            if not self.entry or db.noTooltip then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetBagItem(self.entry.bag, self.entry.slot)
            if flyout.owner and SLOT[flyout.owner.slotID].weapon then
                GameTooltip:AddLine("Shift-click: pin for combat", 0.55, 0.55, 0.55)
            end
            GameTooltip:AddLine("Alt-click: hide from picker", 0.55, 0.55, 0.55)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function(self)
            self:SetScript("OnUpdate", nil)
            self.ban:Hide()
            GameTooltip:Hide()
        end)
        flyButtons[i] = b
        return b
    end

    function LayoutFlyout(owner)
        local list = {}
        for _, e in ipairs(ScanBag(owner.slotID)) do
            if not db.blacklist[e.itemID] then list[#list + 1] = e end
        end
        local size, gap = SV(owner.slotID, "size"), db.spacing
        local dir = SV(owner.slotID, "flyout")
        local off = owner.pinLen or 0
        local horizontalGrowth = (dir == "LEFT" or dir == "RIGHT")

        for _, b in ipairs(flyButtons) do b:Hide(); b.entry = nil end

        local n = #list
        flyout.empty:SetShown(n == 0)
        if n == 0 then
            flyout:SetSize(140, size)
        else
            local lines = math.ceil(n / FLY_MAX_PER_LINE)
            local perLine = math.min(n, FLY_MAX_PER_LINE)
            -- "along" runs away from the bar, "across" wraps beside it.
            local along, across = lines, perLine
            if horizontalGrowth then
                flyout:SetSize(along * size + (along - 1) * gap + 8, across * size + (across - 1) * gap + 8)
            else
                flyout:SetSize(across * size + (across - 1) * gap + 8, along * size + (along - 1) * gap + 8)
            end
            for i, entry in ipairs(list) do
                local b = GetFlyButton(i)
                b.entry = entry
                b:SetSize(size, size)
                b.slotID = owner.slotID
                ApplyIconStyle(b)
                b.icon:SetTexture(entry.icon)
                b.cd:SetHideCountdownNumbers(not db.cdText)
                local cdOn = SetCD(b.cd, GetContainerItemCD(entry.bag, entry.slot))
                b.icon:SetDesaturated(db.desat and cdOn or false)
                local line = math.floor((i - 1) / FLY_MAX_PER_LINE)
                local pos  = (i - 1) % FLY_MAX_PER_LINE
                local a, c = line * (size + gap), pos * (size + gap)
                b:ClearAllPoints()
                if dir == "UP" then
                    b:SetPoint("BOTTOMLEFT", flyout, "BOTTOMLEFT", 4 + c, 4 + a)
                elseif dir == "DOWN" then
                    b:SetPoint("TOPLEFT", flyout, "TOPLEFT", 4 + c, -4 - a)
                elseif dir == "RIGHT" then
                    b:SetPoint("TOPLEFT", flyout, "TOPLEFT", 4 + a, -4 - c)
                else -- LEFT
                    b:SetPoint("TOPRIGHT", flyout, "TOPRIGHT", -4 - a, -4 - c)
                end
                b:Show()
            end
        end

        flyout:ClearAllPoints()
        if dir == "UP" then
            flyout:SetPoint("BOTTOMLEFT", owner, "TOPLEFT", -4, 2 + off)
        elseif dir == "DOWN" then
            flyout:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", -4, -2 - off)
        elseif dir == "RIGHT" then
            flyout:SetPoint("TOPLEFT", owner, "TOPRIGHT", 2 + off, 4)
        else
            flyout:SetPoint("TOPRIGHT", owner, "TOPLEFT", -2 - off, 4)
        end
    end

    local function ToggleFlyout(owner)
        if flyout:IsShown() and flyout.owner == owner then
            flyout:Hide()
            return
        end
        if flyout.owner and flyout.owner.SetHighlighted then flyout.owner:SetHighlighted(false) end
        flyout.owner = owner
        if owner.SetHighlighted then owner:SetHighlighted(true) end
        LayoutFlyout(owner)
        flyout:Show()
    end

    local function CreateFlyout()
        flyout = CreateFrame("Frame", "FreshFixesSwapPicker", UIParent, "BackdropTemplate")
        flyout:SetFrameStrata("FULLSCREEN_DIALOG") -- above the options window
        flyout:SetClampedToScreen(true)
        flyout:EnableMouse(true)
        flyout:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
        flyout:SetBackdropColor(0.06, 0.06, 0.06, 0.92)
        flyout:SetBackdropBorderColor(0.23, 0.23, 0.23, 1)
        flyout:Hide()

        flyout.empty = flyout:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        flyout.empty:SetPoint("CENTER")
        flyout.empty:SetText("Nothing in bags")

        -- Holding Alt: a banner on the far side of the picker from the bar says
        -- it's in blacklist mode.
        local hint = CreateFrame("Frame", nil, flyout, "BackdropTemplate")
        hint:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
        hint:SetBackdropColor(0.18, 0.04, 0.04, 0.95)
        hint:SetBackdropBorderColor(0.6, 0.15, 0.15, 1)
        hint.text = hint:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        hint.text:SetPoint("CENTER")
        hint.text:SetTextColor(1, 0.82, 0.82)
        hint.text:SetText("Blacklist mode: click an item to hide it")
        hint:SetSize(hint.text:GetStringWidth() + 18, 24)
        hint:Hide()
        flyout.altHint = hint
        local function PlaceHint()
            hint:SetSize(hint.text:GetStringWidth() + 18, 24)
            hint:ClearAllPoints()
            if flyout.owner and SV(flyout.owner.slotID, "flyout") == "DOWN" then
                hint:SetPoint("TOPLEFT", flyout, "BOTTOMLEFT", 0, -2)
            else
                hint:SetPoint("BOTTOMLEFT", flyout, "TOPLEFT", 0, 2)
            end
        end

        -- Close when the cursor has left both the picker and its slot for a moment.
        local away = 0
        flyout:SetScript("OnShow", function() away = 0 end)
        flyout:SetScript("OnHide", function(self)
            if self.owner and self.owner.SetHighlighted then self.owner:SetHighlighted(false) end
        end)
        flyout:SetScript("OnUpdate", function(self, elapsed)
            local alt = IsAltKeyDown() and not self.empty:IsShown()
            if alt ~= hint:IsShown() then
                if alt then PlaceHint() end
                hint:SetShown(alt)
            end
            local over = self:IsMouseOver(8, -8, -8, 8) or (self.owner and self.owner:IsMouseOver())
            for _, p in ipairs(self.owner and self.owner.pins or {}) do over = over or (p:IsShown() and p:IsMouseOver()) end
            if over then
                away = 0
            else
                away = away + elapsed
                -- Hover open closes quickly; a click-opened picker waits a bit longer.
                if away > (db.hoverOpen and (db.hoverClose or 0.15) or 0.6) then self:Hide() end
            end
        end)
        tinsert(UISpecialFrames, "FreshFixesSwapPicker") -- Escape closes it
    end

    -------------------------------------------------------------------------------
    --  Slot buttons (secure, so a click can use the trinket in combat)
    -------------------------------------------------------------------------------
    function UpdateButton(btn)
        if not btn then return end
        local slotID = btn.slotID
        local tex = GetInventoryItemTexture("player", slotID)
        local ghost  -- off hand taken by a two-hander: show that, faded
        if slotID == 17 and not tex and SV(17, "dim") ~= false and IsTwoHand(GetInventoryItemID("player", 16)) then
            ghost = GetInventoryItemTexture("player", 16)
        end
        btn.icon:SetTexture(tex or ghost or SLOT[slotID].tex)
        btn.icon:SetDesaturated(tex == nil)
        btn.icon:SetAlpha(tex and 1 or ghost and 0.3 or 0.4)
        -- Back to the normal swipe; ShowProc tints it while a proc buff is up.
        if btn.procMode then
            btn.procMode = nil
            btn.cd:SetReverse(false)
            local sc = db.swipeColor or DEFAULTS.swipeColor
            btn.cd:SetSwipeColor(sc.r, sc.g, sc.b, sc.a or 0.6)
        end
        local s, d, e = GetInventoryItemCooldown("player", slotID)
        local onCD = false
        pcall(function() onCD = e and e ~= 0 and d and d > 1.5 end)
        if onCD or not ShowProc(btn, GetInventoryItemID("player", slotID)) then
            SetCD(btn.cd, s, d, e)
        end
        -- Grey while on cooldown (a running proc buff isn't a cooldown).
        local busy = onCD or btn.procMode == "icd"
        btn.icon:SetDesaturated(tex == nil or (db.desat and busy) or false)
        btn.OnCDDone = UpdateButton -- recolours the icon when the timer ends

        local queued = pending[slotID]
        if queued then
            local _, _, _, _, icon = GetItemInfoInstant(queued)
            btn.queued:SetTexture(icon)
            btn.queued:Show()
        else
            btn.queued:Hide()
        end
    end

    -- Proc uptime per fight: time each proc buff was up while in combat.
    local fight             -- { start, up = {[id]=secs}, since = {[id]=t}, procs = {[id]=n}, items = {[id]=true} }
    local lastUptime = {}   -- [itemID] = { pct, procs, dur } from the last fight of 10s+

    local function FightProcStart(id)
        if not fight then return end
        fight.items[id] = true
        fight.since[id] = fight.since[id] or GetTime()
        fight.procs[id] = (fight.procs[id] or 0) + 1
    end
    local function FightProcEnd(id)
        if not (fight and fight.since[id]) then return end
        fight.up[id] = (fight.up[id] or 0) + GetTime() - fight.since[id]
        fight.since[id] = nil
    end

    local function FightStart()
        fight = { start = GetTime(), up = {}, since = {}, procs = {}, items = {} }
        for _, slotID in ipairs(SLOTS) do
            local id = GetInventoryItemID("player", slotID)
            if id and PROCS[id] then
                fight.items[id] = true
                if procUp[id] then fight.since[id] = GetTime() end  -- already up at the pull
            end
        end
    end

    local function FightEnd()
        if not fight then return end
        local f = fight
        fight = nil
        local dur = GetTime() - f.start
        for id in pairs(f.since) do
            f.up[id] = (f.up[id] or 0) + GetTime() - f.since[id]
        end
        if dur < 10 then return end
        for id in pairs(f.items) do
            local pct = math.floor(100 * math.min(1, (f.up[id] or 0) / dur) + 0.5)
            lastUptime[id] = { pct = pct, procs = f.procs[id] or 0, dur = dur }
        end
    end

    -- Watches the equipped proc trinkets' buffs. Returns true if anything changed.
    local function ScanProcs()
        local changed = false
        for _, slotID in ipairs(SLOTS) do
            local id = GetInventoryItemID("player", slotID)
            local p = id and PROCS[id]
            if p then
                local up, start = FindBuff(p.buff)
                if up and not procUp[id] then
                    procAt[id] = start or GetTime()
                    procUp[id] = true
                    FightProcStart(id)
                    changed = true
                elseif up and start and procAt[id] and math.abs(start - procAt[id]) > 1 then
                    procAt[id] = start   -- refreshed by a new proc
                    if fight then fight.procs[id] = (fight.procs[id] or 0) + 1 end
                    changed = true
                elseif not up and procUp[id] then
                    procUp[id] = nil
                    FightProcEnd(id)
                    changed = true
                end
            end
        end
        return changed
    end

    local function UpdateProcButtons()
        for _, slotID in ipairs(SLOTS) do
            local b = buttons[slotID]
            local id = GetInventoryItemID("player", slotID)
            if b and id and PROCS[id] then UpdateButton(b) end
        end
    end

    local function UpdateAll()
        ScanProcs()
        for _, slotID in ipairs(SLOTS) do UpdateButton(buttons[slotID]); LayoutPins(buttons[slotID]) end
        if flyout and flyout:IsShown() and flyout.owner then LayoutFlyout(flyout.owner) end
        RefreshOptions() -- keeps the options preview in sync with what's equipped
    end

    local function ApplyClickMode(btn)
        if InCombatLockdown() then return end
        local useBtn = (SV(btn.slotID, "clickMode") == "swap") and 2 or 1
        btn:SetAttribute("type1", useBtn == 1 and "item" or nil)
        btn:SetAttribute("type2", useBtn == 2 and "item" or nil)
        btn:SetAttribute("item", tostring(btn.slotID))
    end

    -- The bar a slot sits on.
    local function BarOf(slotID)
        local b = SV(slotID, "bar") or SLOT[slotID].bar
        return b == "OWN" and slotID or b
    end

    local function CreateSlotButton(slotID)
        local btn = CreateFrame("Button", "FreshFixesSwapSlot" .. slotID, bars[BarOf(slotID)], "SecureActionButtonTemplate")
        btn.slotID = slotID
        btn:RegisterForClicks("AnyUp")
        btn:SetAttribute("useOnKeyDown", false)
        StyleIconButton(btn)

        -- Corner icon showing a swap queued for after combat: about half the
        -- button, framed, and drawn above the cooldown and its countdown text.
        local q = CreateFrame("Frame", nil, btn)
        q:SetFrameLevel(btn.cd:GetFrameLevel() + 5)
        q:SetPoint("BOTTOMRIGHT", 2, -2)
        q.edge = q:CreateTexture(nil, "BACKGROUND")
        q.edge:SetAllPoints()
        q.edge:SetColorTexture(0, 0, 0, 1)
        q.icon = q:CreateTexture(nil, "ARTWORK")
        q.icon:SetPoint("TOPLEFT", 1, -1)
        q.icon:SetPoint("BOTTOMRIGHT", -1, 1)
        q.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        q.SetTexture = function(self, tex)
            local s = math.max(16, math.floor((btn:GetWidth() or 36) * 0.55 + 0.5))
            self:SetSize(s, s)
            self.icon:SetTexture(tex)
        end
        q:Hide()
        btn.queued = q

        btn:HookScript("OnClick", function(self, mouse)
            local pickBtn = (SV(self.slotID, "clickMode") == "swap") and "LeftButton" or "RightButton"
            if mouse ~= pickBtn then return end
            -- Shift-click a weapon slot: pin what you're wearing there.
            local worn = GetInventoryItemID("player", self.slotID)
            if IsShiftKeyDown() and worn and SLOT[self.slotID].weapon then
                TogglePin(self.slotID, worn)
                return
            end
            -- With Hover open the picker is already up; a click shouldn't close it.
            if db.hoverOpen and flyout:IsShown() and flyout.owner == self then return end
            ToggleFlyout(self)
        end)

        btn:SetScript("OnEnter", function(self)
            -- Hover open: show the picker as soon as the mouse is on the slot.
            -- It closes on its own once the mouse leaves both.
            if db.hoverOpen and not (flyout:IsShown() and flyout.owner == self) then
                ToggleFlyout(self)
            end
            if db.noTooltip then return end  -- Block tooltip
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            if GetInventoryItemID("player", self.slotID) then
                GameTooltip:SetInventoryItem("player", self.slotID)
            else
                GameTooltip:SetText(SLOT[self.slotID].name)
            end
            local use, pick = "Left-click", "Right-click"
            if SV(self.slotID, "clickMode") == "swap" then use, pick = pick, use end
            GameTooltip:AddLine(" ")
            local id = GetInventoryItemID("player", self.slotID)
            local p = id and PROCS[id]
            if p then
                GameTooltip:AddLine(("Proc: %ds buff%s"):format(p.dur,
                    p.icd and (" · %ds internal cooldown"):format(p.icd) or ""), 0.8, 0.8, 0.8)
                local u = lastUptime[id]
                if u then
                    GameTooltip:AddLine(("Last fight: %d%% uptime · %d proc%s · %ds"):format(
                        u.pct, u.procs, u.procs == 1 and "" or "s", math.floor(u.dur + 0.5)), 0.8, 0.8, 0.8)
                end
            end
            GameTooltip:AddLine(use .. ": use   " .. pick .. ": swap", 0.6, 0.6, 0.6)
            GameTooltip:Show()
        end)
        btn:SetScript("OnLeave", GameTooltip_Hide)

        ApplyClickMode(btn)
        buttons[slotID] = btn
        return btn
    end

    -------------------------------------------------------------------------------
    --  Layout & positioning
    -------------------------------------------------------------------------------
    -- Every bar there can be: the two shared ones, plus one per slot for slots
    -- set to their own bar. Bars without any slots on them stay hidden.
    local BARS = { "TRINKETS", "WEAPONS", 16, 17, 18, 13, 14, 8 }
    local function BarName(key)
        if key == "TRINKETS" then return "Trinkets" elseif key == "WEAPONS" then return "Weapons" end
        return SLOT[key].name
    end

    local function GetPos(key)
        if key == "TRINKETS" then return db.pos end
        return db.barPos[key]
    end
    local function SetPos(key, p)
        if key == "TRINKETS" then db.pos = p else db.barPos[key] = p end
    end
    local function DefaultPos(key)
        local x, y = 0, 0
        if key == "WEAPONS" then y = -70 end
        for i, id in ipairs(SLOTS) do
            if id == key then x, y = (i - 3) * 70, -140 end
        end
        return { point = "CENTER", relPoint = "CENTER", x = x, y = y }
    end

    local function ApplyPosition()
        if InCombatLockdown() then return end
        for _, key in ipairs(BARS) do
            local p = GetPos(key) or DefaultPos(key)
            bars[key]:ClearAllPoints()
            bars[key]:SetPoint(p.point, UIParent, p.relPoint or p.point, p.x or 0, p.y or 0)
        end
    end

    -- Out of combat a slot fades to its oocAlpha (a share of Opacity), unless the
    -- mouse is on its bar, its picker is open or the bars are unlocked for moving.
    local function ApplyFade()
        if not (db and next(buttons)) then return end
        local combat = InCombat()
        for id, b in pairs(buttons) do
            local a = SV(id, "alpha")
            local awake = combat or not db.locked or b:GetParent():IsMouseOver()
                or (flyout and flyout:IsShown() and flyout.owner == b)
            for _, p in ipairs(b.pins or {}) do awake = awake or (p:IsShown() and p:IsMouseOver()) end
            if not awake then a = a * (SV(id, "oocAlpha") or 1) end
            if b:GetAlpha() ~= a then b:SetAlpha(a) end
        end
    end
    C_Timer.NewTicker(0.15, ApplyFade)

    -- Shows the slots that are on, where the bars may show. "In combat" mode: a secure state driver shows
    -- the slot only while you're in combat (a secure button can't be shown or
    -- hidden from Lua in combat). Shown while unlocked so it can be moved.
    local function ApplyVisibility()
        if InCombatLockdown() then return end
        local here = not db.locked or FF.ShowsHere(db.where)
        for id, b in pairs(buttons) do
            local on = db.slots[id].on and here
            if on and SV(id, "showMode") == "combat" and db.locked then
                RegisterStateDriver(b, "visibility", "[combat] show; hide")
            else
                UnregisterStateDriver(b, "visibility")
                b:SetShown(on and true or false)
            end
        end
    end

    -- The movers: shown on every bar in use while unlocked.
    local function UpdateOverlays(hide)
        for _, f in pairs(bars) do
            if f.overlay then
                f.overlay:SetShown(not hide and not db.locked and (f.count or 0) > 0 and not InCombatLockdown())
            end
        end
    end

    -- /ff move also moves the bars. Their positions stay in the Item Swaps
    -- profile (ffSavePos), not with the other frames'.
    local registered = {}
    local function RegisterMovers()
        for key, f in pairs(bars) do
            if f.count > 0 and not registered[key] and FF.RegisterMover then
                registered[key] = true
                local d = DefaultPos(key)
                FF.RegisterMover(f, "ItemSwaps" .. BarName(key):gsub(" ", ""), d.point, UIParent, d.relPoint, d.x, d.y)
            end
        end
    end

    local needLayout = false -- something changed in combat: laid out when it ends
    local function ApplyLayout()
        if InCombatLockdown() then needLayout = true return end
        needLayout = false
        ApplyVisibility()
        for _, f in pairs(bars) do f.count, f.len, f.thick = 0, 0, 0 end
        for _, id in ipairs(SLOTS) do
            local b = buttons[id]
            local s = SV(id, "size")
            b:SetSize(s, s)
            if db.slots[id].on then
                local f = bars[BarOf(id)]
                if b:GetParent() ~= f then b:SetParent(f) end
                if f.count > 0 then f.len = f.len + db.spacing end
                b:ClearAllPoints()
                if db.vertical then
                    b:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -f.len)
                else
                    b:SetPoint("TOPLEFT", f, "TOPLEFT", f.len, 0)
                end
                f.count, f.len, f.thick = f.count + 1, f.len + s, math.max(f.thick, s)
            end
            b.cd:SetHideCountdownNumbers(not db.cdText)
            LayoutPins(b)
        end
        for _, f in pairs(bars) do
            local w, h = math.max(1, f.len), math.max(1, f.thick)
            if db.vertical then w, h = h, w end
            f:SetSize(w, h)
            f:SetShown(f.count > 0)
        end
        RegisterMovers()
        UpdateOverlays()
        ApplyFade()
        ApplyIconStyleAll()
        if flyout and flyout:IsShown() then flyout:Hide() end
    end

    -------------------------------------------------------------------------------
    --  Own unlock mode
    -------------------------------------------------------------------------------
    local function SetLocked(locked)
        if InCombatLockdown() then Print("Can't do that in combat.") return end
        db.locked = locked
        UpdateOverlays()
        Print(locked and "|cffff4d4dLocked|r" or "|cff4dff4dUnlocked|r")
        ApplyVisibility(); ApplyFade()
        RefreshOptions()
    end

    local function CreateBar(key)
        local bar = CreateFrame("Frame", "FreshFixesSwaps" .. (key == "TRINKETS" and "" or key), UIParent)
        bar:SetMovable(true)
        bar:SetClampedToScreen(true)
        bars[key] = bar
        function bar:ffSavePos(point, relPoint, x, y)
            SetPos(key, point and { point = point, relPoint = relPoint or point, x = x, y = y } or nil)
        end

        local overlay = CreateFrame("Frame", nil, bar, "BackdropTemplate")
        bar.overlay = overlay
        overlay:SetPoint("TOPLEFT", -3, 3)
        overlay:SetPoint("BOTTOMRIGHT", 3, -3)
        overlay:SetFrameLevel(bar:GetFrameLevel() + 20)
        overlay:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
        overlay:SetBackdropColor(1, 1, 1, 0.08)
        overlay:SetBackdropBorderColor(1, 1, 1, 0.7)
        overlay:EnableMouse(true)
        overlay:EnableMouseWheel(true)
        overlay:RegisterForDrag("LeftButton")

        local label = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        label:SetPoint("BOTTOM", overlay, "TOP", 0, 3)
        label:SetText("|cffffffff" .. BarName(key) .. "|r  |cff8c8c8cdrag · scroll: size · right-click: lock|r")

        overlay:SetScript("OnDragStart", function()
            if InCombatLockdown() then return end
            bar:StartMoving()
        end)
        overlay:SetScript("OnDragStop", function()
            bar:StopMovingOrSizing()
            bar:SetUserPlaced(false)
            local point, _, relPoint, x, y = bar:GetPoint(1)
            if point then SetPos(key, { point = point, relPoint = relPoint or point, x = x, y = y }) end
        end)
        overlay:SetScript("OnMouseWheel", function(_, delta)
            if InCombatLockdown() then return end
            db.size = math.max(20, math.min(64, db.size + delta * 2))
            ApplyLayout()
        end)
        overlay:SetScript("OnMouseUp", function(_, mouse)
            if mouse == "RightButton" then SetLocked(true) end
        end)
        overlay:Hide()
    end

    -------------------------------------------------------------------------------
    --  EllesmereUI Unlock Mode integration
    -------------------------------------------------------------------------------
    local euiRegistered = false
    local function RegisterWithEllesmereUI()
        if euiRegistered then return end
        local EUI = _G.EllesmereUI
        if not (EUI and EUI.RegisterUnlockElements) then return end
        euiRegistered = true

        local elems = {}
        for i, key in ipairs(BARS) do
            local elem = {
                key      = "FreshFixesSwaps" .. (key == "TRINKETS" and "" or key),
                label    = "Item Swaps: " .. BarName(key),
                group    = "Action Bars",
                order    = 899 + i,
                noResize = true,
                getFrame = function() return bars[key] end,
                getSize  = function() return bars[key]:GetSize() end,
                savePos  = function(_, point, relPoint, x, y)
                    if point and x and y then
                        SetPos(key, { point = point, relPoint = relPoint or point, x = x, y = y })
                    end
                    if not EUI._unlockActive then ApplyPosition() end
                end,
                loadPos  = function()
                    local p = GetPos(key)
                    if not p then return nil end
                    return { point = p.point, relPoint = p.relPoint or p.point, x = p.x, y = p.y }
                end,
                clearPos = function() SetPos(key, nil) end,
                applyPos = function() ApplyPosition() end,
            }
            -- MakeUnlockElement maps the short field names; keep the others too.
            if EUI.MakeUnlockElement then elem = EUI.MakeUnlockElement(elem) end
            elem.isHidden = function() return (bars[key].count or 0) == 0 end
            elems[i] = elem
        end
        EUI:RegisterUnlockElements(elems)
    end

    -- Coalesce changes into a single relayout on the next frame.
    local layoutQueued = false
    local function ApplyLayoutSoon()
        if layoutQueued then return end
        layoutQueued = true
        C_Timer.After(0, function()
            layoutQueued = false
            ApplyLayout()
        end)
    end

    -------------------------------------------------------------------------------
    --  Profiles
    -------------------------------------------------------------------------------
    -- Re-apply everything once the profile behind db has changed.
    local function ApplyProfile()
        ApplyLayout()
        ApplyPosition()
        for _, b in pairs(buttons) do ApplyClickMode(b) end
        M.UpdateMinimapButton()
        UpdateAll()
        M.RebuildPage()
        C_Timer.After(0.5, CarrotUpdate)
    end

    local function ProfileBlocked()
        if InCombatLockdown() then Print("Can't change profiles in combat.") return true end
    end

    local function UseProfile(name)
        if ProfileBlocked() then return end
        db = BindProfile(name)
        ApplyProfile()
        Print("Profile: |cffffffff" .. name .. "|r")
    end

    -- Overwrite the current profile with a copy of another one.
    local function CopyProfile(from)
        if ProfileBlocked() or not root.profiles[from] then return end
        local name = charState.profile
        local p = root.profiles[name]
        wipe(p)
        for k, v in pairs(root.profiles[from]) do p[k] = DeepCopy(v) end
        db = BindProfile(name)
        ApplyProfile()
        Print("Copied |cffffffff" .. from .. "|r into |cffffffff" .. name .. "|r.")
    end

    local function ResetProfile()
        if ProfileBlocked() then return end
        local name = charState.profile
        wipe(root.profiles[name])
        db = BindProfile(name)
        ApplyProfile()
        Print("Profile |cffffffff" .. name .. "|r reset to defaults.")
    end

    -- Characters using a deleted profile go back to their own on next login.
    local function DeleteProfile(name)
        if name == charState.profile or not root.profiles[name] then return end
        root.profiles[name] = nil
        for _, st in pairs(root.chars) do
            if type(st) == "table" and st.profile == name then st.profile = nil end
        end
        Print("Deleted profile |cffffffff" .. name .. "|r.")
        M.RebuildPage()
    end

    StaticPopupDialogs["FRESHFIXES_ITEMSWAPS"] = {
        text = "%s",
        button1 = YES, button2 = NO,
        OnAccept = function(_, fn) fn() end,
        timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
    }
    local function Confirm(text, fn)
        StaticPopup_Show("FRESHFIXES_ITEMSWAPS", text, nil, fn)
    end

    -------------------------------------------------------------------------------
    --  Minimap button. Left-click: settings. Right-click: rules. Drag: move it.
    -------------------------------------------------------------------------------
    local minimapBtn

    local function PlaceMinimapButton()
        local a = math.rad(db.minimapAngle or 220)
        local r = Minimap:GetWidth() / 2 + 5
        minimapBtn:ClearAllPoints()
        minimapBtn:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * r, math.sin(a) * r)
    end

    local function MinimapClick(button)
        if button == "RightButton" then
            M.OpenPage(3)
        else
            M.OpenPage()
        end
    end

    local function CreateMinimapButton()
        local b = CreateFrame("Button", "FreshFixesSwapMinimap", Minimap)
        b:SetSize(31, 31)
        b:SetFrameStrata("MEDIUM")
        b:SetFrameLevel(8)
        b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        b:RegisterForDrag("LeftButton")
        b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

        local bg = b:CreateTexture(nil, "BACKGROUND")
        bg:SetSize(20, 20)
        bg:SetPoint("TOPLEFT", 7, -5)
        bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")

        local icon = b:CreateTexture(nil, "ARTWORK")
        icon:SetSize(20, 20)
        icon:SetPoint("TOPLEFT", 6, -6)
        icon:SetTexture(FF.MEDIA .. "ItemSwaps")
        if b.CreateMaskTexture and icon.AddMaskTexture then -- round, like other minimap buttons
            local mask = b:CreateMaskTexture()
            mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask",
                "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
            mask:SetAllPoints(icon)
            icon:AddMaskTexture(mask)
        end
        b.icon = icon

        local border = b:CreateTexture(nil, "OVERLAY")
        border:SetSize(53, 53)
        border:SetPoint("TOPLEFT")
        border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

        b:SetScript("OnClick", function(_, button) MinimapClick(button) end)
        b:SetScript("OnMouseDown", function() icon:SetPoint("TOPLEFT", 7, -7) end)
        b:SetScript("OnMouseUp", function() icon:SetPoint("TOPLEFT", 6, -6) end)
        b:SetScript("OnDragStart", function(self)
            self:SetScript("OnUpdate", function()
                local mx, my = Minimap:GetCenter()
                local s = Minimap:GetEffectiveScale()
                local cx, cy = GetCursorPosition()
                db.minimapAngle = math.deg(math.atan2(cy / s - my, cx / s - mx))
                PlaceMinimapButton()
            end)
            GameTooltip:Hide()
        end)
        b:SetScript("OnDragStop", function(self)
            self:SetScript("OnUpdate", nil)
            icon:SetPoint("TOPLEFT", 6, -6)
        end)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:SetText("Item Swaps", 1, 1, 1)
            GameTooltip:AddLine("Left-click: options", 0.8, 0.8, 0.8)
            GameTooltip:AddLine("Right-click: rules", 0.8, 0.8, 0.8)
            GameTooltip:AddLine("Drag: move", 0.8, 0.8, 0.8)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", GameTooltip_Hide)
        minimapBtn = b
    end

    local function UpdateMinimapButton()
        if db.minimapHide then
            if minimapBtn then minimapBtn:Hide() end
            return
        end
        if not minimapBtn then CreateMinimapButton() end
        PlaceMinimapButton()
        minimapBtn:Show()
    end
    M.UpdateMinimapButton = UpdateMinimapButton

    -------------------------------------------------------------------------------
    --  Slash commands
    -------------------------------------------------------------------------------
    local function ShowHelp()
        Print("commands (/tb alone opens the settings):")
        print("  /tb unlock | lock  – move the bars (or use EllesmereUI Unlock Mode)")
        print("  /tb size <20-64>   – button size")
        print("  /tb spacing <0-20> – gap between buttons")
        print("  /tb vertical       – toggle vertical / horizontal")
        print("  /tb dir up|down|left|right – picker direction")
        print("  /tb click          – swap left/right click (use vs. pick)")
        print("  /tb reset          – reset position")
        print("  /tb rules          – the rules")
        print("  /tb minimap        – show / hide the minimap button")
        print("  /tb profile [name] – list profiles, or switch to one")
        print("  /tb fire <name>    – set off rules with a Command trigger")
    end

    SLASH_FRESHFIXESSWAPS1 = "/tb"
    SLASH_FRESHFIXESSWAPS2 = "/trinketbar"
    SLASH_FRESHFIXESSWAPS3 = "/easytrinketbar"
    SLASH_FRESHFIXESSWAPS4 = "/itemswaps"
    SlashCmdList.FRESHFIXESSWAPS = function(msg)
        local cmd, arg = (msg or ""):lower():match("^%s*(%S*)%s*(.-)%s*$")
        if cmd == "" or cmd == "options" or cmd == "config" then
            M.OpenPage()
        elseif cmd == "help" then
            ShowHelp()
        elseif cmd == "adv" or cmd == "advanced" or cmd == "rules" then
            M.OpenPage(3)
        elseif cmd == "minimap" then
            db.minimapHide = not db.minimapHide
            UpdateMinimapButton()
            M.RebuildPage()
        elseif cmd == "fire" then
            -- Command trigger for rules: /tb fire <name>
            M.RemoteFire(arg)
        elseif cmd == "profile" or cmd == "profiles" then
            -- /tb profile           list profiles
            -- /tb profile <name>    use that profile (any case)
            local names = ProfileList()
            local pick
            for _, n in ipairs(names) do if n:lower() == arg then pick = n end end
            if pick then
                UseProfile(pick)
            else
                if arg ~= "" then Print("No profile called \"" .. arg .. "\".") end
                Print("Profile: |cffffffff" .. charState.profile .. "|r. All: " .. table.concat(names, ", "))
            end
        elseif cmd == "unlock" or cmd == "move" then
            SetLocked(false)
        elseif cmd == "lock" then
            SetLocked(true)
        elseif InCombatLockdown() then
            Print("Can't change settings in combat.")
        elseif cmd == "size" and tonumber(arg) then
            db.size = math.max(20, math.min(64, math.floor(tonumber(arg))))
            ApplyLayout()
        elseif cmd == "spacing" and tonumber(arg) then
            db.spacing = math.max(0, math.min(20, math.floor(tonumber(arg))))
            ApplyLayout()
        elseif cmd == "vertical" then
            db.vertical = not db.vertical
            ApplyLayout()
        elseif cmd == "dir" and ({ up = 1, down = 1, left = 1, right = 1 })[arg] then
            db.flyout = arg:upper()
            for _, s in pairs(db.slots) do s.flyout = nil end  -- every slot
            ApplyLayout()
            Print("Picker opens " .. arg .. ".")
        elseif cmd == "click" then
            db.clickMode = (db.clickMode == "swap") and "use" or "swap"
            for _, s in pairs(db.slots) do s.clickMode = nil end  -- every slot
            for _, b in pairs(buttons) do ApplyClickMode(b) end
            Print(db.clickMode == "swap" and "Left-click: swap, right-click: use."
                                          or "Left-click: use, right-click: swap.")
        elseif cmd == "reset" then
            db.pos = nil
            db.barPos = {}
            ApplyPosition()
            Print("Position reset.")
        else
            ShowHelp()
        end
    end
    FF.Command("swaps", SlashCmdList.FRESHFIXESSWAPS, "Item Swaps bars (/tb help lists what they can do)")

    -------------------------------------------------------------------------------
    --  Start & events
    -------------------------------------------------------------------------------
    local ev = CreateFrame("Frame")
    ev:SetScript("OnEvent", function(_, event, arg1)
        if event == "UNIT_AURA" then
            if ScanProcs() then UpdateProcButtons() end

        elseif event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
            -- Text sizes are tied to screen pixels.
            ApplyIconStyleAll()

        elseif event == "GROUP_ROSTER_UPDATE" then
            ApplyLayoutSoon()

        elseif event == "PLAYER_REGEN_DISABLED" then
            -- Can't drag a secure bar in combat; hide the mover until it ends.
            UpdateOverlays(true)
            FightStart()

        elseif event == "PLAYER_REGEN_ENABLED" then
            FightEnd()
            if needLayout then
                ApplyLayout()
                ApplyPosition()
            end
            C_Timer.After(0.2, function() FlushPending(1) end)
            UpdateOverlays()
            OffhandCheck()
            for _, b in pairs(buttons) do ApplyClickMode(b) end
            CarrotUpdate()
            UpdateAll()

        elseif event == "PLAYER_ENTERING_WORLD" then
            -- Login, /reload or a loading screen. Hold mount swaps until things
            -- settle, then catch a swap left over from a logout while mounted.
            mountReady = false
            C_Timer.After(3, function()
                mountReady = true
                for _, slot in ipairs(TRINKETS) do RememberWorn(slot) end
                OffhandCheck()
                CarrotUpdate()
            end)
            UpdateAll()

        elseif event == "PLAYER_ALIVE" or event == "PLAYER_UNGHOST" then
            -- Resurrected: put back anything a mount swap left on you.
            C_Timer.After(0.5, CarrotUpdate)

        elseif event == "PLAYER_MOUNT_DISPLAY_CHANGED" then
            -- IsMounted() can lag the event by a moment.
            C_Timer.After(0.1, CarrotUpdate)

        elseif event == "ZONE_CHANGED_NEW_AREA" then
            -- Riding in or out of a desert zone.
            C_Timer.After(0.5, CarrotUpdate)

        elseif event == "PLAYER_EQUIPMENT_CHANGED" then
            if SLOT[arg1] then
                if SLOT[arg1].weapon then
                    C_Timer.After(0.5, OffhandCheck)  -- once both hands have settled
                elseif SLOT[arg1].trinket and mountReady then
                    RememberWorn(arg1)
                end
                RefreshOptions()
                -- Only drop a queued swap once that exact item is in the slot.
                local want = pending[arg1]
                if want and GetInventoryItemID("player", arg1) == GetItemInfoInstant(want) then
                    pending[arg1] = nil
                end
                UpdateAll()
            end

        else
            UpdateAll()
        end
    end)

    -- For the rules and the settings page
    M.SLOT, M.SLOTS, M.TRINKETS, M.DEFAULTS, M.LOOK_KEYS = SLOT, SLOTS, TRINKETS, DEFAULTS, LOOK_KEYS
    function M.DB() return db end
    function M.Root() return root end
    function M.Profile() return charState.profile end
    M.CharKey, M.OldCharKey, M.SV, M.Print, M.Equip, M.InCombat = CharKey, OldCharKey, SV, Print, Equip, InCombat
    M.ScanBag, M.ScanBagTrinkets, M.GetFontList = ScanBag, ScanBagTrinkets, GetFontList
    M.ApplyLayoutSoon, M.ApplyPosition, M.UpdateAll, M.SetLocked = ApplyLayoutSoon, ApplyPosition, UpdateAll, SetLocked
    M.ProfileList, M.UseProfile, M.CopyProfile, M.ResetProfile = ProfileList, UseProfile, CopyProfile, ResetProfile
    M.DeleteProfile, M.Confirm, M.CarrotUpdate = DeleteProfile, Confirm, CarrotUpdate
    M.MountRestore = { carrot = CarrotRestore, rose = RoseRestore }
    function M.ApplyClickModes()
        for _, b in pairs(buttons) do ApplyClickMode(b) end
    end


    db = LoadProfiles()
    for _, key in ipairs(BARS) do CreateBar(key) end
    for _, slotID in ipairs(SLOTS) do CreateSlotButton(slotID) end
    CreateFlyout()
    ApplyLayout()
    ApplyPosition()
    for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_MOUNT_DISPLAY_CHANGED",
        "PLAYER_ALIVE", "PLAYER_UNGHOST", "ZONE_CHANGED_NEW_AREA", "BAG_UPDATE_DELAYED", "BAG_UPDATE_COOLDOWN",
        "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED", "GET_ITEM_INFO_RECEIVED", "GROUP_ROSTER_UPDATE",
        "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED" }) do
        pcall(ev.RegisterEvent, ev, e)
    end
    ev:RegisterUnitEvent("UNIT_AURA", "player")
    FF.On("FF_ZONE", ApplyLayoutSoon)
    FF.On("FF_RESET_POSITIONS", function()
        db.pos, db.barPos = nil, {}
    end)

    RegisterWithEllesmereUI()
    UpdateMinimapButton()
    if AddonCompartmentFrame and AddonCompartmentFrame.RegisterAddon then
        AddonCompartmentFrame:RegisterAddon({ text = "Item Swaps", icon = FF.MEDIA .. "ItemSwaps", notCheckable = true,
            func = function(_, info) MinimapClick(type(info) == "table" and info.buttonName) end })
    end
    UpdateAll()
    C_Timer.After(1, function()
        RegisterWithEllesmereUI()
        -- Font replacers often apply at login; pick up the final "Game Font".
        fontList = nil
        ApplyIconStyleAll()
    end)
end)
