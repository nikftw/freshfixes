local _, FF = ...
local M = FF.Module("QoL")

-- Leatrix-Plus-style tweaks, each one a toggle in /ff options.
-- Only the events a feature needs are registered.
FF.Init("QoL", function()
    -- Event handlers that only listen while their setting is on (M.Relisten
    -- re-checks after a settings change). Shared with QoL_Extra.lua.
    M.listeners = M.listeners or {}
    local function on(event, cond, fn)
        M.listeners[#M.listeners + 1] = { event, fn, cond }
    end
    M.On = on
    function M.Relisten()
        for _, l in ipairs(M.listeners) do
            FF.Listen(l[1], l[2], l[3]() and true or false)
        end
    end
    FF.On("FF_READY", function()
        M.Relisten()
    end)
    local db = FF.DB("qol", {
        repair = true, guildRepair = true, sellJunk = true, fasterLoot = true,
        declineDuels = false, declineGuildInvites = false, acceptGroupInvites = false,
        acceptSummons = false, acceptResurrect = false, autoReleasePvP = false,
        hideErrors = true, autoQuests = true, skipGossip = true,
        easyDelete = false, noScreenGlow = true, hideGryphons = false,
        repairSummary = false, sellSummary = false,
    })

    -- Force a game setting while `on`, and put the player's own value back after
    db.oldCVars = db.oldCVars or {}
    function M.ForceCVar(cvar, on, value)
        local ok, now = pcall(C_CVar.GetCVar, cvar)
        if not ok or now == nil then
            return
        end
        if on then
            if db.oldCVars[cvar] == nil then
                -- already forced by an older version: the game's default instead
                db.oldCVars[cvar] = now ~= tostring(value) and now or C_CVar.GetCVarDefault(cvar) or now
            end
            pcall(C_CVar.SetCVar, cvar, tostring(value))
        elseif db.oldCVars[cvar] ~= nil then
            pcall(C_CVar.SetCVar, cvar, db.oldCVars[cvar])
            db.oldCVars[cvar] = nil
        end
    end

    local numSlots, useItem = C_Container.GetContainerNumSlots, C_Container.UseContainerItem

    local function slotInfo(bag, slot)
        local i = C_Container.GetContainerItemInfo(bag, slot)
        if i then
            return i.quality, i.hasNoValue, i.isLocked
        end
    end

    ---------------------------------------------------------------------------
    -- Merchant: repair + sell junk
    ---------------------------------------------------------------------------
    local function sellJunk()
        local sold = 0
        local queue = {}
        for bag = 0, NUM_BAG_SLOTS or 4 do
            for slot = 1, numSlots(bag) or 0 do
                local quality, noValue, locked = slotInfo(bag, slot)
                if quality == 0 and not noValue and not locked then
                    queue[#queue + 1] = { bag, slot }
                end
            end
        end
        local i = 0
        local function nextItem()
            i = i + 1
            local q = queue[i]
            if not q or not MerchantFrame:IsShown() then
                if sold > 0 then
                    if db.sellSummary then
                        FF.print(("Sold %d junk item%s"):format(sold, sold == 1 and "" or "s"))
                    end
                end
                return
            end
            -- Bags can change between sales: only sell if the slot still
            -- holds a grey item.
            local quality, noValue, locked = slotInfo(q[1], q[2])
            if quality == 0 and not noValue and not locked then
                useItem(q[1], q[2])
                sold = sold + 1
            end
            C_Timer.After(0.15, nextItem)
        end
        nextItem()
    end

    local function repair()
        if not CanMerchantRepair() then
            return
        end
        local cost, needed = GetRepairAllCost()
        if not needed or cost <= 0 then
            return
        end
        local useGuild = db.guildRepair and IsInGuild() and CanGuildBankRepair and CanGuildBankRepair()
        if useGuild then
            local limit = GetGuildBankWithdrawMoney and GetGuildBankWithdrawMoney()
            useGuild = limit == -1 or (limit and limit >= cost)
        end
        local function own()
            local left, still = GetRepairAllCost()
            if not still or not left or left <= 0 then
                return
            end
            if GetMoney() >= left then
                RepairAllItems()
                if db.repairSummary then
                    FF.print("Repaired:", FF.Money(left))
                end
            else
                FF.print("Not enough gold to repair")
            end
        end
        if useGuild then
            RepairAllItems(true)
            -- The guild bank itself can be short; if nothing was repaired,
            -- pay from your own gold instead.
            C_Timer.After(0.5, function()
                if not MerchantFrame:IsShown() then
                    return
                end
                local left, still = GetRepairAllCost()
                if still and left and left > 0 then
                    own()
                elseif db.repairSummary then
                    FF.print("Repaired (guild):", FF.Money(cost))
                end
            end)
        else
            own()
        end
    end

    on("MERCHANT_SHOW", function() return db.repair or db.sellJunk end, function()
        if IsShiftKeyDown() then
            return
        end
        if db.repair then
            repair()
        end
        if db.sellJunk then
            sellJunk()
        end
    end)

    ---------------------------------------------------------------------------
    -- Faster auto loot
    ---------------------------------------------------------------------------
    local lastLoot = 0
    on("LOOT_READY", function() return db.fasterLoot end, function()
        if not db.fasterLoot or GetTime() - lastLoot < 0.3 then
            return
        end
        lastLoot = GetTime()
        if GetCVarBool("autoLootDefault") ~= IsModifiedClick("AUTOLOOTTOGGLE") then
            for i = GetNumLootItems(), 1, -1 do
                LootSlot(i)
            end
        end
    end)

    ---------------------------------------------------------------------------
    -- Popups: duels, invites, summons, resurrects
    ---------------------------------------------------------------------------
    -- Hide a game popup now and again next frame: our handler can run before
    -- the game has shown it. PARTY_INVITE's OnHide declines the invite unless
    -- the dialog is marked accepted, so mark it when we accepted.
    local function hidePopup(which, accepted)
        local function hide()
            if accepted and StaticPopup_FindVisible then
                local dialog = StaticPopup_FindVisible(which)
                if dialog then
                    dialog.inviteAccepted = 1
                end
            end
            StaticPopup_Hide(which)
        end
        hide()
        C_Timer.After(0, hide)
    end
    M.HidePopup = hidePopup

    on("DUEL_REQUESTED", function() return db.declineDuels end, function(_, name)
        if db.declineDuels and not FF.IsFriendOrGuild(name) then
            CancelDuel()
            hidePopup("DUEL_REQUESTED")
        end
    end)

    -- Guild invites use GuildInviteFrame, not a StaticPopup; hiding it
    -- declines too.
    on("GUILD_INVITE_REQUEST", function() return db.declineGuildInvites end, function()
        if db.declineGuildInvites then
            DeclineGuild()
            C_Timer.After(0, function()
                if GuildInviteFrame and GuildInviteFrame:IsShown() then
                    GuildInviteFrame:Hide()
                end
            end)
        end
    end)

    on("PARTY_INVITE_REQUEST", function() return db.acceptGroupInvites end, function(_, name)
        if db.acceptGroupInvites and FF.readable(name) and FF.IsFriendOrGuild(name) then
            AcceptGroup()
            hidePopup("PARTY_INVITE", true)
        end
    end)

    on("CONFIRM_SUMMON", function() return db.acceptSummons end, function()
        if not db.acceptSummons then
            return
        end
        C_Timer.After(1, function()
            local pending = not (C_SummonInfo and C_SummonInfo.GetSummonConfirmTimeLeft)
                or (C_SummonInfo.GetSummonConfirmTimeLeft() or 0) > 0
            if pending and not InCombatLockdown() and not UnitAffectingCombat("player") then
                if C_SummonInfo and C_SummonInfo.ConfirmSummon then
                    C_SummonInfo.ConfirmSummon()
                elseif ConfirmSummon then
                    ConfirmSummon()
                end
                StaticPopup_Hide("CONFIRM_SUMMON")
            end
        end)
    end)

    -- The game won't take a resurrect until the corpse recovery delay is up.
    local function acceptRes()
        local encounter = (C_InstanceEncounter and C_InstanceEncounter.IsEncounterInProgress) or IsEncounterInProgress
        if not db.acceptResurrect or (encounter and encounter()) then
            return
        end
        AcceptResurrect()
        StaticPopup_Hide("RESURRECT")
        StaticPopup_Hide("RESURRECT_NO_SICKNESS")
        StaticPopup_Hide("RESURRECT_NO_TIMER")
    end

    on("RESURRECT_REQUEST", function() return db.acceptResurrect end, function()
        local delay = GetCorpseRecoveryDelay and GetCorpseRecoveryDelay() or 0
        if delay > 0 then
            C_Timer.After(delay + 0.2, acceptRes)
        else
            C_Timer.After(0, acceptRes)
        end
    end)

    on("PLAYER_DEAD", function() return db.autoReleasePvP end, function()
        local canRes = false -- soulstone, Reincarnation
        for _, o in ipairs(C_DeathInfo.GetSelfResurrectOptions() or {}) do
            canRes = canRes or o.canUse
        end
        if db.autoReleasePvP and not canRes then
            local _, instanceType = IsInInstance()
            if instanceType == "pvp" then
                C_Timer.After(0.5, function()
                    if UnitIsDead("player") and not UnitIsGhost("player") then
                        RepopMe()
                    end
                end)
            end
        end
    end)

    ---------------------------------------------------------------------------
    -- Quests & gossip (hold Shift to skip)
    ---------------------------------------------------------------------------
    local Gossip = C_GossipInfo
    on("QUEST_DETAIL", function() return db.autoQuests end, function()
        if not db.autoQuests or IsShiftKeyDown() then
            return
        end
        -- Leave to the player: quests that flag you for PvP, and quests
        -- shared by players who aren't friends or guild.
        if QuestFlagsPVP and QuestFlagsPVP() then
            return
        end
        local fromPlayer = UnitIsPlayer("npc")
        if FF.readable(fromPlayer) and fromPlayer and not FF.IsFriendOrGuild((FF.UnitIdentity("npc"))) then
            return
        end
        if QuestGetAutoAccept and QuestGetAutoAccept() then
            -- Already accepted by the game; the Accept button only acknowledges.
            if AcknowledgeAutoAcceptQuest and not (QuestIsFromAreaTrigger and QuestIsFromAreaTrigger()) then
                AcknowledgeAutoAcceptQuest()
            end
            return
        end
        AcceptQuest()
    end)
    on("QUEST_PROGRESS", function() return db.autoQuests end, function()
        -- Quests that take gold are left to the player
        if db.autoQuests and not IsShiftKeyDown() and IsQuestCompletable()
            and not (GetQuestMoneyToGet and GetQuestMoneyToGet() > 0) then
            CompleteQuest()
        end
    end)
    on("QUEST_COMPLETE", function() return db.autoQuests end, function()
        if db.autoQuests and not IsShiftKeyDown() and GetNumQuestChoices() <= 1
            and not (GetQuestMoneyToGet and GetQuestMoneyToGet() > 0) then
            GetQuestReward(GetNumQuestChoices())
        end
    end)
    on("GOSSIP_SHOW", function() return db.autoQuests or db.skipGossip end, function()
        if IsShiftKeyDown() or not Gossip then
            return
        end
        if db.autoQuests then
            for _, q in ipairs(Gossip.GetActiveQuests and Gossip.GetActiveQuests() or {}) do
                if q.isComplete and not q.repeatable then -- repeatable: may cost items, your call
                    Gossip.SelectActiveQuest(q.questID)
                    return
                end
            end
            local available = Gossip.GetAvailableQuests and Gossip.GetAvailableQuests() or {}
            for _, q in ipairs(available) do
                if not q.repeatable and not q.isIgnored then
                    Gossip.SelectAvailableQuest(q.questID)
                    return
                end
            end
        end
        -- Never in dungeons/raids: a lone gossip option there often starts a
        -- boss or event (Hyjal Summit and the like).
        local _, instanceType = IsInInstance()
        if db.skipGossip and instanceType ~= "party" and instanceType ~= "raid"
            and not (Gossip.ForceGossip and Gossip.ForceGossip()) then
            local options = Gossip.GetOptions and Gossip.GetOptions() or {}
            local active = Gossip.GetActiveQuests and Gossip.GetActiveQuests() or {}
            local available = Gossip.GetAvailableQuests and Gossip.GetAvailableQuests() or {}
            -- selectOptionWhenOnlyOption: the game picks it itself
            if #options == 1 and #active == 0 and #available == 0 and options[1].gossipOptionID
                and not options[1].selectOptionWhenOnlyOption then
                Gossip.SelectOption(options[1].gossipOptionID)
            end
        end
    end)

    ---------------------------------------------------------------------------
    -- Settings applied once (and when toggled)
    ---------------------------------------------------------------------------
    local function applyErrors()
        if not UIErrorsFrame then
            return
        end
        if db.hideErrors then
            UIErrorsFrame:UnregisterEvent("UI_ERROR_MESSAGE")
        else
            UIErrorsFrame:RegisterEvent("UI_ERROR_MESSAGE")
        end
    end

    local function applyGlow()
        M.ForceCVar("ffxGlow", db.noScreenGlow, 0)
    end

    -- Forever's bar is MainActionBar; the game re-shows its EndCaps from
    -- UpdateEndCaps (login, Edit Mode), so hide again after it.
    local function hideEndCaps(bar)
        local caps = bar and bar.EndCaps
        if caps and db.hideGryphons and not (InCombatLockdown() and caps:IsProtected()) then
            caps:Hide()
        end
    end

    local function applyGryphons()
        local show = not db.hideGryphons
        for _, bar in pairs({ MainActionBar or false, MainMenuBar or false }) do
            -- Only undo our own hiding; otherwise the game decides
            if bar and bar.EndCaps and (not show or M.capsHidden)
                and not (InCombatLockdown() and bar.EndCaps:IsProtected()) then
                bar.EndCaps:SetShown(show and not bar.hideBarArt)
            end
            if bar and bar.UpdateEndCaps and not bar.ffEndCapHook then
                bar.ffEndCapHook = true
                hooksecurefunc(bar, "UpdateEndCaps", hideEndCaps)
            end
        end
        if MainMenuBarLeftEndCap and (not show or M.capsHidden) then
            MainMenuBarLeftEndCap:SetShown(show)
            MainMenuBarRightEndCap:SetShown(show)
        end
        M.capsHidden = not show
    end

    -- Typing DELETE for good items: fill the box after the game shows the
    -- dialog (a secure post-hook; the dialog's own OnShow is left alone).
    local function hookDelete()
        if M.deleteHooked or not StaticPopup_FindVisible then
            return
        end
        M.deleteHooked = true
        hooksecurefunc("StaticPopup_Show", function(which)
            if (which ~= "DELETE_GOOD_ITEM" and which ~= "DELETE_GOOD_QUEST_ITEM") or not db.easyDelete then
                return
            end
            local dialog = StaticPopup_FindVisible(which)
            local box = dialog and (dialog.GetEditBox and dialog:GetEditBox() or dialog.editBox or dialog.EditBox)
            if box and DELETE_ITEM_CONFIRM_STRING then
                box:SetText(DELETE_ITEM_CONFIRM_STRING)
            end
        end)
    end

    FF.On("FF_READY", function()
        applyErrors()
        applyGlow()
        applyGryphons()
        hookDelete()
    end)

    -- The settings page (QoL_Extra.lua) needs these
    M.main = {
        db = db, applyErrors = applyErrors,
        applyGlow = applyGlow, applyGryphons = applyGryphons,
    }
end)
