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
        minMinutes = 3, minDurability = 30,
        barSize = 36, barSeconds = 30, barLabel = false,
        barSpacing = 0, barActive = "hide", barMode = "always", barBorder = 0, barLocked = true, barCooldown = true,
        barZoom = 0, barBorderStyle = "solid", barAlpha = 100,
        barTextAnchor = "BOTTOMRIGHT", barTextX = -2, barTextY = 2, barTextSize = 14, barOutline = "outline", barFont = false,
    })
    -- where the bar doesn't show (FF.ShowsHere); new: party or raid, in
    -- dungeons and raids only
    db.barOff = db.barOff or { world = true, pvp = true }
    -- The bar now always shows out of combat (no "after a check" mode), its
    -- Where to show is places only, and checks no longer alert (once)
    if not db.barPlaces then
        db.barPlaces = true
        db.barMode = "always"
        db.barOff.solo, db.barOff.party, db.barOff.raid = nil, nil, nil
        if db.barOff.dungeon or db.barOff.raidzone then
            db.barOff.dungeon, db.barOff.raidzone = true, true
        end
        db.raidWarning, db.sound = nil, nil
    end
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
        { "Flask of Natural Accuracy", 274273 },
        { "Flask of the Titans", 13510, 17626 },
        { "Flask of Supreme Power", 13512, 17628 },
        { "Flask of Distilled Wisdom", 13511, 17627 },
        { "Flask of Chromatic Resistance", 13513 },
        "elixir",
        { "Elixir of the Mongoose", 13452, 17538 },
        { "Elixir of Ferocity", 250350, 1250985 },
        { "Elixir of the Grizzly", 250351, 1250986 },
        { "Elixir of Greater Agility", 9187, 11334 },
        { "Elixir of Cunning", 250328 },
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
        { "Mageblood Elixir", 20007 },
        { "Elixir of Wicked Regeneration", 250336 },
        { "Lesser Mageblood Elixir", 250340, 1250944 },
        { "Elixir of the Owl", 250337, 1250940 },
        { "Elixir of Sages", 250338, 1250941 },
        { "Elixir of the Whale", 250348 },
        { "Elixir of Greater Intellect", 9179 },
        { "Elixir of Greater Spirit", 250347 },
        { "Greater Cleric's Elixir", 250333, 1250926 },
        { "Cleric's Elixir", 250332, 1250925 },
        { "Elixir of Minor Force", 247755 },
        { "Bogling Root", 5206 },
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
        { "Dirge's Kickin' Chimaerok Chops", 21023, 25661 },
        { "Savory Turtle Stew", 250068 },
        { "Clam Linguine", 250081 },
        { "Undermine Clam Chowder", 16766 },
        { "Spider Sausage", 17222 },
        { "Savory Stag Sliders", 250065 },
        { "Lobster Stew", 13933 },
        { "Baked Salmon", 13935 },
        { "Spotted Yellowtail", 6887 },
        { "Nightfin Soup", 13931 },
        { "Sage's Tea", 249870 },
        { "Wicked Smoothie", 249876 },
        { "Bat Hachee", 250067 },
        { "Prehistoric Pulled Raptor", 250075 },
        { "Soaring Pamplona", 250066 },
        { "Runn Tum Tuber Surprise", 18254 },
        { "Blessed Sunfruit", 13810, 18125 },
        { "Blessed Sunfruit Juice", 13813, 18141 },
        "weapon",
        { "Elemental Sharpening Stone", 18262 },
        { "Dense Sharpening Stone", 12404 },
        { "Dense Weightstone", 12643 },
        { "Brilliant Wizard Oil", 20749 },
        { "Wizard Oil", 20750 },
        { "Brilliant Mana Oil", 20748 },
        { "Lesser Mana Oil", 20747 },
        { "Lesser Wizard Oil", 20746 },
        { "Shadow Oil", 3824 },
        { "Consecrated Sharpening Stone", 23122 },
        { "Blessed Wizard Oil", 23123 },
        { "Frost Oil", 3829 },
        "imbue", -- on the weapon next to an oil or stone
        { "Instant Poison VI", 8928 },
        { "Deadly Poison V", 20844 },
        { "Deadly Poison IV", 8985 },
        { "Wound Poison IV", 10922 },
        { "Crippling Poison II", 3776 },
        { "Mind-numbing Poison III", 9186 },
        { "Major Spellstone", 13603 },
        { "Greater Spellstone", 13602 },
        { "Major Firestone", 13701 },
        { "Greater Firestone", 13700 },
        { "Scroll of Imbue Precision", 277502 },
        { "Scroll of Imbue Greater Flame", 277500 },
        { "Scroll of Imbue Greater Frost", 277501 },
        "other",
        { "R.O.I.D.S.", 8410, 10667 },
        { "Lung Juice Cocktail", 8411, 10668 },
        { "Ground Scorpok Assay", 8412, 10669 },
        { "Cerebral Cortex Compound", 8423, 10692 },
        { "Gizzard Gum", 8424 },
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
        { "Warmed Rumsey Rum with Cream", 227286 },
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
    local IMBUES = {} -- [itemID] = true: poisons, warlock stones, mage scrolls
    for _, id in ipairs(POOL.imbue) do
        IMBUES[id] = true
    end
    local STAFF_ONLY = { [277502] = true, [277500] = true, [277501] = true }

    ---------------------------------------------------------------------------
    -- Templates: the suggested consumables per class and spec (best first,
    -- then alternatives). A line is { type, item name, ... }; ANY item in a
    -- line counts and the click bar offers the first one you carry. Settings
    -- copy a template into db.lists when you edit it, so these stay intact.
    -- Line types: flask, elixir, food (any Well Fed counts), weapon, offhand
    -- (only with an off-hand weapon), imbue and imbueoh (poison, Spellstone:
    -- on top of the oil or stone), buff (other buff), carry (other item to
    -- have in your bags). minor = true: small gains, on the bar and in your own
    -- list but not held against you in a raid check.
    -- Sources (30 Dec 2026): mythicsim's per-spec rankings, made after the 22 Dec
    -- hotfix took spell power scaling off Shadow Oil, Frost Oil and Dragonbreath
    -- Chili; wowhead's spec guides (all healers); wowtbc.gg.
    ---------------------------------------------------------------------------
    -- Lines several specs share
    local S = {
        agi = { "elixir", "Elixir of the Mongoose", "Elixir of Greater Agility", "Elixir of Cunning", "Elixir of Ferocity" },
        str = { "elixir", "Juju Power", "Elixir of Greater Strength", "Elixir of the Grizzly", "Elixir of Ferocity" },
        force = { "elixir", minor = true, "Elixir of Minor Force", "Bogling Root" },
        tankHp = { "elixir", "Elixir of the Phalanx", "Elixir of Greater Fortitude" },
        hp = { "elixir", minor = true, "Elixir of the Phalanx", "Elixir of Greater Fortitude" },
        arthas = { "elixir", minor = true, "Gift of Arthas" },
        spell = { "elixir", "Greater Arcane Elixir", "Arcane Elixir" },
        shadow = { "elixir", "Elixir of Shadow Power" },
        fire = { "elixir", "Elixir of Fire Power" },
        nature = { "elixir", "Elixir of Nature Power" },
        holy = { "elixir", "Elixir of Holy Power" },
        mageblood = { "elixir", "Greater Mageblood Elixir", "Mageblood Elixir", "Elixir of Wicked Regeneration", "Lesser Mageblood Elixir" },
        -- the 2% crit counts once, whichever elixir it comes from
        crit = { "elixir", "Elixir of Sages", "Elixir of the Owl", "Elixir of the Whale", "Elixir of the Grizzly", "Elixir of the Mongoose" },
        cleric = { "elixir", "Greater Cleric's Elixir", "Cleric's Elixir" },
        trollsBlood = { "elixir", minor = true, "Major Troll's Blood Elixir", "Troll's Blood Elixir" },
        tankDrink = { "alcohol", "Rumsey Rum Black Label", "Warmed Rumsey Rum with Cream", "Gordok Green Grog", "Rumsey Rum Dark" },
        drink = { "alcohol", minor = true, "Rumsey Rum Black Label", "Warmed Rumsey Rum with Cream", "Gordok Green Grog", "Rumsey Rum Dark" },
        spiritDrink = { "alcohol", minor = true, "Kreeg's Stout Beatdown", "Rumsey Rum Black Label", "Gordok Green Grog" },
        strFood = { "food", "Smoked Desert Dumplings", "Bear Bruscitti", "Steaming Stag Steak", "Mightfish Steak",
            "Poached Sunscale Salmon", "Grilled Squid", "Savory Stag Sliders" },
        agiFood = { "food", "Swiftstrike Steak", "Flank au Poivre", "Mightfish Steak", "Poached Sunscale Salmon", "Grilled Squid" },
        apFood = { "food", "Mightfish Steak", "Poached Sunscale Salmon", "Swiftstrike Steak", "Flank au Poivre", "Grilled Squid" },
        casterFood = { "food", "Lobster Stew", "Baked Salmon", "Nightfin Soup", "Spotted Yellowtail" },
        healerFood = { "food", "Sage's Tea", "Wicked Smoothie", "Bat Hachee", "Prehistoric Pulled Raptor", "Soaring Pamplona" },
        tankFood = { "food", "Dirge's Kickin' Chimaerok Chops", "Savory Turtle Stew", "Clam Linguine", "Smoked Desert Dumplings",
            "Bear Bruscitti", "Steaming Stag Steak", "Undermine Clam Chowder", "Spider Sausage" },
        chili = { "buff", minor = true, "Dragonbreath Chili" }, -- its own buff, next to Well Fed: eat it second
        stone = { "weapon", "Elemental Sharpening Stone", "Dense Sharpening Stone", "Dense Weightstone" },
        stoneOH = { "offhand", "Elemental Sharpening Stone", "Dense Sharpening Stone", "Dense Weightstone" },
        oil = { "weapon", "Brilliant Wizard Oil", "Wizard Oil", "Lesser Wizard Oil" },
        healOil = { "weapon", "Brilliant Mana Oil", "Lesser Mana Oil", "Brilliant Wizard Oil", "Wizard Oil", "Lesser Wizard Oil" },
        paladinOil = { "weapon", "Brilliant Wizard Oil", "Wizard Oil", "Elemental Sharpening Stone", "Dense Sharpening Stone", "Dense Weightstone" },
        poison = { "imbue", "Instant Poison VI", "Deadly Poison V", "Deadly Poison IV", "Wound Poison IV" },
        poisonOH = { "imbueoh", "Deadly Poison V", "Deadly Poison IV", "Instant Poison VI", "Wound Poison IV" },
        lockStone = { "imbue", "Major Spellstone", "Major Firestone", "Greater Spellstone", "Greater Firestone" },
        ap = { "buff", "Juju Might", "Winterfall Firewater", "Distilled Firewater" },
        -- one Blasted Lands buff at a time
        roids = { "buff", "R.O.I.D.S.", "Ground Scorpok Assay" },
        scorpok = { "buff", "Ground Scorpok Assay", "R.O.I.D.S." },
        lung = { "buff", "Lung Juice Cocktail", "R.O.I.D.S.", "Ground Scorpok Assay" },
        cortex = { "buff", "Cerebral Cortex Compound" },
        gum = { "buff", "Gizzard Gum", "Cerebral Cortex Compound" },
        cat = { "buff", minor = true, "Scroll of Cat Familiar" },
        tea = { "carry", "Thistle Tea" },
        ruby = { "carry", "Mana Ruby" },
        tankFlask = { "flask", "Flask of the Titans", "Flask of Natural Precision", "Flask of Chromatic Resistance" },
        casterFlask = { "flask", "Flask of Supreme Power", "Flask of Distilled Wisdom" },
        healerFlask = { "flask", "Flask of Distilled Wisdom", "Flask of Natural Aggression", "Flask of Natural Swiftness" },
        critFlask = { "flask", "Flask of Natural Aggression", "Flask of Natural Precision", "Flask of Natural Accuracy",
            "Flask of Natural Swiftness", "Flask of the Titans" },
        expFlask = { "flask", "Flask of Natural Precision", "Flask of Natural Aggression", "Flask of Natural Accuracy",
            "Flask of Natural Swiftness", "Flask of the Titans" },
        manaFlask = { "flask", "Flask of Distilled Wisdom", "Flask of Natural Aggression", "Flask of Natural Precision", "Flask of Natural Accuracy" },
    }

    -- tab = talent tab that makes this spec when auto-detecting; tank = only
    -- when tanking (bear form or tank role) / not tanking
    local SPECS = {
        WARRIOR = {
            { key = "arms", name = "Arms", role = "Melee DPS", tab = 1, icon = "Ability_Warrior_SavageBlow",
                S.critFlask, S.agi, S.str, S.force, S.hp, S.strFood, S.chili, S.drink,
                S.stone, S.stoneOH, S.roids, S.ap },
            { key = "fury", name = "Fury", role = "Melee DPS", tab = 2, icon = "Ability_Warrior_InnerRage",
                S.expFlask, S.agi, S.str, S.force, S.hp, S.strFood, S.chili, S.drink,
                S.stone, S.stoneOH, S.roids, S.ap },
            { key = "prot", name = "Protection", role = "Tank", tab = 3, icon = "Ability_Warrior_DefensiveStance",
                S.tankFlask, S.agi, S.tankHp, S.str, S.force, S.arthas, S.trollsBlood, S.tankFood, S.chili, S.tankDrink,
                S.stone, S.stoneOH, S.lung, S.ap },
        },
        ROGUE = {
            { key = "assassination", name = "Assassination", role = "Melee DPS", tab = 1, icon = "Ability_Rogue_Eviscerate",
                S.critFlask, S.agi, S.str, S.force, S.hp, S.apFood, S.chili, S.drink,
                S.stone, S.stoneOH, S.poison, S.poisonOH, S.tea, S.ap, S.scorpok },
            { key = "combat", name = "Combat", role = "Melee DPS", tab = 2, icon = "Ability_BackStab",
                S.expFlask, S.agi, S.str, S.force, S.hp, S.apFood, S.chili, S.drink,
                S.stone, S.stoneOH, S.poison, S.poisonOH, S.tea, S.ap, S.scorpok },
            { key = "subtlety", name = "Subtlety", role = "Melee DPS", tab = 3, icon = "Ability_Stealth",
                S.critFlask, S.agi, S.str, S.force, S.hp, S.apFood, S.chili, S.drink,
                S.stone, S.stoneOH, S.poison, S.poisonOH, S.tea, S.ap, S.scorpok },
        },
        HUNTER = {
            { key = "bm", name = "Beast Mastery", role = "Ranged DPS", tab = 1, icon = "Ability_Hunter_BeastTaming",
                S.manaFlask, S.agi, S.str, S.mageblood, S.force, S.hp, S.agiFood, S.chili, S.drink,
                { "weapon", "Elemental Sharpening Stone", "Dense Sharpening Stone", "Dense Weightstone", "Brilliant Mana Oil", "Lesser Mana Oil" },
                S.ap, S.scorpok },
            { key = "mm", name = "Marksmanship", role = "Ranged DPS", tab = 2, icon = "Ability_Marksmanship",
                { "flask", "Flask of Natural Aggression", "Flask of Distilled Wisdom", "Flask of Natural Accuracy", "Flask of Natural Precision" },
                S.agi, S.str, S.mageblood, S.force, S.hp, S.agiFood, S.chili, S.drink,
                { "weapon", "Brilliant Mana Oil", "Lesser Mana Oil", "Elemental Sharpening Stone", "Dense Sharpening Stone", "Dense Weightstone" },
                S.ap, S.scorpok },
            -- picked when the talents say Survival; keeps the old key so saved edits stay
            { key = "survival", name = "Survival - Weaving", tab = 3, icon = "Ability_Hunter_SwiftStrike",
                S.manaFlask, S.agi, S.str, S.mageblood, S.force, S.hp, S.agiFood, S.chili, S.drink,
                S.stone, S.stoneOH, S.ap, S.scorpok },
            { key = "survivalMelee", name = "Survival - Melee", tab = 3, icon = "Ability_Hunter_SwiftStrike",
                S.expFlask, S.agi, S.str, S.mageblood, S.force, S.hp, S.apFood, S.chili, S.drink,
                S.stone, S.stoneOH, S.ap, S.scorpok },
        },
        MAGE = {
            { key = "arcane", name = "Arcane", role = "Caster DPS", tab = 1, icon = "Spell_Holy_MagicalSentry",
                S.casterFlask, S.spell, S.mageblood, S.crit, S.hp, S.casterFood, S.drink, S.oil,
                { "imbue", "Scroll of Imbue Precision" }, S.cat, S.ruby, S.cortex },
            { key = "fire", name = "Fire", role = "Caster DPS", tab = 2, icon = "Spell_Fire_FlameBolt",
                S.casterFlask, S.spell, S.fire, S.mageblood, S.crit, S.hp, S.casterFood, S.drink, S.oil,
                { "imbue", "Scroll of Imbue Greater Flame", "Scroll of Imbue Precision" }, S.cat, S.ruby, S.cortex },
            { key = "frost", name = "Frost", role = "Caster DPS", tab = 3, icon = "Spell_Frost_FrostBolt02",
                S.casterFlask, S.spell, { "elixir", "Elixir of Frost Power" }, S.mageblood, S.crit, S.hp, S.casterFood, S.drink, S.oil,
                { "imbue", "Scroll of Imbue Greater Frost", "Scroll of Imbue Precision" }, S.cat, S.ruby, S.cortex },
        },
        WARLOCK = {
            { key = "affliction", name = "Affliction", role = "Caster DPS", tab = 1, icon = "Spell_Shadow_DeathCoil",
                S.casterFlask, S.spell, S.shadow, S.mageblood, S.crit, S.hp, S.casterFood, S.drink, S.oil,
                { "imbue", "Major Spellstone", "Greater Spellstone" }, S.cortex },
            { key = "demonology", name = "Demonology", role = "Caster DPS", tab = 2, icon = "Spell_Shadow_Metamorphosis",
                S.casterFlask, S.spell, S.shadow, S.fire, S.mageblood, S.crit, S.hp, S.casterFood, S.drink, S.oil, S.lockStone, S.cortex },
            { key = "destruction", name = "Destruction", role = "Caster DPS", tab = 3, icon = "Spell_Shadow_RainOfFire",
                S.casterFlask, S.spell, S.shadow, S.fire, S.mageblood, S.crit, S.hp, S.casterFood, S.drink, S.oil, S.lockStone, S.cortex },
        },
        PRIEST = {
            { key = "discipline", name = "Discipline", role = "Healer", tab = 1, icon = "Spell_Holy_WordFortitude",
                S.healerFlask, S.cleric, S.mageblood, S.crit, S.hp, S.trollsBlood, S.healerFood, S.spiritDrink, S.healOil, S.gum },
            { key = "holy", name = "Holy", role = "Healer", tab = 2, icon = "Spell_Holy_HolyBolt",
                S.healerFlask, S.cleric, S.mageblood, S.crit, S.hp, S.trollsBlood, S.healerFood, S.spiritDrink, S.healOil, S.gum },
            { key = "shadow", name = "Shadow", role = "Caster DPS", tab = 3, icon = "Spell_Shadow_ShadowWordPain",
                S.casterFlask, S.spell, S.shadow, S.mageblood, S.crit, S.hp, S.casterFood, S.drink, S.oil, S.cortex },
            -- after Discipline, so the talents never pick it by themselves
            { key = "smite", name = "Smite", role = "Caster DPS", tab = 1, icon = "Spell_Holy_HolySmite",
                S.casterFlask, S.spell, S.holy, S.mageblood, S.crit, S.hp, S.casterFood, S.drink, S.oil, S.cortex },
        },
        DRUID = {
            { key = "balance", name = "Balance", role = "Caster DPS", tab = 1, icon = "Spell_Nature_StarFall",
                S.casterFlask, S.spell, S.nature, S.mageblood, S.crit, S.hp, S.casterFood, S.drink, S.oil, S.cortex },
            { key = "feral", name = "Feral DPS", role = "Melee DPS", tab = 2, icon = "Ability_Druid_CatForm", tank = false,
                S.critFlask, S.agi, S.str, S.mageblood, S.force, S.hp,
                { "food", "Swiftstrike Steak", "Flank au Poivre", "Smoked Desert Dumplings", "Bear Bruscitti", "Steaming Stag Steak", "Mightfish Steak" },
                S.chili, S.spiritDrink,
                { "weapon", "Dense Weightstone", "Dense Sharpening Stone", "Elemental Sharpening Stone" },
                S.tea, S.ap, S.scorpok },
            { key = "bear", name = "Feral Tank", role = "Tank", tab = 2, icon = "Ability_Racial_BearForm", tank = true,
                S.tankFlask, S.agi, S.tankHp, S.str, S.force, S.arthas, S.trollsBlood, S.tankFood, S.chili, S.tankDrink,
                S.stone, S.lung, S.ap },
            { key = "resto", name = "Restoration", role = "Healer", tab = 3, icon = "Spell_Nature_HealingTouch",
                S.healerFlask, S.cleric, S.mageblood, S.crit, S.hp, S.trollsBlood, S.healerFood, S.spiritDrink, S.healOil, S.gum },
        },
        PALADIN = {
            { key = "holy", name = "Holy", role = "Healer", tab = 1, icon = "Spell_Holy_HolyBolt",
                S.healerFlask, S.cleric, S.mageblood, S.crit, S.hp, S.trollsBlood, S.healerFood, S.spiritDrink, S.healOil, S.gum },
            { key = "prot", name = "Protection", role = "Tank", tab = 2, icon = "Spell_Holy_DevotionAura",
                { "flask", "Flask of the Titans", "Flask of Natural Precision", "Flask of Supreme Power", "Flask of Chromatic Resistance" },
                S.agi, S.tankHp, S.spell, S.holy, S.mageblood, S.str, S.force, S.arthas,
                { "food", "Lobster Stew", "Baked Salmon", "Nightfin Soup", "Spotted Yellowtail", "Dirge's Kickin' Chimaerok Chops",
                    "Savory Turtle Stew", "Clam Linguine" },
                S.chili, S.tankDrink, S.paladinOil, S.lung, S.ap },
            { key = "ret", name = "Retribution", role = "Melee DPS", tab = 3, icon = "Spell_Holy_AuraOfLight",
                { "flask", "Flask of Supreme Power", "Flask of Natural Precision", "Flask of Natural Aggression" },
                S.agi, S.spell, S.holy, S.mageblood, S.str, S.force, S.hp,
                { "food", "Lobster Stew", "Baked Salmon", "Smoked Desert Dumplings", "Bear Bruscitti", "Steaming Stag Steak", "Nightfin Soup", "Spotted Yellowtail" },
                S.chili, S.drink,
                { "weapon", "Brilliant Wizard Oil", "Elemental Sharpening Stone", "Wizard Oil", "Dense Sharpening Stone", "Dense Weightstone" },
                { "buff", "R.O.I.D.S.", "Ground Scorpok Assay", "Cerebral Cortex Compound" }, S.ap },
            -- after Holy, so the talents never pick it by themselves
            { key = "shockadin", name = "Shockadin", role = "Melee DPS", tab = 1, icon = "Spell_Holy_SearingLight",
                { "flask", "Flask of Supreme Power", "Flask of Natural Aggression", "Flask of Natural Precision" },
                S.agi, S.spell, S.holy, S.mageblood, S.str, S.force, S.hp, S.casterFood, S.chili, S.drink, S.paladinOil, S.roids, S.ap },
        },
        SHAMAN = {
            { key = "elemental", name = "Elemental", role = "Caster DPS", tab = 1, icon = "Spell_Nature_Lightning",
                S.casterFlask, S.spell, S.nature, S.fire, S.mageblood, S.crit, S.hp, S.casterFood, S.drink, S.oil, S.cortex },
            { key = "enhancement", name = "Enhancement", role = "Melee DPS", tab = 2, icon = "Spell_Nature_LightningShield",
                { "flask", "Flask of Supreme Power", "Flask of Natural Precision", "Flask of Natural Aggression" },
                S.agi, S.str, S.spell, S.nature, S.fire, S.mageblood, S.force, S.hp,
                { "food", "Smoked Desert Dumplings", "Bear Bruscitti", "Steaming Stag Steak", "Bat Hachee", "Prehistoric Pulled Raptor",
                    "Soaring Pamplona", "Lobster Stew", "Baked Salmon", "Mightfish Steak" },
                S.chili, S.drink,
                { "weapon", "Brilliant Wizard Oil", "Elemental Sharpening Stone", "Wizard Oil", "Dense Sharpening Stone", "Dense Weightstone" },
                S.stoneOH, S.roids, S.ap },
            { key = "resto", name = "Restoration", role = "Healer", tab = 3, icon = "Spell_Nature_MagicImmunity",
                S.healerFlask, S.cleric, S.mageblood, S.crit, S.hp, S.trollsBlood, S.healerFood, S.spiritDrink, S.healOil, S.gum },
        },
    }
    -- Unknown class: just any flask, food and weapon buff
    local GENERIC = { key = "generic", name = "Generic", role = "", { "flask" }, { "food" }, { "weapon" } }

    -- Raid buffs: buff names (any rank/group version) -> provider class
    local RAID_BUFFS = {
        { class = "MAGE", label = "Intellect", skip = { WARRIOR = true, ROGUE = true }, names = { "arcane intellect", "arcane brilliance" } },
        { class = "PRIEST", label = "Stamina", names = { "power word: fortitude", "prayer of fortitude" } },
        { class = "DRUID", label = "Mark of the Wild", names = { "mark of the wild", "gift of the wild" } },
        { class = "WARRIOR", label = "Battle Shout", skip = { MAGE = true, WARLOCK = true, PRIEST = true }, names = { "battle shout" } },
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
        imbue = { cat = "weapon", kind = "weapon", imbue = true, label = "Weapon imbue", short = "Imbue", title = "Main-hand poison or imbue",
            row = "Main-hand imbue", pool = { "imbue" }, any = "Any poison or imbue counts" },
        imbueoh = { cat = "weapon", kind = "offhand", imbue = true, label = "Off-hand imbue", short = "Imbue", title = "Off-hand poison or imbue",
            row = "Off-hand imbue", pool = { "imbue" }, any = "Any poison or imbue counts" },
        buff = { cat = "other", kind = "buff", short = "Buff", title = "Other buff", pool = { "other" } },
        carry = { cat = "other", kind = "carry", short = "Item", title = "Other item (in your bags)", pool = { "other" } },
        alcohol = { cat = "other", kind = "buff", short = "Drink", title = "Alcohol buff", pool = { "alcohol" } },
    }
    local TYPE_ORDER = { "flask", "elixir", "food", "weapon", "offhand", "imbue", "imbueoh", "alcohol", "buff", "carry" }

    -- Template -> list lines { t = type, items = { itemID, ... } }
    local function templateLines(spec)
        local out = {}
        for _, def in ipairs(spec) do
            local l = { t = def[1], items = {}, minor = def.minor }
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
                -- a weapon line made before imbues had their own may hold a poison
                local anyImbue, staff = #(l.items or {}) == 0, t.imbue and #(l.items or {}) > 0
                for _, id in ipairs(l.items or {}) do
                    anyImbue = anyImbue or IMBUES[id]
                    staff = staff and STAFF_ONLY[id]
                end
                local s = { type = l.t, cat = t.cat, kind = t.kind, short = t.short, minor = l.minor,
                    imbue = t.imbue, anyImbue = anyImbue, staff = staff,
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

    local function hasStaff()
        local id = GetInventoryItemID("player", 16)
        if not id then
            return false
        end
        local _, _, _, _, _, class, sub = C_Item.GetItemInfoInstant(id)
        return class == 2 and sub == 10
    end

    -- Every slot of your spec that applies to your gear (regardless of settings)
    local function specSlots()
        local list = {}
        for _, s in ipairs(compile(currentSpec())) do
            if (s.kind ~= "weapon" or hasWeapon(16)) and (s.kind ~= "offhand" or hasWeapon(17))
                and (not s.staff or hasStaff()) then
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

    -- Seconds until a buff next needs another look (none of this has events)
    local nextLook
    local function lookIn(sec)
        if sec > 0 and (not nextLook or sec < nextLook) then
            nextLook = sec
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
                    if a.left then
                        lookIn(a.left - minLeft + 1)
                    end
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
        nextLook = nil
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
        -- An oil or stone (temporary) and a poison or Spellstone (imbue) sit on
        -- a weapon together: { temp = ms left, imbue = ms left } for each hand
        local function enchants(hand)
            local out = {}
            local ok, list = pcall(C_Item.GetWeaponEnchantInfo, hand)
            for _, e in pairs(ok and type(list) == "table" and list or {}) do
                if readable(e.hasEnchant) and e.hasEnchant and readable(e.enchantType) and readable(e.timeLeft) then
                    local kind = e.enchantType == 3 and "imbue" or e.enchantType ~= 1 and "temp" -- 1 = permanent
                    if kind then
                        out[kind] = e.timeLeft
                    end
                end
            end
            return out
        end
        local mh, oh = enchants(0), enchants(1)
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
                local on = s.kind == "offhand" and oh or mh
                local expires = on[s.imbue and "imbue" or "temp"]
                if not s.imbue and s.anyImbue and on.imbue then
                    expires = math.max(expires or 0, on.imbue)
                end
                if expires then
                    st = "ok"
                    if expires > 0 then -- 0 = doesn't run out
                        local left = expires / 1000
                        if left < minLeft then
                            st = "exp"
                            lookIn(left + 1) -- gone
                        else
                            lookIn(left - minLeft + 1)
                        end
                    end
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
                if s.cat == c.key and not s.minor then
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
            if groupHasClass(b.class) and not (b.skip and b.skip[select(2, UnitClass("player"))]) then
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

    -- Cooldown swipe and seconds on each button (an elixir locks the others for a moment)
    local getItemCd = C_Container and C_Container.GetItemCooldown or C_Item.GetItemCooldown
    local function cooldowns()
        for _, b in ipairs(bar and bar.buttons or {}) do
            local ok, start, dur = false, nil, nil
            if db.barCooldown and getItemCd and b:IsShown() and not b.sample and not b.used then
                ok, start, dur = pcall(getItemCd, b.itemID)
            end
            if ok and readable(start) and readable(dur) and start and dur and dur > 1.5 then -- not the global cooldown
                b.cd.ends = start + dur
                b.cd:SetCooldown(start, dur)
                b.cd:Show()
            else
                b.cd.ends = nil
                b.cd:Clear()
                b.cd:Hide()
            end
        end
    end
    M.Cooldowns = cooldowns

    -- Used or not: the buttons can't be hidden or changed in combat, so a used
    -- one turns invisible (or grey with a tick) and a cover takes its clicks
    local function setUsed(b, used)
        b.used = used
        b.cover:SetShown(used and true or false)
        if used and db.barActive == "grey" then
            b.tex:SetDesaturated(true)
            b.tex:SetAlpha(0.45)
            b.tick:Show()
        else
            b:SetAlpha(used and 0 or (db.barAlpha or 100) / 100)
        end
    end

    -- I used an item: does `spellID` belong to one on the bar?
    local lastClick
    local function onUsed(_, _, _, _, spellID)
        if not (bar and bar:IsShown()) or pv.on or not readable(spellID) or not spellID then
            return
        end
        local hits = {}
        for _, b in ipairs(bar.buttons) do
            local s = b.slot
            if b:IsShown() and not b.used and b.need and s and s.kind ~= "food" then -- food: eating isn't Well Fed yet
                local _, sid = nil, nil
                if getItemSpell then
                    _, sid = getItemSpell(b.itemID)
                end
                if s.spells[spellID] or (readable(sid) and sid == spellID) then
                    hits[#hits + 1] = b
                end
            end
        end
        for _, b in ipairs(hits) do
            -- the same oil for both weapons: only the one you clicked
            if #hits == 1 or (b.slot.kind ~= "weapon" and b.slot.kind ~= "offhand") or b == lastClick then
                setUsed(b, true)
            end
        end
        cooldowns()
    end
    local uses = CreateFrame("Frame")
    uses:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
    uses:SetScript("OnEvent", onUsed)
    FF.On("BAG_UPDATE_COOLDOWN", cooldowns)
    -- Dying takes everything but a flask: those buttons are needed again
    FF.On("PLAYER_DEAD", function()
        for _, b in ipairs(bar and bar.buttons or {}) do
            local s = b.slot
            if b.used and s and s.type ~= "flask" and s.kind == "buff" then
                setUsed(b, false)
                b.tex:SetDesaturated(false)
                b.tex:SetAlpha(1)
                b.tick:Hide()
            end
        end
        cooldowns()
    end)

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
                            b.cd = CreateFrame("Cooldown", nil, b, "CooldownFrameTemplate")
                            b.cd:SetAllPoints(b.tex)
                            b.cd:SetDrawEdge(false)
                            b.cd:SetHideCountdownNumbers(true) -- our own number, always there
                            b.cd.text = b.cd:CreateFontString(nil, "OVERLAY")
                            b.cd.text:SetPoint("CENTER")
                            b.cd:SetScript("OnUpdate", function(cd)
                                local left = (cd.ends or 0) - GetTime()
                                cd.text:SetText(left > 60 and FF.Clock(left) or left > 0 and math.ceil(left) or "")
                            end)
                            b.cover = CreateFrame("Frame", nil, b)
                            b.cover:SetAllPoints()
                            b.cover:SetFrameLevel(b:GetFrameLevel() + 5)
                            b.cover:EnableMouse(true)
                            b.cover:Hide()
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
                                lastClick = self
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
                        b.itemID, b.sample, b.slot, b.need = id, sample, s, need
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
            b.used = nil -- what's shown now is what the game says
            b.cover:Hide()
            b:SetAlpha((db.barAlpha or 100) / 100)
            b.cd.text:SetFont(FF.FONT, math.max(9, math.floor(size * 0.4)), "OUTLINE")
            b.tick:SetSize(size * 0.6, size * 0.6)
            b:ClearAllPoints()
            b:SetPoint("LEFT", (i - 1) * (size + gap), 0)
            FF.StyleBarButton(b, db, "bar")
        end
        cooldowns()
        local unlocked = not db.barLocked
        local shown = math.max(n, unlocked and 4 or 0) -- unlocked and empty: room to grab
        bar:SetSize(math.max(10, shown * size + math.max(0, shown - 1) * gap), size)
        bar.mover:SetShown(unlocked)
        bar:SetShown(n > 0 or unlocked)
    end

    local lookTimer
    local refreshAlways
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
        if lookTimer then
            lookTimer:Cancel()
            lookTimer = nil
        end
        if nextLook and db.bar then
            lookTimer = C_Timer.NewTimer(nextLook, function()
                lookTimer = nil
                refreshAlways()
            end)
        end
        local list = problems(states, missingBuffs, low)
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
        local counted = 0
        for key, r in pairs(pv.on and pv.reports or reports) do
            counted = counted + 1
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
        win.title:SetText(("Raid Consumes  %s%d reports, %d missing something|r"):format(FF.Hex(FF.C.muted), counted, short))
        win:SetRows(rows)
    end

    local function openRaidCheck()
        if not win then
            win = FF.ListWindow("ConsumesCheck", "Raid Consumes", 260, 41)
            win.rightWidth = 52
        end
        win:Show()
        wipe(reports) -- people who left, or can't answer now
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
    function refreshAlways()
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
            for _, ev in ipairs({ "BAG_UPDATE_DELAYED", "UNIT_AURA", "PLAYER_REGEN_ENABLED", "PLAYER_ENTERING_WORLD",
                "WEAPON_ENCHANT_CHANGED" }) do
                watcher:RegisterEvent(ev)
            end
            refreshAlways()
        elseif watcher then
            watcher:UnregisterAllEvents()
            db.barLocked = true
            hideBar()
        end
    end
    M.Listen = listen
    FF.On("PLAYER_REGEN_ENABLED", function()
        if not db.bar then
            hideBar() -- turned off in combat
        end
    end)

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
        elseif db.bar and not db.barLocked then
            check(true)
        elseif db.bar then
            refreshAlways()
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

        L:Header("Click-to-use bar")
        L:HeaderButton("Unlock / lock bar", function() M.ToggleBarLock() end,
            "Shows the bar so you can drag it where you want it. Its buttons can't be used while unlocked.", { dep = onBar })
        L:Toggle("Show the consumables bar", db, "bar", { onChange = relisten,
            tip = "One button per line of your list: the first item in it that you carry. Click it to use it." })
        L:Where("Show the bar", db.barOff, { width = 220, dep = onBar, sections = FF.WHERE_PLACES,
            onChange = function() M.WhereChanged() end,
            tip = "Where the bar shows, out of combat." })
        L:Select("Buffs already up", db, "barActive", { { "hide", "Hide their button" }, { "grey", "Grey out with a tick" } },
            { width = 220, dep = onBar, onChange = redraw,
            tip = "What happens to the button of a buff you already have, also right after you use it in combat. It comes back when the buff is about to run out." })
        L:Toggle("Show cooldowns", db, "barCooldown", { dep = onBar, onChange = function() M.Cooldowns() end,
            tip = "The seconds until you can use the next one, such as after drinking an elixir." })
        L:Slider("Buff is running out under", db, "minMinutes", 0, 30, 1, { width = W, onChange = redraw,
            fmt = function(v) return v .. " min" end,
            tip = "A buff with less time left than this gets its button back, so you can refresh it in time. Raid check reports use it too. Food and rum last 15 minutes: keep it below that." })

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
                local kind = TYPES[line and line.t or tostring(add.line):match("^new:(%a+)$") or "elixir"]
                if add.kind == "buff" and kind and (kind.kind == "weapon" or kind.kind == "offhand" or kind.kind == "carry") then
                    FF.print("That line checks your weapon or bags, not buffs: add an item to it instead.")
                    return
                end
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
