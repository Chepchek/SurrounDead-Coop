<p align="center">
  <img src="docs/assets/banner.jpg" alt="SDCoop — SurrounDead co-op mod" width="100%">
</p>

<h1 align="center">SurrounDead Co-op / Multiplayer Mod</h1>

<p align="center">Play SurrounDead with your friends in <b>one shared world</b>.<br>Free, joins through Steam, no VPN needed.</p>

<p align="center">
  <a href="../../releases/latest"><img alt="Download" src="https://img.shields.io/badge/Download_the_mod-f4c430?style=for-the-badge&logo=github&logoColor=black"></a>
  <a href="https://steamcommunity.com/app/1645820/discussions/0/573806344824671122/"><img alt="Steam discussion" src="https://img.shields.io/badge/Steam_discussion-2a475e?style=for-the-badge&logo=steam"></a>
</p>

<p align="center">
  <a href="../../releases/latest"><img alt="release" src="https://img.shields.io/github/v/release/Chepchek/SurrounDead-Coop?style=flat-square&color=f4c430&label=version"></a>
  <img alt="SurrounDead v0.8.0" src="https://img.shields.io/badge/SurrounDead-v0.8.0-3a3f41?style=flat-square">
  <img alt="Windows" src="https://img.shields.io/badge/Windows-3a3f41?style=flat-square">
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-3a3f41?style=flat-square"></a>
</p>

<p align="center"><b>English</b> · <a href="README.ru.md">Русский</a></p>

https://github.com/user-attachments/assets/b8c53c6b-5022-4792-b3e1-f3bd55450991

<p align="center">
  <a href="#installation">Installation</a> ·
  <a href="#how-to-play">How to play</a> ·
  <a href="#what-works">What works</a> ·
  <a href="#known-issues">Known issues</a> ·
  <a href="#faq">FAQ</a> ·
  <a href="#if-something-breaks">Report a bug</a>
</p>

---

