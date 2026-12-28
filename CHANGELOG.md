## v1.2.1 - 2026-12-27

### Changed

- **Cleaner Validation & Translation Scripts:** Broke down `scripts/lint_sourcepawn.py` and `scripts/validate_translations.py` into smaller, single-purpose helper functions and standardized formatting to 120-character lines.
- **Repository Metadata:** Added `.rg-repo.toml` to define the public game-plugin profile for Bash, Python, and SourcePawn.

### Fixed

- **Off-Box Header Downloads & Documentation Builds:** Fixed a duplicate `raw.` subdomain prefix in `scripts/build.sh` and ensured `build/docs` exists before running Doxygen in CI workflows.

### Security

- **Hardened GitHub Actions Workflows:** Wrapped long workflow commands and aligned our compile and release workflows with repository security standards.

## [1.2.0] - 2026-12-21

### Added
- Registered `sm_spray` via `RegConsoleCmd` so players can inspect sprays from console (`sm_spray`) as well as `!spray` and `/spray` chat triggers without per-message chat listener overhead.
- Registered `sm_banspray`, `sm_unbanspray`, `sm_banspray_steamid`, and `sm_deletespray` as formal `RegAdminCmd` entries with `sm_help` discovery, console autocomplete, and dynamic `RG_SyncCommandOverride()` synchronization for `sm_bannedsprays_adminflag_*`.
- Adopted shared `rg_command_utils.inc`, `rg_trace_utils.inc`, and `rg_vector_utils.inc` libraries from `rg-sourcemod-libraries`.
- Added automated GitHub Actions workflows (`compile.yml`, `release.yml`), `scripts/build.sh`, `scripts/lint_sourcepawn.py`, `scripts/validate_translations.py`, `Doxyfile`, `CONTRIBUTING.md`, and `CODE_OF_CONDUCT.md`.

### Changed
- Migrated plugin source and all 32 translation files into `src/scripting/` and `src/translations/` and removed the legacy root `Makefile`.
- Optimized spray targeting and network usage by skipping `"Player Decal"` TempEnt broadcasts on disconnect when a player has no active spray, fast-pathing cached `SteamID64` lookups, short-circuiting raycasts when no active sprays exist on the map, and using squared vector distance comparisons.

### Fixed
- Guarded `INVALID_ADMIN_ID` in `CanSelfUnbanSpray()` to prevent runtime handle exceptions when non-admin players are evaluated.
- Enforced `CanUserTarget()` admin immunity on crosshair spray deletion (`sm_deletespray` with no arguments and Admin Menu crosshair deletion).
- Added a selection-time self-unban guard in `OnUnbanSprayMenuEvent()` and failed closed on offline `sm_banspray_steamid <SteamID64> allowed` when the caller's own `SteamID64` cannot be verified.
- Preserved `pendingCookieSync` permissions across `OnClientPostAdminCheck()` and deduplicated activity broadcasts/logs when banning with `sm_bannedsprays_autoremove` enabled.

# Changelog

## [1.1.0] 2026-12-10

### Added

- Support for server console and RCON (`client == 0`) execution across `sm_banspray`, `sm_unbanspray`, `sm_banspray_steamid`, and `sm_deletespray`.
- Support for SourceMod `admin_overrides.cfg` command overrides via `CheckCommandAccess()` across command listeners and the admin `TopMenu`.
- Live `ConVar` change hooks (`AddChangeHook`) and dynamic admin menu flag re-registration so configuration changes apply immediately without a map restart.
- Support for case-insensitive `!spray` and silent `/spray` chat triggers.
- Immediate in-memory permission sync and active spray auto-removal when `sm_banspray_steamid` targets a currently connected player.

### Changed

- Modernized the codebase to SourceMod 1.12 (`ConVar`, `Cookie`, `Regex`, `Menu`, `TopMenu`, and `AdminId` methodmaps, `FormatEx`, `StringToFloatEx`, and `delete` handle cleanup in `OnPluginEnd()`).
- Encapsulated per-client spray state and global configuration settings into `Client` and `PluginConfig` `enum struct`s with compile-time `static_assert` buffer guards.
- Cleaned up `LogAction()` formatting by removing redundant `%L` tokens for cleaner output alongside `sm-admin-logging`.

### Security

- Prevented non-root admins from lifting their own spray bans via `sm_unbanspray`, `sm_banspray_steamid` (online and offline `SetByAuthId` paths), or the Unban Spray menu.
- Enforced SourceMod `admin_overrides.cfg` permissions across both command listeners and `TopMenu` visibility/selection callbacks.
- Enforced `CanUserTarget()` admin immunity checks consistently across `FindTarget()` calls, `:crosshair:` targeting, and menu player selections.
- Hardened invalid `sm_bannedsprays_adminflag_*` ConVars and unexpected client permission states to fail closed (`Admin_Root` / banned) rather than crashing via `SetFailState()` and dropping active bans.
- Resolved a race condition where spray bans applied before `OnClientCookiesCached()` completed could be lost or overwritten.

### Fixed

