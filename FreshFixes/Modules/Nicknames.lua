local _, FF = ...
local M = FF.Module("Nicknames")

-- Guild nicknames. Officers (guild rank 0 or 1, or a rank named Officer) keep one list and push it
-- to the guild when they want. Everyone else accepts that push and replaces
-- their list with it.
--   * Forever has no realms: a character is "First Surname", unique per
--     region. Nicknames are keyed by that name alone ("nik palatoo"), so the
--     realm each beta client tacks on (its OWN realm, for everyone) and
--     Forever's habit of putting the surname where the realm goes
--     ("Nik-Palatoo") never matter. Any name shape finds the entry.
--   * One nickname can cover alts: edit as "Nick: Char1, Char2". A BattleTag
--     ("Name#1234") entry covers every character of a Battle.net friend.
--   * Shown on Blizzard unit frames (player, target, focus, party, raid), in
--     chat, tooltips, WeakAuras and the add-on frames in NicknamesFrames.lua.
-- Comms tag "K": P<str> officer push, G status query, R<stamp>:<count>:<hash>
-- status reply (all on GUILD). Strings: NICK:1 (FORMATS.md)
FF.Init("Nicknames", function()
    local readable = FF.readable
    local db = FF.DB("nicknames", {
        tooltip = true, frames = true, chat = true, weakauras = true,
        elvui = true, grid2 = true, vuhdo = true, ellesmere = true,
    })
    M.db = db
    db.map = db.map or {}     -- [name key or "bt:name#1234"] = nickname
    db.names = db.names or {} -- [name key] = "First Surname" as written

    local function clean(n)
        if type(n) ~= "string" then
            return
        end
        n = n:gsub("[%c|~]", ""):match("^%s*(.-)%s*$")
        if n ~= "" and #n <= 24 then
            return n
        end
    end

    ---------------------------------------------------------------------------
    -- Names
    ---------------------------------------------------------------------------
    local function norm(s)
        return (s:lower():gsub("%s+", " "):match("^%s*(.-)%s*$"))
    end
    local function squash(s)
        return (s:gsub("%s", ""))
    end
    local function firstWord(s)
        return s:match("^%S+")
    end

    -- Realm suffixes seen in the guild roster ("First Surname-Realm") and our
    -- own. Beta realms ("ClassicBetaPvE2") always count.
    local realms, realmsFrom
    local function isRealm(t)
        local roster = FF.GuildRoster()
        if realmsFrom ~= roster then
            realmsFrom, realms = roster, {}
            realms[squash(norm(GetNormalizedRealmName() or ""))] = true
            local own = (FF.UnitKey("player") or ""):match("%-(.+)$") -- as our own keys spell it
            if own then
                realms[squash(norm(own))] = true
            end
            for _, r in pairs(roster) do
                local tail = r.name:match("%s.-%-(.+)$")
                if tail then
                    realms[squash(norm(tail))] = true
                end
            end
        end
        t = squash(t)
        return realms[t] or t:find("^classicbeta") ~= nil
    end

    -- Any way a name arrives -> key, display. "Nik Palatoo-Realm", "Nik-Realm",
    -- "Nik-Palatoo" (surname in the realm slot), "nikpalatoo-realm" (our
    -- internal keys), "Nik", "Name#1234".
    local function nameKey(s)
        if type(s) ~= "string" or not readable(s) then
            return
        end
        s = s:match("^%s*(.-)%s*$")
        if s == "" then
            return
        end
        if s:find("#", 1, true) then
            return "bt:" .. s:lower(), s
        end
        local head, tail = s:match("^(.-)%-(.+)$")
        head = (head or s):match("^%s*(.-)%s*$")
        if head:find(" ", 1, true) or not tail or isRealm(norm(tail)) then
            return norm(head), head
        end
        local full = head .. " " .. tail:match("^%s*(.-)%s*$")
        return norm(full), full
    end

    local function unitName(unit)
        local first, surname = UnitFullName(unit)
        if readable(first) and readable(surname) and type(first) == "string" and first ~= "" then
            return type(surname) == "string" and surname ~= "" and (first .. " " .. surname) or first
        end
    end

    -- The one rule: a nickname shows only when the character's first AND last
    -- name match a row. A first name alone never matches, and the realm part
    -- is ignored. bySquash also lets our internal keys ("nikpalatoo-realm",
    -- spaces removed) find "nik palatoo"; it only holds full names.
    local bySquash
    local function look(s)
        local k = nameKey(s)
        if not k then
            return
        end
        if k:find("^bt:") or k:find(" ", 1, true) then
            return db.map[k]
        end
        if not bySquash then
            bySquash = {}
            for key, v in pairs(db.map) do
                if key:find(" ", 1, true) then
                    bySquash[squash(key)] = v
                end
            end
        end
        return bySquash[k]
    end

    function M.Get(name)
        return look(name)
    end

    -- where: the "where nicknames show" setting asking (frames, chat, ...)
    function M.For(unit, where)
        return db[where] and M.ForUnit(unit) or nil
    end

    function M.ForUnit(unit)
        if not unit or not readable(unit) or not UnitIsPlayer(unit) then
            return
        end
        local nick = look(unitName(unit))
        if nick or not C_BattleNet or not C_BattleNet.GetAccountInfoByGUID then
            return nick
        end
        local ok, guid = pcall(UnitGUID, unit)
        if ok and guid and readable(guid) then
            local info = C_BattleNet.GetAccountInfoByGUID(guid)
            if info and type(info.battleTag) == "string" then
                return db.map["bt:" .. info.battleTag:lower()]
            end
        end
    end

    -- Global helper for other addons / WeakAuras custom code.
    function FreshFixesUnitName(unit)
        return M.ForUnit(unit) or UnitName(unit)
    end

    local myKey, myName
    local function me()
        if not myKey then
            myName = unitName("player")
            myKey = myName and nameKey(myName)
        end
        return myKey
    end

    local function displayName(key)
        if key:find("^bt:") then
            return key:sub(4)
        end
        return db.names[key] or key:gsub("(%a)(%w*)", function(a, b) return a:upper() .. b end)
    end

    -- Set one character's nickname (nil clears it); drops copies of the same
    -- name stored another way. Returns true when something changed.
    local function setNick(key, nick, display)
        local changed = false
        if not key:find("^bt:") then
            local sq = squash(key:match("^[^%-]+"))
            for k in pairs(db.map) do
                if k ~= key and not k:find("^bt:") and squash(k:match("^[^%-]+")) == sq then
                    db.map[k], db.names[k] = nil, nil
                    changed = true
                end
            end
            if display and display:find(" ", 1, true) then
                db.names[key] = display
            end
        end
        if db.map[key] ~= nick then
            db.map[key] = nick
            changed = true
        end
        bySquash = nil
        return changed
    end

    ---------------------------------------------------------------------------
    -- Unit frames: Blizzard player / target / focus / party, and raid frames
    ---------------------------------------------------------------------------
    -- fromGame: Blizzard just wrote the real name, so remember it; going back
    -- from a nickname restores exactly that text (never looked up again).
    local busy
    local function nameUnitFrame(f, fromGame)
        local fs = f and f.ffName
        if not fs or not f.unit or busy then
            return
        end
        busy = true
        if fromGame then
            f.ffReal = fs:GetText()
        end
        local nick = M.For(f.unit, "frames")
        if nick then
            fs:SetText(nick)
        elseif f.ffNicked and f.ffReal then
            fs:SetText(f.ffReal)
        end
        f.ffNicked = nick ~= nil
        busy = false
    end

    local unitFrames = {}
    local function hookUnitFrames()
        local list = { PlayerFrame, TargetFrame, FocusFrame, TargetFrameToT, FocusFrameToT }
        for i = 1, 4 do
            list[#list + 1] = PartyFrame and PartyFrame["MemberFrame" .. i] or _G["PartyMemberFrame" .. i]
        end
        for _, f in pairs(list) do
            local fs = f and (f.name or f.Name)
            if fs and not f.ffName then
                f.ffName = fs
                unitFrames[#unitFrames + 1] = f
                -- whatever updates the name, put the nickname back on top
                hooksecurefunc(fs, "SetText", function()
                    nameUnitFrame(f, true)
                end)
                nameUnitFrame(f, true)
            end
        end
    end

    -- Raid / party frames and player nameplates (forbidden ones are off
    -- limits). We only ever set the name text. Blizzard's own update is never
    -- called from here: running it from add-on code would taint the frames.
    -- fromGame: Blizzard just wrote the real name, so there is nothing to undo.
    local nicked = setmetatable({}, { __mode = "k" }) -- frames showing a nickname
    local function nameRaidFrame(frame, fromGame)
        if not frame or (frame.IsForbidden and frame:IsForbidden()) or not frame.name or not frame.unit then
            return
        end
        local nick = M.For(frame.unit, "frames")
        if nick then
            frame.name:SetText(nick)
            nicked[frame] = true
        elseif nicked[frame] then
            nicked[frame] = nil
            if not fromGame then -- nickname removed: put the real name back
                local full = frame.optionTable and frame.optionTable.updateNameUsesGetUnitName and not frame.hideRealmName
                frame.name:SetText(GetUnitName(frame.unit, full))
            end
        end
    end

    function M.UpdateFrames()
        bySquash = nil -- the list changed
        if M.RefreshAddons then
            M.RefreshAddons()
        end
        for _, f in ipairs(unitFrames) do
            nameUnitFrame(f)
        end
        for g = 1, 8 do
            for i = 1, 5 do
                nameRaidFrame(_G["CompactRaidGroup" .. g .. "Member" .. i])
            end
        end
        for i = 1, 40 do
            nameRaidFrame(_G["CompactPartyFrameMember" .. i])
            nameRaidFrame(_G["CompactRaidFrame" .. i])
        end
    end

    ---------------------------------------------------------------------------
    -- Chat: the clickable [Name] shows the nickname; the link still points at
    -- the real character, so whispers and menus work as usual.
    -- Done through the game's own chat filters (ChatFrameUtil), which run each
    -- add-on callback in isolation and skip secret names. Nothing here can
    -- taint the chat frames (replacing AddMessage did, and broke /ginvite).
    ---------------------------------------------------------------------------
    -- Swap the visible name in "|cffxxxxxx[Name]|r" (colors, icons and
    -- brackets kept). nil when it can't be found.
    local function swapName(shown, nick)
        local visible = shown:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|A.-|a", ""):gsub("[%[%]]", "")
        visible = visible:match("^%s*(.-)%s*$")
        local s, e = shown:find(visible, 1, true)
        if visible == "" or not s then
            return
        end
        return shown:sub(1, s - 1) .. nick .. shown:sub(e + 1)
    end

    -- Message author: (event, decoratedName, text, senderName, ...)
    local function senderFilter(_, decorated, _, sender)
        local nick = db.chat and look(sender)
        return nick and type(decorated) == "string" and swapName(decorated, nick) or nil
    end

    -- Player links inside system lines ("[Name] has come online.")
    local function linkFilter(_, _, text, ...)
        if not db.chat or not readable(text) or type(text) ~= "string" or not text:find("|Hplayer:", 1, true) then
            return
        end
        local new = text:gsub("(|Hplayer:([^:|]+)[^|]*|h)(.-)(|h)", function(open, target, shown, close)
            local nick = look(target) -- full name in the link, or nothing
            local swapped = nick and swapName(shown, nick)
            return swapped and (open .. swapped .. close) or nil
        end)
        if new ~= text then
            return false, new, ...
        end
    end

    local function hookChat()
        local util = ChatFrameUtil
        if util and util.AddSenderNameFilter then
            util.AddSenderNameFilter(senderFilter)
        end
        local addFilter = util and util.AddMessageEventFilter or ChatFrame_AddMessageEventFilter
        if addFilter then
            addFilter("CHAT_MSG_SYSTEM", linkFilter)
        end
    end

    ---------------------------------------------------------------------------
    -- Text editor format and strings
    ---------------------------------------------------------------------------
    local function toText()
        local by, nicks = {}, {}
        for key, nick in pairs(db.map) do
            if not by[nick] then
                by[nick] = {}
                nicks[#nicks + 1] = nick
            end
            table.insert(by[nick], displayName(key))
        end
        table.sort(nicks, function(a, b)
            return a:lower() < b:lower()
        end)
        local out = { "# Nick: First Surname, Alt Surname, BattleTag#1234   (one nickname per line)" }
        for _, nick in ipairs(nicks) do
            table.sort(by[nick])
            out[#out + 1] = nick .. ": " .. table.concat(by[nick], ", ")
        end
        return table.concat(out, "\n")
    end

    -- A character needs both names ("First Surname"), or it never matches
    local function usable(key)
        return key and (key:find("^bt:") or key:find(" ", 1, true)) and true or false
    end

    -- Our format, and "Nick - First Surname, Alt Surname".
    -- -> { {key, display, nick} }, and the first line that can't be read
    local function parseText(text)
        local out, bad = {}, nil
        for line in (text .. "\n"):gmatch("(.-)\r?\n") do
            line = line:match("^%s*(.-)%s*$")
            if line ~= "" and not line:find("^#") then
                local nick, names = line:match("^(.-)%s*:%s*(.+)$")
                local list = {}
                if nick then
                    for n in names:gmatch("[^,]+") do
                        list[#list + 1] = n
                    end
                else
                    nick, names = line:match("^(%S+)%s+%-%s+(.+)$")
                    for n in (names or ""):gmatch("[^,]+") do
                        list[#list + 1] = n
                    end
                end
                nick = clean(nick)
                if not nick or #list == 0 then
                    bad = bad or line
                end
                for _, n in ipairs(nick and list or {}) do
                    local key, display = nameKey(n)
                    if usable(key) then
                        out[#out + 1] = { key, display, nick }
                    elseif n:find("%S") then
                        bad = bad or line
                    end
                end
            end
        end
        return out, bad
    end

    local function exportString()
        local list = {}
        for key, nick in pairs(db.map) do
            list[#list + 1] = { name = displayName(key), nick = nick }
        end
        table.sort(list, function(a, b)
            return a.name < b.name
        end)
        return FF.Encode("NICK", 1, { nicknames = list, time = db.stamp })
    end

    -- Short fingerprint of the list, so two players can tell if theirs match
    local function listHash()
        local lines = {}
        for key, nick in pairs(db.map) do
            lines[#lines + 1] = key .. "=" .. nick
        end
        table.sort(lines)
        local s, h = table.concat(lines, "\n"), 0
        for i = 1, #s do
            h = (h * 31 + s:byte(i)) % 16777216
        end
        return ("%06x"):format(h), #lines
    end

    -- A push is the whole list. Anything not in it is removed.
    local function applyList(data)
        db.stamp = tonumber(data.time) or 0 -- server time of the officer's push
        wipe(db.map)
        wipe(db.names)
        local n = 0
        for _, e in ipairs(type(data.nicknames) == "table" and data.nicknames or {}) do
            local key, display = nameKey(type(e) == "table" and e.name)
            local nick = key and clean(e.nick)
            if nick and setNick(key, nick, display) then
                n = n + 1
            end
        end
        M.UpdateFrames()
        return n
    end

    ---------------------------------------------------------------------------
    -- Who may push and ask for guild status: guild rank 0 (GM) or 1, or a rank
    -- named Officer. nil = rank unknown.
    ---------------------------------------------------------------------------
    local function officerRank(idx, rankName)
        if type(rankName) == "string" and rankName:lower():find("officer", 1, true) then
            return true
        end
        if type(idx) ~= "number" then
            return nil
        end
        return idx <= 1
    end

    local rosterBy, rosterFrom
    local function member(key)
        local roster = FF.GuildRoster()
        if rosterFrom ~= roster then
            rosterFrom, rosterBy = roster, {}
            for _, r in pairs(roster) do
                local k = nameKey(r.name)
                if k then
                    rosterBy[k] = r
                    local f = firstWord(k)
                    rosterBy["first:" .. f] = rosterBy["first:" .. f] == nil and r or false
                end
            end
        end
        return rosterBy[key] or (key == firstWord(key) and rosterBy["first:" .. key]) or nil
    end

    -- true / false, or nil when the sender isn't in our roster cache yet
    local function isOfficer(key)
        if key == me() then
            local _, rankName, rankIndex = GetGuildInfo("player")
            return officerRank(rankIndex, rankName) == true
        end
        local r = key and member(key)
        return officerRank(r and r.rankIndex, r and r.rank)
    end

    ---------------------------------------------------------------------------
    -- Guild status: which online guild members have nicknames on, and whose
    -- list matches the newest officer push. G = asks the guild,
    -- R<stamp>:<count>:<hash> = a reply. No reply = nicknames off, or no Fresh Fixes.
    ---------------------------------------------------------------------------
    local guildWin
    local replies = {} -- [name key without realm] = { stamp, count, hash }

    local function myReply()
        local hash, count = listHash()
        return { stamp = math.floor(tonumber(db.stamp) or 0), count = count, hash = hash }
    end

    -- Settings page Preview: made-up guild members and replies, shown instead
    -- of the real ones. Nothing is asked or sent; the real replies stay as they are.
    local preview -- { members = { { name, class, reply } }, replies } while previewing

    function M.RefreshGuild()
        if not guildWin or not guildWin:IsShown() then
            return
        end
        local members, pool = {}, replies
        if preview then
            members, pool = preview.members, preview.replies
        else
            local mine = FF.BareKey(FF.UnitKey("player"))
            if mine then
                replies[mine] = myReply()
            end
            for key, m in pairs(FF.GuildRoster()) do
                local bare = FF.BareKey(key)
                if m.online or bare == mine then
                    members[#members + 1] = { m.name:match("^[^%-]+") or m.name, m.class, replies[bare] }
                end
            end
        end
        local ref -- the newest push anyone has
        for _, r in pairs(pool) do
            if not ref or r.stamp > ref.stamp then
                ref = r
            end
        end
        -- someone may have edited their list since: go by what most have
        local votes, best = {}, 0
        for _, r in pairs(pool) do
            if ref and r.stamp == ref.stamp then
                votes[r.hash] = (votes[r.hash] or 0) + 1
                if votes[r.hash] > best then
                    best, ref = votes[r.hash], r
                end
            end
        end
        ref = ref or myReply()
        local muted = FF.Hex(FF.C.muted)
        local list, replied, current = {}, 0, 0
        for _, m in ipairs(members) do
            local r = m[3]
            local e = { name = m[1], class = m[2], order = 1, right = muted .. "no reply|r" }
            if r then
                replied = replied + 1
                local n = ("%d nicknames  "):format(r.count)
                if r.hash == ref.hash then
                    e.order, e.right = 3, n .. "|cff40ff40up to date|r"
                    current = current + 1
                else
                    e.order, e.right = 2, n .. "|cffffc040out of date|r"
                end
            end
            list[#list + 1] = e
        end
        table.sort(list, function(a, b)
            if a.order ~= b.order then
                return a.order < b.order
            end
            return a.name < b.name
        end)
        local rows = {}
        for _, e in ipairs(list) do
            rows[#rows + 1] = { text = FF.ClassColor(e.class, e.name), right = e.right }
        end
        local when = ref.stamp > 0 and date("%d %b %H:%M", ref.stamp) or "never pushed"
        guildWin.title:SetText(("Guild nicknames  %s%d/%d replied, %d up to date · newest %d names, %s|r")
            :format(muted, replied, #list, current, ref.count, when))
        guildWin:SetRows(rows)
    end

    local function guildWindow()
        if not guildWin then
            guildWin = FF.ListWindow("NicknameGuild", "Guild nicknames", 320, 30)
            guildWin.rightWidth = 170
            guildWin:SetGrid(30, 4, 320)
        end
        return guildWin
    end

    local stopPreview
    function M.Guild()
        if not IsInGuild() then
            FF.print("You're not in a guild")
            return
        end
        if not isOfficer(me()) then
            FF.print("Only officers can check guild nickname status")
            return
        end
        if preview then
            stopPreview(true)
        end
        wipe(replies)
        guildWindow():Show()
        FF.RequestGuildRoster(true)
        FF.Send("K", "G", "GUILD")
        M.RefreshGuild()
        C_Timer.After(4, M.RefreshGuild) -- roster update
    end

    do
        local timer, wasShown
        stopPreview = function(keepOpen)
            if timer then
                timer:Cancel()
                timer = nil
            end
            preview = nil
            if keepOpen or wasShown then
                M.RefreshGuild() -- back to the real replies
            else
                guildWin:Hide()
            end
            FF.print("Nicknames preview cleared.")
        end
        function M.Preview()
            if preview then
                stopPreview()
                return
            end
            local now = GetServerTime()
            local newest = { stamp = now - 2 * 3600, count = 42, hash = "a1b2c3" }
            local older = { stamp = now - 9 * 86400, count = 37, hash = "0f1e2d" }
            local oldest = { stamp = now - 40 * 86400, count = 12, hash = "77aa01" }
            preview = {
                replies = { newest, older, oldest },
                members = {
                    { "Aria Stormwind", "MAGE", newest }, { "Brom Ironfist", "WARRIOR", newest },
                    { "Tilda Thornbrook", "DRUID", newest }, { "Lio Brightmane", "PALADIN", newest },
                    { "Nyx Emberfall", "WARLOCK", newest }, { "Kael Dawnwhisper", "PRIEST", older },
                    { "Dunn Oakshield", "WARRIOR", older }, { "Sera Moonsong", "HUNTER", oldest },
                    { "Grek Bonecrusher", "ROGUE" }, { "Vex Shadowmere", "SHAMAN" },
                },
            }
            wasShown = guildWin and guildWin:IsShown()
            guildWindow():Show()
            M.RefreshGuild()
            timer = C_Timer.NewTimer(30, function()
                timer = nil
                stopPreview()
            end)
            FF.print("Nicknames preview for 30s (sample guild, nothing is sent), press Preview again to hide.")
            -- one sample chat line, printed locally only
            if db.chat then
                local name, nick = "Aria Stormwind", "Ari"
                local decorated = "[" .. FF.ClassColor("MAGE", name) .. "]"
                print(("|cff40ff40[Guild]|r %s|cff40ff40: anyone up for Scholomance?|r"):format(swapName(decorated, nick) or decorated))
            else
                FF.print("Nicknames in chat are off, so chat shows real names.")
            end
        end
    end

    FF.OnComm("K", function(payload, channel, display, senderKey)
        if senderKey == FF.UnitKey("player") then
            return -- our own push echoes back
        end
        if payload == "G" then
            if channel ~= "GUILD" then
                return
            end
            -- answer officers only
            local key = nameKey(display)
            local function answer(retry)
                local ok = isOfficer(key)
                if ok == nil and retry then
                    FF.RequestGuildRoster(true) -- asker not in our roster yet
                    C_Timer.After(4, function()
                        answer(false)
                    end)
                elseif ok then
                    C_Timer.After(math.random() * 3, function() -- spread the replies
                        local r = myReply()
                        FF.Send("K", ("R%d:%d:%s"):format(r.stamp, r.count, r.hash), "GUILD")
                    end)
                end
            end
            answer(true)
            return
        end
        local stamp, count, hash = payload:match("^R(%d+):(%d+):(%x+)$")
        if stamp then
            local k = channel == "GUILD" and FF.BareKey(FF.CanonicalKey(senderKey))
            if k then
                replies[k] = { stamp = tonumber(stamp), count = tonumber(count), hash = hash }
                M.RefreshGuild()
            end
            return
        end
        if payload:sub(1, 1) ~= "P" or channel ~= "GUILD" then
            return
        end
        local d = FF.Decode(payload:sub(2), "NICK")
        if not d then
            return
        end
        -- trust only the real sender the game reports, never a name inside the payload
        local from = display
        local key = nameKey(from)
        local function apply(retry)
            local ok = isOfficer(key)
            if ok == nil and retry then
                FF.RequestGuildRoster(true) -- sender not in our roster yet
                C_Timer.After(4, function()
                    apply(false)
                end)
            elseif ok then
                applyList(d)
            end
        end
        apply(true)
    end)

    ---------------------------------------------------------------------------
    -- WeakAuras name functions (same approach as RG Aliases)
    ---------------------------------------------------------------------------
    local function hookWeakAuras()
        local WA = WeakAuras
        if not db.weakauras or not WA or M.waHooked then
            return
        end
        M.waHooked = true
        if WA.GetName then
            local orig = WA.GetName
            WA.GetName = function(name)
                if name then
                    return (db.weakauras and look(name)) or orig(name)
                end
            end
        end
        if WA.UnitName then
            local orig = WA.UnitName
            WA.UnitName = function(unit)
                local name, realm = orig(unit)
                return M.For(unit, "weakauras") or name, realm
            end
        end
        if WA.GetUnitName then
            local orig = WA.GetUnitName
            WA.GetUnitName = function(unit, showServer)
                return M.For(unit, "weakauras") or orig(unit, showServer)
            end
        end
    end

    FF.On("FF_READY", function()
        FF.RequestGuildRoster() -- ranks for incoming pushes
        if db.frames then
            hooksecurefunc("CompactUnitFrame_UpdateName", function(frame)
                nameRaidFrame(frame, true)
            end)
            hookUnitFrames()
        end
        hookChat() -- covers every chat window, new whisper tabs included
        C_Timer.After(2, M.UpdateFrames)
        hookWeakAuras()
    end)
    FF.On("ADDON_LOADED", function(_, name)
        if name == "WeakAuras" or name == "ForeverAuras" then
            hookWeakAuras()
        end
    end)
    local framesPending -- roster changes come in bursts: refresh once
    FF.On("GROUP_ROSTER_UPDATE", function()
        if not framesPending then
            framesPending = true
            C_Timer.After(0.5, function()
                framesPending = false
                M.UpdateFrames()
            end)
        end
    end)

    -- Tooltip: the first line is the unit name. Put the nickname there.
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tip)
        if not db.tooltip or tip ~= GameTooltip then
            return
        end
        local _, unit = tip:GetUnit()
        local nick = M.For(unit, "tooltip")
        local line = nick and GameTooltipTextLeft1
        if line then
            local r, g, b = line:GetTextColor()
            line:SetText(nick)
            line:SetTextColor(r, g, b)
        end
    end)

    FF.Settings("Nicknames", function(L)
        L:Header("Where nicknames show")
        L:Toggle("Blizzard unit frames", db, "frames", { onChange = M.UpdateFrames,
            tip = "Player, target, focus, party and raid frames, and player nameplates. Turning this on takes effect after a reload." })
        L:Toggle("Chat", db, "chat", { tip = "Player names in chat; clicking still whispers the real character" })
        L:Toggle("Unit tooltips", db, "tooltip", { tip = "Replaces the name on the first line of the tooltip" })
        local function has(...)
            local names = { ... }
            return function()
                for _, n in ipairs(names) do
                    if C_AddOns.IsAddOnLoaded(n) then
                        return true
                    end
                end
                return false, names[1] .. " isn't installed or enabled."
            end
        end
        L:Toggle("EllesmereUI raid and unit frames", db, "ellesmere", { dep = has("EllesmereUIRaidFrames", "EllesmereUIUnitFrames", "EllesmereUI"), onChange = M.UpdateFrames })
        L:Toggle("ElvUI tags  [ff:name]", db, "elvui", { dep = has("ElvUI"), tip = "Adds [ff:name], [ff:name:short] (veryshort/medium/long) and [ff:target]. Reload to apply." })
        L:Toggle("Grid2 status", db, "grid2", { dep = has("Grid2"), tip = "Adds the 'Fresh Fixes Nickname' status for text indicators. Reload to apply." })
        L:Toggle("VuhDo bar names", db, "vuhdo", { dep = has("VuhDo"), tip = "Reload to apply." })
        L:Toggle("WeakAuras / ForeverAuras names", db, "weakauras", { dep = has("WeakAuras", "ForeverAuras"), tip = "Reload to apply." })

        L:Header("Nickname list")
        local buttons = {
            { "Edit list", function() FF.Run("nick edit") end, "Nick: First Surname, Alt Surname - one line per player. BattleTag#1234 works too, on unit frames and tooltips. An officer's push replaces your whole list." },
        }
        if IsInGuild() and isOfficer(me()) then -- officers of your current guild only
            buttons[2] = { "Push to guild", function() FF.Run("nick push") end, "Sends your list to everyone in the guild" }
            buttons[3] = { "Guild status", function() FF.Run("nick guild") end, "Which online guild members have nicknames on, and whether their list matches the newest officer push" }
        end
        L:Buttons(buttons)
    end)

    FF.Command("nick", function(rest)
        local cmd, arg = rest:match("^(%S*)%s*(.-)$")
        cmd = cmd:lower()
        if cmd == "list" or cmd == "edit" then
            FF.ShowText("Nicknames", toText(), function(text)
                local list, bad = parseText(text)
                if bad then
                    return "Can't read this line: " .. bad:sub(1, 60)
                end
                wipe(db.map)
                wipe(db.names)
                for _, e in ipairs(list) do
                    setNick(e[1], e[3], e[2])
                end
                M.UpdateFrames()
            end, "Save", "Edit the list, then press Save")
        elseif cmd == "push" then
            if not IsInGuild() then
                FF.print("You're not in a guild")
                return
            end
            if not isOfficer(me()) then
                FF.print("Only officers can push nicknames to the guild")
                return
            end
            if next(db.map) == nil then
                FF.print("Your nickname list is empty: nothing to push")
                return
            end
            db.stamp = GetServerTime()
            FF.Send("K", "P" .. exportString(), "GUILD")
            FF.print("Pushing nicknames to the guild...")
        elseif cmd == "guild" then
            M.Guild()
        elseif cmd == "set" and arg ~= "" then
            local who, nick = arg:match("^(.-)%s*=%s*(.+)$")
            local key, display = nameKey(who)
            if not key then
                FF.print("Usage: /ff nick set First Surname = Nick   (or Name#1234 = Nick)")
                return
            end
            if not usable(key) then
                FF.print("Use the character's first and last name, e.g. /ff nick set Nik Palatoo = Nik")
                return
            end
            nick = clean(nick)
            if not nick then
                FF.print("That nickname is too long (24 letters at most)")
                return
            end
            setNick(key, nick, display)
            M.UpdateFrames()
        else
            print("  /ff nick edit - edit the list (Nick: First Surname, Alt, BattleTag#1234)")
            print("  /ff nick set First Surname = Nick")
            print("  /ff nick push - officers only")
            print("  /ff nick guild - officers only: which online guild members have nicknames on and an up-to-date list")
        end
    end, "nicknames (/ff nick help)")
end)
