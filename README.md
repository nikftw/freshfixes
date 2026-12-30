# Fresh Fixes

Guild raid and quality-of-life toolkit for **WoW Forever** (Interface `16001`). Toggle modules in `/ff`, then `/reload` when you turn one on.

![Fresh Fixes settings](docs/settings.png)

## Install

Copy the `FreshFixes` folder into:

`World of Warcraft/_classic_beta_/Interface/AddOns/`

Or from this repo: `python tools/sync.py` mirrors into that path. `/ff` opens settings. Saved variables live in `FreshFixesDB`.

## Modules

| Module | What it does |
| --- | --- |
| **General** | Setting profiles (export/import/share), a "Check raid gear" button (`/ff gear`) that inspects your raid or party for missing enchants and empty slots, guild roster export. |
| **Nicknames** | Guild-shared nicknames on raid frames, groups, and tooltips. |
| **Group Setup** | Import/apply raid layouts, auto-assist, and always-mark players. |
| **Consumes** | Checks your buffs, weapon and bags against a list per spec, on ready checks and on a click-to-use bar; reports to the lead. |
| **Protection Potions** | Click-to-use bar of the protection potions you carry (Greater, Frozen Rune, lesser): counts, cooldowns, absorb left. `/ff prot` unlocks it. |
| **Raid Cooldowns** | Raid cooldown tracking and request alerts. Shared between Fresh Fixes users (all versions), also reads ForeverCDs cooldown messages and casts seen from players with no add-on. In boss fights, where the game blocks add-on messages, Rebirth, Reincarnation and big defensives are worked out from what stays visible. "Ready?" marks cooldowns nobody has confirmed, and dead or offline players are greyed out. |
| **Quality of Life** | Auto-repair, sell junk, faster loot, invite filters, and other Leatrix-style tweaks. |
| **Map** | Unexplored tint, map icons, scale/fade, and unlocking the world map. |
| **Graphics** | Visibility-focused graphics presets and CVars (camera, sparkles, self-highlight, and more). |
| **Mouse Ring** | Cursor rings for GCD, cast bar, or spell cooldown, plus trail and melee range warning. |
| **Co-Tank Frame** | Small clickable frame for the other tank. |
| **Summons** | Ritual of Summoning announcements and a `123` summon queue. |
| **Resurrections** | Post-boss bars for who is rezing whom, plus your own res announce. |
| **Marker Wheels** | Double-click a mob for a wheel of raid markers, Ctrl+double-click the ground for world markers; keybindings work in combat. `/ff marks` |
| **Blessings** | PallyPower-compatible blessing assignments and a click-to-buff helper. |
| **Totems** | Which totems every shaman in your group has down, with doubles marked. Shamans who turn it on share theirs. `/ff totems` unlocks it. |
| **Auto-mark NPCs** | Mark mobs by NPC ID while hovering with a modifier key held. |
| **Drop Cheapest** | On-screen junk icons with vendor price and free bag slots; click or `/ff drop` to delete (greys first). |
| **Bag Filler** | For Warplate of Burden: `/ff fill` puts a single item in every empty bag slot, `/ff restack` puts the stacks back together. |
| **Waypoints** | In-world waypoint for the current RestedXP guide step (`/ff way`). |
| **Debuff Tracker** | Icons for core raid debuffs on your target: missing, lower rank or full. `/ff debuffs` |
| **Time to Kill** | Movable estimate of how long the boss or your target has left to live. |
| **Pull Timer** | `/pull 10` starts a countdown for the whole group (raid leader and assistants), `/pull 0` cancels. Shown as a bar, big numbers or Blizzard's own. |
| **Aura Tracking** | Raid aura alerts for any buff or debuff by spell ID; share the set with the raid, import and export. `/ff aura` |
| **Battle Shout Tracker** | For Warriors: who in your group is missing your Battle Shout (works in combat), plus a reminder before your shout runs out. `/ff shout` |
| **Buff Reminders** | Righteous Fury (tanking paladins), Battle Shout (warriors) and Thorns (druids): a glowing icon when yours is missing or running out; click to cast. |
| **Item Swaps** | Bars for weapon, trinket and boot slots: click to swap in an item from your bags, with rules for automatic trinket swaps. Takes over EasyTrinketBar settings. `/tb` |

## Commands

`/ff` — settings · `/ff help` — command list · module commands are listed in each module’s settings tip.
