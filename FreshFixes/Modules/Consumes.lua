local _, FF = ...
local M = FF.Module("Consumes")

-- Ready check consumables (Nova Consumes / Northern Sky style):
--   * checks the flask, elixirs, food, weapon buffs, potions and other buffs
--     your class/spec should have (and expiring ones), healthstone,
--     missing raid buffs and durability
--   * shows a clickable bar of the consumables you carry so one click rebuffs
--   * "Raid check" asks every Fresh Fixes user to report; a window lists them
-- Comms tag "C": S<flags>  (flags = letters of categories you HAVE)
FF.Init("Consumes", function()
    local readable = FF.readable
    local db = FF.DB("consumes", {
        flask = true, elixir = true, food = true, weapon = true, potion = true, other = false, healthstone = true,
        raidBuffs = true, durability = true, bar = true,
        onReadyCheck = true, onRaidZone = true, raidTimer = false, raidInterval = 120, barTips = false,
        minMinutes = 5, minDurability = 30,
        raidWarning = false, sound = false, soundKit = "RAID_WARNING",
        barSize = 36, barSeconds = 30, barLabel = false,
        barSpacing = 0, barActive = "hide", barMode = "check", barBorder = 0,
    })
    db.extra = db.extra or {} -- [cat] = { ids = {[id]=true}, names = {[lower]=true} }
    db.items = db.items or {} -- [cat] = { itemID, ... } extra items for the click bar
    db.specs = db.specs or {} -- [class] = spec key, or "auto" (talents)
    local myClass = select(2, UnitClass("player"))

    ---------------------------------------------------------------------------
    -- Consumables per class and spec. Source: the wowtbc.gg WoW Forever class
    -- guides ("Best Consumables": best first, then the alternatives); IDs
    -- checked on wowhead.com/forever.
    -- To edit: add the item to ITEM, then put its name in a spec's slot. In a
    -- slot ANY listed item counts (the click bar offers the first you carry).
    -- Slot types: flask, elixir, food (any Well Fed counts), weapon, offhand
    -- (only with an off-hand weapon), potion (carry one), buff (other buff),
    -- carry (other item to have in your bags).
    ---------------------------------------------------------------------------
    local ITEM = { -- name = { itemID, buff spell ID }
        -- Flasks
        ["Flask of Natural Aggression"] = { 274274, 1293741 },
        ["Flask of Natural Precision"] = { 274275, 1293742 },
        ["Flask of Natural Swiftness"] = { 274276, 1293743 },
        ["Flask of the Titans"] = { 13510, 17626 },
        ["Flask of Supreme Power"] = { 13512, 17628 },
        ["Flask of Distilled Wisdom"] = { 13511, 17627 },
        -- Elixirs
        ["Elixir of the Mongoose"] = { 13452, 17538 },
        ["Elixir of Ferocity"] = { 250350, 1250985 },
        ["Elixir of the Grizzly"] = { 250351, 1250986 },
        ["Elixir of Greater Agility"] = { 9187, 11334 },
        ["Elixir of Greater Strength"] = { 9206, 11405 },
        ["Juju Power"] = { 12451, 16323 },
        ["Elixir of the Phalanx"] = { 250329, 1250920 },
        ["Elixir of Greater Fortitude"] = { 250335, 1250931 },
        ["Greater Arcane Elixir"] = { 13454, 17539 },
        ["Arcane Elixir"] = { 9155, 11390 },
        ["Elixir of Shadow Power"] = { 9264, 11474 },
        ["Elixir of Fire Power"] = { 6373, 7844 },
        ["Elixir of Frost Power"] = { 17708, 21920 },
        ["Elixir of Nature Power"] = { 250343, 1250972 },
        ["Elixir of Holy Power"] = { 21546, 1310077 },
        ["Greater Mageblood Elixir"] = { 250341, 1250948 },
        ["Lesser Mageblood Elixir"] = { 250340, 1250944 },
        ["Elixir of the Owl"] = { 250337, 1250940 },
        ["Elixir of Sages"] = { 250338, 1250941 },
        ["Greater Cleric's Elixir"] = { 250333, 1250926 },
        ["Cleric's Elixir"] = { 250332, 1250925 },
        -- Food
        ["Smoked Desert Dumplings"] = { 20452 },
        ["Bear Bruscitti"] = { 250070 },
        ["Steaming Stag Steak"] = { 250071 },
        ["Poached Sunscale Salmon"] = { 13932 },
        ["Mightfish Steak"] = { 13934 },
        ["Grilled Squid"] = { 13928 },
        ["Hot Smoked Bass"] = { 13929 },
        ["Flank au Poivre"] = { 250069 },
        ["Swiftstrike Steak"] = { 250072 },
        ["Jungle Stew"] = { 12212 },
        ["Tender Wolf Steak"] = { 18045 },
        ["Dirge's Kickin' Chimaerok Chops"] = { 21023 },
        ["Savory Turtle Stew"] = { 250068 },
        ["Clam Linguine"] = { 250081 },
        ["Lobster Stew"] = { 13933 },
        ["Baked Salmon"] = { 13935 },
        ["Spotted Yellowtail"] = { 6887 },
        ["Nightfin Soup"] = { 13931 },
        ["Sage's Tea"] = { 249870 },
        ["Bat Hachee"] = { 250067 },
        ["Prehistoric Pulled Raptor"] = { 250075 },
        ["Soaring Pamplona"] = { 250066 },
        -- Weapon buffs
        ["Elemental Sharpening Stone"] = { 18262 },
        ["Dense Sharpening Stone"] = { 12404 },
        ["Dense Weightstone"] = { 12643 },
        ["Brilliant Wizard Oil"] = { 20749 },
        ["Wizard Oil"] = { 20750 },
        ["Brilliant Mana Oil"] = { 20748 },
        ["Lesser Mana Oil"] = { 20747 },
        ["Shadow Oil"] = { 3824 },
        ["Scroll of Imbue Precision"] = { 277502 },
        ["Major Firestone"] = { 13701 },
        ["Major Spellstone"] = { 13603 },
        ["Instant Poison VI"] = { 8928 },
        ["Deadly Poison V"] = { 20844 },
        -- Potions
        ["Mighty Rage Potion"] = { 13442 },
        ["Major Frenzy Potion"] = { 250943 },
        ["Greater Stoneshield Potion"] = { 13455 },
        ["Major Spellblasting Potion"] = { 250937 },
        ["Major Mana Potion"] = { 13444 },
        ["Caustic Smog Potion"] = { 250951 },
        -- Other
        ["R.O.I.D.S."] = { 8410, 10667 },
        ["Lung Juice Cocktail"] = { 8411, 10668 },
        ["Ground Scorpok Assay"] = { 8412, 10669 },
        ["Cerebral Cortex Compound"] = { 8423, 10692 },
        ["Juju Might"] = { 12460, 16329 },
        ["Winterfall Firewater"] = { 12820, 17038 },
        ["Distilled Firewater"] = { 246948, 17038 },
        ["Thistle Tea"] = { 7676 },
        ["Mana Ruby"] = { 8008 },
        ["Dark Rune"] = { 20520 },
        ["Demonic Rune"] = { 12662 },
    }

    -- Slots several specs share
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
        casterFood = { "food", "Lobster Stew", "Baked Salmon", "Spotted Yellowtail", "Nightfin Soup" },
        healerFood = { "food", "Sage's Tea", "Bat Hachee", "Prehistoric Pulled Raptor", "Soaring Pamplona" },
        tankFood = { "food", "Dirge's Kickin' Chimaerok Chops", "Savory Turtle Stew", "Clam Linguine" },
        stone = { "weapon", "Elemental Sharpening Stone", "Dense Sharpening Stone", "Dense Weightstone" },
        stoneOH = { "offhand", "Elemental Sharpening Stone", "Dense Sharpening Stone", "Dense Weightstone" },
        oil = { "weapon", "Brilliant Wizard Oil", "Wizard Oil" },
        healOil = { "weapon", "Brilliant Wizard Oil", "Wizard Oil", "Brilliant Mana Oil", "Lesser Mana Oil" },
        manaPot = { "potion", "Major Mana Potion" },
        roids = { "buff", "R.O.I.D.S." },
        ap = { "buff", "Juju Might", "Winterfall Firewater", "Distilled Firewater" },
        scorpok = { "buff", "Ground Scorpok Assay" },
        cortex = { "buff", "Cerebral Cortex Compound" },
        runes = { "carry", "Dark Rune", "Demonic Rune" },
    }

    -- tab = talent tab that makes this spec when auto-detecting; tank = only
    -- when tanking (bear form or tank role) / not tanking
    local SPECS = {
        WARRIOR = {
            { key = "arms", name = "Arms", role = "Melee DPS", tab = 1,
                { "flask", "Flask of Natural Aggression", "Flask of Natural Precision" }, S.agi, S.str,
                { "food", "Smoked Desert Dumplings", "Bear Bruscitti", "Steaming Stag Steak", "Poached Sunscale Salmon", "Mightfish Steak" },
                S.stone, S.stoneOH, { "potion", "Mighty Rage Potion", "Major Frenzy Potion" }, S.roids, S.ap },
            { key = "fury", name = "Fury", role = "Melee DPS", tab = 2,
                { "flask", "Flask of Natural Aggression", "Flask of Natural Precision" }, S.agi, S.str,
                { "food", "Smoked Desert Dumplings", "Bear Bruscitti", "Steaming Stag Steak", "Poached Sunscale Salmon", "Mightfish Steak" },
                S.stone, S.stoneOH, { "potion", "Mighty Rage Potion", "Major Frenzy Potion" }, S.roids, S.ap },
            { key = "prot", name = "Protection", role = "Tank", tab = 3,
                { "flask", "Flask of the Titans", "Flask of Natural Precision" }, S.agi, S.tankHp, S.str, S.tankFood,
                S.stone, { "potion", "Greater Stoneshield Potion", "Mighty Rage Potion" }, { "buff", "Lung Juice Cocktail" }, S.ap },
        },
        ROGUE = {
            { key = "assassination", name = "Assassination", role = "Melee DPS", tab = 1,
                { "flask", "Flask of Natural Aggression", "Flask of Natural Precision" }, S.agi, S.str,
                { "food", "Flank au Poivre", "Swiftstrike Steak", "Poached Sunscale Salmon", "Mightfish Steak" },
                { "weapon", "Instant Poison VI", "Dense Sharpening Stone", "Elemental Sharpening Stone" },
                { "offhand", "Deadly Poison V", "Dense Sharpening Stone", "Elemental Sharpening Stone" },
                { "potion", "Major Frenzy Potion", "Caustic Smog Potion" }, { "carry", "Thistle Tea" }, S.ap, S.scorpok },
            { key = "combat", name = "Combat", role = "Melee DPS", tab = 2,
                { "flask", "Flask of Natural Precision", "Flask of Natural Aggression" }, S.agi, S.str,
                { "food", "Poached Sunscale Salmon", "Mightfish Steak", "Flank au Poivre", "Swiftstrike Steak" },
                { "weapon", "Instant Poison VI", "Elemental Sharpening Stone", "Dense Sharpening Stone" },
                { "offhand", "Deadly Poison V", "Elemental Sharpening Stone", "Dense Sharpening Stone" },
                { "potion", "Major Frenzy Potion", "Caustic Smog Potion" }, { "carry", "Thistle Tea" }, S.ap, S.scorpok },
            { key = "subtlety", name = "Subtlety", role = "Melee DPS", tab = 3,
                { "flask", "Flask of Natural Precision", "Flask of Natural Aggression" }, S.agi, S.str,
                { "food", "Poached Sunscale Salmon", "Mightfish Steak", "Flank au Poivre", "Swiftstrike Steak" },
                { "weapon", "Instant Poison VI", "Dense Sharpening Stone", "Elemental Sharpening Stone" },
                { "offhand", "Deadly Poison V", "Dense Sharpening Stone", "Elemental Sharpening Stone" },
                { "potion", "Major Frenzy Potion", "Caustic Smog Potion" }, { "carry", "Thistle Tea" }, S.ap, S.scorpok },
        },
        HUNTER = {
            { key = "bm", name = "Beast Mastery", role = "Ranged DPS", tab = 1,
                { "flask", "Flask of Natural Aggression", "Flask of Natural Precision" }, S.agi, S.str, S.mageblood,
                { "food", "Flank au Poivre", "Swiftstrike Steak", "Jungle Stew", "Tender Wolf Steak" },
                { "weapon", "Lesser Mana Oil" }, { "potion", "Major Frenzy Potion", "Caustic Smog Potion" }, S.ap, S.scorpok, S.runes },
            { key = "mm", name = "Marksmanship", role = "Ranged DPS", tab = 2,
                { "flask", "Flask of Natural Aggression", "Flask of Natural Precision" }, S.agi, S.str, S.mageblood,
                { "food", "Flank au Poivre", "Swiftstrike Steak", "Jungle Stew", "Tender Wolf Steak" },
                { "weapon", "Lesser Mana Oil" }, { "potion", "Major Frenzy Potion", "Caustic Smog Potion" }, S.ap, S.scorpok, S.runes },
            { key = "survival", name = "Survival", role = "Melee / Ranged DPS", tab = 3,
                { "flask", "Flask of Natural Aggression", "Flask of Natural Precision" }, S.agi, S.str, S.mageblood, S.spell, S.fire,
                { "food", "Flank au Poivre", "Swiftstrike Steak", "Poached Sunscale Salmon", "Mightfish Steak" },
                { "weapon", "Elemental Sharpening Stone", "Dense Sharpening Stone" },
                { "offhand", "Dense Sharpening Stone", "Elemental Sharpening Stone" },
                { "potion", "Major Frenzy Potion", "Caustic Smog Potion" }, S.ap, S.scorpok, S.runes },
        },
        MAGE = {
            { key = "arcane", name = "Arcane", role = "Caster DPS", tab = 1,
                { "flask", "Flask of Supreme Power" }, S.spell, S.mageblood, S.crit, S.casterFood,
                { "weapon", "Brilliant Wizard Oil", "Wizard Oil", "Scroll of Imbue Precision" },
                { "potion", "Major Mana Potion", "Major Spellblasting Potion" }, { "carry", "Mana Ruby" }, S.cortex },
            { key = "fire", name = "Fire", role = "Caster DPS", tab = 2,
                { "flask", "Flask of Supreme Power" }, S.spell, S.fire, S.mageblood, S.crit, S.casterFood,
                { "weapon", "Brilliant Wizard Oil", "Wizard Oil", "Scroll of Imbue Precision" },
                { "potion", "Major Spellblasting Potion", "Major Mana Potion" }, { "carry", "Mana Ruby" }, S.cortex },
            { key = "frost", name = "Frost", role = "Caster DPS", tab = 3,
                { "flask", "Flask of Supreme Power" }, S.spell, { "elixir", "Elixir of Frost Power" }, S.mageblood, S.crit, S.casterFood,
                { "weapon", "Brilliant Wizard Oil", "Wizard Oil", "Scroll of Imbue Precision" },
                { "potion", "Major Spellblasting Potion", "Major Mana Potion" }, { "carry", "Mana Ruby" }, S.cortex },
        },
        WARLOCK = {
            { key = "affliction", name = "Affliction", role = "Caster DPS", tab = 1,
                { "flask", "Flask of Supreme Power" }, S.spell, S.shadow, S.mageblood, S.crit, S.casterFood,
                { "weapon", "Brilliant Wizard Oil", "Wizard Oil", "Major Spellstone" },
                { "potion", "Major Spellblasting Potion", "Major Mana Potion" }, S.runes, S.cortex },
            { key = "demonology", name = "Demonology", role = "Caster DPS", tab = 2,
                { "flask", "Flask of Supreme Power" }, S.spell, S.shadow, S.fire, S.mageblood, S.crit, S.casterFood,
                { "weapon", "Brilliant Wizard Oil", "Wizard Oil", "Major Firestone" },
                { "potion", "Major Spellblasting Potion", "Major Mana Potion" }, S.runes, S.cortex },
            { key = "destruction", name = "Destruction", role = "Caster DPS", tab = 3,
                { "flask", "Flask of Supreme Power" }, S.spell, S.shadow, S.mageblood, S.crit, S.casterFood, S.oil,
                { "potion", "Major Spellblasting Potion", "Major Mana Potion" }, S.runes, S.cortex },
        },
        PRIEST = {
            { key = "discipline", name = "Discipline", role = "Healer", tab = 1,
                { "flask", "Flask of Distilled Wisdom", "Flask of Natural Swiftness" }, S.cleric, S.mageblood, S.crit,
                S.healerFood, S.healOil, S.manaPot, S.runes, S.cortex },
            { key = "holy", name = "Holy", role = "Healer", tab = 2,
                { "flask", "Flask of Distilled Wisdom", "Flask of Natural Swiftness" }, S.cleric, S.mageblood, S.crit,
                S.healerFood, S.healOil, S.manaPot, S.runes, S.cortex },
            { key = "shadow", name = "Shadow", role = "Caster DPS", tab = 3,
                { "flask", "Flask of Supreme Power" }, S.spell, S.shadow, S.mageblood, S.crit, S.casterFood, S.oil,
                { "potion", "Major Spellblasting Potion", "Major Mana Potion" }, S.runes, S.cortex },
        },
        DRUID = {
            { key = "balance", name = "Balance", role = "Caster DPS", tab = 1,
                { "flask", "Flask of Supreme Power" }, S.spell, S.nature, S.mageblood, S.crit, S.casterFood, S.oil,
                { "potion", "Major Spellblasting Potion", "Major Mana Potion" }, S.runes, S.cortex },
            { key = "feral", name = "Feral DPS", role = "Melee DPS", tab = 2, tank = false,
                { "flask", "Flask of Natural Aggression", "Flask of Natural Precision" }, S.agi, S.str, S.mageblood,
                { "food", "Flank au Poivre", "Swiftstrike Steak", "Smoked Desert Dumplings", "Bear Bruscitti", "Steaming Stag Steak" },
                { "weapon", "Dense Weightstone", "Elemental Sharpening Stone" },
                { "potion", "Mighty Rage Potion", "Major Frenzy Potion" }, S.ap, S.scorpok, S.runes },
            { key = "bear", name = "Feral Tank", role = "Tank", tab = 2, tank = true,
                { "flask", "Flask of the Titans", "Flask of Natural Precision" }, S.agi, S.tankHp, S.str, S.tankFood,
                { "weapon", "Elemental Sharpening Stone", "Dense Sharpening Stone", "Dense Weightstone" },
                { "potion", "Greater Stoneshield Potion", "Mighty Rage Potion" }, { "buff", "Lung Juice Cocktail" }, S.ap },
            { key = "resto", name = "Restoration", role = "Healer", tab = 3,
                { "flask", "Flask of Distilled Wisdom", "Flask of Natural Swiftness" }, S.cleric, S.mageblood, S.crit,
                S.healerFood, S.healOil, S.manaPot, S.runes, S.cortex },
        },
        PALADIN = {
            { key = "holy", name = "Holy", role = "Healer", tab = 1,
                { "flask", "Flask of Distilled Wisdom", "Flask of Natural Swiftness" }, S.cleric, S.mageblood, S.crit,
                S.healerFood, S.healOil, S.manaPot, S.runes, S.cortex },
            { key = "prot", name = "Protection", role = "Tank", tab = 2,
                { "flask", "Flask of Supreme Power", "Flask of Natural Precision" }, S.agi, S.spell,
                { "elixir", "Elixir of Holy Power" }, S.shadow, S.mageblood, S.str, S.casterFood,
                { "weapon", "Shadow Oil", "Brilliant Wizard Oil", "Wizard Oil" },
                { "potion", "Major Spellblasting Potion", "Major Frenzy Potion" }, S.runes, S.roids, S.ap },
            { key = "ret", name = "Retribution", role = "Melee DPS", tab = 3,
                { "flask", "Flask of Supreme Power", "Flask of Natural Precision" }, S.agi, S.spell,
                { "elixir", "Elixir of Holy Power" }, S.shadow, S.mageblood, S.str,
                { "food", "Lobster Stew", "Baked Salmon", "Smoked Desert Dumplings", "Bear Bruscitti", "Steaming Stag Steak" },
                { "weapon", "Shadow Oil", "Brilliant Wizard Oil", "Wizard Oil" },
                { "potion", "Major Spellblasting Potion", "Major Frenzy Potion" }, S.runes, S.roids, S.ap },
        },
        SHAMAN = {
            { key = "elemental", name = "Elemental", role = "Caster DPS", tab = 1,
                { "flask", "Flask of Supreme Power" }, S.spell, S.nature, S.fire, S.mageblood, S.crit, S.casterFood,
                { "weapon", "Brilliant Wizard Oil", "Wizard Oil", "Major Firestone" },
                { "potion", "Major Mana Potion", "Major Spellblasting Potion" }, S.runes, S.cortex },
            { key = "enhancement", name = "Enhancement", role = "Melee DPS", tab = 2,
                { "flask", "Flask of Supreme Power", "Flask of Natural Precision" },
                { "elixir", "Elixir of the Grizzly", "Elixir of Ferocity" },
                { "elixir", "Elixir of Greater Agility", "Elixir of Ferocity" }, S.spell, S.nature, S.fire, S.mageblood,
                { "food", "Smoked Desert Dumplings", "Bear Bruscitti", "Steaming Stag Steak", "Grilled Squid", "Hot Smoked Bass" },
                { "weapon", "Brilliant Wizard Oil", "Wizard Oil", "Elemental Sharpening Stone" },
                { "potion", "Major Mana Potion", "Major Spellblasting Potion" }, S.runes, S.roids, S.ap },
            { key = "resto", name = "Restoration", role = "Healer", tab = 3,
                { "flask", "Flask of Distilled Wisdom", "Flask of Natural Swiftness" }, S.cleric, S.mageblood, S.crit,
                S.healerFood, S.healOil, S.manaPot, S.runes, S.cortex },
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
        { key = "potion", flag = "P", label = "Potion", item = 13444 },
        { key = "other", flag = "O", label = "Other", item = 8410 },
        { key = "healthstone", flag = "H", label = "Healthstone", item = 9421 },
    }
    local CAT = {}
    for _, c in ipairs(CATS) do
        CAT[c.key] = c
    end
    -- slot type -> category, how it is checked, name (nil = its first item's name), bar caption
    local TYPES = {
        flask = { cat = "flask", kind = "buff", label = "Flask", short = "Flask" },
        elixir = { cat = "elixir", kind = "buff", short = "Elixir" },
        food = { cat = "food", kind = "food", label = "Food", short = "Food" },
        weapon = { cat = "weapon", kind = "weapon", label = "Weapon buff", short = "Weapon" },
        offhand = { cat = "weapon", kind = "offhand", label = "Off-hand buff", short = "Off-hand" },
        potion = { cat = "potion", kind = "carry", short = "Potion" },
        buff = { cat = "other", kind = "buff", short = "Buff" },
        carry = { cat = "other", kind = "carry", short = "Item" },
    }

    -- Spec definition -> slots { type, cat, kind, label, short, names = {item names},
    -- items = {itemID}, spells = {[buffID]=true}, auraNames = {[lower]=true} }
    local compiled = {}
    local function compile(spec)
        if compiled[spec] then
            return compiled[spec]
        end
        local out = {}
        for _, def in ipairs(spec) do
            local t = TYPES[def[1]]
            local s = { type = def[1], cat = t.cat, kind = t.kind, label = t.label or def[2], short = t.short,
                names = {}, items = {}, spells = {}, auraNames = {}, resolved = {} }
            for i = 2, #def do
                local it = ITEM[def[i]]
                if it then
                    s.names[#s.names + 1] = def[i]
                    s.items[#s.items + 1] = it[1]
                    if it[2] then
                        s.spells[it[2]] = true
                    end
                end
            end
            out[#out + 1] = s
        end
        compiled[spec] = out
        return out
    end

    local HEALTHSTONE = { type = "healthstone", cat = "healthstone", kind = "carry", label = "Healthstone",
        names = {}, items = HEALTHSTONES, spells = {}, auraNames = {}, resolved = {} }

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

    local function currentSpec()
        local list = SPECS[myClass]
        if not list then
            return GENERIC
        end
        local key = db.specs[myClass]
        if key and key ~= "auto" then
            for _, p in ipairs(list) do
                if p.key == key then
                    return p
                end
            end
        end
        return detectSpec() or list[1]
    end
    M.CurrentSpec = currentSpec

    local function lookup(cat)
        local ids, names = {}, {}
        local x = db.extra[cat]
        if x then
            for id in pairs(x.ids or {}) do
                ids[id] = true
            end
            for n in pairs(x.names or {}) do
                names[#names + 1] = n
            end
        end
        return ids, names
    end

    local function itemCount(id)
        local n = C_Item.GetItemCount(id, false, false, false, false)
        return readable(n) and n or 0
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

    -- Custom elixir buffs / items from settings form one extra elixir slot
    -- (rebuilt when those settings change)
    local customSlot, customDirty = nil, true
    local function customElixir()
        if customDirty then
            customDirty = false
            local ids, names = lookup("elixir")
            if next(ids) == nil and #names == 0 and #(db.items.elixir or {}) == 0 then
                customSlot = nil
            else
                customSlot = { type = "elixir", cat = "elixir", kind = "buff", label = "Elixir (custom)", short = "Elixir",
                    names = {}, items = db.items.elixir or {}, spells = {}, auraNames = {}, resolved = {}, custom = true }
            end
        end
        return customSlot
    end

    -- Every slot of your spec that applies to your gear (regardless of settings)
    local function specSlots()
        local list = {}
        for _, s in ipairs(compile(currentSpec())) do
            if (s.kind ~= "weapon" or hasWeapon(16)) and (s.kind ~= "offhand" or hasWeapon(17)) then
                list[#list + 1] = s
            end
        end
        local c = customElixir()
        if c then
            list[#list + 1] = c
        end
        return list
    end

    -- The slots to check and show (settings, healthstone only with a warlock)
    local function wanted()
        local list = {}
        for _, s in ipairs(specSlots()) do
            if db[s.cat] then
                list[#list + 1] = s
            end
        end
        if db.healthstone and groupHasClass("WARLOCK") then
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
    local function buffState(s, auras, minLeft, extraIds, extraNames)
        local state
        for _, a in ipairs(auras) do
            local hit = s.spells[a.id] or s.auraNames[a.name]
            if not hit and s.kind == "food" then
                hit = a.icon == 136000 or a.name:find("well fed", 1, true)
            end
            if not hit and s.type == "flask" then
                hit = a.name:find("flask", 1, true)
            end
            if not hit and extraIds then
                hit = extraIds[a.id]
                for _, n in ipairs(extraNames) do
                    if not hit and a.name:find(n, 1, true) then
                        hit = true
                    end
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
        local flaskIds, flaskNames = lookup("flask")
        local foodIds, foodNames = lookup("food")
        local elixirIds, elixirNames = lookup("elixir")
        local states = {}
        local slots = specSlots()
        slots[#slots + 1] = HEALTHSTONE
        for _, s in ipairs(slots) do
            local st
            if s.kind == "buff" or s.kind == "food" then
                if s.kind == "buff" then
                    resolve(s) -- not food: its item spell is the eating aura, not Well Fed
                end
                if s.type == "flask" then
                    st = buffState(s, auras, minLeft, flaskIds, flaskNames)
                elseif s.kind == "food" then
                    st = buffState(s, auras, minLeft, foodIds, foodNames)
                elseif s.custom then
                    st = buffState(s, auras, minLeft, elixirIds, elixirNames)
                else
                    st = buffState(s, auras, minLeft)
                end
            elseif s.kind == "weapon" or s.kind == "offhand" then
                local has, expires = mh, mhExpires
                if s.kind == "offhand" then
                    has, expires = oh, ohExpires
                end
                if readable(has) and has then
                    st = (readable(expires) and expires and expires / 1000 < minLeft) and "exp" or "ok"
                end
            else -- carry
                for _, id in ipairs(db.items[s.cat] or {}) do
                    if itemCount(id) > 0 then
                        st = "ok"
                    end
                end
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
        if db.raidBuffs then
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
        end
        local low
        if db.durability then
            for slot = 1, 18 do
                local cur, max = GetInventoryItemDurability(slot)
                if cur and max and max > 0 then
                    local pct = cur / max * 100
                    if pct < db.minDurability then
                        low = math.min(low or 100, math.floor(pct))
                    end
                end
            end
        end
        return has, expiring, missingBuffs, low, states
    end

    local function problems(states, missingBuffs, low)
        local out = {}
        for _, s in ipairs(wanted()) do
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
    local function itemsFor(s)
        local list = {}
        if s.cat == "flask" or s.cat == "food" or s.cat == "weapon" then
            for _, id in ipairs(db.items[s.cat] or {}) do
                list[#list + 1] = id
            end
        end
        for _, id in ipairs(s.items) do
            list[#list + 1] = id
        end
        return list
    end

    local function showBar(states)
        if not db.bar or InCombatLockdown() then
            return
        end
        if not bar then
            bar = CreateFrame("Frame", "FreshFixesConsumeBar", UIParent)
            bar:SetSize(10, 40)
            FF.RestorePosition(bar, "ConsumeBar", "CENTER", 0, 160)
            bar:SetMovable(true)
            bar:EnableMouse(true)
            bar:RegisterForDrag("LeftButton")
            bar:SetScript("OnDragStart", bar.StartMoving)
            bar:SetScript("OnDragStop", function(self)
                self:StopMovingOrSizing()
                FF.SavePosition(self, "ConsumeBar")
            end)
            bar.buttons = {}
        end
        local n = 0
        for _, s in ipairs(wanted()) do
            local need = states[s] ~= "ok"
            if s.kind ~= "carry" and (need or db.barActive == "grey") then
                for _, id in ipairs(itemsFor(s)) do
                    if itemCount(id) > 0 then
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
                                local id = self.itemID
                                local name = C_Item.GetItemNameByID(id) or ("Item " .. tostring(id))
                                local count = C_Item.GetItemCount(id)
                                FF.Tip(self, ("%d in bags - click to use"):format(count or 0), name)
                            end)
                            b:SetScript("OnLeave", FF.HideTip)
                            bar.buttons[n] = b
                        end
                        b.itemID = id
                        b.cap:SetText(s.short or s.label)
                        b.cap:SetShown(db.barLabel)
                        if not need then
                            b:SetAttribute("type", nil) -- buff is up: greyed out, does nothing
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
                        b.count:SetText(itemCount(id))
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
        bar:SetSize(math.max(10, n * size + math.max(0, n - 1) * gap), size)
        bar:SetShown(n > 0)
    end

    local function hideBar()
        if bar and not InCombatLockdown() then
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

    -- Report columns: the categories you check (each player reports against their own spec)
    local function windowCats()
        local cats = {}
        for _, c in ipairs(CATS) do
            if db[c.key] and (c.key ~= "healthstone" or groupHasClass("WARLOCK")) then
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
        local cats, list, short = windowCats(), {}, 0
        for _, u in ipairs(IsInGroup() and FF.GroupUnits() or { "player" }) do
            local key = FF.UnitKey(u)
            if key and not reports[key] then
                list[#list + 1] = { name = UnitName(u) or "?", class = select(2, UnitClass(u)), none = true }
            end
        end
        for _, r in pairs(reports) do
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

    FF.On("READY_CHECK", function()
        if not db.onReadyCheck then
            return
        end
        report(false)
    end)
    FF.On("READY_CHECK_FINISHED", function()
        if db.barMode ~= "always" then
            C_Timer.After(db.barSeconds, hideBar)
        end
    end)

    local watcher, pendingRefresh
    local function refreshAlways()
        pendingRefresh = false
        if db.barMode == "always" and db.bar and not InCombatLockdown() then
            check(true)
        end
    end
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

    function M.RedrawBar()
        if bar and bar:IsShown() and not InCombatLockdown() then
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

    -- Every N seconds while inside a raid instance and out of combat
    local raidTicker
    local function raidTimer()
        if raidTicker then
            raidTicker:Cancel()
            raidTicker = nil
        end
        if db.raidTimer and FF.InRaidInstance() then
            raidTicker = C_Timer.NewTicker(db.raidInterval, function()
                if not InCombatLockdown() then
                    check(false)
                    if db.barMode ~= "always" then
                        C_Timer.After(db.barSeconds, hideBar)
                    end
                end
            end)
        end
    end
    M.RaidTimer = raidTimer
    FF.On("FF_ZONE", raidTimer)

    FF.On("FF_ZONE", function()
        if not db.onRaidZone then
            return
        end
        if FF.InRaidInstance() then
            C_Timer.After(6, function()
                check(false)
                C_Timer.After(db.barSeconds, hideBar)
            end)
        end
    end)

    -- "a, b, 123" <-> { ids = {[123]=true}, names = {["a"]=true} }
    local function extraGet(cat)
        local x, out = db.extra[cat], {}
        if x then
            for id in pairs(x.ids or {}) do
                out[#out + 1] = tostring(id)
            end
            for n in pairs(x.names or {}) do
                out[#out + 1] = n
            end
        end
        table.sort(out)
        return table.concat(out, ", ")
    end
    local function extraSet(cat, text)
        local x = { ids = {}, names = {} }
        for part in text:gmatch("[^,]+") do
            part = part:match("^%s*(.-)%s*$")
            if tonumber(part) then
                x.ids[tonumber(part)] = true
            elseif part ~= "" then
                x.names[part:lower()] = true
            end
        end
        db.extra[cat] = x
        customDirty = true
    end
    local function itemsGet(cat)
        local out = {}
        for _, id in ipairs(db.items[cat] or {}) do
            out[#out + 1] = tostring(id)
        end
        return table.concat(out, ", ")
    end
    local function itemsSet(cat, text)
        local list = {}
        for id in text:gmatch("%d+") do
            list[#list + 1] = tonumber(id)
        end
        db.items[cat] = list
        customDirty = true
    end

    local function specOptions()
        local auto = detectSpec()
        local opts = { { "auto", "Auto (talents): " .. (auto and auto.name or "?") } }
        for _, p in ipairs(SPECS[myClass] or {}) do
            opts[#opts + 1] = { p.key, p.name .. " - " .. p.role }
        end
        return opts
    end

    -- "Flask: A / B" per slot of the spec in use
    local function specSummary()
        local lines = {}
        for _, s in ipairs(compile(currentSpec())) do
            local names = #s.names > 0 and table.concat(s.names, " / ") or "any"
            lines[#lines + 1] = (s.label == s.names[1] and s.short or s.label) .. ": " .. names
        end
        return table.concat(lines, "\n")
    end

    FF.Settings("Consumes", function(L)
        L:Header("Your spec")
        if SPECS[myClass] then
            if not db.specs[myClass] then
                db.specs[myClass] = "auto"
            end
            L:Select("Consumes for", db.specs, myClass, specOptions, {
                tip = "Which list to check. Auto uses the talent tree you have the most points in (feral druids: tank in bear form or with the tank role)",
                onChange = function()
                    M.RedrawBar()
                    FF.RebuildSettings("Consumes")
                end })
        end
        L:Desc(("%s (wowtbc.gg). Any item in a line counts:\n%s"):format(currentSpec().name, specSummary()))

        L:Header("What to check")
        L:Toggle("Flask", db, "flask")
        L:Toggle("Elixirs", db, "elixir")
        L:Toggle("Food (Well Fed)", db, "food")
        L:Toggle("Weapon oil / stone / poison", db, "weapon")
        L:Toggle("Potions in your bags", db, "potion")
        L:Toggle("Other buffs and items", db, "other", { tip = "R.O.I.D.S., Juju Might, Cerebral Cortex Compound, runes, Mana Ruby, Thistle Tea - whatever your spec lists" })
        L:Toggle("Healthstone (if a warlock is here)", db, "healthstone")
        L:Toggle("Missing raid buffs", db, "raidBuffs", { tip = "Intellect, Stamina, Mark of the Wild, Battle Shout - when someone in the group can cast it" })
        L:Toggle("Durability", db, "durability")
        L:Slider("Low durability below", db, "minDurability", 5, 90, 5, { dep = function() return db.durability end,
            fmt = function(v) return v .. "%" end })
        L:Slider("Buff counts as expiring under", db, "minMinutes", 0, 30, 1, { fmt = function(v) return v .. " min" end })

        L:Header("When to check")
        L:Toggle("On ready check", db, "onReadyCheck")
        L:Toggle("When entering a raid", db, "onRaidZone")
        L:Toggle("In a raid, out of combat", db, "raidTimer", { onChange = function() M.RaidTimer() end })
        L:Slider("Check every", db, "raidInterval", 30, 300, 30, { dep = function() return db.raidTimer end, indent = 12,
            onChange = function() M.RaidTimer() end,
            fmt = function(v) return v < 60 and (v .. " s") or (v % 60 == 0 and (v / 60 .. " min") or ("%d min %d s"):format(v / 60, v % 60)) end })
        L:Buttons({
            { "Check now", function() FF.Run("cons") end },
            { "Raid check", function() M.RaidCheck() end, "Ask everyone to report and list who is missing what" },
            { "List my buffs + IDs", function() FF.Run("cons buffs") end },
        })

        L:Header("Alerts")
        L:Toggle("Raid warning text", db, "raidWarning")
        L:Toggle("Sound", db, "sound")
        L:Select("Sound to play", db, "soundKit", FF.SoundChoices, { dep = function() return db.sound end,
            onChange = function() FF.PlaySound(db.soundKit) end })

        L:Header("Click-to-use bar")
        L:Toggle("Show the consumables bar", db, "bar", { tip = "Buttons for the consumables you carry", onChange = function() M.Listen() end })
        local onBar = function() return db.bar end
        L:Select("Show the bar", db, "barMode", { { "check", "After a check" }, { "always", "Always (out of combat)" } },
            { dep = onBar, onChange = function() M.Listen() end })
        L:Slider("Hide after", db, "barSeconds", 5, 120, 5, { dep = function() return db.bar and db.barMode == "check" end,
            indent = 12, fmt = function(v) return v .. " s" end })
        local redraw = function() M.RedrawBar() end
        L:Select("Buffs already up", db, "barActive", { { "hide", "Hide their button" }, { "grey", "Grey out with a tick" } },
            { dep = onBar, onChange = redraw, tip = "They come back when the buff is about to run out (see 'counts as expiring')" })
        L:Slider("Icon size", db, "barSize", 20, 64, 2, { dep = onBar, onChange = redraw })
        L:Slider("Icon spacing", db, "barSpacing", 0, 12, 1, { dep = onBar, onChange = redraw, fmt = function(v) return v .. " px" end })
        L:Slider("Icon border", db, "barBorder", 0, 3, 1, { dep = onBar, onChange = redraw, fmt = function(v) return v .. " px" end })
        L:Toggle("Show type above each icon", db, "barLabel", { dep = onBar, onChange = redraw })
        L:Toggle("Show tooltips", db, "barTips", { dep = onBar })

        L:Header("Custom buffs and items")
        L:Desc("Forever may use different IDs than Classic. Add buff names or spell IDs (comma separated); 'List my buffs' prints yours. Items are item IDs for the click bar, tried first. Custom elixirs are checked as one extra elixir.")
        for _, cat in ipairs({ "flask", "elixir", "food" }) do
            L:Input(cat:sub(1, 1):upper() .. cat:sub(2) .. " buffs", db, "_x" .. cat, {
                get = function() return extraGet(cat) end,
                set = function(v) extraSet(cat, v) end,
            })
        end
        for _, cat in ipairs({ "flask", "elixir", "food", "weapon" }) do
            L:Input(cat:sub(1, 1):upper() .. cat:sub(2) .. " items", db, "_i" .. cat, {
                get = function() return itemsGet(cat) end,
                set = function(v) itemsSet(cat, v) end,
            })
        end
    end)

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