- An issue where unplaced or deleted sprays at `(0, 0, 0)` or leftover spray coordinates from a previous map could trigger false occlusion blocks or `!spray` matches across map transitions.
- An issue where client slot state was not reset on connect/disconnect and unnecessary `Player Decal` TempEnts were broadcast when bots or SourceTV disconnected.
- An issue where raycasts in `GetPlayerAimPosition()` collided with invisible brush triggers (`func_respawnroom`, `trigger_multiple`, etc.) due to `TRACE_EVERYTHING`.
- An issue where unvalidated `STEAM_ID_PENDING` strings could be cached and displayed as a player's SteamID64 in `!spray`.
- An issue where malformed or empty `sm_bannedsprays_delete_loc` strings could partially overwrite the cached deletion vector instead of keeping the previous valid coordinates.
- Dangling `TopMenu` items and `Player Decal` TempEnt hooks left behind when unloading or reloading the plugin in `OnPluginEnd()`.

## [1.0.1] 2026-09-05

### Changed

- File names for new automation.

## [1.0.0] 2026-07-05

### Changed

- Admin menu
  - There are now separate menu items for the ban and unban actions.
  - Ban and unban actions only list targetable players which are currently
    unbanned or banned respectively.
- Admin commands
  - `sm_banspray` and `sm_unbanspray` open a menu when they are invoked with no
    arguments.
  - `sm_banspray_steamid` accepts "allowed" or "banned" instead of "0" or "1" in
    its second argument.
- Console variable renames
  - `sm_bannedsprays_remove` to `sm_bannedsprays_autoremove`
  - `sm_bannedsprays_tmploc` to `sm_bannedsprays_delete_loc`
  - `sm_bannedsprays_tracedist` to `sm_bannedsprays_targeting_radius`
  - `sm_bannedsprays_protection` to `sm_bannedsprays_occlusion_radius`
  - `sm_bannedsprays_auth` to `sm_bannedsprays_assume_banned`

### Added

- Admin menu
  - An item to delete sprays
- Chat commands
  - The `!spray` chat user command to view spray information.
- Console variables
  - `sm_bannedsprays_adminflag_ban` controls which admins may ban or unban
    sprays. This defaults to the ban permission flag ('c').
  - `sm_bannedsprays_adminflag_delete` controls which admins may delete sprays.
    This defaults to the kick permission flag ('d').

### Removed

- Admin commands
  - `sm_banspray_list` (this information is available in the admin menu now)
- Console variables
  - `sm_bannedsprays_display`
  - `sm_bannedsprays_warntype`
  - `sm_bannedsprays_tracerate`
  - `sm_bannedsprays_debug`
- Dependencies
  - multicolors

## [0.5.3] 2026-01-28

### Fixed

- A bug where the Steam ID was cut off by one character.

## [0.5.2] 2026-01-28

### Changed

- Updated plugin information.
- Removed unused code.

### Fixed

- Fixed multiple prototype mismatch errors.

## [0.5.1] 2026-01-27

### Changed

- Updated to new indeterminate array syntax.

## [0.5.0] 2026-01-27

### Changed

- Updated code to transitional syntax.

## [0.4.6] 2026-01-27

### Changed

- Cleaned up CVars for readability.

## [0.4.5] 2026-01-27

### Removed

- Old regex for Steam2 AuthId.

## [0.4.4] 2026-01-27

### Changed

- Changed AuthID verification to SteamID64.

## [0.4.3] 2026-01-27

### Changed

- Replaced deprecated GetClientAuthString

## [0.4.2] 2026-01-27

### Fixed

- Fixed array length logic error.

## [0.4.1] 2026-01-27

### Removed

- Additional unused code.

## [0.4.0] 2026-01-27

### Removed

- Includes autoexecconfig and updater.

## [0.3.8] 2015-01-21

### Fixed

- CVar description for sm_bannedsprays_version

## [0.3.7] 2013-11-23

### Added

- Spray protection (code credit to MasterOfTheXP) (https://forums.alliedmods.net/member.php?u=152150)

## [0.3.6] 2013-10-24

### Added

- LogAction functionality.

## [0.3.5]

### Added

- Updater functionality.
- AutoExecConfig include.

## [0.3.4] 2013-09-30

### Added

- Command to perform offline spray bans with SteamID sm_banspray_steamid
- Lateload function.
- Translation file for phrases.
- REGEX to validate SteamID

### Changed

-	Switched from colors.inc to morecolors.inc

## [0.3.3] 2013-06-20

### Changed

- Command from `sm_removespray` to `sm_deletespray`.

## [0.3.2] 2013-06-17

### Added

- Added command "sm_removespray" to remove spray without banning sprays.  Either aim at a spray and use the command or provide a player's name and the spray will be removed.

## [0.3.1] 2013-06-12

### Added

- option to turn on spray tracing so when aiming at spray it will display who sprayed it including their name, steamID, and time sprayed.  All controlled with CVars.

## [0.3.0] 2013-06-08

### Added

- CVar to allow or restrict sprays before client(s) authorized.
- Ability to remove any sprays a player sprayed if they're banned.

## [0.2.0] 2013-02-07

### Added

- CVar `sm_banspray_list` for admins to check if anyone connected to the server is banned from using sprays.

## [0.1.0]

- Initial beta release.
