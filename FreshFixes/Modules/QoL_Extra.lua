local _, FF = ...
local M = FF.Module("QoL")

-- More Leatrix Plus features: social filters, chat, interface text/frames,
-- tooltip, system/sound. Part of the "Quality of Life" module; every
-- feature is a toggle in /ff options and does nothing while off.
FF.Init("QoL", function()
    local readable = FF.readable
    local db = FF.DB("qolextra", {
        -- social
        blockPartyInvites = false, blockFriendRequests = false, blockSharedQuests = false,
        blockPetDuels = false,
        inviteWord = false, inviteGuildOnly = true, keyword = "inv",
        -- text
        hideZoneText = true, hideKeybindText = false, hideMacroText = false, noHitIndicators = false,
        -- frames
        noAlerts = false, hideTalkingHead = false, hideBossBanner = false, hideEventToasts = false,
        hideCleanupButtons = false,
        -- tooltip
        tipGuildRank = true, tipTarget = true, tipHideInCombat = false,
        -- system
        noScreenEffects = false, combatPlates = false, noConfirmLoot = false, fasterMovieSkip = true,
        quietRestedEmotes = false, keepAudioSynced = false, trainAll = true,
    })
    db.mute = db.mute or {} -- [soundFileID] = true

    ---------------------------------------------------------------------------
    -- Social
    ---------------------------------------------------------------------------
    -- Whisper-keyword invites
    -- The whisper is the keyword, optionally followed by more ("inv", "Inv pls", "inv!")
    local function isKeyword(msg)
        local keyword = type(db.keyword) == "string" and db.keyword:match("^%s*(.-)%s*$"):lower() or ""
        if keyword == "" or not readable(msg) or type(msg) ~= "string" then
            return false
        end
        local m = msg:lower():match("^%s*(.-)%s*$")
        return m == keyword or (m:sub(1, #keyword) == keyword and m:sub(#keyword + 1, #keyword + 1):match("[%s%p]") ~= nil)
    end

    local function invite(author, retried)
        if IsInGroup() and not (UnitIsGroupLeader("player") or UnitIsGroupAssistant("player")) then
            FF.print(("Not inviting %s: you're not the group leader or an assistant."):format(author))
            return
        end
        if db.inviteGuildOnly and not FF.GuildMember(author) then
            if not retried and IsInGuild() then
                FF.RequestGuildRoster(true) -- roster may not be loaded yet
                C_Timer.After(2, function() invite(author, true) end)
            else
                FF.print(("Not inviting %s: not in your guild (turn off 'Guild members only' to invite anyone)."):format(author))
            end
            return
        end
        if IsInRaid() and GetNumGroupMembers() >= (MAX_RAID_MEMBERS or 40) then
            FF.print(("Not inviting %s: the raid is full."):format(author))
            return
        end
        -- ConvertToRaid is restricted; in combat the invite itself asks to convert
        if IsInGroup() and not IsInRaid() and GetNumGroupMembers() >= 5 and UnitIsGroupLeader("player")
            and not InCombatLockdown() then
            C_PartyInfo.ConvertToRaid()
        end
        -- Forever names are unique without a realm, and each client writes its
        -- own realm on characters, so invite by the name alone
        C_PartyInfo.InviteUnit(author:match("^([^%-]+)") or author)
    end

    M.On("CHAT_MSG_WHISPER", function() return db.inviteWord end, function(_, msg, author)
        if readable(author) and type(author) == "string" and author ~= "" and isKeyword(msg) then
            invite(author)
        end
    end)

    M.On("PARTY_INVITE_REQUEST", function() return db.blockPartyInvites end, function(_, name)
        if db.blockPartyInvites and not FF.IsFriendOrGuild(name) then
            DeclineGroup()
            M.HidePopup("PARTY_INVITE")
        end
    end)

    -- Invite info lives in C_BattleNet on Forever; BNGetFriendInviteInfo is
    -- only a deprecated shim.
    M.On("BN_FRIEND_INVITE_ADDED", function() return db.blockFriendRequests end, function()
        if not db.blockFriendRequests or not BNGetNumFriendInvites or not BNDeclineFriendInvite then
            return
        end
        for i = BNGetNumFriendInvites(), 1, -1 do
            local id
            if C_BattleNet and C_BattleNet.GetFriendInviteInfo then
                local info = C_BattleNet.GetFriendInviteInfo(i)
                id = info and info.inviteID
            elseif BNGetFriendInviteInfo then
                id = BNGetFriendInviteInfo(i)
            end
            if readable(id) and id then
                BNDeclineFriendInvite(id)
            end
        end
    end)

    M.On("QUEST_DETAIL", function() return db.blockSharedQuests end, function()
        local fromPlayer = UnitIsPlayer("npc")
        if db.blockSharedQuests and readable(fromPlayer) and fromPlayer
            and not FF.IsFriendOrGuild((FF.UnitIdentity("npc"))) then
            DeclineQuest()
        end
    end)

    M.On("PET_BATTLE_PVP_DUEL_REQUESTED", function() return db.blockPetDuels end, function()
        if db.blockPetDuels and C_PetBattles and C_PetBattles.CancelPVPDuel then
            C_PetBattles.CancelPVPDuel()
            StaticPopup_Hide("PET_BATTLE_PVP_DUEL_REQUESTED")
        end
    end)



    ---------------------------------------------------------------------------
    -- Interface text and frames
    ---------------------------------------------------------------------------
    local BUTTONS = { "ActionButton", "MultiBarBottomLeftButton", "MultiBarBottomRightButton",
        "MultiBarRightButton", "MultiBarLeftButton", "MultiBar5Button", "MultiBar6Button", "MultiBar7Button" }

    local function applyButtonText()
        for _, prefix in ipairs(BUTTONS) do
            for i = 1, 12 do
                local b = _G[prefix .. i]
                if b then
                    local hotkey = b.HotKey or _G[prefix .. i .. "HotKey"]
                    local name = b.Name or _G[prefix .. i .. "Name"]
                    if hotkey then
                        hotkey:SetAlpha(db.hideKeybindText and 0 or 1)
                    end
                    if name then
                        name:SetAlpha(db.hideMacroText and 0 or 1)
                    end
                end
            end
        end
    end

    local function silence(frame)
        if frame then
            frame:UnregisterAllEvents()
            frame:Hide()
        end
    end

    local function hideForever(region)
        if region then
            region:SetAlpha(0)
            if region.EnableMouse then
                region:EnableMouse(false) -- shown again by the game: at least not clickable
            end
            if region.Hide then
                region:Hide()
            end
        end
    end

    local function applyFrames()
        if db.hideZoneText then
            silence(ZoneTextFrame)
            silence(SubZoneTextFrame)
        end
        if db.noAlerts then
            silence(AlertFrame)
        end
        if db.hideBossBanner then
            silence(BossBanner)
        end
        if db.hideEventToasts then
            silence(EventToastManagerFrame)
        end
        if db.noHitIndicators then
            hideForever(PlayerHitIndicator)
            hideForever(PetHitIndicator)
            if PetHitIndicator and PetHitIndicator.Show then
                hooksecurefunc(PetHitIndicator, "Show", PetHitIndicator.Hide)
            end
            local hit = PlayerFrame and PlayerFrame.PlayerFrameContent
                and PlayerFrame.PlayerFrameContent.PlayerFrameContentMain
                and PlayerFrame.PlayerFrameContent.PlayerFrameContentMain.HitIndicator
            hideForever(hit)
        end
        if db.hideCleanupButtons then
            hideForever(BagItemAutoSortButton)
            hideForever(BankPanel and BankPanel.AutoSortButton)
        end
        applyButtonText()
    end

    -- Talking head: close it right after the game starts playing it (our
    -- event handler could run before the game's and close nothing).
    local function hookTalkingHead()
        local f = TalkingHeadFrame
        if not f or f.ffHooked or not f.PlayCurrent or not f.CloseImmediately then
            return
        end
        f.ffHooked = true
        hooksecurefunc(f, "PlayCurrent", function(self)
            if db.hideTalkingHead then
                self:CloseImmediately()
            end
        end)
    end

    ---------------------------------------------------------------------------
    -- Tooltip: guild rank, unit's target, hide world units in combat
    ---------------------------------------------------------------------------
    local function onUnitTip(tip)
        if tip ~= GameTooltip then
            return
        end
        local _, unit = tip:GetUnit()
        if not readable(unit) or not unit then
            return
        end
        -- Unit APIs can return secret values here (e.g. mouseover units in
        -- combat); a boolean test on one taints and errors, so check first.
        if db.tipHideInCombat and InCombatLockdown() and not IsShiftKeyDown() then
            local inParty, inRaid, isMe = UnitInParty(unit), UnitInRaid(unit), UnitIsUnit(unit, "player")
            if readable(inParty) and readable(inRaid) and readable(isMe)
                and not (inParty or inRaid or isMe) then
                tip:Hide()
                return
            end
        end
        local isPlayer = UnitIsPlayer(unit)
        if db.tipGuildRank and readable(isPlayer) and isPlayer then
            local guild, rank = GetGuildInfo(unit)
            local myGuild = GetGuildInfo("player")
            if readable(guild) and readable(rank) and readable(myGuild)
                and guild and rank and guild == myGuild then
                tip:AddLine("Rank: |cffffffff" .. rank .. "|r", 0.4, 0.8, 1)
            end
        end
        if db.tipTarget then
            local target = UnitName(unit .. "target")
            if readable(target) and target then
                local _, class = UnitClass(unit .. "target")
                local isYou = UnitIsUnit(unit .. "target", "player")
                tip:AddLine("Target: " .. (readable(isYou) and isYou and "|cffff4040YOU|r"
                    or FF.ClassColor(class, target)), 0.4, 0.8, 1)
            end
        end
    end
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, onUnitTip)

    ---------------------------------------------------------------------------
    -- System
    ---------------------------------------------------------------------------
    local function applySystem()
        for _, cvar in ipairs({ "ffxDeath", "ffxNether", "ffxVenari" }) do
            M.ForceCVar(cvar, db.noScreenEffects, 0)
        end
        M.ForceCVar("Sound_OutputDriverIndex", db.keepAudioSynced, 0)
        for id in pairs(db.mute) do
            if MuteSoundFile then
                MuteSoundFile(id)
            end
        end
    end

    local function applyPlates()
        if not InCombatLockdown() then
            M.ForceCVar("nameplateShowEnemies", db.combatPlates, 0)
        end
    end
    local function applyRest()
        M.ForceCVar("Sound_EnableEmoteSounds", db.quietRestedEmotes, IsResting() and 0 or 1)
    end

    M.On("PLAYER_REGEN_DISABLED", function() return db.combatPlates end, function()
        if db.combatPlates then
            SetCVar("nameplateShowEnemies", 1)
        end
    end)
    M.On("PLAYER_REGEN_ENABLED", function() return db.combatPlates end, function()
        if db.combatPlates then
            SetCVar("nameplateShowEnemies", 0)
        end
    end)

    M.On("CONFIRM_LOOT_ROLL", function() return db.noConfirmLoot end, function(_, rollID, rollType)
        if db.noConfirmLoot then
            ConfirmLootRoll(rollID, rollType)
            StaticPopup_Hide("CONFIRM_LOOT_ROLL")
        end
    end)
    M.On("LOOT_BIND_CONFIRM", function() return db.noConfirmLoot end, function(_, slot)
        if db.noConfirmLoot then
            ConfirmLootSlot(slot)
            StaticPopup_Hide("LOOT_BIND")
        end
    end)

    M.On("PLAYER_UPDATE_RESTING", function() return db.quietRestedEmotes end, function()
        if db.quietRestedEmotes then
            SetCVar("Sound_EnableEmoteSounds", IsResting() and 0 or 1)
        end
    end)

    M.On("VOICE_CHAT_OUTPUT_DEVICES_UPDATED", function() return db.keepAudioSynced end, function()
        if db.keepAudioSynced and Sound_GameSystem_RestartSoundSystem and not InCinematic() then
            SetCVar("Sound_OutputDriverIndex", "0")
            Sound_GameSystem_RestartSoundSystem()
        end
    end)

    -- Escape skips cinematics without the "are you sure" prompt. Only real
    -- cinematics: vehicle/scene "cinematics" are left to the game's dialog.
    -- StopCinematic is what the dialog's confirm button ends up calling; we
    -- call it directly instead of clicking the Blizzard button.
    local function isEscape(key)
        return key == "ESCAPE" or GetBindingFromClick(key) == "TOGGLEGAMEMENU"
    end

    local function hookMovies()
        if CinematicFrame and not CinematicFrame.ffHooked then
            CinematicFrame.ffHooked = true
            CinematicFrame:HookScript("OnKeyDown", function(self, key)
                if db.fasterMovieSkip and isEscape(key) and self:IsShown() and self.isRealCinematic
                    and StopCinematic then
                    if self.closeDialog then
                        self.closeDialog:Hide()
                    end
                    StopCinematic()
                end
            end)
        end
        if MovieFrame and not MovieFrame.ffHooked then
            MovieFrame.ffHooked = true
            MovieFrame:HookScript("OnKeyUp", function(self, key)
                if db.fasterMovieSkip and isEscape(key) and self:IsShown() then
                    if self.CloseDialog then
                        self.CloseDialog:Hide()
                    end
                    -- FinishMovie is what the dialog's confirm button runs
                    -- (stop, hide, give the UI back)
                    if self.FinishMovie then
                        self:FinishMovie()
                    elseif self.StopMovie then
                        self:StopMovie()
                    end
                end
            end)
        end
    end

    -- Trainer: "Train all", beside the game's Train button. Forever's
    -- GetTrainerServiceInfo does not keep the service type in a fixed slot
    -- (same approach as Naowh), and a button parked on the frame corner
    -- covers the spell list so the normal Train button never receives clicks.
    local SERVICE_KINDS = { available = true, unavailable = true, used = true, header = true }

    local function serviceInfo(i)
        local values = { GetTrainerServiceInfo(i) }
        local name = values[1]
        if not (readable(name) and type(name) == "string" and name ~= "") then
            return
        end
        local kind
        for k = 2, #values do
            local v = values[k]
            if readable(v) and type(v) == "string" and SERVICE_KINDS[v] then
                kind = v
                break
            end
        end
        return name, kind
    end

    local function buyAvailable()
        local money = GetMoney() or 0
        local list, count = {}, GetNumTrainerServices() or 0
        for i = 1, count do
            local name, kind = serviceInfo(i)
            local cost, isProfession = GetTrainerServiceCost(i)
            if not (readable(cost) and type(cost) == "number") then
                cost = 0
            end
            local level = select(4, GetTrainerServiceInfo(i))
            local open = kind == "available" or (kind == nil and readable(level) and type(level) == "number"
                and level > 0 and level <= (UnitLevel("player") or 0))
            -- a profession fills one of your two slots: the game asks first, so skip it
            if name and open and not isProfession and cost <= money then
                list[#list + 1] = { index = i, name = name, cost = cost }
            end
        end
        -- Highest index first: buying reindexes the list under it.
        table.sort(list, function(a, b)
            return a.index > b.index
        end)
        local n = 0
        for _, o in ipairs(list) do
            if o.cost <= money and serviceInfo(o.index) == o.name then
                BuyTrainerService(o.index)
                money = money - o.cost
                n = n + 1
            end
        end
        if n > 0 then
            FF.print(("Trained %d skills"):format(n))
        end
    end

    local function placeTrainAll()
        local frame = ClassTrainerFrame
        local train = ClassTrainerTrainButton or (frame and frame.TrainButton)
        local b = frame and frame.ffTrainAll
        -- pet skills cost training points, not gold: no button there
        local pet = C_Trainer and C_Trainer.GetTrainerType and C_Trainer.GetTrainerType() == Enum.TrainerType.Pet
        if not db.trainAll or not frame or not train or pet then
            if b then
                b:Hide()
            end
            return
        end
        if not b then
            b = FF.UI.Button(frame, "Train all", 80, 22, buyAvailable)
            frame.ffTrainAll = b
        end
        local h = tonumber(train:GetHeight())
        b:SetHeight(h and h > 1 and h or 22)
        b:ClearAllPoints()
        b:SetPoint("RIGHT", train, "LEFT", -2, 0)
        b:SetFrameLevel(train:GetFrameLevel() + 2)
        b:Show()
    end

    local function hookTrainer()
        local frame = ClassTrainerFrame
        if not frame or frame.ffTrainHook then
            return
        end
        frame.ffTrainHook = true
        frame:HookScript("OnShow", placeTrainAll)
    end

    M.On("ADDON_LOADED", function() return db.trainAll end, function(_, name)
        if name == "Blizzard_TrainerUI" then
            hookTrainer()
            placeTrainAll()
        end
    end)
    M.On("TRAINER_SHOW", function() return db.trainAll end, function()
        hookTrainer()
        placeTrainAll()
    end)

    FF.On("FF_READY", function()
        applyFrames()
        applySystem()
        applyPlates()
        applyRest()
        hookMovies()
        hookTalkingHead()
        hookTrainer()
        placeTrainAll()
    end)

    -- Optional overrides; nil means "leave the game's setting alone"
    local function applyFonts()
        if db.questFont and QuestFont then
            local font, _, flags = QuestFont:GetFont()
            QuestFont:SetFont(font, db.questFont, flags)
        end
        if db.weather then
            SetCVar("weatherDensity", db.weather)
        end
    end
    FF.On("FF_READY", applyFonts)

    FF.Settings("QoL", function(L)
        local main = FF.modules.QoL.main
        local mdb = main.db
        local function T(text, d, key, fn, tip)
            L:Toggle(text, d, key, { tip = tip, onChange = function()
                if fn then
                    fn()
                end
                M.Relisten()
            end })
        end

        L:Header("Vendors")
        T("Auto repair", mdb, "repair")
        L:Toggle("Use guild funds first", mdb, "guildRepair", { dep = function() return mdb.repair end, indent = 12 })
        L:Toggle("Print repair cost", mdb, "repairSummary", { dep = function() return mdb.repair end, indent = 12 })
        T("Sell grey items (hold Shift to skip)", mdb, "sellJunk")
        L:Toggle("Print what was sold", mdb, "sellSummary", { dep = function() return mdb.sellJunk end, indent = 12 })
        T("'Train all' button at trainers", db, "trainAll", placeTrainAll)

        L:Header("Looting and items")
        T("Faster auto loot", mdb, "fasterLoot")
        T("Skip loot roll / bind confirmations", db, "noConfirmLoot")
        T("Pre-fill DELETE when destroying items", mdb, "easyDelete")

        L:Header("Quests and NPCs")
        T("Auto accept and turn in quests", mdb, "autoQuests", nil, "Hold Shift to skip. Repeatable quests and quests that cost gold are left to you.")
        T("Skip single-option gossip", mdb, "skipGossip", nil, "Hold Shift to skip. Never in dungeons and raids.")

        L:Header("Invites and requests")
        T("Decline duels (except friends/guild)", mdb, "declineDuels")
        T("Block pet battle duels", db, "blockPetDuels")
        T("Decline guild invites", mdb, "declineGuildInvites")
        T("Accept invites from friends/guild", mdb, "acceptGroupInvites")
        T("Block party invites from everyone else", db, "blockPartyInvites")
        T("Block Battle.net friend requests", db, "blockFriendRequests", nil, "Declines every open request when a new one comes in")
        T("Block shared quests from strangers", db, "blockSharedQuests")

        L:Header("Whisper invites")
        L:Toggle("Invite people who whisper a keyword", db, "inviteWord", { onChange = M.Relisten })
        L:Input("Keyword", db, "keyword", { dep = function() return db.inviteWord end, indent = 12 })
        L:Toggle("Guild members only", db, "inviteGuildOnly", { dep = function() return db.inviteWord end, indent = 12 })

        L:Header("Death and summons")
        T("Accept summons (out of combat)", mdb, "acceptSummons")
        T("Accept resurrects (not during a boss)", mdb, "acceptResurrect")
        T("Auto release in battlegrounds", mdb, "autoReleasePvP")

        L:Header("Interface")
        T("Hide red error text", mdb, "hideErrors", main.applyErrors)
        T("Hide zone text (reload)", db, "hideZoneText")
        T("Hide keybind text on action bars", db, "hideKeybindText", applyButtonText)
        T("Hide macro text on action bars", db, "hideMacroText", applyButtonText)
        T("Hide portrait damage numbers (reload)", db, "noHitIndicators")
        T("Hide alert toasts (reload)", db, "noAlerts")
        T("Hide talking head", db, "hideTalkingHead")
        T("Hide boss banner (reload)", db, "hideBossBanner")
        T("Hide event toasts (reload)", db, "hideEventToasts")
        T("Hide bag clean-up buttons (reload)", db, "hideCleanupButtons")
        T("Hide action bar gryphons", mdb, "hideGryphons", main.applyGryphons)
        L:Slider("Quest text size", db, "questFont", 8, 24, 1, { onChange = applyFonts,
            fmt = function(v) return v and tostring(v) or "game" end })

        L:Header("Tooltip")
        T("Show guild rank", db, "tipGuildRank", nil, "Members of your own guild")
        T("Show the unit's target", db, "tipTarget")
        T("Hide world units in combat", db, "tipHideInCombat", nil, "Hold Shift to show them")

        L:Header("Camera and graphics")
        -- the Graphics module sets these after us: say so instead of showing a lie
        local function free(cvar)
            return function()
                local g = FF.modules.Graphics
                return not (g and g.loaded and g.Manages and g.Manages(cvar)), "The Graphics page sets this one."
            end
        end
        L:Toggle("Disable screen glow", mdb, "noScreenGlow", { dep = free("ffxGlow"), onChange = main.applyGlow })
        L:Toggle("No death screen effects", db, "noScreenEffects", { dep = free("ffxDeath"), onChange = applySystem })
        T("Enemy nameplates only in combat", db, "combatPlates", applyPlates)
        L:Slider("Weather density", db, "weather", 0, 3, 1, { dep = free("weatherDensity"), onChange = applyFonts,
            fmt = function(v) return v and tostring(v) or "game" end })
        T("Escape skips cinematics instantly", db, "fasterMovieSkip")

        L:Header("Sound")
        T("Silence emote sounds while resting", db, "quietRestedEmotes", applyRest)
        T("Keep audio on the system output device", db, "keepAudioSynced", applySystem)
        L:Input("Muted sound file IDs", db, "_mute", {
            lines = 2,
            get = function()
                local ids = {}
                for id in pairs(db.mute) do
                    ids[#ids + 1] = tostring(id)
                end
                table.sort(ids)
                return table.concat(ids, ", ")
            end,
            set = function(v)
                for id in pairs(db.mute) do
                    if UnmuteSoundFile then
                        UnmuteSoundFile(id)
                    end
                end
                wipe(db.mute)
                for id in v:gmatch("%d+") do
                    db.mute[tonumber(id)] = true
                end
                applySystem()
            end,
            tip = "Comma separated sound file IDs (wago.tools / wowhead list them)",
        })
    end)

    FF.Command("qol", function()
        FF.ShowOptions("QoL")
    end, "quality of life settings")
end)
