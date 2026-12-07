local _, FF = ...
local M = FF.Module("Guild")

-- Guild roster export. Plain text, one member a line. This client does not
-- let addons write public or officer notes (C_GuildInfo.SetNote is reserved
-- for the Blizzard UI), so there is no import.
-- Members come from C_Club, the same source Forever's own Guild window uses
-- (name, rank, both notes in one call). The legacy GetGuildRosterInfo cache
-- is only a fallback. During chat lockdown (encounters) the game hides this
-- data from addons; the export then says so instead of showing nothing.
FF.Init("Profiles", function()
    local readable = FF.readable
    local NOTE_FORMAT = "# Name | Public note | Officer note"

    -- one line per member: no line breaks, and "|" would break the format
    -- (and start an escape code in the text box)
    local function text(v)
        if readable(v) and type(v) == "string" then
            return (v:gsub("[\r\n]+", " "):gsub("|", "/"))
        end
        return ""
    end

    local function fromClub()
        if not (C_Club and C_Club.GetGuildClubId and C_Club.GetClubMembers and C_Club.GetMemberInfo) then
            return
        end
        local club = C_Club.GetGuildClubId()
        if not club or not readable(club) then
            return
        end
        local ids = C_Club.GetClubMembers(club)
        if type(ids) ~= "table" or not readable(ids) or #ids == 0 then
            return
        end
        local list = {}
        for _, id in ipairs(ids) do
            local m = readable(id) and C_Club.GetMemberInfo(club, id)
            if type(m) == "table" and readable(m.name) and type(m.name) == "string" and m.name ~= "" then
                local rank = m.guildRankOrder
                list[#list + 1] = {
                    name = text(m.name),
                    rank = readable(rank) and type(rank) == "number" and rank or nil,
                    note = text(m.memberNote),
                    officerNote = text(m.officerNote),
                }
            end
        end
        return #list > 0 and list or nil
    end

    local function fromRoster()
        if not GetGuildRosterInfo then
            return
        end
        local list = {}
        for _, r in pairs(FF.GuildRoster()) do
            list[#list + 1] = {
                name = text(r.name),
                rank = readable(r.rankIndex) and type(r.rankIndex) == "number" and r.rankIndex or nil,
                note = text(r.note),
                officerNote = text(r.officerNote),
            }
        end
        return #list > 0 and list or nil
    end

    local function members()
        local ok, list = pcall(fromClub)
        if not (ok and list) then
            ok, list = pcall(fromRoster)
        end
        list = ok and list or nil
        if list then
            table.sort(list, function(a, b)
                if a.rank ~= b.rank then
                    return (a.rank or 99) < (b.rank or 99)
                end
                return a.name < b.name
            end)
        end
        return list
    end

    local function show(list)
        local lines = { NOTE_FORMAT }
        for _, r in ipairs(list) do
            lines[#lines + 1] = ("%s | %s | %s"):format(r.name, r.note, r.officerNote)
        end
        FF.ShowText(("Guild roster (%d members)"):format(#list), table.concat(lines, "\n"))
    end

    local function export()
        if not IsInGuild() then
            FF.print("You're not in a guild.")
            return
        end
        local list = members()
        if list then
            show(list)
            return
        end
        -- nothing loaded yet: ask the server, then try once more
        FF.RequestGuildRoster(true)
        FF.print("Loading the guild roster...")
        C_Timer.After(2, function()
            local again = members()
            if again then
                show(again)
            else
                FF.print("The guild roster isn't available right now (it's hidden during encounters). Open the Guild window once, then try again.")
            end
        end)
    end

    function M.Section(L)
        L:Header("Guild roster")
        L:Desc("Export every member as plain text: Name | Public note | Officer note. This game does not let addons change guild notes.")
        L:Buttons({
            { "Export roster", export },
        })
    end

    FF.Command("guild", function()
        export()
    end, "export the guild roster")
end)
