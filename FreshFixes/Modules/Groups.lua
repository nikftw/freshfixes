local _, FF = ...
local M = FF.Module("Groups")

-- Group setup:
--   * Layouts: import (website GROUP string or text) and apply it (move
--     everyone in the raid into their group). Imports are kept in memory only,
--     until the next import or reload. Export gives the raid's current groups.
--   * Assistants: everyone, a list of players, and/or anyone at a guild rank.
--   * Always-mark (MRT style): give players a raid marker and put it back
--     whenever it's removed. Each marker can list several names in priority
--     order - the first one in the group gets it.
-- Names may be "First", "First Surname", "First Surname-Realm" or a nickname.
FF.Init("Groups", function()
    local readable = FF.readable
    local db = FF.DB("groups", {
        everyoneAssist = false, autoPromote = false, promoteByRank = false, promoteRank = 1,
        autoMark = false,
    })
    db.promote = db.promote or {} -- [name] = true
    local current -- last imported layout: { name, groups = { {names...} x8 } }
    db.marks = db.marks or {}     -- [1..8] = "Name, Name"

    local STEP_DELAY = 0.4   -- after the game confirms a move (GROUP_ROSTER_UPDATE)
    local MOVE_TIMEOUT = 2   -- no confirmation: look again anyway

    local function trim(s)
        return s:match("^%s*(.-)%s*$")
    end

    -- Group changes, promotes and assists are never attempted in combat or
    -- while Forever's encounter restriction is on.
    local function blocked()
        if InCombatLockdown() then
            return true
        end
        local R, T = C_RestrictedActions, Enum.AddOnRestrictionType
        if R and R.IsAddOnRestrictionActive and T then
            if (T.Combat and R.IsAddOnRestrictionActive(T.Combat))
                or (T.Encounter and R.IsAddOnRestrictionActive(T.Encounter)) then
                return true
            end
        end
        return false
    end

    ---------------------------------------------------------------------------
    -- Name -> unit in my group (surname and nickname safe)
    ---------------------------------------------------------------------------
    local function squash(s)
        return (s:gsub("%s", ""):lower())
    end

    -- "First Surname-Realm" -> "firstsurname". Realms differ per Forever
    -- client, so they never take part in matching.
    local function bare(s)
        return squash(s:match("^(.-)%-") or s)
    end

    -- Chat / note decorations: colour codes, textures, escaped pipes
    local function decolor(s)
        s = s:gsub("||", "|")
        s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|A.-|a", "")
        return s
    end

    -- A pasted name without raid icons ({skull}, {rt1}), role/class tags
    -- ("(Tank)", "[H]", "<MT>"), bullets and quotes.
    local function cleanName(n)
        n = decolor(n):gsub("{.-}", ""):gsub("%b()", ""):gsub("%b[]", ""):gsub("%b<>", "")
        n = n:gsub("[%*\"`]", "")
        n = trim(n):gsub("^[%-%+>]+%s*", ""):gsub("^%d+[%.%)]%s*", "") -- "1. Name"
        return trim(n)
    end

    function M.FindUnit(name)
        name = cleanName(name)
        local want = name ~= "" and bare(name)
        if not want or want == "" then
            return
        end
        -- One word ("Shane", "Shane-Realm") may be just the first name
        local single = not trim(name:match("^[^%-]*")):find("%s")
        local firstHit, firstCount = nil, 0
        for _, u in ipairs(FF.GroupUnits()) do
            local display, key = FF.UnitIdentity(u)
            if key then
                if FF.BareKey(key) == want then
                    return u -- "First Surname" (or single-word name) matches exactly
                end
                local nick = FF.NickOr(key)
                if nick and squash(nick) == want then
                    return u
                end
                local first = single and display and display:match("^[^%s%-]+")
                if first and first:lower() == want then
                    firstHit, firstCount = u, firstCount + 1
                end
            end
        end
        if firstCount == 1 then
            return firstHit -- just "First", and only one player has that first name
        end
    end

    ---------------------------------------------------------------------------
    -- Layouts
    ---------------------------------------------------------------------------
    -- Text forms (notes, MRT/ExRT raid group notes, Discord, spreadsheets):
    --   name: Mythic Vexie                        (optional layout name)
    --   1: Fojji Ashmane, Shane, Tankyboy-Forever
    --   Group 1: a, b, c   /   G1 - a; b; c   /   [Group 1] a b c
    --   Group 1              header on its own line, then names below it
    --   a tab-separated sheet whose header row is "Group 1 <tab> Group 2 ..."
    --   just names, one per line: five per group, in order
    -- Names may be split by , ; / | or tabs. Space-separated names are paired
    -- into "First Surname" using the raid and guild rosters.
    local GROUP_WORDS = { [""] = true, g = true, gr = true, grp = true, group = true, party = true, subgroup = true }
    local ROLE_WORDS = { tank = true, tanks = true, mt = true, ot = true, heal = true, heals = true, healer = true,
        healers = true, dps = true, melee = true, ranged = true, caster = true, casters = true, lead = true }
    local LAYOUT_NAME = { name = true, title = true, layout = true }

    -- "Group 1: rest" / "G1 - rest" / "1: rest" -> 1, "rest"
    local function groupLine(line)
        local word, num, rest = line:match("^[%[%(#%*%s]*(%a*)%s*(%d+)%s*[%]%)]?(.*)$")
        num = tonumber(num)
        if not (word and GROUP_WORDS[word:lower()] and num and num >= 1 and num <= 8) then
            return
        end
        local sep, after = rest:match("^%s*([:=%-%.]?)%s*(.*)$")
        if word == "" and sep ~= ":" and sep ~= "=" then
            return -- a bare "1." is a numbered list, not a group
        end
        return num, after
    end

    -- Squashed full names and first names of the raid and the guild
    local function knownNames()
        local known = {}
        local function add(display)
            if type(display) == "string" and display ~= "" then
                known[bare(display)] = true
                local first = display:match("^[^%s%-]+")
                if first then
                    known[first:lower()] = true
                end
            end
        end
        for _, u in ipairs(FF.GroupUnits()) do
            add((FF.UnitIdentity(u)))
        end
        if IsInGuild() then
            for _, m in pairs(FF.GuildRoster()) do
                add(m.name)
            end
        end
        return known
    end

    local function addName(out, n)
        local base = n:match("^[^%-]*")
        if base ~= "" and #n <= 64 and not base:find("[%d:=]") then
            out[#out + 1] = n
        end
    end

    local function splitNames(text, known, out)
        local pieces = {}
        for piece in decolor(text):gmatch("[^,;\t/|]+") do
            pieces[#pieces + 1] = piece
        end
        local spaced = #pieces == 1
        for _, piece in ipairs(pieces) do
            piece = cleanName(piece)
            local words = {}
            for w in piece:gmatch("%S+") do
                words[#words + 1] = w
            end
            if spaced and #words > 1 then
                -- "Fojji Ashmane Shane Withers" or "Shane Fojji Tanky"
                local i = 1
                while i <= #words do
                    local a, b = words[i], words[i + 1]
                    local keep = b and (known[squash(a .. b)]
                        or (#words == 2 and not (known[a:lower()] and known[b:lower()])))
                    if keep then
                        addName(out, a .. " " .. b)
                        i = i + 2
                    else
                        addName(out, a)
                        i = i + 1
                    end
                end
            elseif piece ~= "" then
                addName(out, piece)
            end
        end
    end

    local function parseText(text)
        local known = knownNames()
        local name, lists, loose = nil, {}, {}
        for g = 1, 8 do
            lists[g] = {}
        end
        local any, open, columns, onlyNames = false, nil, nil, true
        for raw in (text .. "\n"):gmatch("([^\n]*)\n") do
            raw = raw:gsub("\r", "")
            local line = trim((decolor(raw):gsub("{.-}", "")))
            local cells
            if raw:find("\t", 1, true) then
                cells = {}
                for c in (raw .. "\t"):gmatch("([^\t]*)\t") do
                    cells[#cells + 1] = trim(c)
                end
            end
            local heads = 0
            for _, c in ipairs(cells or {}) do
                if groupLine(c) then
                    heads = heads + 1
                end
            end
            local key, value = line:match("^(%a+)%s*:%s*(.*)$")
            local g, rest = groupLine(line)
            if key and LAYOUT_NAME[key:lower()] then
                if value ~= "" then
                    name = value:sub(1, 48)
                end
                open = nil
            elseif heads >= 2 then
                -- spreadsheet header row: one column per group
                columns = {}
                for i, c in ipairs(cells) do
                    columns[i] = groupLine(c)
                end
                any, open = true, nil
            elseif columns and cells then
                for i, c in ipairs(cells) do
                    if columns[i] and c ~= "" then
                        splitNames(c, known, lists[columns[i]])
                    end
                end
            elseif g then
                any = true
                if rest ~= "" then
                    splitNames(rest, known, lists[g])
                    open = nil
                else
                    open = g
                end
            elseif line == "" then
                open = nil
            elseif open and (not line:find(":", 1, true) or ROLE_WORDS[(line:match("^(%a+):") or ""):lower()]) then
                splitNames((line:gsub("^%a+:%s*", "")), known, lists[open]) -- "Tank: Name"
            elseif not line:find(":", 1, true) and select(2, cleanName(line):gsub("%S+", "")) <= 2 then
                loose[#loose + 1] = line -- one name per line, no group headers (yet)
            else
                open = nil
                onlyNames = false
            end
        end
        if not any and onlyNames and #loose >= 2 then
            local flat = {}
            for _, l in ipairs(loose) do
                addName(flat, cleanName(l))
            end
            for i = 1, math.min(#flat, 40) do
                table.insert(lists[math.ceil(i / 5)], flat[i])
            end
        end
        -- Each name once, five per group
        local groups, seen, count, extra = {}, {}, 0, 0
        for i = 1, 8 do
            groups[i] = {}
            for _, n in ipairs(lists[i]) do
                local k = bare(n)
                if k ~= "" and not seen[k] then
                    seen[k] = true
                    if #groups[i] < 5 then
                        table.insert(groups[i], n)
                        count = count + 1
                    else
                        extra = extra + 1
                    end
                end
            end
        end
        if count == 0 then
            return
        end
        return name or "Imported", { groups = groups }, extra
    end

    local function fromData(d)
        if type(d) ~= "table" or type(d.groups) ~= "table" then
            return
        end
        local groups = {}
        for i = 1, 8 do
            groups[i] = {}
            for _, n in ipairs(type(d.groups[i]) == "table" and d.groups[i] or {}) do
                if type(n) == "string" and n ~= "" and #groups[i] < 5 then
                    table.insert(groups[i], n:sub(1, 64))
                end
            end
        end
        return type(d.name) == "string" and d.name:sub(1, 48) or "Imported", { groups = groups }
    end

    function M.Import(text)
        local compact = text:gsub("%s", "")
        local name, p, extra
        local chunk = compact:match("!FF:%u+:%d+![%w%+/=]+")
        if chunk then
            name, p = fromData((FF.Decode(chunk, "GROUP")))
        else
            name, p, extra = parseText(text)
        end
        if not name then
            return false
        end
        p.name = name
        current = p
        local n = 0
        for i = 1, 8 do
            n = n + #p.groups[i]
        end
        FF.print(("Loaded layout %s (%d players) - press Apply"):format(name, n))
        if extra and extra > 0 then
            FF.print(("%d more names were left out - a group holds 5"):format(extra))
        end
        return true
    end

    function M.Current()
        return current
    end

    -- The raid's groups right now, as a GROUP string (e.g. for the website)
    function M.Export()
        if not IsInRaid() then
            FF.print("Not in a raid")
            return
        end
        local groups = {}
        for i = 1, 8 do
            groups[i] = {}
        end
        for i = 1, GetNumGroupMembers() do
            local _, _, subgroup = GetRaidRosterInfo(i)
            local display = FF.UnitIdentity("raid" .. i)
            if display and readable(subgroup) and groups[subgroup] then
                table.insert(groups[subgroup], display)
            end
        end
        FF.ShowText("Current raid groups", FF.Encode("GROUP", 1, { name = "Current raid", groups = groups }))
    end

    ---------------------------------------------------------------------------
    -- Apply: move everyone into their group, one move at a time
    ---------------------------------------------------------------------------
    local active, timer

    local function raidMembers()
        local list = {}
        for i = 1, GetNumGroupMembers() do
            local _, _, subgroup = GetRaidRosterInfo(i)
            local key = FF.UnitKey("raid" .. i)
            if key and readable(subgroup) and subgroup then
                list[#list + 1] = { index = i, key = key, group = subgroup }
            end
        end
        return list
    end

    local step
    local function schedule(delay)
        if timer then
            timer:Cancel()
        end
        timer = C_Timer.NewTimer(delay, step)
    end

    -- One move, then wait for the game to confirm it (GROUP_ROSTER_UPDATE)
    -- before reading the roster again: moving off stale indices fails.
    local function move(m, fn, a, b)
        active.steps = active.steps + 1
        active.waiting = { key = m.key, from = m.group }
        fn(a, b)
        schedule(MOVE_TIMEOUT)
    end

    -- Has the player from the last move left their old group yet?
    local function moveDone(w)
        for _, m in ipairs(raidMembers()) do
            if m.key == w.key then
                return m.group ~= w.from
            end
        end
        return true -- left the raid
    end

    step = function()
        timer = nil
        if not active then
            return
        end
        active.waiting = nil
        if GetTime() > active.untilTime or active.steps > 120 then
            FF.print("Group sorting stopped - some moves didn't go through, press Apply again")
            active = nil
            return
        end
        if blocked() then
            FF.print("Group sorting stopped - in combat. Press Apply again afterwards")
            active = nil
            return
        end
        if not IsInRaid() or not FF.IsGroupLead() then
            FF.print("You need to be in a raid with lead or assist to arrange groups")
            active = nil
            return
        end
        local fighting = {}
        for i = 1, GetNumGroupMembers() do
            local u = "raid" .. i
            local fight = UnitAffectingCombat(u)
            if not readable(fight) or fight then
                local n = UnitName(u)
                fighting[#fighting + 1] = readable(n) and n or "?"
            end
        end
        if #fighting > 0 then
            FF.print("Group sorting stopped - in combat: " .. table.concat(fighting, ", "))
            active = nil
            return
        end
        local members, counts = raidMembers(), {}
        for i = 1, 8 do
            counts[i] = 0
        end
        for _, m in ipairs(members) do
            counts[m.group] = (counts[m.group] or 0) + 1
        end
        for _, m in ipairs(members) do
            local want = active.target[m.key]
            if want and want ~= m.group then
                if counts[want] < 5 then
                    move(m, SetRaidSubgroup, m.index, want)
                    return
                end
                -- Group full: swap with someone who doesn't belong there,
                -- ideally someone who belongs in this player's group.
                local swap
                for _, o in ipairs(members) do
                    if o.group == want and active.target[o.key] ~= want then
                        if active.target[o.key] == m.group then
                            swap = o
                            break
                        end
                        swap = swap or o
                    end
                end
                if swap then
                    move(m, SwapRaidSubgroup, m.index, swap.index)
                    return
                end
            end
        end
        FF.print("Groups arranged")
        active = nil
    end

    local lastApply = 0
    function M.Apply()
        local p = current
        if not p then
            FF.print("Import a layout first")
            return
        end
        local name = p.name
        if blocked() then
            FF.print("Can't arrange groups in combat")
            return
        end
        if not IsInRaid() or not FF.IsGroupLead() then
            FF.print("You need to be in a raid with lead or assist to arrange groups")
            return
        end
        if GetTime() - lastApply < 5 then
            FF.print("Please wait a few seconds between group sorts")
            return
        end
        lastApply = GetTime()
        local target, missing = {}, {}
        for g = 1, 8 do
            for _, n in ipairs(p.groups[g]) do
                local u = M.FindUnit(n)
                local key = u and FF.UnitKey(u)
                if key then
                    target[key] = g
                else
                    missing[#missing + 1] = n
                end
            end
        end
        if #missing > 0 then
            FF.print("Not in the raid (or several share that first name):", table.concat(missing, ", "))
        end
        if not next(target) then
            FF.print("Nobody in the layout is in the raid")
            return
        end
        active = { target = target, steps = 0, untilTime = GetTime() + 90 }
        FF.print("Arranging groups for " .. name .. "...")
        schedule(0.2)
    end

    FF.On("GROUP_ROSTER_UPDATE", function()
        if not active then
            return
        end
        if active.waiting then
            -- Another roster change can come first: keep waiting (the
            -- MOVE_TIMEOUT timer still runs) so a swap is never sent twice.
            if moveDone(active.waiting) then
                active.waiting = nil
                schedule(STEP_DELAY)
            end
        elseif not timer then
            schedule(STEP_DELAY)
        end
    end)

    ---------------------------------------------------------------------------
    -- Assistants
    ---------------------------------------------------------------------------
    local promoteTimer, noRoster
    local function promotePass()
        promoteTimer = nil
        if not IsInRaid() or not UnitIsGroupLeader("player") or blocked() then
            return
        end
        -- The bare globals are deprecation fallbacks on Forever (only there
        -- with loadDeprecationFallbacks); C_PartyInfo is the real API.
        local P = C_PartyInfo or {}
        if db.everyoneAssist then
            local everyone = P.SetEveryoneIsAssistant or SetEveryoneIsAssistant
            if everyone and not (IsEveryoneAssistant and IsEveryoneAssistant()) then
                everyone(true)
            end
            return
        end
        local promote = P.PromoteToAssistant or PromoteToAssistant
        if not promote then
            return
        end
        local wanted = {}
        if db.autoPromote then
            for name in pairs(db.promote) do
                local u = M.FindUnit(name)
                if u then
                    wanted[u] = true
                end
            end
        end
        if db.promoteByRank then
            FF.RequestGuildRoster()
            noRoster = next(FF.GuildRoster()) == nil
            for i = 1, GetNumGroupMembers() do
                local u = "raid" .. i
                local display = FF.UnitIdentity(u)
                local r = display and FF.GuildMember(display)
                if r and readable(r.rankIndex) and r.rankIndex and r.rankIndex <= db.promoteRank then
                    wanted[u] = true
                end
            end
        end
        for u in pairs(wanted) do
            if UnitExists(u) and not UnitIsGroupAssistant(u) and not UnitIsGroupLeader(u) then
                promote(u)
            end
        end
    end

    local function queuePromote()
        if (db.autoPromote or db.everyoneAssist or db.promoteByRank) and not promoteTimer then
            promoteTimer = C_Timer.NewTimer(1, promotePass)
        end
    end
    -- from the rank slider: wait until it stops moving
    local function requeuePromote()
        if promoteTimer then
            promoteTimer:Cancel()
            promoteTimer = nil
        end
        queuePromote()
    end
    FF.On("GROUP_ROSTER_UPDATE", queuePromote)
    FF.On("GUILD_ROSTER_UPDATE", function()
        if noRoster then -- it hadn't loaded at the last pass
            noRoster = false
            queuePromote()
        end
    end)
    FF.On("PLAYER_REGEN_ENABLED", queuePromote) -- catch up on joins during combat

    ---------------------------------------------------------------------------
    -- Always-mark (MRT Marks)
    ---------------------------------------------------------------------------
    local MARKS = { "Star", "Circle", "Diamond", "Triangle", "Moon", "Square", "Cross", "Skull" }

    local function canMark()
        if not IsInGroup() then
            return false
        end
        return not IsInRaid() or UnitIsGroupLeader("player") or UnitIsGroupAssistant("player")
    end

    local function markPass()
        if not db.autoMark or FF.marksBlocked or not canMark() then
            return
        end
        local used = {}
        for i = 1, 8 do
            local list = db.marks[i]
            if list and list ~= "" then
                for name in list:gmatch("[^,]+") do
                    local u = M.FindUnit(name)
                    if u and not used[u] then
                        used[u] = true
                        local mark = GetRaidTargetIndex(u)
                        if readable(mark) and mark ~= i then
                            SetRaidTarget(u, i)
                        end
                        break
                    end
                end
            end
        end
    end

    local markTicker
    local function markChanged()
        C_Timer.After(0.2, markPass)
    end
    local function updateMarking()
        local want = db.autoMark and not FF.marksBlocked and IsInGroup()
        FF.Listen("RAID_TARGET_UPDATE", markChanged, want)
        if want and not markTicker then
            markTicker = C_Timer.NewTicker(2, markPass)
        elseif not want and markTicker then
            markTicker:Cancel()
            markTicker = nil
        end
        if want then
            markPass()
        end
    end
    FF.On("GROUP_ROSTER_UPDATE", updateMarking)
    FF.On("FF_READY", updateMarking)

    ---------------------------------------------------------------------------
    -- Settings
    ---------------------------------------------------------------------------
    local function importWindow()
        FF.ShowText("Import group layouts", "", function(text)
            if not M.Import(text) then
                return "No layout found - paste a Fresh Fixes GROUP string, 'Group 1: Name, Name' lines (MRT note style), or names one per line"
            end
            FF.RebuildSettings("Groups")
        end)
    end

    FF.Settings("Groups", function(L)
        L:Header("Layouts")
        L:Desc("Import a layout from the website, an MRT/ExRT note ('Group 1: First Surname, Name, ...' or a 'Group 1' header with names below), a sheet with Group 1..8 columns, or just names one per line (five per group). Then Apply moves everyone in the raid into their group, one move at a time. Export gives the raid's current groups. A loaded layout is kept until you reload or log out.")
        L:Buttons({
            { "Import", importWindow },
            { "Apply", function() M.Apply() end, "Needs raid lead or assist, out of combat" },
            { "Export", function() M.Export() end, "Copy the raid's current groups as a layout string" },
        })
        local status = L:Custom(24, function(f)
            f.text = FF.Text(f, "small")
            f.text:SetPoint("LEFT", 12, 0)
        end)
        L:Track({
            Refresh = function()
                local p = current
                if p then
                    local n = 0
                    for i = 1, 8 do
                        n = n + #p.groups[i]
                    end
                    status.text:SetText(("Loaded: %s (%d players)"):format(p.name, n))
                else
                    status.text:SetText(FF.Hex(FF.C.muted) .. "No layout loaded|r")
                end
            end,
        })

        L:Header("Assistants")
        L:Toggle("Make everyone assistant", db, "everyoneAssist", { onChange = queuePromote,
            tip = "Turning this off doesn't demote anyone" })
        local notAll = function() return not db.everyoneAssist end
        L:Toggle("Promote by guild rank", db, "promoteByRank", { dep = notAll, onChange = queuePromote })
        L:Slider("Rank and above (0 = GM)", db, "promoteRank", 0, 9, 1, { dep = function() return notAll() and db.promoteByRank end, indent = 12,
            onChange = requeuePromote, tip = "Guild rank index - 0 is the guild master, 1 the next rank down, ..." })
        L:Toggle("Promote these players", db, "autoPromote", { dep = notAll, onChange = queuePromote })
        L:Input("Players (comma separated)", db, "_promote", {
            lines = 3, indent = 12,
            dep = function() return notAll() and db.autoPromote end,
            get = function()
                local names = {}
                for n in pairs(db.promote) do
                    names[#names + 1] = n
                end
                table.sort(names)
                return table.concat(names, ", ")
            end,
            set = function(v)
                wipe(db.promote)
                for n in v:gmatch("[^,\n]+") do
                    n = trim(n)
                    if n ~= "" then
                        db.promote[n] = true
                    end
                end
                queuePromote()
            end,
        })

        L:Header("Always-mark players")
        L:Desc("Give a player a raid marker and put it back if it's removed. List several names for one marker (comma separated) - the first one in your group gets it. Needs lead or assist in raids.")
        L:Toggle("Keep these markers on", db, "autoMark", { onChange = updateMarking })
        for i = 1, 8 do
            L:Input(("|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_%d:14|t  %s"):format(i, MARKS[i]), db.marks, i, {
                width = 260, indent = 12, dep = function() return db.autoMark end, onChange = markPass,
            })
        end
    end)

    FF.Command("group", function(rest)
        local cmd = rest:match("^(%S*)"):lower()
        if cmd == "apply" then
            M.Apply()
        elseif cmd == "export" then
            M.Export()
        elseif cmd == "import" then
            importWindow()
        else
            FF.ShowOptions("Groups")
        end
    end, "group layouts, assistants, markers (opens settings)")
end)
