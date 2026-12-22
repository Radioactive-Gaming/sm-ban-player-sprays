# Banned Sprays (`sm-ban-player-sprays`)

*A fork of [TnTSCS's plugin](https://forums.alliedmods.net/showthread.php?t=195096). Credit for some of the original spray-tracing logic goes to the author(s) of [SprayTracer](https://alliedmods.net).*

A lightweight SourceMod plugin that lets server administrators delete player sprays on the map and permanently ban or unban players (online or offline by SteamID64) from placing decals.

## Features
* **Persistent Spray Bans (`ClientPrefs`):** Stores each player's spray ban status in the SourceMod `ClientPrefs` database (`banned-spray`), persisting bans across disconnects and map changes.
* **Crosshair & Target Spray Deletion (`sm_deletespray`):** Delete the spray under your crosshair or target a specific player by name/ID, automatically removing disconnected players' sprays on disconnect so offensive decals do not linger.
* **Online & Offline Ban Management:** Ban or unban connected players via `sm_banspray` / `sm_unbanspray` (with interactive menus when invoked without arguments) or manage offline players by 17-digit SteamID64 via `sm_banspray_steamid`.
* **Admin Menu Integration:** Adds **Delete spray**, **Ban spray**, and **Unban spray** items directly under **Player Commands** in the SourceMod admin menu (`!admin`), complete with crosshair targeting and immunity filtering.
* **Player Spray Inspection (`!spray` / `/spray`):** Lets players aim at any active spray and type `!spray` or `/spray` to view the spray owner's name, `SteamID64`, and how long ago it was placed.
* **Spray Occlusion Protection (`sm_bannedsprays_occlusion_radius`):** Optionally prevents players from spraying on top of or within a configurable radius of an existing player's spray.
* **Defense-in-Depth Hardening:** Respects `admin_overrides.cfg` across commands and the admin menu, blocks non-root self-unbanning, supports server console/RCON (`client == 0`) execution, fails closed on invalid flag ConVars, and resets active spray coordinates cleanly on map changes.

---

## Requirements
* **Game:** Team Fortress 2 or compatible Source engine title
* **Server OS:** Debian 13.8 (64-bit) or compatible 64-bit Linux host
* **SourceMod:** 1.12 or newer (64-bit)
* **Dependencies:** `clientprefs` (bundled) and `adminmenu` (optional)

## Installation
1. Grab the release archive and checksum file from GitHub Releases, or compile locally.
2. Check integrity via `sha256sum -c SHA256SUMS`, then unpack `addons/` into your game directory (`addons/sourcemod/plugins/sm-ban-player-sprays.smx` and `addons/sourcemod/translations/`).
3. Restart your server, switch maps, or execute `sm plugins load sm-ban-player-sprays`.
4. Adjust options in `cfg/sourcemod/plugin.ban_player_sprays.cfg` once generated.

---

## ConVars

| ConVar | Default | Range / Values | Description |
| :--- | :--- | :--- | :--- |
| `sm_bannedsprays_version` | `1.1.0` | Read-only | Displays the running version of Banned Sprays. |
| `sm_bannedsprays_autoremove` | `1` | `0` or `1` | Automatically delete a player's active spray from the map when their spray privileges are banned (`1` = Yes, `0` = No). |
| `sm_bannedsprays_delete_loc` | `0.00 0.00 0.00` | `X Y Z` coordinates | World coordinates where deleted sprays are relocated on the map. |
| `sm_bannedsprays_targeting_radius` | `25` | `0.0` – `250.0` | Maximum search radius around the player's crosshair raycast hit when targeting a spray. |
| `sm_bannedsprays_adminflag_ban` | `d` | Single admin flag letter | Default admin permission flag required to ban or unban sprays (`d` = Ban). Fails closed to `z` (root) if set to an invalid character. |
| `sm_bannedsprays_adminflag_delete` | `c` | Single admin flag letter | Default admin permission flag required to delete sprays (`c` = Kick). Fails closed to `z` (root) if set to an invalid character. |
| `sm_bannedsprays_occlusion_radius` | `0` | `>= 0.0` | Minimum distance required between active sprays (`0` = Disable occlusion check). |
| `sm_bannedsprays_assume_banned` | `0` | `0` or `1` | Whether to block players from spraying while waiting for `ClientPrefs` cookies to finish loading (`1` = Block, `0` = Allow). |

---

## Commands

### Admin Commands

| Command | Default Flag | Usage | Description |
| :--- | :--- | :--- | :--- |
| `sm_banspray` | `ADMFLAG_BAN` (`d`) | `sm_banspray [player]` | Bans a player from using sprays. Opens a player/crosshair selection menu when run without arguments in-game. |
| `sm_unbanspray` | `ADMFLAG_BAN` (`d`) | `sm_unbanspray [player]` | Restores a banned player's ability to use sprays. Opens a banned-player selection menu when run without arguments in-game. |
| `sm_banspray_steamid` | `ADMFLAG_BAN` (`d`) | `sm_banspray_steamid <SteamID64> <allowed \| banned>` | Bans or unbans a 17-digit `SteamID64` in `ClientPrefs` (syncing immediately if the player is currently connected). |
| `sm_deletespray` | `ADMFLAG_KICK` (`c`) | `sm_deletespray [player]` | Deletes the targeted player's spray, or deletes the spray under the admin's crosshair when invoked with no arguments. |

*Note: All admin commands can be overridden in `addons/sourcemod/configs/admin_overrides.cfg` and executed from the server console / RCON (`client == 0`).*

### Player Commands

| Command | Access | Description |
| :--- | :--- | :--- |
| `!spray` / `/spray` | All players | Displays a hint box with the owner's name, `SteamID64`, and age (in seconds) of the spray under your crosshair. |
| `!settings` | All players | Select **Spray Permission** in the client settings menu to check whether your spray privileges are currently active or banned. |

---

## Example Log Output

Admin actions are logged through SourceMod's `LogAction()` (and pair cleanly with [`sm-admin-logging`](https://github.com/Radioactive-Gaming/sm-admin-logging/):

```text
L 12/10/2026 - 00:15:10: [sm-ban-player-sprays.smx] "AdminName<12><[U:1:12345678]><>" Deleted spray for PlayerName (Target: PlayerName <76561198047920049>)
L 12/10/2026 - 00:15:10: [sm-ban-player-sprays.smx] "AdminName<12><[U:1:12345678]><>" Banned sprays for PlayerName (Target: PlayerName <76561198047920049>)
L 12/10/2026 - 00:16:04: [sm-ban-player-sprays.smx] "AdminName<12><[U:1:12345678]><>" Unbanned sprays for PlayerName (Target: PlayerName <76561198047920049>)
L 12/10/2026 - 00:17:22: [sm-ban-player-sprays.smx] "Console<0><Console><Console>" Set spray ban value for [76561198047920049] to banned
```

---

## Compiling from Source
Run the build script from the repository root. It automatically downloads SourceMod 1.12 if it isn't installed locally (or pass `--spcomp64` to use your own compiler):
   ```bash
   ./scripts/build.sh --spcomp64 /path/to/sourcemod/scripting/spcomp64
   ```
### Manual Checks
1. Check SourcePawn 1.12 syntax and documentation comments:
   ```bash
   python3 scripts/lint_sourcepawn.py src/scripting
   ```
2. Validate translation key and format-specifier parity across all languages:
   ```bash
   python3 scripts/validate_translations.py src/translations
   ```
3. Compile with the 64-bit SourcePawn compiler:
   ```bash
   /path/to/sourcemod/scripting/spcomp64 src/scripting/sm-ban-player-sprays.sp -isrc/scripting/include -i/path/to/sourcemod/scripting/include --require-semicolons -O2 -E -o sm-ban-player-sprays.smx
   ```

---

## Testing
### 1. Boot, ConVars & Fail-Closed Validation

| Test Case | Steps | Expected Result |
| :--- | :--- | :--- |
| **Default Startup** | Load `sm-ban-player-sprays.smx` with no existing `.cfg` file. | `cfg/sourcemod/plugin.ban_player_sprays.cfg` is auto-generated and `banned-spray` cookie is registered. |
| **Invalid Admin Flag (Fail-Closed)** | Set `sm_bannedsprays_adminflag_ban "invalid"` via RCON. | An error is logged; the plugin fails closed to requiring `ADMFLAG_ROOT` (`z`) instead of unloading. |
| **Invalid Delete Location Vector** | Set `sm_bannedsprays_delete_loc "100 abc"` via RCON. | An error is logged and the previous valid `delete_loc` coordinates are preserved. |
| **Live ConVar & TopMenu Sync** | Change `sm_bannedsprays_adminflag_ban` to `"z"` while in-game and open `!admin`. | Non-root admins immediately lose access to `sm_banspray` / `sm_unbanspray` and no longer see them in the admin menu. |

### 2. Spray Placement, Targeting & Occlusion

| Test Case | Steps | Expected Result |
| :--- | :--- | :--- |
| **Spray Inspection (`!spray` / `/spray`)** | Place a spray on a wall, aim at it, and type `!spray` and `/spray`. | Hint box displays the sprayer's name, `SteamID64`, and elapsed seconds; `/spray` executes silently without printing to chat. |
| **Spawn Room / Trigger Raycast** | Aim at a spray located behind a `func_respawnroom` or `trigger_multiple` brush and run `!spray` or `sm_deletespray`. | Raycast passes through the invisible trigger brush and detects the spray on the solid wall behind it. |
| **Occlusion Radius** | Set `sm_bannedsprays_occlusion_radius 64` and attempt to spray next to another player's active spray. | Spray is blocked with `"You are too close to another spray"` hint text. |
| **Cross-Map Reset** | Place a spray on Map A, change level to Map B, and attempt to spray at the same coordinates or run `!spray`. | Map A spray coordinates are cleared in `OnMapStart()`; no false occlusion blocks or phantom `!spray` hits occur. |

### 3. Bans, Immunity & Persistence

| Test Case | Steps | Expected Result |
| :--- | :--- | :--- |
| **Ban & Auto-Remove** | Place a spray as a test player and run `sm_banspray <player>` with `sm_bannedsprays_autoremove 1`. | Active spray is moved off-map immediately, player receives `"You have been banned from using sprays"` when trying to spray, and ban persists across reconnects. |
| **Online SteamID64 Sync** | Run `sm_banspray_steamid <SteamID64> banned` for a currently connected player. | Player is banned immediately in memory (and their active spray is removed) without needing to reconnect. |
| **Self-Unban Prevention** | Ban a non-root admin's sprays and have them run `sm_unbanspray @me` or `sm_banspray_steamid <own_id> allowed`. | Action is denied with `"You cannot unban your own sprays."`; root (`z`) admins and server console remain permitted. |
| **Admin Overrides (`admin_overrides.cfg`)** | Override `"sm_banspray_steamid" "z"` in `admin_overrides.cfg` and test as a `d`-flag admin. | `d`-flag admin is denied access to `sm_banspray_steamid` while retaining `sm_banspray`. |
| **Disconnect & Plugin Reload** | Disconnect with an active spray, then run `sm plugins reload sm-ban-player-sprays`. | Disconnecting player's spray is removed; reloading leaves zero duplicate TopMenu items or `Invalid Handle` errors. |

---

## Authors
* TnTSCS aka ClarkKent
* X8ETr1x
* burlindw
* TheOGCaptainUndies
