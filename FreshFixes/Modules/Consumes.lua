local _, FF = ...
local M = FF.Module("Consumes")

-- Ready check consumables (Nova Consumes / Northern Sky style):
--   * checks the flask, elixirs, food, weapon buffs and other buffs
--     your class/spec should have (and expiring ones), healthstone,
--     missing raid buffs and durability
--   * shows a clickable bar of the consumables you carry so one click rebuffs
--   * "Raid check" asks every Fresh Fixes user to report; a window lists them
-- Comms tag "C": S<flags>  (flags = letters of categories you HAVE)
FF.Init("Consumes", function()
    local readable = FF.readable
    local db = FF.DB("consumes", {
        bar = true,
        barTips = false,
        minMinutes = 5, minDurability = 30,
        raidWarning = false, sound = false, soundKit = "RAID_WARNING",
        barSize = 36, barSeconds = 30, barLabel = false,
        barSpacing = 0, barActive = "hide", barMode = "always", barBorder = 0, barLocked = true,
        barZoom = 0, barBorderStyle = "solid", barAlpha = 100,
        barTextAnchor = "BOTTOMRIGHT", barTextX = -2, barTextY = 2, barTextSize = 14, barOutline = "outline", barFont = false,
    })
    -- where the bar doesn't show (FF.ShowsHere); new: party or raid, in
    -- dungeons and raids only
    db.barOff = db.barOff or { solo = true, world = true, pvp = true }
    db.specs = db.specs or {} -- [class] = spec key, or "auto" (older: one choice per class)
    -- [character] = spec key, read from the talent tree with the most points
    -- the first time the talents can be read; "auto" = read it again
    db.charSpecs = db.charSpecs or {}
    -- The first detection read the client's placeholder spec (always tree 1):
    -- read every character's talents again once
    if not db.talentFix then
        db.talentFix = true
        wipe(db.charSpecs)
    end
    -- Your own lists, made when you edit a template in settings:
    -- [class][spec key] = { { t = line type, items = { itemID, ... }, buffs = { spellID or "name", ... } }, ... }
    db.lists = db.lists or {}
    db.migrated = db.migrated or {} -- [class] = true once the old custom fields were moved into lists
    db.potion = nil
    -- The "What to check" toggles are gone: your list is what gets checked
    for _, k in ipairs({ "flask", "elixir", "food", "weapon", "other", "healthstone", "raidBuffs", "durability" }) do
        db[k] = nil
    end
    -- Potions and runes are no longer tracked: drop them from edited lists too
    for _, specs in pairs(db.lists) do
        for _, lines in pairs(specs) do
            for i = #lines, 1, -1 do
                local l = lines[i]
                if l.items then
                    for j = #l.items, 1, -1 do
                        if l.items[j] == 20520 or l.items[j] == 12662 then
                            table.remove(l.items, j)
                        end
                    end
                end
                if l.t == "potion" or (l.t == "carry" and #(l.items or {}) == 0) then
                    table.remove(lines, i)
                end
            end
        end
    end
    local myClass = select(2, UnitClass("player"))

    ---------------------------------------------------------------------------
    -- Known consumables: a group name, then { name, itemID, buff spell ID }
    -- for each item in it (IDs checked on wowhead.com/forever). The settings
    -- dropdowns offer these; any other item can still be added by ID.
    ---------------------------------------------------------------------------
    local KNOWN = {
        "flask",
        { "Flask of Natural Aggression", 274274, 1293741 },
        { "Flask of Natural Precision", 274275, 1293742 },
        { "Flask of Natural Swiftness", 274276, 1293743 },
        { "Flask of the Titans", 13510, 17626 },
        { "Flask of Supreme Power", 13512, 17628 },
        { "Flask of Distilled Wisdom", 13511, 17627 },
        "elixir",
        { "Elixir of the Mongoose", 13452, 17538 },
        { "Elixir of Ferocity", 250350, 1250985 },
        { "Elixir of the Grizzly", 250351, 1250986 },
        { "Elixir of Greater Agility", 9187, 11334 },
        { "Elixir of Greater Strength", 9206, 11405 },
        { "Elixir of Brute Force", 13453 },
        { "Juju Power", 12451, 16323 },
        { "Elixir of the Phalanx", 250329, 1250920 },
        { "Elixir of Greater Fortitude", 250335, 1250931 },
        { "Elixir of Greater Defense", 13445 },
        { "Gift of Arthas", 9088 },
        { "Major Troll's Blood Elixir", 20004 },
        { "Troll's Blood Elixir", 3826 },
        { "Lesser Troll's Blood Elixir", 3388 },
        { "Greater Arcane Elixir", 13454, 17539 },
        { "Arcane Elixir", 9155, 11390 },
        { "Elixir of Shadow Power", 9264, 11474 },
        { "Elixir of Fire Power", 6373, 7844 },
        { "Elixir of Frost Power", 17708, 21920 },
        { "Elixir of Nature Power", 250343, 1250972 },
        { "Elixir of Holy Power", 21546, 1310077 },
        { "Greater Mageblood Elixir", 250341, 1250948 },
        { "Lesser Mageblood Elixir", 250340, 1250944 },
        { "Elixir of the Owl", 250337, 1250940 },
        { "Elixir of Sages", 250338, 1250941 },
        { "Greater Cleric's Elixir", 250333, 1250926 },
        { "Cleric's Elixir", 250332, 1250925 },
        "food",
        { "Smoked Desert Dumplings", 20452 },
        { "Bear Bruscitti", 250070 },
        { "Steaming Stag Steak", 250071 },
        { "Poached Sunscale Salmon", 13932 },
        { "Mightfish Steak", 13934 },
        { "Grilled Squid", 13928 },
        { "Hot Smoked Bass", 13929 },
        { "Flank au Poivre", 250069 },
        { "Swiftstrike Steak", 250072 },
        { "Jungle Stew", 12212 },
        { "Tender Wolf Steak", 18045 },
        { "Dirge's Kickin' Chimaerok Chops", 21023 },
        { "Savory Turtle Stew", 250068 },
        { "Clam Linguine", 250081 },
        { "Lobster Stew", 13933 },
        { "Baked Salmon", 13935 },
        { "Spotted Yellowtail", 6887 },
        { "Nightfin Soup", 13931 },
        { "Sage's Tea", 249870 },
        { "Bat Hachee", 250067 },
        { "Prehistoric Pulled Raptor", 250075 },
        { "Soaring Pamplona", 250066 },
        { "Runn Tum Tuber Surprise", 18254 },
        { "Blessed Sunfruit", 13810 },
        { "Blessed Sunfruit Juice", 13813 },
        "weapon",
        { "Elemental Sharpening Stone", 18262 },
        { "Dense Sharpening Stone", 12404 },
        { "Dense Weightstone", 12643 },
        { "Brilliant Wizard Oil", 20749 },
        { "Wizard Oil", 20750 },
        { "Brilliant Mana Oil", 20748 },
        { "Lesser Mana Oil", 20747 },
        { "Shadow Oil", 3824 },
        { "Scroll of Imbue Precision", 277502 },
        { "Scroll of Imbue Greater Flame", 277500 },
        { "Scroll of Imbue Greater Frost", 277501 },
        { "Consecrated Sharpening Stone", 23122 },
        { "Blessed Wizard Oil", 23123 },
        { "Frost Oil", 3829 },
        { "Major Firestone", 13701 },
        { "Major Spellstone", 13603 },
        { "Instant Poison VI", 8928 },
        { "Deadly Poison V", 20844 },
        "other",
        { "R.O.I.D.S.", 8410, 10667 },
        { "Lung Juice Cocktail", 8411, 10668 },
        { "Ground Scorpok Assay", 8412, 10669 },
        { "Cerebral Cortex Compound", 8423, 10692 },
        { "Juju Might", 12460, 16329 },
        { "Winterfall Firewater", 12820, 17038 },
        { "Distilled Firewater", 246948, 17038 },
        { "Thistle Tea", 7676 },
        { "Mana Ruby", 8008 },
        { "Spirit of Zanza", 20079 },
        { "Juju Ember", 12455 },
        { "Juju Chill", 12457 },
        { "Crystal Force", 11563 },
        { "Dragonbreath Chili", 12217 },
        { "Scroll of Cat Familiar", 277493 },
        -- buffs come from the item itself (GetItemSpell), so no spell IDs here
        "alcohol",
        { "Rumsey Rum Black Label", 21151 },
        { "Gordok Green Grog", 18269 },
        { "Rumsey Rum Dark", 21114 },
        { "Kreeg's Stout Beatdown", 18284 },
    }
    local ITEM, BYID, POOL = {}, {}, {} -- name -> itemID; itemID -> { name, spell }; group -> { itemID, ... }
    do
        local group
        for _, e in ipairs(KNOWN) do
            if type(e) == "string" then
                group = e
                POOL[group] = {}
            else
                ITEM[e[1]] = e[2]
                BYID[e[2]] = { name = e[1], spell = e[3] }
                table.insert(POOL[group], e[2])
            end
        end
    end

    ---------------------------------------------------------------------------
    -- Templates: the suggested consumables per class and spec (best first,
    -- then alternatives). A line is { type, item name, ... }; ANY item in a
    -- line counts and the click bar offers the first one you carry. Settings
    -- copy a template into db.lists when you edit it, so these stay intact.
    -- Line types: flask, elixir, food (any Well Fed counts), weapon, offhand
    -- (only with an off-hand weapon), buff (other buff),
    -- carry (other item to have in your bags).
    ---------------------------------------------------------------------------
    -- Lines several specs share
    local S = {
        agi = { "elixir", "Elixir of the Mongoose", "Elixir of Ferocity" },
        str = { "elixir", "Juju Power", "Elixir of Greater Strength", "Elixir of Ferocity" },
        tankHp = { "elixir", "Elixir of the Phalanx", "Elixir of Greater Fortitude" },
        spell = { "elixir", "Greater Arcane Elixir", "Arcane Elixir" },
        shadow = { "elixir", "Elixir of Shadow Power" },
        fire = { "elixir", "Elixir of Fire Power" },
        nature = { "elixir", "Elixir of Nature Power" },
        mageblood = { "elixir", "Greater Mageblood Elixir", "Lesser Mageblood Elixir" },
        crit = { "elixir", "Elixir of the Owl", "Elixir of Sages" },
        cleric = { "elixir", "Greater Cleric's Elixir", "Cleric's Elixir" },
        phalanx = { "elixir", "Elixir of the Phalanx" },
        trollsBlood = { "elixir", "Major Troll's Blood Elixir", "Troll's Blood Elixir" },
        tankDrink = { "alcohol", "Rumsey Rum Black Label", "Gordok Green Grog", "Rumsey Rum Dark" },
        casterFood = { "food", "Lobster Stew", "Baked Salmon", "Spotted Yellowtail", "Nightfin Soup" },
        healerFood = { "food", "Sage's Tea", "Bat Hachee", "Prehistoric Pulled Raptor", "Soaring Pamplona" },
        tankFood = { "food", "Dirge's Kickin' Chimaerok Chops", "Savory Turtle Stew", "Clam Linguine" },
        stone = { "weapon", "Elemental Sharpening Stone", "Dense Sharpening Stone", "Dense Weightstone" },
        stoneOH = { "offhand", "Elemental Sharpening Stone", "Dense Sharpening Stone", "Dense Weightstone" },
        oil = { "weapon", "Brilliant Wizard Oil", "Wizard Oil" },
        healOil = { "weapon", "Brilliant Wizard Oil", "Wizard Oil", "Brilliant Mana Oil", "Lesser Mana Oil" },
        ap = { "buff", "Juju Might", "Winterfall Firewater", "Distilled Firewater" },
        scorpok = { "buff", "Ground Scorpok Assay" },
        cortex = { "buff", "Cerebral Cortex Compound" },
    }

    -- tab = talent tab that makes this spec when auto-detecting; tank = only
    -- when tanking (bear form or tank role) / not tanking
    local SPECS = {
        WARRIOR = {
            { key = "arms", name = "Arms", role = "Melee DPS", tab = 1, icon = "Ability_Warrior_SavageBlow",
                { "flask", "Flask of Natural Aggression", "Flask of Natural Precision" }, S.agi, S.str,
                { "food", "Smoked Desert Dumplings", "Bear Bruscitti", "Steaming Stag Steak", "Poached Sunscale Salmon", "Mightfish Steak" },
                S.stone, S.stoneOH, S.roids, S.ap },
            { key = "fury", name = "Fury", role = "Melee DPS", tab = 2, icon = "Ability_Warrior_InnerRage",
                { "flask", "Flask of Natural Aggression", "Flask of Natural Precision" }, S.agi, S.str,
                { "food", "Smoked Desert Dumplings", "Bear Bruscitti", "Steaming Stag Steak", "Poached Sunscale Salmon", "Mightfish Steak" },
                S.stone, S.stoneOH, S.roids, S.ap },
            { key = "prot", name = "Protection", role = "Tank", tab = 3, icon = "Ability_Warrior_DefensiveStance",
                { "flask", "Flask of the Titans", "Flask of Natural Precision" }, S.agi, S.tankHp, S.str, S.tankFood, S.tankDrink,
                S.stone, { "buff", "Lung Juice Cocktail" }, S.ap },
        },
        ROGUE = {
            { key = "assassination", name = "Assassination", role = "Melee DPS", tab = 1, icon = "Ability_Rogue_Eviscerate",
                { "flask", "Flask of Natural Aggression", "Flask of Natural Precision" }, S.agi, S.str,
                { "food", "Flank au Poivre", "Swiftstrike Steak", "Poached Sunscale Salmon", "Mightfish Steak" },
                { "weapon", "Instant Poison VI", "Dense Sharpening Stone", "Elemental Sharpening Stone" },
                { "offhand", "Deadly Poison V", "Dense Sharpening Stone", "Elemental Sharpening Stone" },
                { "carry", "Thistle Tea" }, S.ap, S.scorpok },
            { key = "combat", name = "Combat", role = "Melee DPS", tab = 2, icon = "Ability_BackStab",
                { "flask", "Flask of Natural Precision", "Flask of Natural Aggression" }, S.agi, S.str,
                { "food", "Poached Sunscale Salmon", "Mightfish Steak", "Flank au Poivre", "Swiftstrike Steak" },
                { "weapon", "Instant Poison VI", "Elemental Sharpening Stone", "Dense Sharpening Stone" },
                { "offhand", "Deadly Poison V", "Elemental Sharpening Stone", "Dense Sharpening Stone" },
                { "carry", "Thistle Tea" }, S.ap, S.scorpok },
            { key = "subtlety", name = "Subtlety", role = "Melee DPS", tab = 3, icon = "Ability_Stealth",
                { "flask", "Flask of Natural Precision", "Flask of Natural Aggression" }, S.agi, S.str,
                { "food", "Poached Sunscale Salmon", "Mightfish Steak", "Flank au Poivre", "Swiftstrike Steak" },
                { "weapon", "Instant Poison VI", "Dense Sharpening Stone", "Elemental Sharpening Stone" },
                { "offhand", "Deadly Poison V", "Dense Sharpening Stone", "Elemental Sharpening Stone" },
                { "carry", "Thistle Tea" }, S.ap, S.scorpok },
        },
        HUNTER = {
            { key = "bm", name = "Beast Mastery", role = "Ranged DPS", tab = 1, icon = "Ability_Hunter_BeastTaming",
                { "flask", "Flask of Natural Aggression", "Flask of Natural Precision" }, S.agi, S.str, S.mageblood,
                { "food", "Flank au Poivre", "Swiftstrike Steak", "Jungle Stew", "Tender Wolf Steak" },
                { "weapon", "Lesser Mana Oil" }, S.ap, S.scorpok },
            { key = "mm", name = "Marksmanship", role = "Ranged DPS", tab = 2, icon = "Ability_Marksmanship",
                { "flask", "Flask of Natural Aggression", "Flask of Natural Precision" }, S.agi, S.str, S.mageblood,
                { "food", "Flank au Poivre", "Swiftstrike Steak", "Jungle Stew", "Tender Wolf Steak" },
                { "weapon", "Lesser Mana Oil" }, S.ap, S.scorpok },
            -- picked when the talents say Survival; keeps the old key so saved edits stay
            { key = "survival", name = "Survival - Weaving", tab = 3, icon = "Ability_Hunter_SwiftStrike",
                { "flask", "Flask of Natural Aggression", "Flask of Natural Precision" },
                { "elixir", "Elixir of the Mongoose", "Elixir of Ferocity" },
                { "elixir", "Elixir of Greater Strength", "Juju Power", "Elixir of Ferocity" },
                S.mageblood, S.phalanx,
                { "food", "Swiftstrike Steak", "Flank au Poivre" },
                { "weapon", "Elemental Sharpening Stone", "Dense Sharpening Stone" },
                { "buff", "Juju Might" }, S.scorpok,
                { "alcohol", "Gordok Green Grog" } },
            { key = "survivalMelee", name = "Survival - Melee", tab = 3, icon = "Ability_Hunter_SwiftStrike",
                { "flask", "Flask of Natural Aggression", "Flask of Natural Precision" }, S.agi, S.str, S.mageblood, S.spell, S.fire,
                { "food", "Flank au Poivre", "Swiftstrike Steak", "Poached Sunscale Salmon", "Mightfish Steak" },
                { "weapon", "Elemental Sharpening Stone", "Dense Sharpening Stone" },
                { "offhand", "Dense Sharpening Stone", "Elemental Sharpening Stone" },
                S.ap, S.scorpok },
        },
        MAGE = {
            { key = "arcane", name = "Arcane", role = "Caster DPS", tab = 1, icon = "Spell_Holy_MagicalSentry",
                { "flask", "Flask of Supreme Power" }, S.spell, S.mageblood, S.crit, S.casterFood,
                { "weapon", "Brilliant Wizard Oil", "Wizard Oil", "Scroll of Imbue Precision" },
                { "buff", "Scroll of Cat Familiar" }, { "carry", "Mana Ruby" }, S.cortex },
            { key = "fire", name = "Fire", role = "Caster DPS", tab = 2, icon = "Spell_Fire_FlameBolt",
                { "flask", "Flask of Supreme Power" }, S.spell, S.fire, S.mageblood, S.crit, S.casterFood,
                { "weapon", "Brilliant Wizard Oil", "Wizard Oil", "Scroll of Imbue Precision", "Scroll of Imbue Greater Flame" },
                { "buff", "Scroll of Cat Familiar" }, { "carry", "Mana Ruby" }, S.cortex },
            { key = "frost", name = "Frost", role = "Caster DPS", tab = 3, icon = "Spell_Frost_FrostBolt02",
                { "flask", "Flask of Supreme Power" }, S.spell, { "elixir", "Elixir of Frost Power" }, S.mageblood, S.crit, S.casterFood,
                { "weapon", "Brilliant Wizard Oil", "Wizard Oil", "Scroll of Imbue Precision", "Scroll of Imbue Greater Frost" },
                { "buff", "Scroll of Cat Familiar" }, { "carry", "Mana Ruby" }, S.cortex },
        },
        WARLOCK = {
            { key = "affliction", name = "Affliction", role = "Caster DPS", tab = 1, icon = "Spell_Shadow_DeathCoil",
                { "flask", "Flask of Supreme Power" }, S.spell, S.shadow, S.mageblood, S.crit, S.casterFood,
                { "weapon", "Brilliant Wizard Oil", "Wizard Oil", "Major Spellstone" }, S.cortex },
            { key = "demonology", name = "Demonology", role = "Caster DPS", tab = 2, icon = "Spell_Shadow_Metamorphosis",
                { "flask", "Flask of Supreme Power" }, S.spell, S.shadow, S.fire, S.mageblood, S.crit, S.casterFood,
                { "weapon", "Brilliant Wizard Oil", "Wizard Oil", "Major Firestone" }, S.cortex },
            { key = "destruction", name = "Destruction", role = "Caster DPS", tab = 3, icon = "Spell_Shadow_RainOfFire",
                { "flask", "Flask of Supreme Power" }, S.spell, S.shadow, S.mageblood, S.crit, S.casterFood, S.oil, S.cortex },
        },
        PRIEST = {
            { key = "discipline", name = "Discipline", role = "Healer", tab = 1, icon = "Spell_Holy_WordFortitude",
                { "flask", "Flask of Distilled Wisdom", "Flask of Natural Swiftness" }, S.cleric, S.mageblood, S.crit,
                S.phalanx, S.trollsBlood, S.healerFood, S.healOil, S.cortex },
            { key = "holy", name = "Holy", role = "Healer", tab = 2, icon = "Spell_Holy_HolyBolt",
                { "flask", "Flask of Distilled Wisdom", "Flask of Natural Swiftness" }, S.cleric, S.mageblood, S.crit,
                S.phalanx, S.trollsBlood, S.healerFood, S.healOil, S.cortex },
            { key = "shadow", name = "Shadow", role = "Caster DPS", tab = 3, icon = "Spell_Shadow_ShadowWordPain",
                { "flask", "Flask of Supreme Power" }, S.spell, S.shadow, S.mageblood, S.crit, S.casterFood, S.oil, S.cortex },
        },
        DRUID = {
            { key = "balance", name = "Balance", role = "Caster DPS", tab = 1, icon = "Spell_Nature_StarFall",
                { "flask", "Flask of Supreme Power" }, S.spell, S.nature, S.mageblood, S.crit, S.casterFood, S.oil, S.cortex },
            { key = "feral", name = "Feral DPS", role = "Melee DPS", tab = 2, icon = "Ability_Druid_CatForm", tank = false,
                { "flask", "Flask of Natural Aggression", "Flask of Natural Precision" }, S.agi, S.str, S.mageblood,
                { "food", "Flank au Poivre", "Swiftstrike Steak", "Smoked Desert Dumplings", "Bear Bruscitti", "Steaming Stag Steak" },
                { "weapon", "Dense Weightstone", "Elemental Sharpening Stone" },
                S.ap, S.scorpok },
            { key = "bear", name = "Feral Tank", role = "Tank", tab = 2, icon = "Ability_Racial_BearForm", tank = true,
                { "flask", "Flask of the Titans", "Flask of Natural Precision" }, S.agi, S.tankHp, S.str, S.tankFood, S.tankDrink,
                { "weapon", "Elemental Sharpening Stone", "Dense Sharpening Stone", "Dense Weightstone" },
                { "buff", "Lung Juice Cocktail" }, S.ap },
            { key = "resto", name = "Restoration", role = "Healer", tab = 3, icon = "Spell_Nature_HealingTouch",
                { "flask", "Flask of Distilled Wisdom", "Flask of Natural Swiftness" }, S.cleric, S.mageblood, S.crit,
                S.phalanx, S.trollsBlood, S.healerFood, S.healOil, S.cortex },
        },
        PALADIN = {
            { key = "holy", name = "Holy", role = "Healer", tab = 1, icon = "Spell_Holy_HolyBolt",
                { "flask", "Flask of Distilled Wisdom", "Flask of Natural Swiftness" }, S.cleric, S.mageblood, S.crit,
                S.phalanx, S.trollsBlood, S.healerFood, S.healOil, S.cortex },
            { key = "prot", name = "Protection", role = "Tank", tab = 2, icon = "Spell_Holy_DevotionAura",
                { "flask", "Flask of the Titans", "Flask of Natural Precision" }, S.agi, S.spell,
                { "elixir", "Elixir of Holy Power" }, S.shadow, S.mageblood, S.str, S.casterFood, S.tankDrink,
                { "weapon", "Shadow Oil", "Brilliant Wizard Oil", "Wizard Oil" }, S.roids, S.ap },
            { key = "ret", name = "Retribution", role = "Melee DPS", tab = 3, icon = "Spell_Holy_AuraOfLight",
                { "flask", "Flask of Supreme Power", "Flask of Natural Precision" }, S.agi, S.spell,
                { "elixir", "Elixir of Holy Power" }, S.shadow, S.mageblood, S.str,
                { "food", "Lobster Stew", "Baked Salmon", "Smoked Desert Dumplings", "Bear Bruscitti", "Steaming Stag Steak" },
                { "weapon", "Shadow Oil", "Brilliant Wizard Oil", "Wizard Oil" }, S.roids, S.ap },
        },
        SHAMAN = {
            { key = "elemental", name = "Elemental", role = "Caster DPS", tab = 1, icon = "Spell_Nature_Lightning",
                { "flask", "Flask of Supreme Power" }, S.spell, S.nature, S.fire, S.mageblood, S.crit, S.casterFood,
                { "weapon", "Brilliant Wizard Oil", "Wizard Oil", "Major Firestone" }, S.cortex },
            { key = "enhancement", name = "Enhancement", role = "Melee DPS", tab = 2, icon = "Spell_Nature_LightningShield",
                { "flask", "Flask of Supreme Power", "Flask of Natural Precision" },
                { "elixir", "Elixir of the Grizzly", "Elixir of Ferocity" },
                { "elixir", "Elixir of Greater Agility", "Elixir of Ferocity" }, S.spell, S.nature, S.fire, S.mageblood,
                { "food", "Smoked Desert Dumplings", "Bear Bruscitti", "Steaming Stag Steak", "Grilled Squid", "Hot Smoked Bass" },
                { "weapon", "Brilliant Wizard Oil", "Wizard Oil", "Elemental Sharpening Stone" }, S.roids, S.ap },
            { key = "resto", name = "Restoration", role = "Healer", tab = 3, icon = "Spell_Nature_MagicImmunity",
                { "flask", "Flask of Distilled Wisdom", "Flask of Natural Swiftness" }, S.cleric, S.mageblood, S.crit,
                S.phalanx, S.trollsBlood, S.healerFood, S.healOil, S.cortex },
        },
    }
    -- Unknown class: just any flask, food and weapon buff
    local GENERIC = { key = "generic", name = "Generic", role = "", { "flask" }, { "food" }, { "weapon" } }

    -- Raid buffs: buff names (any rank/group version) -> provider class
    local RAID_BUFFS = {
        { class = "MAGE", label = "Intellect", names = { "arcane intellect", "arcane brilliance" } },
        { class = "PRIEST", label = "Stamina", names = { "power word: fortitude", "prayer of fortitude" } },
        { class = "DRUID", label = "Mark of the Wild", names = { "mark of the wild", "gift of the wild" } },
        { class = "WARRIOR", label = "Battle Shout", names = { "battle shout" } },
    }

    local HEALTHSTONES = { 5512, 19004, 19005, 5511, 19006, 19007, 5509, 19008, 19009, 5510, 19010, 19011, 9421, 19012, 19013 }

    -- Report categories: settings toggle, comms flag and raid window column
    local CATS = {
        { key = "flask", flag = "F", label = "Flask", item = 13510 },
        { key = "elixir", flag = "E", label = "Elixirs", item = 13452 },
        { key = "food", flag = "D", label = "Food", icon = 136000 },
        { key = "weapon", flag = "W", label = "Weapon buff", item = 18262 },
        { key = "other", flag = "O", label = "Other", item = 8410 },
        { key = "healthstone", flag = "H", label = "Healthstone", item = 9421 },
    }
    local CAT = {}
    for _, c in ipairs(CATS) do
        CAT[c.key] = c
    end
    -- line type -> category, how it is checked, name (nil = its first item's name), bar caption,
    -- settings title, dropdown groups, text when the line has no items (nil = it needs one)
    local TYPES = {
        flask = { cat = "flask", kind = "buff", label = "Flask", short = "Flask", title = "Flask",
            pool = { "flask" }, any = "Any flask counts" },
        elixir = { cat = "elixir", kind = "buff", short = "Elixir", title = "Elixir", pool = { "elixir" } },
        food = { cat = "food", kind = "food", label = "Food", short = "Food", title = "Food (Well Fed)", row = "Food",
            pool = { "food" }, any = "Any Well Fed buff counts" },
        weapon = { cat = "weapon", kind = "weapon", label = "Weapon buff", short = "Weapon", title = "Main-hand weapon buff", row = "Main-hand",
            pool = { "weapon" }, any = "Any oil, stone or poison counts" },
        offhand = { cat = "weapon", kind = "offhand", label = "Off-hand buff", short = "Off-hand", title = "Off-hand weapon buff", row = "Off-hand",
            pool = { "weapon" }, any = "Any oil, stone or poison counts" },
        buff = { cat = "other", kind = "buff", short = "Buff", title = "Other buff", pool = { "other" } },
        carry = { cat = "other", kind = "carry", short = "Item", title = "Other item (in your bags)", pool = { "other" } },
        alcohol = { cat = "other", kind = "buff", short = "Drink", title = "Alcohol buff", pool = { "alcohol" } },
    }
    local TYPE_ORDER = { "flask", "elixir", "food", "weapon", "offhand", "alcohol", "buff", "carry" }

    -- Template -> list lines { t = type, items = { itemID, ... } }
    local function templateLines(spec)
        local out = {}
        for _, def in ipairs(spec) do
            local l = { t = def[1], items = {} }
            for i = 2, #def do
                if ITEM[def[i]] then
                    l.items[#l.items + 1] = ITEM[def[i]]
                end
            end
            out[#out + 1] = l
        end
        return out
    end

    -- Your own list for a spec (nil = you use its template)
    local function userList(spec)
        return db.lists[myClass] and db.lists[myClass][spec.key]
    end

    local function itemName(id)
        return BYID[id] and BYID[id].name or C_Item.GetItemNameByID(id) or ("Item " .. id)
    end

    -- List lines -> slots { type, cat, kind, label, short, names = {item names}, items = {itemID},
    -- spells = {[buffID]=true}, auraNames = {[lower]=true}, buffNames = {lower, ...} }
    local compiled = {} -- [spec key] = slots; wiped when a list changes
    local function compile(spec)
        if compiled[spec.key] then
            return compiled[spec.key]
        end
        local out = {}
        for _, l in ipairs(userList(spec) or templateLines(spec)) do
            local t = TYPES[l.t]
            if t then
                local s = { type = l.t, cat = t.cat, kind = t.kind, short = t.short,
                    names = {}, items = {}, spells = {}, auraNames = {}, resolved = {}, buffNames = {} }
                for _, id in ipairs(l.items or {}) do
                    s.names[#s.names + 1] = itemName(id)
                    s.items[#s.items + 1] = id
                    if BYID[id] and BYID[id].spell then
                        s.spells[BYID[id].spell] = true
                    end
                end
                for _, b in ipairs(l.buffs or {}) do
                    if type(b) == "number" then
                        s.spells[b] = true
                    else
                        s.buffNames[#s.buffNames + 1] = tostring(b):lower()
                    end
                end
                s.label = t.label or s.names[1] or t.short
                out[#out + 1] = s
            end
        end
        compiled[spec.key] = out
        return out
    end

    local HEALTHSTONE = { type = "healthstone", cat = "healthstone", kind = "carry", label = "Healthstone",
        names = {}, items = HEALTHSTONES, spells = {}, auraNames = {}, resolved = {}, buffNames = {} }

    -- Talent tab with the most points (0 = none / unknown)
    -- GetTalentTabInfo is only a deprecation fallback on Forever;
    -- C_SpecializationInfo.GetSpecializationInfo (7th return) is the real API.
    local function tabPoints(t)
        local S = C_SpecializationInfo
        if S and S.GetSpecializationInfo then
            local ok, _, _, _, _, _, _, pts = pcall(S.GetSpecializationInfo, t)
            if ok and readable(pts) and type(pts) == "number" then
                return pts
            end
        end
        if GetTalentTabInfo then
            local ok, _, _, c, _, e = pcall(GetTalentTabInfo, t)
            local pts = ok and ((type(c) == "number" and c) or (type(e) == "number" and e))
            if readable(pts) and type(pts) == "number" then
                return pts
            end
        end
        return 0
    end

    local function talentTab()
        -- Known deep talents: Forever's talent API reports 0 points everywhere
        local tree = FF.TalentTree()
        if tree > 0 then
            return tree
        end
        local best, tab = 0, 0
        for t = 1, 3 do
            local pts = tabPoints(t)
            if pts > best then
                best, tab = pts, t
            end
        end
        return tab
    end

    local function detectSpec()
        local list = SPECS[myClass]
        if not list then
            return
        end
        local tab = talentTab()
        local role = UnitGroupRolesAssigned and UnitGroupRolesAssigned("player")
        local form = GetShapeshiftFormID and GetShapeshiftFormID()
        local tank = (readable(role) and role == "TANK") or (readable(form) and (form == 5 or form == 8)) or false
        for _, p in ipairs(list) do
            if p.tab == tab and (p.tank == nil or p.tank == tank) then
                return p
            end
        end
    end

    local charKey = FF.UnitKey("player") or UnitName("player") or "?"
    -- A per-class choice made before specs were per character carries over
    if db.charSpecs[charKey] == nil and db.specs[myClass] and db.specs[myClass] ~= "auto" then
        db.charSpecs[charKey] = db.specs[myClass]
    end

    local function specByKey(key)
        for _, p in ipairs(SPECS[myClass] or {}) do
            if p.key == key then
                return p
            end
        end
    end

    local function currentSpec()
        local list = SPECS[myClass]
        if not list then
            return GENERIC
        end
        return specByKey(db.charSpecs[charKey]) or detectSpec() or list[1]
    end
    M.CurrentSpec = currentSpec

    -- Once per character: store the spec as soon as the talents can be read
    -- (they aren't at the first moments after login)
    local detectWatch
    local function detectOnce()
        local key = db.charSpecs[charKey]
        if not SPECS[myClass] or (key ~= nil and key ~= "auto") then
            return true
        end
        local p = detectSpec()
        if not p then
            return false
        end
        db.charSpecs[charKey] = p.key
        if detectWatch then
            detectWatch:UnregisterAllEvents()
        end
        if M.RedrawBar then
            M.RedrawBar()
        end
        FF.RebuildSettings("Consumes")
        return true
    end
    M.DetectSpec = detectOnce
    if not detectOnce() then
        detectWatch = CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_TALENT_UPDATE", "CHARACTER_POINTS_CHANGED", "SPELLS_CHANGED", "PLAYER_ENTERING_WORLD" }) do
            pcall(detectWatch.RegisterEvent, detectWatch, e)
        end
        detectWatch:SetScript("OnEvent", detectOnce)
        for i = 1, 6 do
            C_Timer.After(i * 5, detectOnce)
        end
    end

    local function itemCount(id)
        local n = C_Item.GetItemCount(id, false, false, false, false)
        return readable(n) and n or 0
    end
    -- Uses left across every stack (an oil has 5 charges per item)
    local function useCount(id)
        local n = C_Item.GetItemCount(id, false, true, false, false)
        return readable(n) and n or itemCount(id)
    end

    local function groupHasClass(class)
        for _, u in ipairs(FF.GroupUnits()) do
            if select(2, UnitClass(u)) == class then
                return true
            end
        end
    end

    local function hasWeapon(invSlot)
        local id = GetInventoryItemID("player", invSlot)
        return id and select(6, C_Item.GetItemInfoInstant(id)) == 2
    end

    -- Every slot of your spec that applies to your gear (regardless of settings)
    local function specSlots()
        local list = {}
        for _, s in ipairs(compile(currentSpec())) do
            if (s.kind ~= "weapon" or hasWeapon(16)) and (s.kind ~= "offhand" or hasWeapon(17)) then
                list[#list + 1] = s
            end
        end
        return list
    end

    -- The slots to check and show: your list, plus a healthstone with a warlock
    -- in the group (sample = the preview, whose sample raid has one)
    local function wanted(sample)
        local list = specSlots()
        if sample or groupHasClass("WARLOCK") then
            list[#list + 1] = HEALTHSTONE
        end
        return list
    end

    -- Learn the buff an item gives from the client too (Forever may differ)
    local getItemSpell = C_Item.GetItemSpell or GetItemSpell
    local function resolve(s)
        if not getItemSpell then
            return
        end
        for _, id in ipairs(s.items) do
            if not s.resolved[id] then
                local name, sid = getItemSpell(id)
                if readable(name) and name then
                    s.resolved[id] = true
                    s.auraNames[name:lower()] = true
                    if readable(sid) and sid then
                        s.spells[sid] = true
                    end
                end
            end
        end
    end

    -- auras = { { id, name (lower), icon, left (seconds or nil) } }
    local function buffState(s, auras, minLeft)
        local state
        for _, a in ipairs(auras) do
            local hit = s.spells[a.id] or s.auraNames[a.name]
            if not hit and s.kind == "food" then
                hit = a.icon == 136000 or a.name:find("well fed", 1, true)
            end
            if not hit and s.type == "flask" then
                hit = a.name:find("flask", 1, true)
            end
            for _, n in ipairs(s.buffNames) do -- buff names added by hand (part of the name is enough)
                if not hit and a.name:find(n, 1, true) then
                    hit = true
                end
            end
            if hit then
                if a.left and a.left < minLeft then
                    state = state or "exp"
                else
                    return "ok"
                end
            end
        end
        return state
    end

    -- Returns has (set of flags), expiring (set of flags), missingBuffs (list),
    -- lowDurability (number or nil), states ([slot] = "ok"/"exp"/nil) - or nil
    -- when buffs can't be read now.
    function M.Scan()
        if InCombatLockdown() then
            return
        end
        if C_Secrets.ShouldAurasBeSecret() then
            return
        end
        local auras, buffNames = {}, {}
        local now, minLeft = GetTime(), db.minMinutes * 60
        for i = 1, 60 do
            local a = C_UnitAuras.GetAuraDataByIndex("player", i, "HELPFUL")
            if not a then
                break
            end
            if not (readable(a.name) and readable(a.spellId) and readable(a.icon)) then
                return
            end
            local lname = (a.name or ""):lower()
            buffNames[lname] = true
            local exp = readable(a.expirationTime) and a.expirationTime or 0
            auras[#auras + 1] = { id = a.spellId, name = lname, icon = a.icon, left = exp > 0 and exp - now or nil }
        end
        -- GetWeaponEnchantInfo is only a deprecation fallback on Forever
        -- (loadDeprecationFallbacks); C_PaperDollInfo is the real API.
        local mh, mhExpires, oh, ohExpires
        local P = C_PaperDollInfo
        if P and P.GetTemporaryEnchantmentInfo then
            local function temp(slot)
                local ok, info = pcall(P.GetTemporaryEnchantmentInfo, slot)
                if ok and type(info) == "table" then
                    return true, info.remainingTimeMs
                end
                return false
            end
            mh, mhExpires = temp(16)
            oh, ohExpires = temp(17)
        elseif GetWeaponEnchantInfo then
            local _
            mh, mhExpires, _, _, oh, ohExpires = GetWeaponEnchantInfo()
        end
        local states = {}
        local slots = specSlots()
        slots[#slots + 1] = HEALTHSTONE
        for _, s in ipairs(slots) do
            local st
            if s.kind == "buff" or s.kind == "food" then
                if s.kind == "buff" then
                    resolve(s) -- not food: its item spell is the eating aura, not Well Fed
                end
                st = buffState(s, auras, minLeft)
            elseif s.kind == "weapon" or s.kind == "offhand" then
                local has, expires = mh, mhExpires
                if s.kind == "offhand" then
                    has, expires = oh, ohExpires
                end
                if readable(has) and has then
                    st = (readable(expires) and expires and expires / 1000 < minLeft) and "exp" or "ok"
                end
            else -- carry
                for _, id in ipairs(s.items) do
                    if itemCount(id) > 0 then
                        st = "ok"
                        break
                    end
                end
            end
            states[s] = st
        end
        -- category flags: a category is had when every slot in it is
        local has, expiring = {}, {}
        for _, c in ipairs(CATS) do
            local all, exp = true, false
            for _, s in ipairs(slots) do
                if s.cat == c.key then
                    all = all and states[s] ~= nil
                    exp = exp or states[s] == "exp"
                end
            end
            if all then
                has[c.flag] = true
                if exp then
                    expiring[c.flag] = true
                end
            end
        end
        local missingBuffs = {}
        for _, b in ipairs(RAID_BUFFS) do
            if groupHasClass(b.class) then
                local found = false
                for _, n in ipairs(b.names) do
                    if buffNames[n] then
                        found = true
                    end
                end
                if not found then
                    missingBuffs[#missingBuffs + 1] = b.label
                end
            end
        end
        local low
        for slot = 1, 18 do
            local cur, max = GetInventoryItemDurability(slot)
            if cur and max and max > 0 then
                local pct = cur / max * 100
                if pct < db.minDurability then
                    low = math.min(low or 100, math.floor(pct))
                end
            end
        end
        return has, expiring, missingBuffs, low, states
    end

    local function problems(states, missingBuffs, low, sample)
        local out = {}
        for _, s in ipairs(wanted(sample)) do
            local st = states[s]
            if not st then
                out[#out + 1] = s.kind == "carry" and (s.label .. " (none in bags)") or s.label
            elseif st == "exp" then
                out[#out + 1] = s.label .. " (expiring)"
            end
        end
        for _, b in ipairs(missingBuffs or {}) do
            out[#out + 1] = b
        end
        if low then
            out[#out + 1] = ("Durability %d%%"):format(low)
        end
        return out
    end

    local function flagString(has, expiring)
        local s = ""
        for f in pairs(has) do
            if not expiring[f] then
                s = s .. f
            end
        end
        return s
    end

    ---------------------------------------------------------------------------
    -- Click bar: one button per slot you need and carry an item for
    ---------------------------------------------------------------------------
    local bar
    -- Preview (settings page button): on, states = sample slot states, reports = sample
    -- raid reports, silent = sample players with no report. Never touches the real data.
    local pv = {}

    local function showBar(states)
        if not db.bar or InCombatLockdown() or (pv.on and states ~= pv.states) then
            return -- the preview owns the bar while it runs
        end
        local sample = pv.on
        if not sample and db.barLocked and not FF.ShowsHere(db.barOff) then
            if bar then
                bar:Hide()
            end
            return
        end
        if not bar then
            bar = CreateFrame("Frame", "FreshFixesConsumeBar", UIParent)
            bar:SetSize(10, 40)
            FF.RestorePosition(bar, "ConsumeBar", "CENTER", 0, 260)
            bar:SetMovable(true)
            bar:SetClampedToScreen(true)
            -- Unlocked: a handle over the buttons drags the bar (they can't be clicked then)
            local mover = CreateFrame("Frame", nil, bar)
            mover:SetPoint("TOPLEFT", 0, 0)
            mover:SetPoint("BOTTOMRIGHT", 0, 0)
            mover:SetFrameLevel(bar:GetFrameLevel() + 10)
            mover:EnableMouse(true)
            mover:RegisterForDrag("LeftButton")
            mover:SetScript("OnDragStart", function()
                bar:StartMoving()
            end)
            mover:SetScript("OnDragStop", function()
                bar:StopMovingOrSizing()
                FF.SavePosition(bar, "ConsumeBar")
            end)
            local shade = mover:CreateTexture(nil, "BACKGROUND")
            shade:SetAllPoints()
            shade:SetColorTexture(FF.C.accent[1], FF.C.accent[2], FF.C.accent[3], 0.25)
            local label = FF.Text(mover, "small")
            label:SetPoint("BOTTOM", mover, "TOP", 0, 2)
            label:SetText("Consumables bar - drag me")
            mover:Hide()
            bar.mover = mover
            bar.buttons = {}
        end
        local n = 0
        for _, s in ipairs(wanted(sample)) do
            local need = states[s] ~= "ok"
            if s.kind ~= "carry" and (need or db.barActive == "grey") then
                for _, id in ipairs(s.items) do
                    if sample or itemCount(id) > 0 then
                        n = n + 1
                        local b = bar.buttons[n]
                        if not b then
                            b = CreateFrame("Button", nil, bar, "SecureActionButtonTemplate")
                            FF.Skin(b, "row")
                            b:RegisterForClicks("AnyUp", "AnyDown")
                            b.tex = b:CreateTexture(nil, "ARTWORK")
                            b.tex:SetAllPoints()
                            b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
                            b.count:SetPoint("BOTTOMRIGHT", -2, 2)
                            b.tick = b:CreateTexture(nil, "OVERLAY")
                            b.tick:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
                            b.tick:SetPoint("CENTER")
                            b.cap = FF.Text(b, "small") -- short type name above the icon
                            b.cap:SetPoint("BOTTOM", b, "TOP", 0, 2)
                            b:SetScript("OnEnter", function(self)
                                if not db.barTips then
                                    return
                                end
                                -- the game's own item tooltip, plus what you carry
                                local id = self.itemID
                                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                                GameTooltip:SetItemByID(id)
                                if self.sample then
                                    GameTooltip:AddLine("Preview - clicking does nothing", 0.6, 0.6, 0.6)
                                else
                                    local count, uses = itemCount(id), useCount(id)
                                    GameTooltip:AddLine((uses > count and "%d in bags, %d charges left - click to use"
                                        or "%d in bags - click to use"):format(count, uses), 0.4, 0.8, 1)
                                end
                                GameTooltip:Show()
                            end)
                            b:SetScript("PostClick", function(self, _, down)
                                if self.sample and not down then
                                    FF.print("Preview: this would use " .. itemName(self.itemID))
                                end
                            end)
                            b:SetScript("OnLeave", function(self)
                                if GameTooltip:IsOwned(self) then
                                    GameTooltip:Hide()
                                end
                            end)
                            bar.buttons[n] = b
                        end
                        b.itemID, b.sample = id, sample
                        b.cap:SetText(s.short or s.label)
                        b.cap:SetShown(db.barLabel)
                        if not need or sample then
                            b:SetAttribute("type", nil) -- buff is up (or preview): does nothing
                        elseif s.kind == "weapon" or s.kind == "offhand" then
                            b:SetAttribute("type", "macro")
                            b:SetAttribute("macrotext", "/use item:" .. id .. "\n/use " .. (s.kind == "offhand" and 17 or 16))
                        else
                            b:SetAttribute("type", "item")
                            b:SetAttribute("item", "item:" .. id)
                            b:SetAttribute("unit", "player") -- Jujus etc. buff the target otherwise
                        end
                        b.tex:SetTexture(C_Item.GetItemIconByID(id) or 134400)
                        b.tex:SetDesaturated(not need)
                        b.tex:SetAlpha(need and 1 or 0.45)
                        b.tick:SetShown(not need)
                        b.count:SetText(sample and (id % 7 + 2) or useCount(id))
                        b:Show()
                        break
                    end
                end
            end
        end
        for i = n + 1, #bar.buttons do
            bar.buttons[i]:Hide()
        end
        local size, gap = db.barSize, db.barSpacing
        for i = 1, n do
            local b = bar.buttons[i]
            b:SetSize(size, size)
            b:SetAlpha((db.barAlpha or 100) / 100)
            b.tick:SetSize(size * 0.6, size * 0.6)
            b:ClearAllPoints()
            b:SetPoint("LEFT", (i - 1) * (size + gap), 0)
            -- border: bw px round the icon, plain colour or a border texture
            local bw = db.barBorder
            local bc = db.barBorderColor
            bc = bc and { bc.r, bc.g, bc.b, bc.a or 1 } or FF.C.border
            for _, e in ipairs(b.ffEdges or {}) do
                e:Hide()
            end
            local file = bw > 0 and FF.BorderPath(db.barBorderStyle)
            FF.SetBg(b, bw > 0 and not file and bc or { 0, 0, 0, 0 })
            if file then
                b.edge = b.edge or CreateFrame("Frame", nil, b, "BackdropTemplate")
                b.edge:SetAllPoints()
                b.edge:SetFrameLevel(b:GetFrameLevel() + 2)
                b.edge:SetBackdrop({ edgeFile = file, edgeSize = bw })
                b.edge:SetBackdropBorderColor(bc[1], bc[2], bc[3], bc[4] or 1)
                b.edge:Show()
            elseif b.edge then
                b.edge:Hide()
            end
            b.tex:ClearAllPoints()
            b.tex:SetPoint("TOPLEFT", bw, -bw)
            b.tex:SetPoint("BOTTOMRIGHT", -bw, bw)
            local crop = 0.08 + (db.barZoom or 0) / 100 * 0.42 -- 0.08 hides the game's own frame
            b.tex:SetTexCoord(crop, 1 - crop, crop, 1 - crop)
            -- the count
            local ol = db.barOutline
            b.count:ClearAllPoints()
            b.count:SetPoint(db.barTextAnchor, db.barTextX, db.barTextY)
            local plain = (ol == "thick" or ol == "thickslug") and "THICKOUTLINE"
                or (ol == "outline" or ol == "slug") and "OUTLINE" or ""
            local flags = plain
            if ol == "slug" or ol == "thickslug" then -- smooth outline
                flags = plain .. ", SLUG"
                local E = EllesmereUI
                if E and type(E.SlugFlag) == "function" then
                    local found, flag = pcall(E.SlugFlag, flags)
                    flags = found and type(flag) == "string" and flag or flags
                end
            end
            local path = FF.FontPath(db.barFont)
            local ok, set = pcall(b.count.SetFont, b.count, path, db.barTextSize, flags)
            if not ok or set == false then -- no slug here: the plain outline
                ok, set = pcall(b.count.SetFont, b.count, path, db.barTextSize, plain)
            end
            if not ok or set == false then -- a font that's gone: FF's own
                b.count:SetFont(FF.FONT, db.barTextSize, plain)
            end
            local tc = db.barTextColor or { r = 1, g = 1, b = 1, a = 1 }
            b.count:SetTextColor(tc.r, tc.g, tc.b, tc.a or 1)
            b.count:SetShadowColor(0, 0, 0, 1)
            b.count:SetShadowOffset(ol == "shadow" and 1 or 0, ol == "shadow" and -1 or 0)
        end
        local unlocked = not db.barLocked
        local shown = math.max(n, unlocked and 4 or 0) -- unlocked and empty: room to grab
        bar:SetSize(math.max(10, shown * size + math.max(0, shown - 1) * gap), size)
        bar.mover:SetShown(unlocked)
        bar:SetShown(n > 0 or unlocked)
    end

    local function hideBar()
        if bar and not InCombatLockdown() and not pv.on and db.barLocked then
            bar:Hide()
        end
    end

    local function check(silent)
        local has, expiring, missingBuffs, low, states = M.Scan()
        if not has then
            return
        end
        local list = problems(states, missingBuffs, low)
        if #list > 0 and not silent then
            if db.raidWarning then
                FF.Alert("Missing: " .. table.concat(list, ", "))
            end
            if db.sound then
                FF.PlaySound(db.soundKit)
            end
        end
        showBar(states)
        return has, expiring, list
    end

    ---------------------------------------------------------------------------
    -- Raid check: everyone running Fresh Fixes reports; a window lists them.
    -- Comms tag "C":  S<have>[;<expiring>]  ·  Q (ask everyone to report)
    ---------------------------------------------------------------------------
    local reports = {} -- [key] = { name, class, have = "FDW", expiring = "D", t }
    local win

    local function report(silent)
        local has, expiring = check(silent)
        if not has then
            return
        end
        local exp = ""
        for f in pairs(expiring) do
            exp = exp .. f
        end
        local msg = "S" .. flagString(has, expiring) .. ";" .. exp
        local display, key = FF.UnitIdentity("player")
        if key then
            reports[key] = { name = display:match("^[^%-]+"), class = select(2, UnitClass("player")),
                have = flagString(has, expiring), expiring = exp, t = GetTime() }
        end
        if IsInGroup() then
            FF.Send("C", msg, "GROUP")
        end
        M.RefreshWindow()
    end

    local function catIcon(cat)
        if cat.icon then
            return cat.icon
        end
        return cat.item and C_Item.GetItemIconByID(cat.item) or 134400
    end

    -- Report columns: the categories in your list, plus any a report lacks (each
    -- player reports against their own list; a category it has no line of counts
    -- as had), and the healthstone with a warlock in the group
    local function windowCats(list)
        local on = {}
        for _, s in ipairs(specSlots()) do
            on[s.cat] = true
        end
        for _, r in pairs(list) do
            for _, c in ipairs(CATS) do
                if not r.have:find(c.flag, 1, true) then -- missing or expiring
                    on[c.key] = true
                end
            end
        end
        local cats = {}
        for _, c in ipairs(CATS) do
            if c.key == "healthstone" and (pv.on or groupHasClass("WARLOCK")) or c.key ~= "healthstone" and on[c.key] then
                cats[#cats + 1] = c
            end
        end
        return cats
    end

    -- Players missing the most first; slots: red X = missing, ! = expiring
    function M.RefreshWindow()
        if not win or not win:IsShown() then
            return
        end
        local cats, list, short = windowCats(pv.on and pv.reports or reports), {}, 0
        if pv.on then
            for _, r in ipairs(pv.silent) do
                list[#list + 1] = r
            end
        else
            for _, u in ipairs(IsInGroup() and FF.GroupUnits() or { "player" }) do
                local key = FF.UnitKey(u)
                if key and not reports[key] then
                    list[#list + 1] = { name = UnitName(u) or "?", class = select(2, UnitClass(u)), none = true }
                end
            end
        end
        for _, r in pairs(pv.on and pv.reports or reports) do
            r.missing = 0
            for _, cat in ipairs(cats) do
                if not r.have:find(cat.flag, 1, true) then
                    r.missing = r.missing + 1
                end
            end
            if r.missing > 0 then
                short = short + 1
            end
            list[#list + 1] = r
        end
        table.sort(list, function(a, b)
            if (a.none or false) ~= (b.none or false) then
                return not a.none
            end
            if (a.missing or 0) ~= (b.missing or 0) then
                return (a.missing or 0) > (b.missing or 0)
            end
            return a.name < b.name
        end)
        local rows = {}
        for _, r in ipairs(list) do
            local badges = {}
            if not r.none then
                for _, cat in ipairs(cats) do
                    local has = r.have:find(cat.flag, 1, true)
                    local exp = r.expiring and r.expiring:find(cat.flag, 1, true)
                    badges[#badges + 1] = { icon = catIcon(cat), dim = not has and not exp,
                        text = (not has and not exp) and "|cffff5050X|r" or (exp and "|cffffc040!|r" or "") }
                end
            end
            rows[#rows + 1] = {
                text = FF.ClassColor(r.class, r.name) .. ((r.missing or 0) > 0 and ("  |cffff6060" .. r.missing .. "|r") or ""),
                right = r.none and (FF.Hex(FF.C.muted) .. "no report|r") or "",
                badges = badges,
            }
        end
        win.title:SetText(("Raid Consumes  %s%d reports, %d missing something|r"):format(FF.Hex(FF.C.muted), #list, short))
        win:SetRows(rows)
    end

    local function openRaidCheck()
        if not win then
            win = FF.ListWindow("ConsumesCheck", "Raid Consumes", 260, 41)
            win.rightWidth = 52
        end
        win:Show()
        report(true)
        if IsInGroup() then
            FF.Send("C", "Q", "GROUP")
        end
        M.RefreshWindow()
    end
    M.RaidCheck = openRaidCheck

    FF.OnComm("C", function(payload, _, display, key)
        if key == FF.UnitKey("player") then
            return
        end
        if payload == "Q" then
            C_Timer.After(math.random() * 2, function()
                report(true)
            end)
            return
        end
        local have, exp = payload:match("^S([%u]*);?([%u]*)$")
        if have then
            local u = FF.UnitByKey(key)
            reports[key] = { name = display:match("^[^%-]+"), class = u and select(2, UnitClass(u)),
                have = have, expiring = exp, t = GetTime() }
            M.RefreshWindow()
        end
    end)

    FF.On("READY_CHECK_FINISHED", function()
        if db.barMode ~= "always" then
            C_Timer.After(db.barSeconds, hideBar)
        end
    end)

    local watcher, pendingRefresh
    local function refreshAlways()
        pendingRefresh = false
        if not db.bar or InCombatLockdown() then
            return
        end
        if not FF.ShowsHere(db.barOff) then
            hideBar()
        elseif db.barMode == "always" then
            check(true)
        end
    end
    -- Group or zone changed, or the setting: the bar may (not) belong here now
    local function whereChanged()
        if not pendingRefresh then
            pendingRefresh = true
            C_Timer.After(1, refreshAlways)
        end
    end
    M.WhereChanged = refreshAlways
    FF.On("FF_ZONE", whereChanged)
    FF.On("GROUP_ROSTER_UPDATE", whereChanged)
    local function listen()
        if db.barMode == "always" and db.bar then
            watcher = watcher or CreateFrame("Frame")
            watcher:SetScript("OnEvent", function(_, event, unit)
                if event == "UNIT_AURA" and unit ~= "player" then
                    return
                end
                if not pendingRefresh then
                    pendingRefresh = true
                    C_Timer.After(1, refreshAlways)
                end
            end)
            for _, ev in ipairs({ "BAG_UPDATE_DELAYED", "UNIT_AURA", "PLAYER_REGEN_ENABLED", "PLAYER_ENTERING_WORLD" }) do
                watcher:RegisterEvent(ev)
            end
            refreshAlways()
        elseif watcher then
            watcher:UnregisterAllEvents()
            hideBar()
        end
    end
    M.Listen = listen

    -- Settings button: unlock shows the bar (empty if need be) with a drag handle
    function M.ToggleBarLock()
        if InCombatLockdown() then
            FF.print("Can't move the consumables bar in combat")
            return
        end
        db.barLocked = not db.barLocked
        if pv.on then
            showBar(pv.states)
        elseif not db.barLocked or db.barMode == "always" then
            if not check(true) and not db.barLocked then
                showBar({})
            end
        else
            hideBar()
        end
        FF.print(db.barLocked and "Consumables bar locked" or "Consumables bar unlocked - drag it, then press the button again to lock")
    end

    function M.RedrawBar()
        if pv.on then
            if not InCombatLockdown() then
                showBar(pv.states) -- settings changed during the preview: redraw it
            end
        elseif bar and bar:IsShown() and not InCombatLockdown() then
            check(true)
        end
    end
    FF.On("FF_READY", listen)

    FF.On("PLAYER_REGEN_DISABLED", function()
        if db.barMode == "always" then
            return -- stays up (can't change during combat)
        end
        if bar and bar:IsShown() then
            C_Timer.After(0, function()
                if not InCombatLockdown() then
                    bar:Hide()
                end
            end)
        end
    end)


    ---------------------------------------------------------------------------
    -- Preview (settings page button): the click bar, the missing alert and the
    -- raid check window as your settings draw them, with sample data
    ---------------------------------------------------------------------------
    do
        -- name, class, have, expiring (nil have = no report)
        local SAMPLE = {
            { "Thalgrim", "WARRIOR", "FEDWOH", "" },
            { "Brakka", "ROGUE", "FEWO", "D" },
            { "Elowen", "PRIEST", "FEDOH", "" },
            { "Morvath", "WARLOCK", "EDWH", "" },
            { "Sylvara", "MAGE", "EDWOH", "F" },
            { "Doranth", "PALADIN", "DW", "" },
            { "Kessra", "HUNTER", "FEDWOH", "" },
            { "Fenwick", "DRUID" },
        }

        -- The real bar back as it was (waits for the end of combat)
        local function restoreBar()
            if InCombatLockdown() then
                return
            end
            pv.restore = false
            if bar then
                bar:Hide()
                if pv.barWas or (db.barMode == "always" and db.bar) then
                    check(true)
                    if db.barMode ~= "always" then
                        C_Timer.After(db.barSeconds, hideBar)
                    end
                end
            end
        end
        FF.On("PLAYER_REGEN_ENABLED", function()
            if pv.restore then
                restoreBar()
            end
        end)

        local function stop()
            if not pv.on then
                return
            end
            if pv.timer then
                pv.timer:Cancel()
            end
            pv.on, pv.timer, pv.restore = false, nil, true
            restoreBar()
            if win then
                if pv.winWas then
                    M.RefreshWindow()
                else
                    win:Hide()
                end
            end
            FF.print("Consumes preview hidden")
        end

        function M.Preview()
            if pv.on then
                stop()
                return
            end
            pv.on, pv.restore = true, false
            pv.barWas, pv.winWas = bar and bar:IsShown(), win and win:IsShown()
            pv.reports, pv.silent = {}, {}
            for _, p in ipairs(SAMPLE) do
                if p[3] then
                    pv.reports[#pv.reports + 1] = { name = p[1], class = p[2], have = p[3], expiring = p[4] }
                else
                    pv.silent[#pv.silent + 1] = { name = p[1], class = p[2], none = true }
                end
            end
            -- your slots in turn: missing, expiring, up
            pv.states = {}
            for i, s in ipairs(wanted(true)) do
                pv.states[s] = (i % 3 == 2 and "exp") or (i % 3 == 0 and "ok") or nil
            end
            if db.bar then
                if InCombatLockdown() then
                    FF.print("Can't preview the consumables bar in combat")
                else
                    showBar(pv.states)
                end
            end
            if db.raidWarning then
                local list = problems(pv.states, { "Mark of the Wild" }, math.max(1, db.minDurability - 7), true)
                if #list > 0 then
                    FF.Alert("Missing: " .. table.concat(list, ", "))
                end
            end
            if not win then
                win = FF.ListWindow("ConsumesCheck", "Raid Consumes", 260, 41)
                win.rightWidth = 52
            end
            win:Show()
            M.RefreshWindow()
            pv.timer = C_Timer.NewTimer(30, stop)
            FF.print("Consumes preview for 30s, press Preview again to hide")
        end
    end

    ---------------------------------------------------------------------------
    -- Your list: a copy of the template, made the first time you edit it
    ---------------------------------------------------------------------------
    local function has(list, v)
        for _, x in ipairs(list) do
            if x == v then
                return true
            end
        end
        return false
    end

    local function drop(list, v)
        for i = #(list or {}), 1, -1 do
            if list[i] == v then
                table.remove(list, i)
            end
        end
    end

    local function editList(spec)
        db.lists[myClass] = db.lists[myClass] or {}
        local list = db.lists[myClass][spec.key]
        if not list then
            list = templateLines(spec)
            db.lists[myClass][spec.key] = list
        end
        return list
    end

    local function listChanged()
        wipe(compiled)
        M.RedrawBar()
        FF.RebuildSettings("Consumes")
    end

    -- Older versions had free-text custom buffs (db.extra) and items (db.items)
    -- that applied to every spec. Once per class, fold them into that class's
    -- lists: flask/food/weapon items and buffs join the first line of that
    -- type (items first, as they were tried first), custom elixirs become one
    -- extra elixir line. The old fields are kept for your other classes.
    if not db.migrated[myClass] then
        local extra, items = db.extra or {}, db.items or {}
        local function buffsOf(cat)
            local out, x = {}, extra[cat]
            for id in pairs(x and x.ids or {}) do
                out[#out + 1] = id
            end
            for n in pairs(x and x.names or {}) do
                out[#out + 1] = n
            end
            return out
        end
        local any = false
        for _, cat in ipairs({ "flask", "elixir", "food", "weapon" }) do
            if #(items[cat] or {}) > 0 or #buffsOf(cat) > 0 then
                any = true
            end
        end
        if any then
            db.lists[myClass] = db.lists[myClass] or {}
            for _, spec in ipairs(SPECS[myClass] or { GENERIC }) do
                local lines = userList(spec) or templateLines(spec)
                local function lineOf(t)
                    for _, l in ipairs(lines) do
                        if l.t == t then
                            return l
                        end
                    end
                    local l = { t = t, items = {} }
                    lines[#lines + 1] = l
                    return l
                end
                for _, t in ipairs({ "flask", "food", "weapon" }) do
                    local ids, buffs = items[t] or {}, buffsOf(t)
                    if #ids > 0 or #buffs > 0 then
                        local l = lineOf(t)
                        for i = #ids, 1, -1 do
                            if not has(l.items, ids[i]) then
                                table.insert(l.items, 1, ids[i])
                            end
                        end
                        if #buffs > 0 then
                            l.buffs = l.buffs or {}
                            for _, b in ipairs(buffs) do
                                l.buffs[#l.buffs + 1] = b
                            end
                        end
                    end
                end
                local eIds, eBuffs = items.elixir or {}, buffsOf("elixir")
                if #eIds > 0 or #eBuffs > 0 then
                    local l = { t = "elixir", items = {}, buffs = eBuffs }
                    for _, id in ipairs(eIds) do
                        l.items[#l.items + 1] = id
                    end
                    lines[#lines + 1] = l
                end
                db.lists[myClass][spec.key] = lines
            end
        end
        db.migrated[myClass] = true
    end

    ---------------------------------------------------------------------------
    -- Settings
    ---------------------------------------------------------------------------
    local C = FF.C
    local function muted(text)
        return FF.Hex(C.muted) .. text .. "|r"
    end

    local function iconText(icon, text)
        return ("|T%s:16:16:0:0:64:64:5:59:5:59|t %s"):format(tostring(icon or 134400), text)
    end

    local function spellName(id)
        return C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(id)
    end

    -- Dropdown of the known consumables a line type can hold (minus those it has)
    local function pickItem(owner, t, have, withAny, onPick)
        local opts = {}
        if withAny and TYPES[t].any then
            opts[1] = { 0, muted(TYPES[t].any) }
        end
        for _, g in ipairs(TYPES[t].pool) do
            for _, id in ipairs(POOL[g]) do
                if not has(have, id) then
                    opts[#opts + 1] = { id, iconText(C_Item.GetItemIconByID(id), itemName(id)), item = id }
                end
            end
        end
        if #opts == 0 then
            FF.print("Every known " .. TYPES[t].title:lower() .. " is already in this line. Add others by ID below.")
            return
        end
        FF.UI.OpenMenu(owner, opts, onPick)
    end

    local function addLine(owner, spec)
        local opts = {}
        for _, t in ipairs(TYPE_ORDER) do
            opts[#opts + 1] = { t, TYPES[t].title }
        end
        FF.UI.OpenMenu(owner, opts, function(t)
            pickItem(owner, t, {}, true, function(id)
                local list = editList(spec)
                list[#list + 1] = { t = t, items = id ~= 0 and { id } or {} }
                listChanged()
            end)
        end)
    end

    -- "ItemID: 13452  SpellID: 17538"
    local function idText(itemID, spellID)
        local parts = {}
        if itemID then
            parts[1] = "ItemID: " .. itemID
            spellID = BYID[itemID] and BYID[itemID].spell
        end
        if type(spellID) == "number" then
            parts[#parts + 1] = "SpellID: " .. spellID
        end
        return table.concat(parts, "  ")
    end

    -- The game's own tooltip for an item (or a buff by spell ID)
    local function gameTipEnter(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if self.itemID then
            GameTooltip:SetItemByID(self.itemID)
        else
            GameTooltip:SetSpellByID(self.spellID)
        end
        GameTooltip:Show()
    end
    local function gameTipLeave()
        GameTooltip:Hide()
    end

    -- A small borderless button: an up or down arrow, or an x
    -- rest / hover: colours other than the usual grey / blue (x: red)
    local function iconButton(parent, kind, tip, onClick, rest, hover)
        local b = CreateFrame("Button", nil, parent)
        b:SetSize(24, 24)
        local paint
        if kind == "x" then
            -- drawn, not a font glyph, so it sits dead centre
            local arms = {}
            for k, d in ipairs({ { -3.5, -3.5, 3.5, 3.5 }, { -3.5, 3.5, 3.5, -3.5 } }) do
                -- a 1px dark outline all the way round: the stroke again,
                -- shifted a pixel each way underneath (like outlined text)
                for _, s in ipairs({ { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 }, { -1, -1 }, { 1, 1 }, { -1, 1 }, { 1, -1 } }) do
                    local out = b:CreateLine(nil, "BORDER")
                    out:SetThickness(2)
                    out:SetStartPoint("CENTER", b, d[1] + s[1], d[2] + s[2])
                    out:SetEndPoint("CENTER", b, d[3] + s[1], d[4] + s[2])
                    out:SetColorTexture(0, 0, 0, 1)
                end
                local arm = b:CreateLine(nil, "ARTWORK")
                arm:SetThickness(2)
                arm:SetStartPoint("CENTER", b, d[1], d[2])
                arm:SetEndPoint("CENTER", b, d[3], d[4])
                arms[k] = arm
            end
            paint = function(c)
                for _, arm in ipairs(arms) do
                    arm:SetColorTexture(c[1], c[2], c[3], 1)
                end
            end
        else
            -- the dropdown's caret texture (smoothly filtered), flipped for
            -- up: thin drawn lines lost pixels at some row heights
            local caret = b:CreateTexture(nil, "ARTWORK")
            caret:SetSize(12, 12)
            caret:SetPoint("CENTER")
            caret:SetTexture(FF.MEDIA .. "caret", nil, nil, "TRILINEAR")
            if caret.SetSnapToPixelGrid then
                caret:SetSnapToPixelGrid(false)
                caret:SetTexelSnappingBias(0)
            end
            if kind == "up" then
                caret:SetTexCoord(0, 1, 1, 0)
            end
            paint = function(c)
                caret:SetVertexColor(c[1], c[2], c[3])
            end
        end
        rest = rest or C.muted
        hover = hover or (kind == "x" and C.bad or C.accent)
        paint(rest)
        b:SetScript("OnEnter", function(self)
            paint(hover)
            FF.Tip(self, tip)
        end)
        b:SetScript("OnLeave", function()
            paint(rest)
            FF.HideTip()
        end)
        b:SetScript("OnClick", onClick)
        return b
    end

    -- The list is shown as rows, one per line: its number and type, then every
    -- consumable it accepts as a chip (any one counts; the bar offers each you
    -- carry, in this order)
    local ROW_PAD, CHIP_H, CHIP_GAP, CHIP_X, WRAP_GAP, ROW_GAP, X_ROOM = 11, 30, 6, 168, 8, 5, 15
    local CHIP_EDGE = { 0.30, 0.31, 0.35, 1 }

    local function lineEntries(l)
        local entries = {}
        for _, id in ipairs(l.items or {}) do
            entries[#entries + 1] = { item = id }
        end
        for _, b in ipairs(l.buffs or {}) do
            entries[#entries + 1] = { buff = b }
        end
        return entries
    end

    local function entryLook(e)
        if e.item then
            return C_Item.GetItemIconByID(e.item), itemName(e.item)
        elseif type(e.buff) == "number" then
            local icon = C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(e.buff)
            return icon or 136243, spellName(e.buff) or ("Buff " .. e.buff)
        end
        return 136243, ('Buff named "%s"'):format(tostring(e.buff))
    end

    -- Where the previous (-1) or next (1) shown line sits in the list
    local function neighbour(list, i, by)
        local j = i + by
        while list[j] and not TYPES[list[j].t] do
            j = j + by
        end
        return list[j] and j
    end

    -- Chip widths, and where each one goes inside a row's chip area
    -- the + may use the spare bit before the arrows, so it doesn't push a
    -- row to two lines when the items just fit on one
    local ADD_SLACK = 8
    local function chipLayout(measure, l, room)
        local t = TYPES[l.t]
        local chips = {}
        for _, e in ipairs(lineEntries(l)) do
            local _, name = entryLook(e)
            measure:SetText(name or "?")
            chips[#chips + 1] = { e = e, name = name, w = math.min(room, 3 + (CHIP_H - 6) + 5 + math.ceil(measure:GetStringWidth()) + 1 + 2 + X_ROOM) }
        end
        if #chips == 0 then
            measure:SetText(t.any or "Nothing picked")
            chips[1] = { none = t.any or "Nothing picked", w = math.min(room - 34, math.ceil(measure:GetStringWidth()) + 8) }
        end
        chips[#chips + 1] = { add = true, w = CHIP_H - 6 }
        chips.room = room
        local x, y = 0, 0
        for _, c in ipairs(chips) do
            if x > 0 and x + c.w > room + (c.add and ADD_SLACK or 0) then
                x, y = 0, y + 1
            end
            c.x, c.y = x, y
            x = x + c.w + CHIP_GAP
        end
        return chips, y + 1
    end

    local function rowHeight(lines)
        return ROW_PAD * 2 + lines * CHIP_H + (lines - 1) * WRAP_GAP
    end

    local function lineRow(row, spec, lines, i, chips)
        local l = lines[i]
        local t = TYPES[l.t]
        local glow = row:CreateTexture(nil, "BACKGROUND")
        glow:SetAllPoints()
        glow:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], 0.6)
        glow:Hide()
        local onHover = {} -- more to show while the row is under the mouse
        local function rowLit(on)
            glow:SetShown(on)
            for _, fn in ipairs(onHover) do
                fn(on)
            end
        end
        local function lit(f)
            f:HookScript("OnEnter", function() rowLit(true) end)
            f:HookScript("OnLeave", function() rowLit(false) end)
        end
        row:EnableMouse(true)
        lit(row)

        local num = FF.Text(row)
        num:SetPoint("TOPLEFT", 12, -ROW_PAD - 8)
        num:SetText(i)
        num:SetWidth(20)
        num:SetJustifyH("LEFT")
        num:SetTextColor(C.accent[1], C.accent[2], C.accent[3])
        local kind = FF.Text(row)
        kind:SetPoint("TOPLEFT", 38, -ROW_PAD - 8)
        kind:SetWidth(CHIP_X - 46)
        kind:SetJustifyH("LEFT")
        kind:SetWordWrap(true)
        if kind.SetMaxLines then
            kind:SetMaxLines(2)
        end
        kind:SetText(t.row or t.title)
        kind:SetTextColor(1, 1, 1)

        -- move the line up or down the list, or remove it
        local function move(by)
            local list = editList(spec)
            local j = neighbour(list, i, by)
            if j then
                list[i], list[j] = list[j], list[i]
                listChanged()
            end
        end
        local rmLine = iconButton(row, "x", "Remove this line", function()
            table.remove(editList(spec), i)
            listChanged()
        end)
        rmLine:SetPoint("TOPRIGHT", -4, -ROW_PAD - 3)
        local down = iconButton(row, "down", "Move this line down", function() move(1) end)
        down:SetPoint("RIGHT", rmLine, "LEFT")
        down:SetShown(neighbour(lines, i, 1) ~= nil)
        local up = iconButton(row, "up", "Move this line up", function() move(-1) end)
        up:SetPoint("RIGHT", down, "LEFT")
        up:SetShown(neighbour(lines, i, -1) ~= nil)
        lit(rmLine)
        lit(down)
        lit(up)
        -- only while the row is under the mouse
        for _, btn in ipairs({ rmLine, down, up }) do
            btn:SetAlpha(0)
        end
        onHover[#onHover + 1] = function(on)
            for _, btn in ipairs({ rmLine, down, up }) do
                btn:SetAlpha(on and 1 or 0)
            end
        end

        local dragChips = {} -- the consumables' chips, for drag and drop
        local startDrag, moving
        for k, c in ipairs(chips) do
            local chip = CreateFrame("Button", nil, row)
            chip:SetSize(c.w, CHIP_H)
            c.frame = chip
            chip:SetPoint("TOPLEFT", CHIP_X + c.x, -ROW_PAD - c.y * (CHIP_H + WRAP_GAP))
            lit(chip)
            if c.none then
                local fs = FF.Text(chip)
                fs:SetPoint("LEFT", 2, 0)
                fs:SetPoint("RIGHT")
                fs:SetJustifyH("LEFT")
                fs:SetWordWrap(false)
                fs:SetText(muted(c.none))
                chip:EnableMouse(false)
            elseif c.add then
                -- just the plus, and only while the row is under the mouse
                -- drawn, not a font glyph, so it sits dead centre: two 2px
                -- bars in a square of even size
                local bars = {}
                for n, size in ipairs({ { 10, 2 }, { 2, 10 } }) do
                    local bar = chip:CreateTexture(nil, "ARTWORK")
                    bar:SetSize(size[1], size[2])
                    bar:SetPoint("CENTER")
                    bars[n] = bar
                end
                local plus = { SetTextColor = function(_, r, g, b)
                    for _, bar in ipairs(bars) do
                        bar:SetColorTexture(r, g, b, 1)
                    end
                end }
                plus:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
                for _, bar in ipairs(bars) do
                    bar:Hide()
                end
                onHover[#onHover + 1] = function(on)
                    for _, bar in ipairs(bars) do
                        bar:SetShown(on)
                    end
                end
                chip:SetScript("OnEnter", function(self)
                    rowLit(true)
                    plus:SetTextColor(C.accent[1], C.accent[2], C.accent[3])
                    FF.Tip(self, "Add another " .. t.title:lower() .. " this line accepts (any one counts)")
                end)
                chip:SetScript("OnLeave", function()
                    rowLit(false)
                    plus:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
                    FF.HideTip()
                end)
                chip:SetScript("OnClick", function(self)
                    pickItem(self, l.t, l.items or {}, false, function(id)
                        local line = editList(spec)[i]
                        line.items = line.items or {}
                        line.items[#line.items + 1] = id
                        listChanged()
                    end)
                end)
            else
                local e = c.e
                FF.Skin(chip, "hover")
                FF.SetBorder(chip, CHIP_EDGE)
                local icon = entryLook(e)
                local tex = chip:CreateTexture(nil, "ARTWORK")
                tex:SetSize(CHIP_H - 6, CHIP_H - 6)
                tex:SetPoint("LEFT", 3, 0)
                local edge = chip:CreateTexture(nil, "BORDER") -- 1px black border
                edge:SetPoint("TOPLEFT", tex, -1, 1)
                edge:SetPoint("BOTTOMRIGHT", tex, 1, -1)
                edge:SetColorTexture(0, 0, 0, 1)
                tex:SetTexture(icon or 134400)
                tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                local name = FF.Text(chip)
                name:SetPoint("LEFT", tex, "RIGHT", 5, 0)
                name:SetWidth(math.max(10, c.w - 3 - (CHIP_H - 6) - 5 - 2 - X_ROOM))
                name:SetJustifyH("LEFT")
                name:SetWordWrap(false)
                name:SetText(c.name)
                -- all alike: any one of them counts, and the bar shows each you carry
                local function paint()
                    name:SetTextColor(C.text[1], C.text[2], C.text[3])
                end
                paint(false)
                local group = e.item and "items" or "buffs"
                local value = e.item or e.buff
                -- remove: an x at the right end, in room kept for it
                local rm = iconButton(chip, "x", "Remove from this line", nil)
                rm:SetSize(X_ROOM, CHIP_H - 2)
                rm:SetPoint("RIGHT", -1, 0)
                rm:SetScript("OnClick", function()
                    local line = editList(spec)[i]
                    drop(line[group], value)
                    -- a line that needs an item is gone with its last one
                    if not t.any and #(line.items or {}) == 0 and #(line.buffs or {}) == 0 then
                        table.remove(editList(spec), i)
                    end
                    listChanged()
                end)
                rm:SetAlpha(0)
                -- a 20% wash of the item's quality colour (green, blue...)
                local function grade()
                    local q = e.item and C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(e.item)
                    local qc = q and (ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q])
                    if not qc then
                        return false
                    end
                    local bg = { C.hover[1] + (qc.r - C.hover[1]) * 0.2, C.hover[2] + (qc.g - C.hover[2]) * 0.2,
                        C.hover[3] + (qc.b - C.hover[3]) * 0.2, 1 }
                    chip.baseBg = bg
                    FF.SetBg(chip, bg)
                    return true
                end
                if not grade() and e.item and Item and Item.CreateFromItemID then
                    Item:CreateFromItemID(e.item):ContinueOnItemLoad(grade) -- not cached yet
                end
                local function hover(on)
                    paint(on)
                    rm:SetAlpha(on and 1 or 0)
                    if moving ~= chip then
                        FF.SetBorder(chip, on and C.accent or CHIP_EDGE)
                    end
                end
                -- the whole chip turns red while the x is under the mouse
                local red = { C.hover[1] + (C.bad[1] - C.hover[1]) * 0.35, C.hover[2] + (C.bad[2] - C.hover[2]) * 0.35,
                    C.hover[3] + (C.bad[3] - C.hover[3]) * 0.35, 1 }
                rm:HookScript("OnEnter", function()
                    hover(true)
                    rowLit(true)
                    FF.SetBg(chip, red)
                    FF.SetBorder(chip, C.bad)
                end)
                rm:HookScript("OnLeave", function()
                    hover(false)
                    rowLit(false)
                    local bg = chip.baseBg or C.hover
                    FF.SetBg(chip, bg)
                end)
                chip.itemID, chip.spellID = e.item, type(e.buff) == "number" and e.buff or nil
                chip:SetScript("OnEnter", function(self)
                    rowLit(true)
                    hover(true)
                    if self.itemID or self.spellID then
                        gameTipEnter(self)
                    else
                        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                        GameTooltip:SetText(c.name, 1, 1, 1)
                    end
                    local ids = idText(e.item, e.buff)
                    if ids ~= "" then
                        GameTooltip:AddLine(ids, C.muted[1], C.muted[2], C.muted[3])
                    end
                    if #dragChips > 1 then
                        GameTooltip:AddLine("Drag to reorder", C.accent[1], C.accent[2], C.accent[3])
                    end
                    GameTooltip:Show()
                end)
                chip:SetScript("OnLeave", function(self)
                    rowLit(false)
                    hover(false)
                    gameTipLeave()
                end)
                -- the bar offers the first one you carry: drag a chip to where
                -- it should go (items and buffs each keep their own order)
                chip.group, chip.value, chip.c = group, value, c
                dragChips[#dragChips + 1] = chip
                -- picked up after 3px of movement: sooner than the game's own drag
                chip:SetScript("OnMouseDown", function(self, button)
                    if button ~= "LeftButton" or moving then
                        return
                    end
                    local x0, y0 = GetCursorPosition()
                    local s = self:GetEffectiveScale()
                    row:SetScript("OnUpdate", function()
                        if not IsMouseButtonDown("LeftButton") then
                            row:SetScript("OnUpdate", nil)
                            return
                        end
                        local x, y = GetCursorPosition()
                        if math.abs(x - x0) / s + math.abs(y - y0) / s > 3 then
                            row:SetScript("OnUpdate", nil)
                            startDrag(self)
                        end
                    end)
                end)
            end
        end

        -- Drag and drop: the chip follows the cursor, the others slide aside
        -- to open a gap where it will land, and a blue line marks the spot.
        local bar = row:CreateTexture(nil, "OVERLAY")
        bar:SetSize(2, CHIP_H + 4)
        bar:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 1)
        bar:Hide()
        local function spot(x, y)
            return CHIP_X + x, -ROW_PAD - y * (CHIP_H + WRAP_GAP)
        end
        -- where each chip goes, with a gap (ghost) of width gw at index at
        local function flow(seq, at, gw)
            local out, x, y, gx, gy = {}, 0, 0, nil, nil
            local function width(o)
                return o.w
            end
            local function put(w, extra)
                if x > 0 and x + w > chips.room + (extra or 0) then
                    x, y = 0, y + 1
                end
                local px, py = x, y
                x = x + w + CHIP_GAP
                return px, py
            end
            for n = 1, #seq + 1 do
                if n == at then
                    gx, gy = put(gw)
                end
                if seq[n] then
                    out[seq[n]] = { put(width(seq[n]), seq[n].add and ADD_SLACK or 0) }
                end
            end
            return out, gx, gy
        end
        -- glide every chip toward its goal
        -- (moving: declared above, the chip being dragged)
        local function glide(elapsed)
            -- the same speed at any frame rate: most of the way in ~0.1s
            local k = 1 - math.exp(-(elapsed or 0) * 35)
            for _, c in ipairs(chips) do
                if c.goal and c.frame ~= moving then
                    c.px = c.px + (c.goal[1] - c.px) * k
                    c.py = c.py + (c.goal[2] - c.py) * k
                    c.frame:ClearAllPoints()
                    c.frame:SetPoint("TOPLEFT", c.px, c.py)
                end
            end
        end
        for _, c in ipairs(chips) do
            c.px, c.py = spot(c.x, c.y)
        end

        function startDrag(self)
            local c = self.c
            local mine = 0
            for _, o in ipairs(dragChips) do
                if o.group == self.group then mine = mine + 1 end
            end
            if mine < 2 or moving then
                return
            end
            gameTipLeave()
            moving = self
            local level = self:GetFrameLevel()
            self:SetFrameLevel(level + 20)
            self:SetAlpha(0.9)
            FF.SetBorder(self, C.accent)
            -- everything but the dragged chip, in order
            local rest, first, before = {}, nil, 0
            for _, o in ipairs(chips) do
                if o ~= c then
                    rest[#rest + 1] = o
                    if o.frame.group == self.group and not first then first = #rest end
                end
            end
            local s = self:GetEffectiveScale()
            local cx, cy = GetCursorPosition()
            local gx, gy = cx / s - c.px - (row:GetLeft() or 0), cy / s - c.py - (row:GetTop() or 0)
            local at
            local function place(n)
                if n == at then return end
                at = n
                local goals, hx, hy = flow(rest, n, c.w)
                for o, p in pairs(goals) do
                    o.goal = { spot(p[1], p[2]) }
                end
                c.goal = { spot(hx, hy) }
                local bx, by = spot(hx, hy)
                bar:ClearAllPoints()
                bar:SetPoint("TOPLEFT", bx - 4, by + 2)
                bar:Show()
            end
            local function finish()
                row:SetScript("OnUpdate", function(_, elapsed) glide(elapsed) end)
                bar:Hide()
                moving = nil
                -- where it lands, counted within its own group
                local pos = at - first + 1
                local arr = editList(spec)[i][self.group] or {}
                local from
                for n, v in ipairs(arr) do
                    if v == self.value then from = n end
                end
                C_Timer.After(0.1, function()
                    row:SetScript("OnUpdate", nil)
                    -- snap the last bit, so nothing is left a pixel off
                    for _, o in ipairs(chips) do
                        if o.goal then
                            o.px, o.py = o.goal[1], o.goal[2]
                            o.frame:ClearAllPoints()
                            o.frame:SetPoint("TOPLEFT", o.px, o.py)
                        end
                    end
                    if from and from ~= pos then
                        table.remove(arr, from)
                        table.insert(arr, pos, self.value)
                        listChanged()
                    else
                        self:SetFrameLevel(level)
                        self:SetAlpha(1)
                        FF.SetBorder(self, CHIP_EDGE)
                    end
                end)
            end
            row:SetScript("OnUpdate", function(_, elapsed)
                if not IsMouseButtonDown("LeftButton") then
                    finish()
                    return
                end
                local x, y = GetCursorPosition()
                c.px = x / s - (row:GetLeft() or 0) - gx
                c.py = y / s - (row:GetTop() or 0) - gy
                self:ClearAllPoints()
                self:SetPoint("TOPLEFT", c.px, c.py)
                -- the dragged chip's middle, in the chip area's terms
                local mx = c.px + c.w / 2 - CHIP_X
                local line = math.floor((-(c.py - CHIP_H / 2) - ROW_PAD) / (CHIP_H + WRAP_GAP))
                local count = 0
                for n, o in ipairs(rest) do
                    if o.frame.group == self.group then
                        -- measured against where they sat before the drag, so
                        -- a small nudge leaves it in place
                        if o.y < line or (o.y == line and o.x + o.w / 2 < mx) then
                            count = count + 1
                        end
                    end
                end
                place(first + count)
                glide(elapsed)
            end)
        end
    end

    local function lineRows(L, spec, lines)
        local shown = {}
        for i, l in ipairs(lines) do
            if TYPES[l.t] then
                shown[#shown + 1] = i
            end
        end
        if #shown == 0 then
            return
        end
        local measure = FF.Text(L.parent)
        measure:Hide()
        local room = L.width - 24 - CHIP_X - 84
        local rows, total = {}, 0
        for _, i in ipairs(shown) do
            local chips, n = chipLayout(measure, lines[i], room)
            rows[#rows + 1] = { i = i, chips = chips, h = rowHeight(n) }
            total = total + rowHeight(n) + ROW_GAP
        end
        L:Custom(total + 8, function(f, width)
            local y = 0
            for k, r in ipairs(rows) do
                -- each line its own box, every other one a shade lighter
                local row = CreateFrame("Frame", nil, f)
                row:SetPoint("TOPLEFT", 12, -y)
                row:SetSize(width - 24, r.h)
                FF.Skin(row, k % 2 == 1 and "card" or "row")
                lineRow(row, spec, lines, r.i, r.chips)
                y = y + r.h + ROW_GAP
            end
        end)
    end

    local function specOptions()
        local function withIcon(icon, text)
            return ("|TInterface\\Icons\\%s:16:16:0:0:64:64:5:59:5:59|t  %s"):format(icon, text)
        end
        local opts = { { "auto", withIcon("INV_Misc_Book_09", "Read from my talents") } }
        for _, p in ipairs(SPECS[myClass] or {}) do
            -- the role only where it tells specs apart (Tank, Healer), not "... DPS"
            local role = p.role and p.role ~= "" and not p.role:find("DPS$") and " - " .. p.role or ""
            opts[#opts + 1] = { p.key, withIcon(p.icon, p.name .. role .. (userList(p) and " " .. FF.Hex(C.bad) .. "*|r" or "")) }
        end
        return opts
    end

    local optionsTab

    FF.Settings("Consumes", function(L, tab)
        local spec = currentSpec()
        if tab == 2 then
            optionsTab(L, spec)
            return
        end
        L:Custom(48, function(f)
            local b = FF.UI.Button(f, "Raid check", 150, 30, function() M.RaidCheck() end,
                "Asks every Fresh Fixes user in your group to report and opens a window of who is missing what.")
            b:SetPoint("TOPLEFT", 12, -6)
            FF.SetBorder(b, C.accent)
            b:HookScript("OnLeave", function(self)
                FF.SetBorder(self, C.accent)
            end)
        end)
        local head = L:Header("Your consumables")
        if SPECS[myClass] then
            -- a taller header, to hold the spec picker with room around it
            head:ClearAllPoints()
            head:SetPoint("TOPLEFT", 14, -(L.cardTop or 0) - 11)
            L:Space(12)
            if not db.charSpecs[charKey] then
                db.charSpecs[charKey] = "auto"
            end
            -- the spec picker sits at the right end of the header
            local pick = FF.UI.Dropdown(L.parent, 185, specOptions, function()
                return db.charSpecs[charKey]
            end, function(v)
                db.charSpecs[charKey] = v
                detectOnce()
                M.RedrawBar()
                FF.RebuildSettings("Consumes")
            end)
            pick:SetPoint("TOPRIGHT", L.parent, "TOPLEFT", L.width - 14, -((L.cardTop or L.y) + 6))
            pick:HookScript("OnEnter", function(self)
                FF.Tip(self, "Which spec's list this is. Set from the talent tree you have the most points in the"
                    .. " first time this character logs in. Pick another spec here, or \"Read from my talents\" to"
                    .. " check again (feral druids: tank in bear form or with the tank role).")
            end)
            pick:HookScript("OnLeave", function()
                FF.HideTip()
            end)
            L:Track(pick)
            -- a 30% wash of your class colour over the usual background (mixed
            -- here so the menu stays solid over the game)
            local cc = C_ClassColor and C_ClassColor.GetClassColor and C_ClassColor.GetClassColor(myClass)
                or RAID_CLASS_COLORS and RAID_CLASS_COLORS[myClass]
            if pick and cc then
                local function wash(base)
                    return { base[1] + (cc.r - base[1]) * 0.3, base[2] + (cc.g - base[2]) * 0.3,
                        base[3] + (cc.b - base[3]) * 0.3, 1 }
                end
                FF.SetBg(pick, wash(C.row))
                pick.ffMenuBg = wash(C.panel)
            end
        end
        local mine = userList(spec)
        L:Custom(6, function() end) -- a little room above the list
        local lines = mine or templateLines(spec)
        lineRows(L, spec, lines)
        if #lines == 0 then
            L:Desc("The list is empty - add a line.")
        end
        L:Buttons({
            { "Add line", function(self) addLine(self, spec) end, "Pick the type (flask, elixir, food...), then the consumable" },
            { "Reset to template", function()
                if db.lists[myClass] and db.lists[myClass][spec.key] then
                    db.lists[myClass][spec.key] = nil
                    listChanged()
                end
            end, "Throw away your edits for this spec and use the suggested list again" },
        })
    end, { "Consumables", "Options" })

    function optionsTab(L, spec)
        L:Roomy()
        local onBar = function() return db.bar end
        local redraw = function() M.RedrawBar() end
        local relisten = function() M.Listen() end
        local function px(v) return v .. " px" end
        local W = 176 -- slider plus its number = as wide as a dropdown

        L:Header("Visibility")
        L:Where("Where to show the bar", db.barOff, { width = 220, dep = onBar, onChange = function() M.WhereChanged() end,
            tip = "Tick where the bar may show. Your group and the place both have to be ticked: with only Party and Dungeons ticked, it shows when you are in a party inside a dungeon." })

        L:Header("What a check reports")
        L:HeaderButton("Check now", function() FF.Run("cons") end,
            "A check runs when someone clicks Raid check (or Check now): every line of your list, plus a healthstone when a warlock is in the group, missing raid buffs someone in the group can cast (Intellect, Stamina, Mark of the Wild, Battle Shout) and durability.")
        L:Slider("Buff counts as expiring under", db, "minMinutes", 0, 30, 1, { width = W, fmt = function(v) return v .. " min" end,
            tip = "A buff with less time left than this is reported as about to run out, so you can refresh it in time." })
        L:Slider("Low durability below", db, "minDurability", 5, 90, 5, { width = W, fmt = function(v) return v .. "%" end,
            tip = "Your gear is reported as needing repair when its durability is below this." })

        L:Header("Alerts")
        L:Toggle("Raid warning text", db, "raidWarning", {
            tip = "Shows what you are missing as big text on your screen when a check finds something." })
        L:Toggle("Sound", db, "sound", { tip = "Plays a sound when a check finds something missing." })
        L:Select("Sound to play", db, "soundKit", FF.SoundChoices, { width = 220, dep = function() return db.sound end,
            tip = "Which sound to play. Picking one plays it.",
            onChange = function() FF.PlaySound(db.soundKit) end })

        L:Header("Click-to-use bar")
        L:HeaderButton("Unlock / lock bar", function() M.ToggleBarLock() end,
            "Shows the bar so you can drag it where you want it. Its buttons can't be used while unlocked.", { dep = onBar })
        L:Toggle("Show the consumables bar", db, "bar", { onChange = relisten,
            tip = "A bar with a button for each consumable on your list that you carry. Click one to use it." })
        L:Select("Show the bar", db, "barMode", { { "check", "After a check" }, { "always", "Always (out of combat)" } },
            { width = 220, dep = onBar, onChange = relisten,
            tip = "After a check: the bar pops up when a check runs, then hides again. Always: it stays up whenever you are out of combat." })
        L:Slider("Hide after", db, "barSeconds", 5, 120, 5, { width = W, dep = function() return db.bar and db.barMode == "check" end,
            tip = "How long the bar stays up after a check. Only used when the bar shows after a check.",
            fmt = function(v) return v .. " s" end })
        L:Select("Buffs already up", db, "barActive", { { "hide", "Hide their button" }, { "grey", "Grey out with a tick" } },
            { width = 220, dep = onBar, onChange = redraw,
            tip = "What happens to the button of a buff you already have. It comes back when the buff is about to run out (see 'counts as expiring')." })

        L:Header("Icon")
        L:Slider("Icon size", db, "barSize", 20, 64, 2, { width = W, dep = onBar, onChange = redraw, fmt = px,
            tip = "How big each button on the bar is." })
        L:Slider("Icon spacing", db, "barSpacing", 0, 12, 1, { width = W, dep = onBar, onChange = redraw, fmt = px,
            tip = "The gap between the buttons." })
        L:Slider("Alpha", db, "barAlpha", 10, 100, 5, { width = W, dep = onBar, onChange = redraw,
            fmt = function(v) return v .. "%" end,
            tip = "How see-through the buttons are, border and count included. 100% = solid." })
        L:Slider("Zoom", db, "barZoom", 0, 50, 5, { width = W, dep = onBar, onChange = redraw,
            fmt = function(v) return v .. "%" end,
            tip = "Zooms into the icon picture, cutting off its edges." })
        L:Slider("Border size", db, "barBorder", 0, 16, 1, { width = W, dep = onBar, fmt = px,
            onChange = function() redraw() L:Refresh() end, -- style and colour wake up past 0
            tip = "How thick the border around each button is. 0 = no border." })
        local hasBorder = function()
            if not db.bar then
                return false
            end
            return db.barBorder > 0, "Set Border size above 0 px first."
        end
        L:Select("Border style", db, "barBorderStyle", FF.BorderChoices, { width = 220, dep = hasBorder, onChange = redraw,
            tip = "Solid is a plain edge. The others are border textures, as in ForeverAuras (which isn't needed). Textured ones look best with a bigger border size." })
        local C = FF.C.border
        L:Color("Border color", db, "barBorderColor", { r = C[1], g = C[2], b = C[3], a = C[4] or 1 },
            { dep = hasBorder, onChange = redraw, alpha = true, reset = true,
            tip = "The colour of the border. Textured borders are tinted with it." })
        L:Toggle("Show type above each icon", db, "barLabel", { dep = onBar, onChange = redraw,
            tip = "Writes Flask, Elixir, Food and so on above each button." })
        L:Toggle("Show tooltips on the bar", db, "barTips", { dep = onBar,
            tip = "Hovering a bar button shows the item and how many you carry" })

        L:Header("Text")
        L:Select("Font", db, "barFont", FF.FontChoices, { width = 220, dep = onBar, onChange = redraw,
            tip = "The font of the count on each button." })
        L:Select("Outline", db, "barOutline", { { "outline", "Outline" }, { "slug", "Outline (Slug)" }, { "thick", "Thick outline" },
            { "thickslug", "Thick outline (Slug)" }, { "shadow", "Shadow" }, { "none", "None" } },
            { width = 220, dep = onBar, onChange = redraw, tip = "The edge around the count, so it reads on any icon." })
        L:Color("Text color", db, "barTextColor", { r = 1, g = 1, b = 1, a = 1 },
            { dep = onBar, onChange = redraw, alpha = true, reset = true, tip = "The colour of the count." })
        L:Slider("Font size", db, "barTextSize", 8, 24, 1, { width = W, dep = onBar, onChange = redraw, fmt = px,
            tip = "How big the count is." })
        L:Select("Anchor", db, "barTextAnchor", {
            { "TOPLEFT", "Top left" }, { "TOP", "Top" }, { "TOPRIGHT", "Top right" },
            { "LEFT", "Left" }, { "CENTER", "Center" }, { "RIGHT", "Right" },
            { "BOTTOMLEFT", "Bottom left" }, { "BOTTOM", "Bottom" }, { "BOTTOMRIGHT", "Bottom right" },
        }, { width = 220, dep = onBar, onChange = redraw, tip = "Where on the icon the count sits." })
        L:Slider("X offset", db, "barTextX", -20, 20, 1, { width = W, dep = onBar, onChange = redraw, fmt = px,
            tip = "Moves the count left (-) or right (+)." })
        L:Slider("Y offset", db, "barTextY", -20, 20, 1, { width = W, dep = onBar, onChange = redraw, fmt = px,
            tip = "Moves the count down (-) or up (+)." })

        L:Header("Add by ID (advanced)")
        L:HeaderButton("List my buffs + IDs", function() FF.Run("cons buffs") end, "Prints every buff you have now with its spell ID")
        local add = { id = "", kind = "item", line = "new:elixir" }
        L:Input("Item or spell ID", add, "id", { width = 220,
            tip = "Only for a consumable the dropdowns in Consumables don't offer. Find IDs on wowhead.com/forever, or use 'List my buffs + IDs' to print the buffs you have on now." })
        L:Select("It is", add, "kind", { { "item", "An item" }, { "buff", "A buff (spell ID)" } }, { width = 220,
            tip = "Item: you use or carry it (it also shows on the click bar). Buff: the line counts as done while you have this buff" })
        L:Select("Add to", add, "line", function()
            local opts = {}
            for i, l in ipairs(userList(spec) or templateLines(spec)) do
                if TYPES[l.t] then
                    opts[#opts + 1] = { i, ("Line %d: %s"):format(i, TYPES[l.t].title) }
                end
            end
            for _, t in ipairs(TYPE_ORDER) do
                opts[#opts + 1] = { "new:" .. t, "New line: " .. TYPES[t].title }
            end
            return opts
        end, { width = 220, tip = "The line of your list it joins, or the kind of new line to make for it." })
        L:Buttons({
            { "Add", function()
                local id = tonumber(add.id)
                if not id or id <= 0 then
                    FF.print("Type an item or spell ID (a number) first.")
                    return
                end
                local list = editList(spec)
                local line = type(add.line) == "number" and list[add.line]
                if not line then
                    line = { t = tostring(add.line):match("^new:(%a+)$") or "elixir", items = {} }
                    list[#list + 1] = line
                end
                if add.kind == "buff" then
                    line.buffs = line.buffs or {}
                    if not has(line.buffs, id) then
                        line.buffs[#line.buffs + 1] = id
                    end
                else
                    line.items = line.items or {}
                    if not has(line.items, id) then
                        line.items[#line.items + 1] = id
                    end
                end
                listChanged()
            end, "Adds it to your list" },
        })
    end

    FF.Command("cons", function(rest)
        if rest:lower() == "buffs" then
            for i = 1, 60 do
                local a = C_UnitAuras.GetAuraDataByIndex("player", i, "HELPFUL")
                if not a then
                    break
                end
                if readable(a.name) then
                    print(("  %s  (spell %s)"):format(a.name, tostring(a.spellId)))
                end
            end
            return
        end
        local has, _, list = check(true)
        if not has then
            FF.print("Can't read buffs right now (combat)")
            return
        end
        FF.print(#list == 0 and "All consumes up" or ("Missing: " .. table.concat(list, ", ")))
    end, "check consumes ('cons buffs' lists your buffs with spell IDs)")
end)
