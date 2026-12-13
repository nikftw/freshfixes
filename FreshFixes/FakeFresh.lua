local _, FF = ...

-- Names and classes of the FakeFresh guild, for previews that need a raid when
-- the guild roster isn't there
-- (guild-races.csv from the raid sim; the class follows each main spec).
FF.FAKEFRESH = {}
for name, class in (
    "Abn:MAGE Acer:DRUID Arcosw:WARRIOR Asmo:PALADIN Bella:PRIEST Blaka:HUNTER Cayy:PRIEST Celer:DRUID " ..
    "Cheesy:DRUID Chill:WARRIOR Corre:DRUID Cowmoomilla:DRUID Critikat:MAGE Crix:WARLOCK Cygg:HUNTER " ..
    "Dakmonkeyz:ROGUE Damir:MAGE Dessima:DRUID Doobsie:HUNTER Dorxim:ROGUE Dunder:PRIEST Eddie:HUNTER " ..
    "Eky:DRUID Ellaerii:PRIEST Erizel:DRUID Gn:WARRIOR Grail:PALADIN Hamatai:SHAMAN Hmmge:MAGE " ..
    "Howarddean:WARRIOR Jolite:MAGE Junglá:MAGE Kimoora:PALADIN Korie:SHAMAN Lakrits:HUNTER Larne:MAGE " ..
    "Marrior:WARRIOR Mvpblaze:ROGUE Nik:PALADIN Nilh:PRIEST Nokra:WARRIOR Oddway:WARLOCK Phil:WARRIOR " ..
    "Plinky:WARRIOR Pumi:WARRIOR Rawbowke:SHAMAN Rents:DRUID Rhône:ROGUE Riv:ROGUE Riyu:WARLOCK " ..
    "Roguish:WARRIOR Ruttie:WARRIOR Shred:DRUID Silt:DRUID Singa:PRIEST Smoshie:PRIEST Spookeh:SHAMAN " ..
    "Staller:PRIEST Steel:WARRIOR Swoosh:SHAMAN Tekz:MAGE Toll:WARLOCK Vasco:PRIEST Void:WARRIOR " ..
    "Wammert:WARLOCK Wandering:PRIEST Winther:PALADIN Yib:PALADIN Ze:SHAMAN Zentrie:PRIEST Zorin:MAGE " ..
    "Ankles:WARRIOR Arcoswf:SHAMAN Borsa:PRIEST Dart:HUNTER Frosty:MAGE Holy:PRIEST Lil:PRIEST Mario:WARRIOR " ..
    "Mazti:MAGE Oddpriest:PRIEST Oddsham:SHAMAN Oddways:WARRIOR Oogey:SHAMAN Sha:SHAMAN Smoothie:PRIEST " ..
    "The:SHAMAN Totemfor:SHAMAN Vessel:SHAMAN Zeba:DRUID"
):gmatch("(%S+):(%u+)") do
    FF.FAKEFRESH[#FF.FAKEFRESH + 1] = { name = name, class = class }
end

-- n random members (all of them when n is nil), in random order: the
-- characters in your guild right now, or the FakeFresh list without a guild
-- (or before the game has sent the roster).
function FF.FakeRaid(n)
    local pool = {}
    if IsInGuild and IsInGuild() and FF.GuildRoster then
        if C_GuildInfo and C_GuildInfo.GuildRoster then
            C_GuildInfo.GuildRoster() -- asks for a fresh roster for next time
        end
        for _, m in pairs(FF.GuildRoster()) do
            if type(m.name) == "string" and m.class then
                pool[#pool + 1] = { name = m.name, class = m.class }
            end
        end
    end
    if #pool == 0 then
        for i, m in ipairs(FF.FAKEFRESH) do
            pool[i] = m
        end
    end
    for i = #pool, 2, -1 do
        local j = math.random(i)
        pool[i], pool[j] = pool[j], pool[i]
    end
    local out = {}
    for i = 1, math.min(n or #pool, #pool) do
        out[i] = pool[i]
    end
    return out
end
