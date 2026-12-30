<p align="center">
  <img src="docs/assets/banner.png" alt="SDCoop — SurrounDead co-op mod" width="100%">
</p>

<h1 align="center">SDCoop — SurrounDead Co-op / Multiplayer Mod</h1>

<p align="center"><b>Co-op for SurrounDead: one shared world for you and your friends</b></p>

<p align="center">
  <a href="../../releases/latest"><img alt="release" src="https://img.shields.io/github/v/release/Chepchek/SurrounDead-Coop?style=flat-square&color=7fd34e&label=release"></a>
  <a href="../../actions/workflows/check.yml"><img alt="check" src="https://img.shields.io/github/actions/workflow/status/Chepchek/SurrounDead-Coop/check.yml?style=flat-square&label=check"></a>
  <img alt="SurrounDead v0.8.0" src="https://img.shields.io/badge/SurrounDead-v0.8.0-2c3a28?style=flat-square">
  <img alt="Unreal Engine 5.6" src="https://img.shields.io/badge/Unreal%20Engine-5.6-2c3a28?style=flat-square&logo=unrealengine">
  <img alt="Windows" src="https://img.shields.io/badge/platform-Windows-2c3a28?style=flat-square">
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-2c3a28?style=flat-square"></a>
</p>

<p align="center">
  <b>English</b> · <a href="README.ru.md">Русский</a>
</p>

<p align="center">
  <a href="../../releases/latest"><b>Download</b></a> ·
  <a href="https://steamcommunity.com/app/1645820/discussions/0/573806344824671122/">Steam discussion</a> ·
  <a href="#installation">Installation</a> ·
  <a href="#how-to-play">How to play</a> ·
  <a href="#what-works">What works</a> ·
  <a href="CHANGELOG.md">Changelog</a> ·
  <a href="docs/CONFIG.md">Settings</a> ·
  <a href="docs/ARCHITECTURE.md">How the code works</a>
</p>

https://github.com/user-attachments/assets/b8c53c6b-5022-4792-b3e1-f3bd55450991

---

An unofficial **co-op multiplayer mod for [SurrounDead](https://store.steampowered.com/app/1645820/SurrounDead/)**, built on [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS): play SurrounDead with friends over the network. One player is the host — their world, their save. The others join them and play in **the very same world**.

It works on the current game version (v0.8.0, Unreal Engine 5.6): the host's world becomes a real Unreal listen server, and the mod syncs everything the single-player game does not replicate — zombies, loot, vehicles, traders, building, saves. Friends join through Steam (Join Game, no IP or VPN) or by IP.

This is a hobby project: it was made to play the game together with a friend. It works, but it is an alpha — expect bugs, and I don't promise long-term support. (The game's name is often searched as "SurroundDead" or "Surrounded".)

<details>
<summary><b>Contents</b></summary>

