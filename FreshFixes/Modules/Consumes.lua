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
    })
    db.barOff = db.barOff or {} -- where the bar doesn't show (FF.ShowsHere)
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
        { "Juju Power", 12451, 16323 },
        { "Elixir of the Phalanx", 250329, 1250920 },
        { "Elixir of Greater Fortitude", 250335, 1250931 },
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
                { "flask", "Flask of the Titans" }, S.agi, S.tankHp, S.str, S.tankFood, S.tankDrink,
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
                { "flask", "Flask of Natural Aggression", "Flask of Natural Precision" }, S.agi, S.str, S.mageblood, S.spell, S.fire,
                { "food", "Flank au Poivre", "Swiftstrike Steak", "Poached Sunscale Salmon", "Mightfish Steak" },
                { "weapon", "Elemental Sharpening Stone", "Dense Sharpening Stone" },
                { "offhand", "Dense Sharpening Stone", "Elemental Sharpening Stone" },
                S.ap, S.scorpok },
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
                { "carry", "Mana Ruby" }, S.cortex },
            { key = "fire", name = "Fire", role = "Caster DPS", tab = 2, icon = "Spell_Fire_FlameBolt",
                { "flask", "Flask of Supreme Power" }, S.spell, S.fire, S.mageblood, S.crit, S.casterFood,
                { "weapon", "Brilliant Wizard Oil", "Wizard Oil", "Scroll of Imbue Precision" },
                { "carry", "Mana Ruby" }, S.cortex },
            { key = "frost", name = "Frost", role = "Caster DPS", tab = 3, icon = "Spell_Frost_FrostBolt02",
                { "flask", "Flask of Supreme Power" }, S.spell, { "elixir", "Elixir of Frost Power" }, S.mageblood, S.crit, S.casterFood,
                { "weapon", "Brilliant Wizard Oil", "Wizard Oil", "Scroll of Imbue Precision" },
                { "carry", "Mana Ruby" }, S.cortex },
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
                { "flask", "Flask of the Titans" }, S.agi, S.tankHp, S.str, S.tankFood, S.tankDrink,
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
                { "flask", "Flask of the Titans" }, S.agi, S.spell,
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
        food = { cat = "food", kind = "food", label = "Food", short = "Food", title = "Food (Well Fed)",
            pool = { "food" }, any = "Any Well Fed buff counts" },
        weapon = { cat = "weapon", kind = "weapon", label = "Weapon buff", short = "Weapon", title = "Main-hand weapon buff",
            pool = { "weapon" }, any = "Any oil, stone or poison counts" },
        offhand = { cat = "weapon", kind = "offhand", label = "Off-hand buff", short = "Off-hand", title = "Off-hand weapon buff",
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
            b.tick:SetSize(size * 0.6, size * 0.6)
            b:ClearAllPoints()
            b:SetPoint("LEFT", (i - 1) * (size + gap), 0)
            -- border = the button's background showing around the icon (0-3px)
            local bw = db.barBorder
            for _, e in ipairs(b.ffEdges or {}) do
                e:Hide()
            end
            FF.SetBg(b, bw > 0 and FF.C.border or { 0, 0, 0, 0 })
            b.tex:ClearAllPoints()
            b.tex:SetPoint("TOPLEFT", bw, -bw)
            b.tex:SetPoint("BOTTOMRIGHT", -bw, bw)
            b.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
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
    local function iconButton(parent, kind, tip, onClick)
        local b = CreateFrame("Button", nil, parent)
        b:SetSize(24, 24)
        local paint
        if kind == "x" then
            local x = FF.Text(b, "title")
            x:SetPoint("CENTER", 0, 1)
            x:SetText("×")
            paint = function(c) x:SetTextColor(c[1], c[2], c[3]) end
        else
            local tipY = kind == "up" and 2 or -2
            local arms = {}
            for k, side in ipairs({ -4, 4 }) do
                local arm = b:CreateLine(nil, "ARTWORK")
                arm:SetThickness(1.5)
                arm:SetStartPoint("CENTER", b, side, -tipY)
                arm:SetEndPoint("CENTER", b, 0, tipY)
                arms[k] = arm
            end
            paint = function(c)
                for _, arm in ipairs(arms) do
                    arm:SetColorTexture(c[1], c[2], c[3], 1)
                end
            end
        end
        paint(C.muted)
        b:SetScript("OnEnter", function(self)
            paint(kind == "x" and C.bad or C.accent)
            FF.Tip(self, tip)
        end)
        b:SetScript("OnLeave", function()
            paint(C.muted)
            FF.HideTip()
        end)
        b:SetScript("OnClick", onClick)
        return b
    end

    -- The list is shown as cards, two side by side: each has its line's type,
    -- then every consumable it accepts
    local CARD_HEAD, CARD_ROW, CARD_FOOT = 30, 40, 28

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

    local function cardHeight(l)
        return CARD_HEAD + 3 + math.max(1, #lineEntries(l)) * CARD_ROW + CARD_FOOT
    end

    -- Where the previous (-1) or next (1) shown line sits in the list
    local function neighbour(list, i, by)
        local j = i + by
        while list[j] and not TYPES[list[j].t] do
            j = j + by
        end
        return list[j] and j
    end

    local function lineCard(box, spec, lines, i)
        local l = lines[i]
        local t = TYPES[l.t]
        local entries = lineEntries(l)
        FF.Skin(box, "row")

        local head = FF.Text(box, "small")
        head:SetPoint("TOPLEFT", 10, -9)
        head:SetPoint("RIGHT", box, "RIGHT", -82, 0)
        head:SetJustifyH("LEFT")
        head:SetWordWrap(false)
        head:SetText(("%d. %s"):format(i, t.title:upper()))
        head:SetTextColor(C.accent[1], C.accent[2], C.accent[3])
        local rule = box:CreateTexture(nil, "BORDER")
        rule:SetPoint("TOPLEFT", 1, -CARD_HEAD)
        rule:SetPoint("TOPRIGHT", -1, -CARD_HEAD)
        rule:SetHeight(1)
        rule:SetColorTexture(C.border[1], C.border[2], C.border[3], 1)

        local rmLine = iconButton(box, "x", "Remove this line", function()
            table.remove(editList(spec), i)
            listChanged()
        end)
        rmLine:SetPoint("TOPRIGHT", -4, -3)
        -- move the line up or down the list
        local function move(by)
            local list = editList(spec)
            local j = neighbour(list, i, by)
            if j then
                list[i], list[j] = list[j], list[i]
                listChanged()
            end
        end
        local down = iconButton(box, "down", "Move this line down", function() move(1) end)
        down:SetPoint("RIGHT", rmLine, "LEFT")
        down:SetShown(neighbour(lines, i, 1) ~= nil)
        local up = iconButton(box, "up", "Move this line up", function() move(-1) end)
        up:SetPoint("RIGHT", down, "LEFT")
        up:SetShown(neighbour(lines, i, -1) ~= nil)

        if #entries == 0 then
            local none = FF.Text(box)
            none:SetPoint("TOPLEFT", 10, -CARD_HEAD - 15)
            none:SetPoint("RIGHT", box, "RIGHT", -10, 0)
            none:SetJustifyH("LEFT")
            none:SetWordWrap(false)
            none:SetText(muted(t.any or "Nothing picked - add an alternative"))
        end
        for j, e in ipairs(entries) do
            local row = CreateFrame("Frame", nil, box)
            row:SetPoint("TOPLEFT", 10, -CARD_HEAD - 3 - (j - 1) * CARD_ROW)
            row:SetPoint("RIGHT", box, "RIGHT", -4, 0)
            row:SetHeight(CARD_ROW)
            -- the whole row lights up under the mouse and shows its arrows,
            -- so it's clear what they move
            local glow = row:CreateTexture(nil, "BACKGROUND")
            glow:SetPoint("TOPLEFT", -9, 0)
            glow:SetPoint("BOTTOMRIGHT", 3, 0)
            glow:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.15)
            glow:Hide()
            local arrows = {}
            local text, ids = FF.Text(row), FF.Text(row, "small")
            local idLine = idText(e.item, e.buff)
            local function light(on)
                glow:SetShown(on)
                -- the IDs pop out under the name
                local up = on and idLine ~= ""
                text:ClearAllPoints()
                text:SetPoint(up and "BOTTOMLEFT" or "LEFT", row, "LEFT", 40, 0)
                text:SetWidth(math.max(40, box:GetWidth() - 130))
                ids:SetShown(up)
                for _, b in ipairs(arrows) do
                    b:SetAlpha(on and 1 or 0)
                end
            end
            local function lit(f)
                f:HookScript("OnEnter", function() light(true) end)
                f:HookScript("OnLeave", function() light(false) end)
            end
            row:EnableMouse(true)
            lit(row)
            local icon, name
            if e.item then
                icon, name = C_Item.GetItemIconByID(e.item), itemName(e.item)
            elseif type(e.buff) == "number" then
                icon = C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(e.buff)
                icon, name = icon or 136243, spellName(e.buff) or ("Buff " .. e.buff)
            else
                icon, name = 136243, ('Buff named "%s"'):format(tostring(e.buff))
            end
            local tex = row:CreateTexture(nil, "ARTWORK")
            tex:SetSize(30, 30)
            tex:SetPoint("LEFT")
            local edge = row:CreateTexture(nil, "BORDER") -- 1px black border
            edge:SetPoint("TOPLEFT", tex, -1, 1)
            edge:SetPoint("BOTTOMRIGHT", tex, 1, -1)
            edge:SetColorTexture(0, 0, 0, 1)
            tex:SetTexture(icon or 134400)
            tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            ids:SetPoint("TOPLEFT", row, "LEFT", 40, -1)
            ids:SetJustifyH("LEFT")
            ids:SetWordWrap(false)
            ids:SetText(muted(idLine))
            text:SetJustifyH("LEFT")
            text:SetWordWrap(false)
            text:SetText(name)
            if e.item or type(e.buff) == "number" then
                local hit = CreateFrame("Frame", nil, row)
                -- only over the icon and the text, not the empty space after it
                local textW = text:GetStringWidth() or 0
                hit:SetPoint("LEFT")
                hit:SetSize(math.min(40 + math.ceil(textW), box:GetWidth() - 90), 32)
                hit:EnableMouse(true)
                hit.itemID, hit.spellID = e.item, e.buff
                hit:SetScript("OnEnter", gameTipEnter)
                hit:SetScript("OnLeave", gameTipLeave)
                lit(hit)
            end
            local rm = iconButton(row, "x", "Remove from this line", function()
                local line = editList(spec)[i]
                if e.item then
                    drop(line.items, e.item)
                else
                    drop(line.buffs, e.buff)
                end
                -- a line that needs an item is gone with its last one
                if not t.any and #(line.items or {}) == 0 and #(line.buffs or {}) == 0 then
                    table.remove(editList(spec), i)
                end
                listChanged()
            end)
            rm:SetPoint("RIGHT")
            -- move this consumable up or down inside the line (the bar
            -- offers the first one you carry); items and buffs each keep
            -- their own order
            local group = e.item and "items" or "buffs"
            local value = e.item or e.buff
            local function shift(by)
                local line = editList(spec)[i]
                local arr = line[group] or {}
                for k, v in ipairs(arr) do
                    if v == value then
                        if arr[k + by] ~= nil then
                            arr[k], arr[k + by] = arr[k + by], arr[k]
                            listChanged()
                        end
                        return
                    end
                end
            end
            local own = l[group] or {}
            local pos
            for k, v in ipairs(own) do
                if v == value then pos = k break end
            end
            local dn = iconButton(row, "down", "Move down in this line", function() shift(1) end)
            dn:SetPoint("RIGHT", rm, "LEFT")
            dn:SetShown(pos ~= nil and own[pos + 1] ~= nil)
            local upb = iconButton(row, "up", "Move up in this line", function() shift(-1) end)
            upb:SetPoint("RIGHT", dn, "LEFT")
            upb:SetShown(pos ~= nil and pos > 1)
            arrows[1], arrows[2] = dn, upb
            light(false)
            lit(rm)
            lit(dn)
            lit(upb)
        end

        local add = CreateFrame("Button", nil, box)
        local label = FF.Text(add)
        label:SetPoint("LEFT", 10, 0)
        label:SetText("+ Alternative")
        label:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
        add:SetSize(math.ceil(label:GetStringWidth()) + 20, CARD_FOOT)
        add:SetPoint("BOTTOMLEFT")
        add:SetScript("OnEnter", function(self)
            label:SetTextColor(C.accent[1], C.accent[2], C.accent[3])
            FF.Tip(self, "Add another " .. t.title:lower() .. " this line accepts (any one counts)")
        end)
        add:SetScript("OnLeave", function()
            label:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
            FF.HideTip()
        end)
        add:SetScript("OnClick", function(self)
            pickItem(self, l.t, l.items or {}, false, function(id)
                local line = editList(spec)[i]
                line.items = line.items or {}
                line.items[#line.items + 1] = id
                listChanged()
            end)
        end)
    end

    local function lineCards(L, spec, lines)
        local shown = {}
        for i, l in ipairs(lines) do
            if TYPES[l.t] then
                shown[#shown + 1] = i
            end
        end
        for k = 1, #shown, 2 do
            local a, b = shown[k], shown[k + 1]
            local h = math.max(cardHeight(lines[a]), b and cardHeight(lines[b]) or 0)
            L:Custom(h + 8, function(f, width)
                local w = math.floor((width - 24 - 8) / 2)
                for c, i in ipairs({ a, b }) do
                    local box = CreateFrame("Frame", nil, f)
                    box:SetSize(w, h)
                    box:SetPoint("TOPLEFT", 12 + (c - 1) * (w + 8), 0)
                    lineCard(box, spec, lines, i)
                end
            end)
        end
    end

    local function specOptions()
        local function withIcon(icon, text)
            return ("|TInterface\\Icons\\%s:16:16:0:0:64:64:5:59:5:59|t  %s"):format(icon, text)
        end
        local opts = { { "auto", withIcon("INV_Misc_Book_09", "Read from my talents") } }
        for _, p in ipairs(SPECS[myClass] or {}) do
            opts[#opts + 1] = { p.key, withIcon(p.icon, p.name .. (p.role and " - " .. p.role or "") .. (userList(p) and "  (edited)" or "")) }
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
        L:Header("Your consumables")
        if SPECS[myClass] then
            if not db.charSpecs[charKey] then
                db.charSpecs[charKey] = "auto"
            end
            L:Select("Consumes for", db.charSpecs, charKey, specOptions, {
                width = 220,
                tip = "Set from the talent tree you have the most points in the first time this character logs in."
                    .. " Pick another spec here, or \"Read from my talents\" to check again (feral druids: tank in"
                    .. " bear form or with the tank role).",
                onChange = function()
                    detectOnce()
                    M.RedrawBar()
                    FF.RebuildSettings("Consumes")
                end })
        end
        local mine = userList(spec)
        L:Custom(6, function() end) -- a little room above the cards
        local lines = mine or templateLines(spec)
        lineCards(L, spec, lines)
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

        L:Header("Bar appearance")
        L:Slider("Icon size", db, "barSize", 20, 64, 2, { width = W, dep = onBar, onChange = redraw, fmt = px,
            tip = "How big each button on the bar is." })
        L:Slider("Icon spacing", db, "barSpacing", 0, 12, 1, { width = W, dep = onBar, onChange = redraw, fmt = px,
            tip = "The gap between the buttons." })
        L:Slider("Icon border", db, "barBorder", 0, 3, 1, { width = W, dep = onBar, onChange = redraw, fmt = px,
            tip = "How thick the edge around each button is. 0 = no border." })
        L:Toggle("Show type above each icon", db, "barLabel", { dep = onBar, onChange = redraw,
            tip = "Writes Flask, Elixir, Food and so on above each button." })
        L:Toggle("Show tooltips on the bar", db, "barTips", { dep = onBar,
            tip = "Hovering a bar button shows the item and how many you carry" })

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