SDCoop is an unofficial **co-op mod for [SurrounDead](https://store.steampowered.com/app/1645820/SurrounDead/)**. One player opens their world, the others join it. Zombies, loot, vehicles and buildings are the same for everyone, not a copy for each player.

> [!NOTE]
> This is a hobby project in alpha, made to play with a friend. It works, but expect bugs. Tested with up to four players.

## What it looks like

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/assets/horde.jpg" alt="Fight together" width="100%"><br>
      <b>Fight together</b><br>
      Hordes, bosses and infestations are shared. Kills and experience go to whoever earned them.
    </td>
    <td width="50%" valign="top">
      <img src="docs/assets/vehicles.jpg" alt="Drive together" width="100%"><br>
      <b>Drive together</b><br>
      Up to four seats in many cars. Passengers can take the wheel when the driver gets out.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/assets/loot.jpg" alt="Share the loot" width="100%"><br>
      <b>Share the loot</b><br>
      Open the same crate and see each other move items.
    </td>
    <td width="50%" valign="top">
      <img src="docs/assets/building.jpg" alt="Build a base" width="100%"><br>
      <b>Build a base</b><br>
      Furniture, turrets and lamps appear for everyone and are saved with the world.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/assets/revive.jpg" alt="Save each other" width="100%"><br>
      <b>Save each other</b><br>
      Optional knockdown: hold F to get a teammate back on their feet.
    </td>
    <td width="50%" valign="top">
      <img src="docs/assets/bunker.jpg" alt="Explore together" width="100%"><br>
      <b>Explore together</b><br>
      Doors, power, bunkers and labs are shared, and so are discovered places on the map.
    </td>
  </tr>
</table>

## Installation

**Every player installs the mod, and the versions must match.**

1. Download `SDCoop_<version>.zip` from the [latest release](../../releases/latest).
2. In Steam: SurrounDead → **Manage** → **Browse local files**. The folder `...\steamapps\common\SurrounDead` opens.
3. Extract the archive into that folder and agree to replace files.
4. Start the game through Steam. If the mod asks you to restart the game once, do it.

The main menu now has a **Co-op** button. UE4SS is already in the archive, nothing else is needed.

> [!WARNING]
> Do not install SDCoop together with other mods that bring their own UE4SS: they overwrite its files, and SDCoop stops loading.

<details>
<summary><b>Check that it is in the right place</b></summary>

You should have the file `SurrounDead\Binaries\Win64\dwmapi.dll` and the folder `SurrounDead\Binaries\Win64\ue4ss` inside `...\steamapps\common\SurrounDead`.

</details>

<details>
<summary><b>Update or uninstall</b></summary>

**Update:** extract the new archive over the old one. Your settings (`config.ini`) stay.

**Uninstall:** delete `dwmapi.dll` and the `ue4ss` folder from `SurrounDead\Binaries\Win64`.

</details>

<details>
<summary><b>Install from source</b></summary>

You need a UE4SS build that supports UE 5.6 (the mod was tested on v4.0.0). Copy the `mods/SDCoop` folder into `SurrounDead\Binaries\Win64\ue4ss\Mods\` — the `enabled.txt` file enables the mod. The Steam helper is built from `tools/steamlink` with `powershell -ExecutionPolicy Bypass -File tools\steamlink\build.ps1 -Out <game folder>\SurrounDead\Binaries\Win64\ue4ss\Mods\SDCoop\steamlink` (it only needs .NET Framework 4, which comes with Windows).

</details>

## How to play

You only need to be friends on Steam.

| | What to do |
|---|---|
| **Host** | Main menu → **Co-op** → **Open my world to friends**, then load a save or start a new game as usual |
| **Friend** | Steam friends list → click the host → **Join Game**. Or in the game: **Co-op** → **Play together** → **Join** |

On the first join the friend creates a character. It is kept with the host's save and comes back next time.

**Keys:** F7 opens the co-op menu, F8 the player list, Enter the chat, G changes seats in a vehicle.

<details>
<summary><b>Can't join through Steam? Join by IP</b></summary>

1. Both install [Radmin VPN](https://www.radmin-vpn.com/) (or ZeroTier) and join the same network.
2. The host allows the game in Windows Firewall once. PowerShell as administrator, one line:
   ```powershell
   New-NetFirewallRule -DisplayName "SurrounDead co-op (UDP)" -Direction Inbound -Program "<game folder>\SurrounDead\Binaries\Win64\SurrounDead-Win64-Shipping.exe" -Protocol UDP -Action Allow -Profile Any
   ```
3. The host opens the world as usual: **Co-op** → **Open my world to friends**.
4. The friend: **Co-op** → **Play together** → **Can't join through Steam? Join by IP** → the host's Radmin VPN IP (like `26.x.x.x`), port 7777 → **Join**.

If UDP port 7777 is forwarded on the host's router, the host's external IP works without Radmin.

</details>

<details>
<summary><b>Who may join and the rules of the world</b></summary>

The host decides in the co-op menu, on the **World** tab: everyone, by password, with permission, or only listed players. There are also a player limit, kick and ban, friendly fire and knockdown.

Through Steam only the host's Steam friends can join (settings `steam_link_friends_only`, `steam_link_allow`).

</details>

<details>
<summary><b>Settings</b></summary>

The main settings are in the co-op menu (F7) → **Settings**. The menu is in English and Russian.

The rest is in `SurrounDead\Binaries\Win64\ue4ss\Mods\SDCoop\config.ini`. Full list: [docs/CONFIG.md](docs/CONFIG.md) (in Russian).

</details>

## What works

Almost everything you do in single-player. Click a topic for the details:

<details>
<summary><b>Joining and saves</b></summary>

- The clients' characters follow the host's saves: a world save keeps everyone's state, loading it brings everyone back to it; re-joining the same running world continues where you left. The co-op autosave every 10 minutes really saves.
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
- Medicine, food, water, canteens and jerry cans, the well, water purification, fishing, repair kits, binoculars, night vision.
- What the host hands a client (loot boxes, the well, fishing, a picked-up building, mined rock) goes where the client's own inventory screen puts it, or at their feet if there is no room.

</details>

<details>
<summary><b>World</b></summary>

- Searched containers (in camps and points of interest too) and loot refills, doors, chopping trees and mining rocks, scrap metal.
- Building and moving furniture; trash, explosive barrels and landmines, infestations and their loot.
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

<details>
<summary><b>Diagnostics</b></summary>

- A detailed `UE4SS.log` on both PCs: a state snapshot every 30 seconds, a report of the mod's load, warnings about hitches with their cause.

</details>

## Known issues

- **Vans, trucks and pickups** have no tuned rear seats yet, so those seats are off.
- **Weak PCs** may notice the extra load of the mod.
- **Four players** have played together for one evening so far. More should work, but nobody has tested it.
- **Steam joining** is newer than joining by IP. If it fails, use the IP way above.
- **New fixes** are often checked only by automatic tests, not in a long game.
- **A game update** may break something. The mod is tested on SurrounDead v0.8.0.

**Plans, no promises:** less load, a way back into the game after a short connection drop, rear seats in vans and trucks, more testing with four and more players.

## FAQ

<details>
<summary><b>Does everyone need the mod?</b></summary>

Yes, and the same version. The mod shows whose version is older.

</details>

<details>
<summary><b>Whose world and progress is it?</b></summary>

The world and the save are the host's. Each friend's character, with its level, skills and items, is kept next to the host's save.

</details>

<details>
<summary><b>Can it break my saves?</b></summary>

The mod makes a backup copy of the host's saves before opening the world. While you are a guest, your own single-player save is not written to. It is still an alpha, so keep a copy of anything you care about.

</details>

<details>
<summary><b>An antivirus complains or a console window flashes at the start</b></summary>

That is `SDCoopSteamLink.exe`, a small helper for joining through Steam. It starts and closes with the game, and its source is in `tools/steamlink`. Without it joining by IP still works.

</details>

<details>
<summary><b>Does the mod send or download anything?</b></summary>

At the start it asks GitHub for the number of the newest version and tells you if yours is older. It sends nothing about you and installs nothing. You can turn this off with `update_check = false`.

</details>

<details>
<summary><b>How is it different from other co-op mods?</b></summary>

SurrounDead has no official multiplayer (co-op is only in the developer's plans). I found two other co-op mods (as of November 2026):

| | SDCoop (this mod) | [SurrounSync](https://github.com/SYMPLYSCK/SurrounSync) | [SurrounDeadMP](https://github.com/OiziZ/SurrounDeadMP) |
|---|---|---|---|
| Approach | One shared host world on the engine's own netcode (listen server); the mod syncs what the game does not send over the network | Every player runs their own single-player game; the mod mirrors state between them | A UE4SS installer and a small script that fixes the client spawn; the rest is the game's built-in network mode |
| Joining | Through Steam ("Join Game", no network setup) or by IP: Radmin VPN, ZeroTier, port forwarding | Through Steam, no network setup | By IP |
| Players | Tested by four | Up to four | — |
| Client's character | Lives in the host's world, the host saves it | Their own character from their own world | — |

In short: in SurrounSync everyone plays their own single-player game and the mod carries state between them. SDCoop takes a different approach: it is literally one world. Zombies, vehicles, crates and buildings are the same objects for everyone; one car for two, with a driver and a passenger, shared loot. The price: the single-player game had to be taken apart piece by piece to find which of its functions silently do nothing over the network.

</details>

## If something breaks

1. Right after the problem copy `SurrounDead\Binaries\Win64\ue4ss\UE4SS.log`, if possible from every player's PC. The next game start overwrites it.
2. In the game: F7 → **Report a bug**. It opens the form with your version filled in and the folder with the log. Or [open an issue](../../issues/new/choose) yourself.

Questions and impressions are welcome in the [Steam discussion](https://steamcommunity.com/app/1645820/discussions/0/573806344824671122/).

## For developers

Pure UE4SS Lua on top of the engine's own listen server. How it is built: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). How to help: [CONTRIBUTING.md](CONTRIBUTING.md). Version history: [CHANGELOG.md](CHANGELOG.md) (in Russian).

<details>
<summary><b>Folders, tests, packaging</b></summary>

- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — what lives where, what each module does, the principles.
- `mods/SDCoop/scripts/` — the mod itself: `main.lua` and the `sdc_*.lua` modules. Each module starts with a comment on how the matching part of the game works.
- `tests/` — tests on engine stubs, no game needed. Run: `bash tools/run_tests.sh` (needs Lua 5.4 `lua.exe` and `luac.exe` in `tools/lua54/`).
- `tools/package.ps1` builds the archive for players, `tools/deploy.ps1` copies the scripts into the game.
- [CHANGELOG.md](CHANGELOG.md) — what changed from version to version (in Russian).

</details>

## License

[MIT](LICENSE). The mod is not affiliated with the developer of SurrounDead. There are no game files in the repository. Release archives include [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) — it has its own MIT license, included in the archive (`ue4ss\LICENSE`).

<sub>Also searched as: SurroundDead co-op, Surrounded multiplayer mod, SurrounDead online with friends.</sub>