- [How it differs from other mods](#how-it-differs-from-other-mods)
- [What works](#what-works)
- [Not there yet / known issues](#not-there-yet--known-issues)
- [Plans (no promises)](#plans-no-promises)
- [Installation](#installation)
- [How to play](#how-to-play)
- [Settings](#settings)
- [If something breaks](#if-something-breaks)
- [For developers](#for-developers)
- [License](#license)

</details>

## How it differs from other mods

SurrounDead has no official multiplayer (co-op is only in the developer's plans). I found two other co-op mods (as of November 2026). This is how they differ:

| | SDCoop (this mod) | [SurrounSync](https://github.com/SYMPLYSCK/SurrounSync) | [SurrounDeadMP](https://github.com/OiziZ/SurrounDeadMP) |
|---|---|---|---|
| Approach | One shared host world on the engine's own netcode (listen server); the mod syncs what the game does not send over the network | Every player runs their own single-player game; the mod mirrors state between them | A UE4SS installer and a small script that fixes the client spawn; the rest is the game's built-in network mode |
| Joining | Through Steam ("Join Game", no network setup) or by IP: Radmin VPN, ZeroTier, port forwarding | Through Steam, no network setup | By IP |
| Players | Tested by four | Up to four | — |
| Client's character | Lives in the host's world, the host saves it | Their own character from their own world | — |

In short: in SurrounSync everyone plays their own single-player game and the mod carries state between them. SDCoop takes a different approach: it is literally one world. Zombies, vehicles, crates and buildings are the same objects for everyone; one car for two, with a driver and a passenger, shared loot. The price: the single-player game had to be taken apart piece by piece to find which of its functions silently do nothing over the network.

## What works

Almost everything from single-player. Click a topic for the details:

<details>
<summary><b>Joining and saves</b></summary>

- The clients' characters follow the host's saves: a world save keeps everyone's state, loading it brings everyone back to it; re-joining the same running world continues where you left.
- The host opens their world with the "Co-op" button in the main menu and loads a save as usual. Friends join through Steam ("Join Game" in the friends list, or the "Play together" tab in the panel) or by IP.
- The panel shows the player list: who is connecting, loading, in game, and their ping. A corner of the screen shows who is connected, through Steam or by IP, and the ping.
- Who may join is the host's choice ("World" tab): everyone, by password, with your permission, or listed players only; older mod versions can be turned away; a player limit, kick and ban. Friends can be invited through Steam right from the panel.
- A join screen shows the stages of joining and, if joining fails, the reason and what to do.
- The host can pull a player to their side (player list → "More").
- A player's name comes from the "Name" field on the "Character" tab; if it is empty, from Steam.
- A client creates their character in the game's own character creator.
- The client's character — level, skills, inventory, health, position, discovered map locations — is stored by the host next to the host's save and comes back on the next join.
- In co-op the world autosaves every 10 minutes, even if autosave is off in the game settings.
- Before the world is opened, the mod backs up the host's saves.

</details>

<details>
<summary><b>Players</b></summary>

- Looks, clothes, weapons in hand and on the back, flashlights, lasers, poses and aiming are visible to others.
- Death and respawn: at a respawn point or a random place, death marker, the bag with your items.
- Names and GPS markers of other players, shared markers on the big map (in the player's color), the distraction whistle; a Geiger counter is heard only by its owner.
- A shared map: everyone sees the places any player has discovered; the discovery experience still goes to whoever reaches the place.
- "Hide From Players", a checkbox on the big map: you are not on the others' maps and compasses, and they are not on yours.
- Emote wheel (hold G): sit, kneel, smoke, read, drink. Everyone sees it, and no items are used up.
- You see the others eat, drink, bandage themselves and repair things, with the item in the hand.
- Experience, skills, the skill tree and statistics are per player.
- Game-style notifications to the other players: "Player died" and "Player respawned".
- A text chat in the game's style: Enter opens the input line.
- Optional knockdown (host rule, off by default): a fatal hit puts the player down for 60 seconds, a teammate revives them by holding F.

</details>

<details>
<summary><b>Combat</b></summary>

- A client's weapon damage is computed on the host with the stats of their weapon; damage numbers, headshots.
- Grenades, pipe bombs, Molotov cocktails, bottles; grenade launcher, rocket launcher, flare gun and crossbow; camera shake only for those inside the blast.
- Zombies hear every player's shots; hit markers for everyone.
- A kill counts for whoever made it: counter, experience, the popup.
- Friendly fire is off by default (host rule on the "World" tab).
- Single-round reloads (shotguns, the sawn-off, Winchester, Mosin, revolver) stop at the weapon's capacity at any ping.

</details>

<details>
<summary><b>Zombies and NPCs</b></summary>

- Zombies look the same on the client as on the host: type, crawlers, bosses, effects of the acid, radiated and grenadier zombies.
- Attacks, staggers, corpses that can be searched and butchered, the enemy health bar.
- Client stealth: crouched, zombies hear them exactly as in single-player.
- Traders: dialogue, the trade window, the trader's money is the same for everyone; a wandering trader stops while someone talks to them.
- Quests are per player, as in single-player: a client takes quests from NPCs, completes them, gets the experience; their quests are saved by the host.

</details>

<details>
<summary><b>Items and crafting</b></summary>

- Inventory, chests, corpses, car trunks (no "blinking" items), crafting, workbenches: dismantling, cooking, camp.
- Quick swap: drag a weapon, helmet, mask, battery or filter onto the occupied place, and the old one goes to the inventory.
- "Quick Stow" in a storage box's menu: things from the backpack go to the boxes within 15 m that already hold the same kind.
- On a reload the old magazine goes back to where the new one was, if it fits.
- Medicine, food, water, canteens and jerry cans, the well, water purification, fishing, repair kits, binoculars, night vision.
- What the host hands a client (loot boxes, the well, fishing, a picked-up building, mined rock) goes where the client's own inventory screen puts it, or at their feet if there is no room.

</details>

<details>
<summary><b>World</b></summary>

- Searched containers (in camps and points of interest too) and loot refills, doors, chopping trees and mining rocks, scrap metal.
- Building and moving furniture; trash, explosive barrels and landmines, infestations and their loot.
- Clearing: with a crowbar, hammer, sledgehammer or pickaxe in your hands, look at trash, furniture, a road barrier or a car wreck and hold U; it is gone for everyone and stays gone after a load. It wears the tool out. The host can bring things back or forbid it ("World" tab). Works in single-player too.
- Camps, settlements, random infestations, horde waves, airdrops, plane flyovers and the "blood moon" — from the host, the same for everyone. Camp and player-built turrets: shots, aim, switching off and damage are shared.
- Time of day and weather are shared; so are generators, levers, lights, sirens, doors, keypad locks and scanners in labs and bunkers, and their state is saved with the world. Locks are picked with each player's own lockpicks.
- Experience for a destroyed infestation goes to every player nearby, each at their own level.
- The map marker of a camp (lab research tents, abandoned camps and the like) disappears for everyone once any player reaches it.
- Decontamination showers: the same cooldown, water and lights for everyone.
- Area warnings (such as the mines around the observatory) appear for every player who walks in.

</details>

<details>
<summary><b>Vehicles</b></summary>

- Up to four seats in the 4x4, the sedan, the Charger, the sheriff car, the SUV and the Humvee; driver and passenger in the rest; proper poses.
- When the driver gets out, passengers stay seated; G moves you to the wheel or the next free seat. Headlights, horn and flipping belong to the driver.
- Refueling and repairs by a client, headlights, horn, color, buying a vehicle from the trader.

</details>

## Not there yet / known issues

- **Joining through Steam is new**: it has seen less testing than joining by IP. If Steam does not work, IP (Radmin VPN, ZeroTier, forwarding UDP 7777) works as before. A console window flashes for a moment when the game starts — that is the Steam helper starting.
- **Rear seats in vans, trucks and pickups are not tuned yet**, so they are off (host setting `vehicle_seats_untuned`); with them on, a passenger may float or sink into the side.
- **Knockdown is new** and off by default; it uses the game's own poses.
- **Load**: UE4SS intercepts the game's calls, which is noticeable on weak PCs. Only a custom UE4SS build can fix that (see plans).
- **Tested by up to four players**, and four only for one evening so far. More players should work in theory, but has not been tested.
- **Fresh fixes** are often verified only by tests without the game — check the logs and report if something is off.
- **Game version**: tested on SurrounDead v0.8.0 (UE 5.6.1). A game update may break something.

## Plans (no promises)

No dates and no guarantees — as time and motivation allow:
- a custom UE4SS build with fast hook lookup — less load;
- getting back into the game after a short connection drop without losing your place;
- tuned rear seats in vans and trucks;
- more testing with four and more players.

## Installation

**The easiest way is the archive from [Releases](../../releases):** it contains UE4SS and the mod, already set up.

1. Steam → SurrounDead → Manage → Browse local files. The folder `...\steamapps\common\SurrounDead` opens.
2. Extract the archive there, replacing files. You should get `SurrounDead\Binaries\Win64\dwmapi.dll` and the folder `SurrounDead\Binaries\Win64\ue4ss`.
3. Start the game through Steam. If the mod asks you to restart the game once, do it: on the first start it writes the game's network settings (`Engine.ini`).

All players must have the same mod version.

Do not install it together with other mods that bring their own UE4SS: their installer overwrites `dwmapi.dll` and `mods.txt`, and SDCoop silently stops loading.

Uninstall: delete `dwmapi.dll` and the `ue4ss` folder from `SurrounDead\Binaries\Win64`.

<details>
<summary><b>About the Steam helper (antivirus, network access)</b></summary>

For joining through Steam the archive includes a small helper, `ue4ss\Mods\SDCoop\steamlink\SDCoopSteamLink.exe` (source in `tools/steamlink`). It starts and closes together with the game. If an antivirus removes it, or Windows asks about network access, joining through Steam will not work without it, while joining by IP works as usual.

</details>

<details>
<summary><b>Install from source</b></summary>

You need a UE4SS build that supports UE 5.6 (the mod was tested on v4.0.0). Copy the `mods/SDCoop` folder into `SurrounDead\Binaries\Win64\ue4ss\Mods\` — the `enabled.txt` file enables the mod. The Steam helper is built from `tools/steamlink` with `powershell -ExecutionPolicy Bypass -File tools\steamlink\build.ps1 -Out <game folder>\SurrounDead\Binaries\Win64\ue4ss\Mods\SDCoop\steamlink` (it only needs .NET Framework 4, which comes with Windows).

</details>

## How to play

The mod's panel is in English or Russian: "Co-op" → "Settings" → language (by default it follows the game's language).

### Through Steam (easier)

You only need to be Steam friends; no IP, VPN or port forwarding.

1. Both start the game through Steam.
2. Host: main menu → "Co-op" → "Open my world to friends", then load a save or start a new game as usual.
3. Friend: in the Steam friends list, click the host → "Join Game". Or in the game: "Co-op" → the **Play together** tab → "Join" next to the host. The host can also invite: "Invite a friend" on the same tab. On the first join the character creator opens.

Only the host's Steam friends can join through Steam (settings `steam_link_friends_only`, `steam_link_allow`).

### By IP

1. Both install [Radmin VPN](https://www.radmin-vpn.com/) (or ZeroTier) and join the same network.
2. The host allows the game's incoming connections in Windows Firewall once. PowerShell as administrator, one line:
   ```powershell
   New-NetFirewallRule -DisplayName "SurrounDead co-op (UDP)" -Direction Inbound -Program "<game folder>\SurrounDead\Binaries\Win64\SurrounDead-Win64-Shipping.exe" -Protocol UDP -Action Allow -Profile Any
   ```
3. Host: main menu → "Co-op" → "Open my world to friends", then load a save or start a new game as usual.
4. Client: main menu → "Co-op" → the "Play together" tab → "Can't join through Steam? Join by IP" → enter the host's Radmin VPN IP (like `26.x.x.x`), port 7777 → "Join". On the first join the character creator opens.

With UDP port 7777 forwarded on the host's router, the host's external IP works instead of Radmin.

### Keys

| Key | What it does |
|---|---|
| F7 | The "Co-op" panel |
| F8 | The player list |
| Enter | Chat |
| G | On foot: the emote wheel (hold). For a passenger: change seats |
| U | Remove the object you look at (hold, with a tool in your hands) |

The keys can be changed in the settings.

## Settings

The "Co-op" panel (button in the main menu, or F7) → the "Settings" tab: language (English / Russian), the main settings by group. The host's world rules are on the "World" tab. The rest is in `SurrounDead\Binaries\Win64\ue4ss\Mods\SDCoop\config.ini`. The full list is in [docs/CONFIG.md](docs/CONFIG.md) (in Russian); almost every feature of the mod can be switched off on its own.

At game start the mod asks GitHub for the number of the newest release and tells you if yours is older. It sends nothing about you and downloads or installs nothing; `update_check = false` turns it off.

## If something breaks

Right after the problem, copy `SurrounDead\Binaries\Win64\ue4ss\UE4SS.log` — the next game start overwrites it. Ideally from both PCs. The `[SNAP] head v=…` line shows which mod version was actually running.

Questions, impressions and help from other players: the [Steam discussion](https://steamcommunity.com/app/1645820/discussions/0/573806344824671122/).

[Open an issue](../../issues/new/choose) with the "Bug" template — a description and the logs. The easiest way is from the game itself: the "Co-op" panel (F7) → "Report a bug" opens the form with the mod version already filled in, and the log folder.

## For developers

- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — what lives where, what each module does, the principles.
- `mods/SDCoop/scripts/` — the mod itself: `main.lua` and the `sdc_*.lua` modules. Each module starts with a comment on how the matching part of the game works.
- `tests/` — tests on engine stubs, no game needed. Run: `bash tools/run_tests.sh` (needs Lua 5.4 `lua.exe` and `luac.exe` in `tools/lua54/`).
- `tools/package.ps1` builds the archive for players, `tools/deploy.ps1` copies the scripts into the game.
- [CHANGELOG.md](CHANGELOG.md) — what changed from version to version (in Russian).

## License

[MIT](LICENSE). The mod is not affiliated with the developer of SurrounDead. There are no game files in the repository. Release archives include [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) — it has its own MIT license, included in the archive (`ue4ss\LICENSE`).
