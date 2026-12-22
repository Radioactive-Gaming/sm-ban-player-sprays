/**
 *                                      :---.
 *                                    :---------
 *                                 :-----:  .------.
 *                              :-----:---   --:------.
 *                           :-----:------   -----:------.
 *                        :-----:---------   --------:------.
 *                     :-----:------------   -----------:------.
 *                  :-----:-------.   ----   ----  .:------:------.
 *               .-----:  :---:       ----   ----       :---  .------.
 *            .-----:     :---:       ----   ----                .------.
 *         .-----:        :---:       ----   ----                   .-----:
 *      .-----:           :---:       ----   ----                      .-----:
 *   .------              :---------------   ----   :------:              .-----:
 *  :-----.               :---------------   ----   --------               .:-----
 *     :-----.            :---::---::::--:   ----   ... ----             :-----.
 *        :-----.         :---: :---.        ----       ----          :-----.
 *           :-----.      :---:  ----        ----       ----       :-----.
 *             .------.   :---:   ----       ----       ----    :-----.
 *                .------.:---:    ---:      ----    .:----- :-----:
 *                   .------:-:    .---.     ----.:-------:-----:
 *                      .------.    :---     ----------:-----:
 *                         .------.  ---:    -------..----:
 *                            .------.---    ----..----:
 *                               .-----------..----:
 *                                  .-----------:
 *                                     .-----:
 *
 * @version     1.1.0
 * @copyright   Radioactive Gaming
 * License:     GPL-3.0-or-later
 */

#pragma semicolon 1
#pragma newdecls required

#include <adminmenu>
#include <clientprefs>
#include <regex>
#include <sdktools>
#include <sourcemod>

#define PLUGIN_AUTHOR      "TnTSCS aka ClarkKent, X8ETr1x, burlindw, TheOGCaptainUndies"
#define PLUGIN_DESCRIPTION "Delete sprays and ban players from using sprays"
#define PLUGIN_NAME        "Banned Sprays"
#define PLUGIN_URL         "https://github.com/Radioactive-Gaming/sm-ban-player-sprays"
#define PLUGIN_VERSION     "1.1.0"

/**
 * ClientPrefs cookie identifier and sentinel values. Any non-empty cookie value
 * indicates a spray ban; "banned" is written explicitly for database clarity.
 */
#define COOKIE_IDENTIFIER    "banned-spray" /**< ClientPrefs cookie name. */
#define COOKIE_VALUE_ALLOWED ""             /**< Cookie value indicating sprays are allowed. */
#define COOKIE_VALUE_BANNED  "banned"       /**< Cookie value indicating sprays are banned. */
#define COOKIE_VALUE_LENGTH  8              /**< Buffer size for cookie string values. */

#define CMD_BANSPRAY    "sm_banspray"         /**< Command name for banning online player sprays. */
#define CMD_BANSPRAYID  "sm_banspray_steamid" /**< Command name for banning/unbanning by SteamID64. */
#define CMD_DELETESPRAY "sm_deletespray"      /**< Command name for deleting active sprays. */
#define CMD_SPRAY       "sm_spray"            /**< Command name for inspecting spray ownership. */
#define CMD_UNBANSPRAY  "sm_unbanspray"       /**< Command name for unbanning online player sprays. */

#define LOCATION_MAXLENGTH 64 /**< Buffer size for serialized 3D coordinate strings. */
#define STEAMID64_LENGTH   32 /**< Buffer size for 17-digit SteamID64 strings. */

static_assert(
    COOKIE_VALUE_LENGTH >= sizeof(COOKIE_VALUE_BANNED),
    "COOKIE_VALUE_LENGTH is too small to hold COOKIE_VALUE_BANNED."
);

static_assert(
    STEAMID64_LENGTH >= 18,
    "STEAMID64_LENGTH is too small to hold a 17-digit SteamID64 string."
);

/* ============================================================================
 * Data Structures
 * ============================================================================ */

/**
 * @brief Represents the cached spray permission state for a client slot.
 */
enum SprayPermission
{
    SPRAY_PERMISSION_UNKNOWN, /**< ClientPrefs cookies have not finished loading yet. */
    SPRAY_PERMISSION_BANNED,  /**< Client is banned from placing sprays. */
    SPRAY_PERMISSION_ALLOWED  /**< Client is allowed to place sprays. */
}

/**
 * @brief Per-client spray tracking, SteamID64 cache, and ban persistence state.
 */
enum struct Client
{
    int             index;                    /**< Client slot index (1 to MaxClients). */
    bool            hasSprayed;               /**< True when the client has an active spray on the current map. */
    bool            pendingCookieSync;        /**< True when permission was modified before cookies finished caching. */
    SprayPermission permission;               /**< Cached spray ban permission state. */
    char            auth64[STEAMID64_LENGTH]; /**< Cached 64-bit SteamID string per client slot. */
    float           location[3];              /**< World coordinates of the client's active spray. */
    float           timestamp;                /**< Game time when the client's active spray was placed. */

    /**
     * Resets cached spray coordinates, timestamp, SteamID64, and permission for
     * a client slot while preserving its client index.
     *
     * @param defaultLoc  Default off-map deletion coordinates.
     */
    void Reset(const float defaultLoc[3])
    {
        int savedIndex = this.index;

        Client def;
        this = def;
        this.index = savedIndex;

        this.location[0] = defaultLoc[0];
        this.location[1] = defaultLoc[1];
        this.location[2] = defaultLoc[2];
    }

    /**
     * Caches the client's SteamID64 without overwriting an existing cached ID
     * if Steam authentication is temporarily unavailable. Validates unvalidated
     * fallback strings against steamidRegex so placeholders like
     * "STEAM_ID_PENDING" are never cached.
     *
     * @param steamidRegex  Compiled regex matching 17-digit SteamID64 strings.
     * @return              True if a SteamID64 is cached, false otherwise.
     */
    bool CacheAuth(Regex steamidRegex)
    {
        if (IsFakeClient(this.index))
        {
            return false;
        }

        // Fast-path when a valid SteamID64 is already cached for this connection.
        if (this.auth64[0] != '\0')
        {
            return true;
        }

        char auth64[STEAMID64_LENGTH];
        if (GetClientAuthId(this.index, AuthId_SteamID64, auth64, sizeof(auth64), true))
        {
            strcopy(this.auth64, sizeof(this.auth64), auth64);
            return true;
        }

        if (GetClientAuthId(this.index, AuthId_SteamID64, auth64, sizeof(auth64), false) &&
            steamidRegex != null &&
            steamidRegex.Match(auth64) > 0)
        {
            strcopy(this.auth64, sizeof(this.auth64), auth64);
            return true;
        }

        return (this.auth64[0] != '\0');
    }

    /**
     * Checks whether this client is currently banned from placing sprays.
     * Fails closed to banned if an unexpected enum value is encountered.
     *
     * @param assumeBanned  Fallback behavior while cookies are still loading.
     * @return              True if the client is banned, false otherwise.
     */
    bool IsBanned(bool assumeBanned)
    {
        switch (this.permission)
        {
            case SPRAY_PERMISSION_UNKNOWN:
            {
                return assumeBanned;
            }

            case SPRAY_PERMISSION_ALLOWED:
            {
                return false;
            }

            case SPRAY_PERMISSION_BANNED:
            {
                return true;
            }
        }

        LogError("Invalid client permission '%d' for client %d; failing closed to banned.", view_as<int>(this.permission), this.index);
        return true;
    }

    /**
     * Moves this client's spray decal to the configured off-map deletion vector.
     *
     * @param admin      Admin client index (0 for server console or automated removal).
     * @param deleteLoc  World coordinates to move the spray decal to.
     * @param notify     True to broadcast admin activity and write a LogAction entry.
     */
    void DeleteSpray(int admin, const float deleteLoc[3], bool notify = true)
    {
        TE_Start("Player Decal");
        TE_WriteVector("m_vecOrigin", deleteLoc);
        TE_WriteNum("m_nEntity", 0);
        TE_WriteNum("m_nPlayer", this.index);
        TE_SendToAll();

        this.hasSprayed  = false;
        this.location[0] = deleteLoc[0];
        this.location[1] = deleteLoc[1];
        this.location[2] = deleteLoc[2];
        this.timestamp   = 0.0;

        if (notify)
        {
            ShowActivity2(admin, "[Banned Sprays] ", "%T", "Deleted Spray", LANG_SERVER, this.index);
            LogAction(admin, this.index, "Deleted spray for %N", this.index);
        }
    }

    /**
     * Persists a spray permission cookie for this client, falling back to
     * SetByAuthId() if their cookies have not finished caching yet.
     *
     * @param cookie        ClientPrefs Cookie handle.
     * @param steamidRegex  Compiled regex matching 17-digit SteamID64 strings.
     * @param value         Cookie value string (COOKIE_VALUE_BANNED or COOKIE_VALUE_ALLOWED).
     */
    void PersistCookie(Cookie cookie, Regex steamidRegex, const char[] value)
    {
        if (AreClientCookiesCached(this.index))
        {
            this.pendingCookieSync = false;
            cookie.Set(this.index, value);
            return;
        }

        this.pendingCookieSync = true;

        if (this.CacheAuth(steamidRegex))
        {
            cookie.SetByAuthId(this.auth64, value);
        }
    }

    /**
     * Bans this client from placing sprays and persists the ban cookie.
     *
     * @param admin         Admin client index issuing the ban (0 for server console).
     * @param autoRemove    True to delete any active spray immediately.
     * @param deleteLoc     World coordinates to move deleted sprays to.
     * @param cookie        ClientPrefs Cookie handle.
     * @param steamidRegex  Compiled regex matching 17-digit SteamID64 strings.
     */
    void Ban(int admin, bool autoRemove, const float deleteLoc[3], Cookie cookie, Regex steamidRegex)
    {
        if (autoRemove)
        {
            // Suppress separate "Deleted Spray" broadcast because Ban() logs the primary ban action below.
            this.DeleteSpray(admin, deleteLoc, false);
        }

        this.permission = SPRAY_PERMISSION_BANNED;
        this.PersistCookie(cookie, steamidRegex, COOKIE_VALUE_BANNED);

        ShowActivity2(admin, "[Banned Sprays] ", "%T", "Banned Spray", LANG_SERVER, this.index);
        LogAction(admin, this.index, "Banned sprays for %N", this.index);
    }

    /**
     * Allows this banned client to place sprays again and updates their cookie.
     *
     * @param admin         Admin client index lifting the ban (0 for server console).
     * @param cookie        ClientPrefs Cookie handle.
     * @param steamidRegex  Compiled regex matching 17-digit SteamID64 strings.
     */
    void Unban(int admin, Cookie cookie, Regex steamidRegex)
    {
        this.permission = SPRAY_PERMISSION_ALLOWED;
        this.PersistCookie(cookie, steamidRegex, COOKIE_VALUE_ALLOWED);

        ShowActivity2(admin, "[Banned Sprays] ", "%T", "Unbanned Spray", LANG_SERVER, this.index);
        LogAction(admin, this.index, "Unbanned sprays for %N", this.index);
    }
}

/**
 * @brief Cached plugin ConVar settings and parsed permission flags.
 */
enum struct PluginConfig
{
    bool      assumeBanned;    /**< Cached state of sm_bannedsprays_assume_banned. */
    bool      autoRemove;      /**< Cached state of sm_bannedsprays_autoremove. */
    AdminFlag adminFlagBan;    /**< Parsed AdminFlag from sm_bannedsprays_adminflag_ban. */
    AdminFlag adminFlagDelete; /**< Parsed AdminFlag from sm_bannedsprays_adminflag_delete. */
    float     deleteLoc[3];    /**< Parsed vector from sm_bannedsprays_delete_loc. */
    float     occlusionRadius; /**< Cached value of sm_bannedsprays_occlusion_radius. */
    float     targetingRadius; /**< Cached value of sm_bannedsprays_targeting_radius. */

    /**
     * Initializes default configuration values.
     */
    void InitDefaults()
    {
        this.assumeBanned    = false;
        this.autoRemove      = true;
        this.adminFlagBan    = Admin_Ban;
        this.adminFlagDelete = Admin_Kick;
        this.deleteLoc[0]    = 0.0;
        this.deleteLoc[1]    = 0.0;
        this.deleteLoc[2]    = 0.0;
        this.occlusionRadius = 0.0;
        this.targetingRadius = 25.0;
    }

    /**
     * Parses a single-character admin flag ConVar into an AdminFlag value.
     * Fails closed to Admin_Root if the ConVar contains an invalid value so a
     * typo never crashes the plugin or silently lowers command permissions.
     *
     * @param convar  Handle to the admin flag ConVar.
     * @return        Parsed AdminFlag value, or Admin_Root on invalid input.
     */
    AdminFlag ParseAdminFlagConVar(ConVar convar)
    {
        char buffer[LOCATION_MAXLENGTH];
        convar.GetString(buffer, sizeof(buffer));
        TrimString(buffer);

        AdminFlag flag;
        if (strlen(buffer) != 1 || !FindFlagByChar(buffer[0], flag))
        {
            char name[64];
            convar.GetName(name, sizeof(name));
            LogError("Invalid value '%s' for console variable '%s'. Failing closed to root ('z') flag.", buffer, name);
            return Admin_Root;
        }

        return flag;
    }

    /**
     * Synchronizes all cached configuration values from their ConVars.
     *
     * @param cvAutoRemove       Handle to sm_bannedsprays_autoremove.
     * @param cvTargetingRadius  Handle to sm_bannedsprays_targeting_radius.
     * @param cvOcclusionRadius  Handle to sm_bannedsprays_occlusion_radius.
     * @param cvAssumeBanned     Handle to sm_bannedsprays_assume_banned.
     * @param cvDeleteLoc        Handle to sm_bannedsprays_delete_loc.
     * @param cvAdminFlagBan     Handle to sm_bannedsprays_adminflag_ban.
     * @param cvAdminFlagDelete  Handle to sm_bannedsprays_adminflag_delete.
     */
    void UpdateAll(ConVar cvAutoRemove, ConVar cvTargetingRadius, ConVar cvOcclusionRadius, ConVar cvAssumeBanned, ConVar cvDeleteLoc, ConVar cvAdminFlagBan, ConVar cvAdminFlagDelete)
    {
        this.autoRemove      = cvAutoRemove.BoolValue;
        this.targetingRadius = cvTargetingRadius.FloatValue;
        this.occlusionRadius = cvOcclusionRadius.FloatValue;
        this.assumeBanned    = cvAssumeBanned.BoolValue;

        this.ParseDeleteLocConVar(cvDeleteLoc);
        this.adminFlagBan    = this.ParseAdminFlagConVar(cvAdminFlagBan);
        this.adminFlagDelete = this.ParseAdminFlagConVar(cvAdminFlagDelete);
    }

    /**
     * Parses sm_bannedsprays_delete_loc into a 3D float vector.
     * Logs an error and preserves the existing vector if the string is empty
     * or does not contain three valid coordinates.
     *
     * @param convar  Handle to the delete location ConVar.
     */
    void ParseDeleteLocConVar(ConVar convar)
    {
        char buffer[LOCATION_MAXLENGTH];
        convar.GetString(buffer, sizeof(buffer));

        float parsed[3];
        if (!StringToVector(buffer, parsed))
        {
            char name[64];
            convar.GetName(name, sizeof(name));
            LogError("Invalid vector '%s' for console variable '%s' (expected 'X Y Z'). Keeping previous value.", buffer, name);
            return;
        }

        this.deleteLoc[0] = parsed[0];
        this.deleteLoc[1] = parsed[1];
        this.deleteLoc[2] = parsed[2];
    }
}

/* ============================================================================
 * ConVars
 * ============================================================================ */

ConVar g_cvAdminFlagBan    = null; /**< Admin flag required to ban/unban sprays. */
ConVar g_cvAdminFlagDelete = null; /**< Admin flag required to delete sprays. */
ConVar g_cvAssumeBanned    = null; /**< Assume clients are banned before cookies cache. */
ConVar g_cvAutoRemove      = null; /**< Automatically delete spray when banning a player. */
ConVar g_cvDeleteLoc       = null; /**< World coordinates where deleted sprays are moved. */
ConVar g_cvOcclusionRadius = null; /**< Minimum distance required between sprays. */
ConVar g_cvTargetingRadius = null; /**< Max raycast search distance for targeting sprays. */

/* ============================================================================
 * Globals
 * ============================================================================ */

Client        g_Clients[MAXPLAYERS + 1];             /**< Cached spray state per client slot. */
Cookie        g_Cookie         = null;               /**< ClientPrefs cookie storing spray ban status. */
PluginConfig  g_Config;                              /**< Cached plugin configuration settings. */
Regex         g_RegexSteam64   = null;               /**< Compiled regex validating 17-digit SteamID64s. */
TopMenuObject g_TopMenuBan     = INVALID_TOPMENUOBJECT; /**< TopMenu handle for ban spray item. */
TopMenuObject g_TopMenuDelete  = INVALID_TOPMENUOBJECT; /**< TopMenu handle for delete spray item. */
TopMenuObject g_TopMenuUnban   = INVALID_TOPMENUOBJECT; /**< TopMenu handle for unban spray item. */

/* ============================================================================
 * Plugin Metadata
 * ============================================================================ */

/**
 * SourceMod plugin metadata registration.
 */
public Plugin myinfo =
{
    name        = PLUGIN_NAME,
    author      = PLUGIN_AUTHOR,
    description = PLUGIN_DESCRIPTION,
    version     = PLUGIN_VERSION,
    url         = PLUGIN_URL
};

/* ============================================================================
 * Global Forwards
 * ============================================================================ */

/**
 * Called when the plugin is fully initialized and all known external references
 * are resolved.
 */
public void OnPluginStart()
{
    g_Config.InitDefaults();

    CreateConVar(
        "sm_bannedsprays_version",
        PLUGIN_VERSION,
        "The version of Banned Sprays",
        FCVAR_SPONLY | FCVAR_REPLICATED | FCVAR_DONTRECORD
    );

    g_cvAutoRemove      = CreateConVar("sm_bannedsprays_autoremove", "1", "Automatically remove a player's spray from the map when their spray is banned");
    g_cvDeleteLoc       = CreateConVar("sm_bannedsprays_delete_loc", "0.00 0.00 0.00", "Deleted sprays are moved to this location on the map");
    g_cvTargetingRadius = CreateConVar("sm_bannedsprays_targeting_radius", "25", "The distance to include sprays during a raycast", _, true, 0.0, true, 250.0);
    g_cvAdminFlagBan    = CreateConVar("sm_bannedsprays_adminflag_ban", "d", "Admins with this permission flag may ban players' sprays");
    g_cvAdminFlagDelete = CreateConVar("sm_bannedsprays_adminflag_delete", "c", "Admins with this permission flag may delete sprays");
    g_cvOcclusionRadius = CreateConVar("sm_bannedsprays_occlusion_radius", "0", "Players may not create sprays within this radius of an existing spray", _, true, 0.0, false, 1000.0);
    g_cvAssumeBanned    = CreateConVar("sm_bannedsprays_assume_banned", "0", "Assume clients are banned while waiting for the database to load their status");

    g_RegexSteam64 = new Regex("^[0-9]{17}$");
    if (g_RegexSteam64 == null)
    {
        LogError("Failed to compile regular expression");
        SetFailState("Failed to compile regular expression");
    }

    AddTempEntHook("Player Decal", OnTempEntPlayerDecal);

    SetCookieMenuItem(UserSettingsMenu, 0, "Spray Permission");

    g_Cookie = new Cookie(COOKIE_IDENTIFIER, "Banned spray status", CookieAccess_Protected);
    if (g_Cookie == null)
    {
        LogError("Failed to register client cookie '%s'", COOKIE_IDENTIFIER);
        SetFailState("Failed to register client cookie '%s'", COOKIE_IDENTIFIER);
    }

    LoadTranslations("common.phrases");
    LoadTranslations("ban_player_sprays.phrases");

    g_cvAutoRemove.AddChangeHook(OnConVarChanged);
    g_cvDeleteLoc.AddChangeHook(OnConVarChanged);
    g_cvTargetingRadius.AddChangeHook(OnConVarChanged);
    g_cvAdminFlagBan.AddChangeHook(OnConVarChanged);
    g_cvAdminFlagDelete.AddChangeHook(OnConVarChanged);
    g_cvOcclusionRadius.AddChangeHook(OnConVarChanged);
    g_cvAssumeBanned.AddChangeHook(OnConVarChanged);

    // Register administrative commands with RegAdminCmd and player inspection with RegConsoleCmd.
    RegAdminCmd(CMD_BANSPRAY, OnCmdBanSpray, FlagToBit(g_Config.adminFlagBan), "Ban a player from placing sprays");
    RegAdminCmd(CMD_UNBANSPRAY, OnCmdUnbanSpray, FlagToBit(g_Config.adminFlagBan), "Unban a player from placing sprays");
    RegAdminCmd(CMD_BANSPRAYID, OnCmdBanSpraySteamID, FlagToBit(g_Config.adminFlagBan), "Ban or unban a SteamID64 from placing sprays");
    RegAdminCmd(CMD_DELETESPRAY, OnCmdDeleteSpray, FlagToBit(g_Config.adminFlagDelete), "Delete a player's active spray");
    RegConsoleCmd(CMD_SPRAY, OnUserCmdSpray, "Display information about the spray under your crosshair");

    AutoExecConfig(true, "plugin.ban_player_sprays");

    for (int i = 1; i <= MaxClients; i++)
    {
        g_Clients[i].index = i;
        g_Clients[i].Reset(g_Config.deleteLoc);

        if (IsClientConnected(i) && !IsFakeClient(i))
        {
            g_Clients[i].CacheAuth(g_RegexSteam64);

            if (AreClientCookiesCached(i))
            {
                OnClientCookiesCached(i);
            }
        }
    }
}

/**
 * Called when the plugin is about to be unloaded. Unhooks TempEnts, removes
 * admin menu items, and frees owned handles.
 */
public void OnPluginEnd()
{
    RemoveTempEntHook("Player Decal", OnTempEntPlayerDecal);

    TopMenu topmenu = GetAdminTopMenu();
    if (topmenu != null)
    {
        RemoveAdminMenuItems(topmenu);
    }

    delete g_Cookie;
    delete g_RegexSteam64;
}

/**
 * Called when the map starts. Clears active spray coordinates and timestamps
 * from the previous map while preserving cached permissions and SteamID64s.
 */
public void OnMapStart()
{
    for (int i = 1; i <= MaxClients; i++)
    {
        g_Clients[i].hasSprayed  = false;
        g_Clients[i].location[0] = g_Config.deleteLoc[0];
        g_Clients[i].location[1] = g_Config.deleteLoc[1];
        g_Clients[i].location[2] = g_Config.deleteLoc[2];
        g_Clients[i].timestamp   = 0.0;
    }
}

/**
 * Called when the map has loaded and all plugin configs have executed.
 */
public void OnConfigsExecuted()
{
    AdminFlag prevBanFlag    = g_Config.adminFlagBan;
    AdminFlag prevDeleteFlag = g_Config.adminFlagDelete;

    g_Config.UpdateAll(
        g_cvAutoRemove,
        g_cvTargetingRadius,
        g_cvOcclusionRadius,
        g_cvAssumeBanned,
        g_cvDeleteLoc,
        g_cvAdminFlagBan,
        g_cvAdminFlagDelete
    );

    SyncCommandOverrides();

    if (prevBanFlag != g_Config.adminFlagBan || prevDeleteFlag != g_Config.adminFlagDelete)
    {
        TopMenu topmenu = GetAdminTopMenu();
        if (topmenu != null)
        {
            RegisterAdminMenuItems(topmenu);
        }
    }
}

/**
 * Clears any stale cached spray state when a client first connects to a slot.
 *
 * @param client  Client index.
 */
public void OnClientConnected(int client)
{
    g_Clients[client].index = client;
    g_Clients[client].Reset(g_Config.deleteLoc);
}

/**
 * Caches a client's SteamID64 once Steam authorization completes.
 *
 * @param client  Client index.
 * @param auth    Client Steam2/Steam3 authentication string.
 */
public void OnClientAuthorized(int client, const char[] auth)
{
    g_Clients[client].index = client;
    g_Clients[client].CacheAuth(g_RegexSteam64);
}

/**
 * Resets the client slot coordinates when a player joins and passes admin checks,
 * ensuring permission reflects cached cookies if already loaded.
 *
 * @param client  Client index.
 */
public void OnClientPostAdminCheck(int client)
{
    g_Clients[client].index       = client;
    g_Clients[client].hasSprayed  = false;
    g_Clients[client].location[0] = g_Config.deleteLoc[0];
    g_Clients[client].location[1] = g_Config.deleteLoc[1];
    g_Clients[client].location[2] = g_Config.deleteLoc[2];
    g_Clients[client].timestamp   = 0.0;

    if (AreClientCookiesCached(client))
    {
        OnClientCookiesCached(client);
    }
    else if (!g_Clients[client].pendingCookieSync)
    {
        // Preserve any pending ban/unban applied between OnClientConnected() and cookie load.
        g_Clients[client].permission = SPRAY_PERMISSION_UNKNOWN;
    }
}

/**
 * Saves a client's spray permissions once their cookies finish loading.
 * If an admin modified the client's permission before cookies finished
 * caching, flushes the authoritative in-memory state back to the cookie.
 *
 * @param client  Client index.
 */
public void OnClientCookiesCached(int client)
{
    if (g_Clients[client].pendingCookieSync)
    {
        g_Clients[client].pendingCookieSync = false;

        if (g_Clients[client].permission == SPRAY_PERMISSION_BANNED)
        {
            g_Cookie.Set(client, COOKIE_VALUE_BANNED);
        }
        else if (g_Clients[client].permission == SPRAY_PERMISSION_ALLOWED)
        {
            g_Cookie.Set(client, COOKIE_VALUE_ALLOWED);
        }

        return;
    }

    char value[COOKIE_VALUE_LENGTH];
    g_Cookie.Get(client, value, sizeof(value));

    if (StrEqual(value, COOKIE_VALUE_ALLOWED, false))
    {
        g_Clients[client].permission = SPRAY_PERMISSION_ALLOWED;
    }
    else
    {
        g_Clients[client].permission = SPRAY_PERMISSION_BANNED;
    }
}

/**
 * Deletes a human client's spray when they disconnect so obscene sprays cannot
 * persist, and resets the client slot state to prevent stale data on reuse.
 *
 * @param client  Client index.
 */
public void OnClientDisconnect(int client)
{
    // Only broadcast a Player Decal TempEnt if the client actually has an active spray.
    if (!IsFakeClient(client) && g_Clients[client].hasSprayed)
    {
        g_Clients[client].DeleteSpray(0, g_Config.deleteLoc, false);
    }

    g_Clients[client].Reset(g_Config.deleteLoc);
}

/* ============================================================================
 * ConVar Change Callbacks & Parsers
 * ============================================================================ */

/**
 * Callback invoked whenever one of the plugin's monitored ConVars changes.
 *
 * @param convar    Handle to the ConVar that changed.
 * @param oldValue  Previous value string before the change.
 * @param newValue  New value string after the change.
 */
public void OnConVarChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    if (convar == g_cvAutoRemove)
    {
        g_Config.autoRemove = convar.BoolValue;
    }
    else if (convar == g_cvDeleteLoc)
    {
        g_Config.ParseDeleteLocConVar(convar);
    }
    else if (convar == g_cvTargetingRadius)
    {
        g_Config.targetingRadius = convar.FloatValue;
    }
    else if (convar == g_cvAdminFlagBan)
    {
        AdminFlag prevFlag = g_Config.adminFlagBan;
        g_Config.adminFlagBan = g_Config.ParseAdminFlagConVar(convar);

        if (prevFlag != g_Config.adminFlagBan)
        {
            SyncCommandOverrides();
            TopMenu topmenu = GetAdminTopMenu();
            if (topmenu != null)
            {
                RegisterAdminMenuItems(topmenu);
            }
        }
    }
    else if (convar == g_cvAdminFlagDelete)
    {
        AdminFlag prevFlag = g_Config.adminFlagDelete;
        g_Config.adminFlagDelete = g_Config.ParseAdminFlagConVar(convar);

        if (prevFlag != g_Config.adminFlagDelete)
        {
            SyncCommandOverrides();
            TopMenu topmenu = GetAdminTopMenu();
            if (topmenu != null)
            {
                RegisterAdminMenuItems(topmenu);
            }
        }
    }
    else if (convar == g_cvOcclusionRadius)
    {
        g_Config.occlusionRadius = convar.FloatValue;
    }
    else if (convar == g_cvAssumeBanned)
    {
        g_Config.assumeBanned = convar.BoolValue;
    }
}

/**
 * Converts a string into a 3D float vector without mutating the caller's buffer.
 *
 * @param str     Input string containing three numeric coordinates.
 * @param vector  Output 3D float array (unmodified if parsing fails).
 * @return        True if three valid numeric coordinates were parsed, false otherwise.
 */
bool StringToVector(const char[] str, float vector[3])
{
    char cleanStr[LOCATION_MAXLENGTH];
    strcopy(cleanStr, sizeof(cleanStr), str);

    ReplaceString(cleanStr, sizeof(cleanStr), ",", " ", false);
    ReplaceString(cleanStr, sizeof(cleanStr), ";", " ", false);

    while (ReplaceString(cleanStr, sizeof(cleanStr), "  ", " ", false) > 0)
    {
    }

    TrimString(cleanStr);
    if (cleanStr[0] == '\0')
    {
        return false;
    }

    char t_str[3][LOCATION_MAXLENGTH];
    int count = ExplodeString(cleanStr, " ", t_str, sizeof(t_str), sizeof(t_str[]));
    if (count != 3)
    {
        return false;
    }

    float parsed[3];
    for (int i = 0; i < 3; i++)
    {
        int tokenLen = strlen(t_str[i]);
        if (tokenLen == 0 || StringToFloatEx(t_str[i], parsed[i]) != tokenLen)
        {
            return false;
        }
    }

    vector[0] = parsed[0];
    vector[1] = parsed[1];
    vector[2] = parsed[2];
    return true;
}

/* ============================================================================
 * Admin & Console Commands
 * ============================================================================ */

/**
 * Synchronizes RegAdminCmd flag overrides with the parsed flag ConVars so
 * sm_help and RegAdminCmd reflect sm_bannedsprays_adminflag_* without clobbering
 * explicit entries in admin_overrides.cfg.
 */
void SyncCommandOverrides()
{
    int existingFlags;
    if (!GetCommandOverride(CMD_BANSPRAY, Override_Command, existingFlags))
    {
        AddCommandOverride(CMD_BANSPRAY, Override_Command, FlagToBit(g_Config.adminFlagBan));
    }
    if (!GetCommandOverride(CMD_UNBANSPRAY, Override_Command, existingFlags))
    {
        AddCommandOverride(CMD_UNBANSPRAY, Override_Command, FlagToBit(g_Config.adminFlagBan));
    }
    if (!GetCommandOverride(CMD_BANSPRAYID, Override_Command, existingFlags))
    {
        AddCommandOverride(CMD_BANSPRAYID, Override_Command, FlagToBit(g_Config.adminFlagBan));
    }
    if (!GetCommandOverride(CMD_DELETESPRAY, Override_Command, existingFlags))
    {
        AddCommandOverride(CMD_DELETESPRAY, Override_Command, FlagToBit(g_Config.adminFlagDelete));
    }
}

/**
 * Validates whether the caller (including server console when client == 0)
 * holds permission to execute the command, respecting admin_overrides.cfg.
 *
 * @param client        Client index executing the command (0 for server console).
 * @param command       Command name string (e.g. "sm_banspray").
 * @param requiredFlag  Default AdminFlag required if no command override exists.
 * @return              True if authorized, false otherwise (replies on denial).
 */
bool CanUseAdminSprayCommand(int client, const char[] command, AdminFlag requiredFlag)
{
    if (client == 0)
    {
        return true;
    }

    if (!IsValidClient(client))
    {
        return false;
    }

    if (!CheckCommandAccess(client, command, FlagToBit(requiredFlag)))
    {
        ReplyToCommand(client, "You do not have permission to use this command");
        return false;
    }

    return true;
}

/**
 * Callback for the sm_banspray admin command.
 *
 * @param client   Client index executing the command (0 for server console).
 * @param argc     Number of command arguments passed.
 * @return         Plugin_Handled to suppress further command processing.
 */
public Action OnCmdBanSpray(int client, int argc)
{
    if (!CanUseAdminSprayCommand(client, CMD_BANSPRAY, g_Config.adminFlagBan))
    {
        return Plugin_Handled;
    }

    if (argc < 1)
    {
        if (client == 0)
        {
            ReplyToCommand(client, "Usage: sm_banspray <player>");
            return Plugin_Handled;
        }

        CreateBanSprayMenu(client);
        return Plugin_Handled;
    }

    char target_name[MAX_NAME_LENGTH];
    target_name[0] = '\0';

    GetCmdArg(1, target_name, sizeof(target_name));

    int target = FindTarget(client, target_name, true, true);
    if (IsValidClient(target))
    {
        g_Clients[target].Ban(client, g_Config.autoRemove, g_Config.deleteLoc, g_Cookie, g_RegexSteam64);
    }

    return Plugin_Handled;
}

/**
 * Callback for the sm_banspray_steamid admin command.
 *
 * @param client   Client index executing the command (0 for server console).
 * @param argc     Number of command arguments passed.
 * @return         Plugin_Handled to suppress further command processing.
 */
public Action OnCmdBanSpraySteamID(int client, int argc)
{
    if (!CanUseAdminSprayCommand(client, CMD_BANSPRAYID, g_Config.adminFlagBan))
    {
        return Plugin_Handled;
    }

    if (argc < 2)
    {
        ReplyToCommand(client, "Usage: sm_banspray_steamid <SteamID64> <allowed | banned>");
        return Plugin_Handled;
    }

    char steamid[STEAMID64_LENGTH];
    GetCmdArg(1, steamid, sizeof(steamid));
    TrimString(steamid);

    // Guard against null regex handle before matching SteamID64 input.
    if (g_RegexSteam64 == null || g_RegexSteam64.Match(steamid) <= 0)
    {
        ReplyToCommand(client, "Invalid SteamID '%s': Expected SteamID64", steamid);
        return Plugin_Handled;
    }

    char value[9];
    GetCmdArg(2, value, sizeof(value));
    TrimString(value);

    bool isBan;
    if (StrEqual(value, "banned", false))
    {
        isBan = true;
    }
    else if (StrEqual(value, "allowed", false))
    {
        isBan = false;
    }
    else
    {
        ReplyToCommand(client, "Invalid ban status: Expected allowed or banned");
        return Plugin_Handled;
    }

    int onlineTarget = FindClientBySteamID64(steamid);
    if (onlineTarget > 0)
    {
        if (client != 0 && !CanUserTarget(client, onlineTarget))
        {
            ReplyToCommand(client, "[Banned Sprays] %t", "Unable to target");
            return Plugin_Handled;
        }

        if (!isBan && onlineTarget == client && !CanSelfUnbanSpray(client))
        {
            ReplyToCommand(client, "[Banned Sprays] You cannot unban your own sprays.");
            return Plugin_Handled;
        }

        if (isBan)
        {
            g_Clients[onlineTarget].Ban(client, g_Config.autoRemove, g_Config.deleteLoc, g_Cookie, g_RegexSteam64);
        }
        else
        {
            g_Clients[onlineTarget].Unban(client, g_Cookie, g_RegexSteam64);
        }

        return Plugin_Handled;
    }

    if (client != 0 && !isBan && !CanSelfUnbanSpray(client))
    {
        // Fail closed if the caller's own SteamID64 cannot be verified (e.g., during a Steam auth outage)
        // so a non-root admin cannot unban their own SteamID64 while unauthenticated.
        if (!g_Clients[client].CacheAuth(g_RegexSteam64))
        {
            ReplyToCommand(client, "[Banned Sprays] Unable to verify your SteamID64; offline unban denied.");
            return Plugin_Handled;
        }

        if (StrEqual(g_Clients[client].auth64, steamid))
        {
            ReplyToCommand(client, "[Banned Sprays] You cannot unban your own sprays.");
            return Plugin_Handled;
        }
    }

    if (isBan)
    {
        g_Cookie.SetByAuthId(steamid, COOKIE_VALUE_BANNED);
        ReplyToCommand(client, "[Banned Sprays] Banned sprays for offline SteamID64 '%s'.", steamid);
        LogAction(client, -1, "Set spray ban value for [%s] to banned", steamid);
    }
    else
    {
        g_Cookie.SetByAuthId(steamid, COOKIE_VALUE_ALLOWED);
        ReplyToCommand(client, "[Banned Sprays] Allowed sprays for offline SteamID64 '%s'.", steamid);
        LogAction(client, -1, "Set spray ban value for [%s] to allowed", steamid);
    }

    return Plugin_Handled;
}

/**
 * Callback for the sm_unbanspray admin command.
 *
 * @param client   Client index executing the command (0 for server console).
 * @param argc     Number of command arguments passed.
 * @return         Plugin_Handled to suppress further command processing.
 */
public Action OnCmdUnbanSpray(int client, int argc)
{
    if (!CanUseAdminSprayCommand(client, CMD_UNBANSPRAY, g_Config.adminFlagBan))
    {
        return Plugin_Handled;
    }

    if (argc < 1)
    {
        if (client == 0)
        {
            ReplyToCommand(client, "Usage: sm_unbanspray <player>");
            return Plugin_Handled;
        }

        CreateUnbanSprayMenu(client);
        return Plugin_Handled;
    }

    char target_name[MAX_NAME_LENGTH];
    GetCmdArg(1, target_name, sizeof(target_name));

    int target = FindTarget(client, target_name, true, true);
    if (IsValidClient(target))
    {
        if (target == client && !CanSelfUnbanSpray(client))
        {
            ReplyToCommand(client, "[Banned Sprays] You cannot unban your own sprays.");
            return Plugin_Handled;
        }

        g_Clients[target].Unban(client, g_Cookie, g_RegexSteam64);
    }

    return Plugin_Handled;
}

/**
 * Callback for the sm_deletespray admin command.
 *
 * @param client   Client index executing the command (0 for server console).
 * @param argc     Number of command arguments passed.
 * @return         Plugin_Handled to suppress further command processing.
 */
public Action OnCmdDeleteSpray(int client, int argc)
{
    if (!CanUseAdminSprayCommand(client, CMD_DELETESPRAY, g_Config.adminFlagDelete))
    {
        return Plugin_Handled;
    }

    switch (argc)
    {
        case 0:
        {
            if (client == 0)
            {
                ReplyToCommand(client, "Usage: sm_deletespray <player>");
                return Plugin_Handled;
            }

            int target;
            if (GetTargetedSpray(client, target))
            {
                // Enforce admin immunity on crosshair deletion to match FindTarget() behavior.
                if (!CanUserTarget(client, target))
                {
                    ReplyToCommand(client, "[Banned Sprays] %t", "Unable to target");
                    return Plugin_Handled;
                }

                g_Clients[target].DeleteSpray(client, g_Config.deleteLoc);
            }
        }

        case 1:
        {
            char name[MAX_NAME_LENGTH];
            GetCmdArg(1, name, sizeof(name));

            int target = FindTarget(client, name, true, true);
            if (IsValidClient(target))
            {
                g_Clients[target].DeleteSpray(client, g_Config.deleteLoc);
            }
        }

        default:
        {
            ReplyToCommand(client, "%t", "Delete Spray Usage");
        }
    }

    return Plugin_Handled;
}

/**
 * Callback for the user sm_spray (!spray / /spray) command.
 *
 * @param client   Client index executing the command.
 * @param argc     Number of command arguments passed.
 * @return         Plugin_Handled to suppress further command processing.
 */
public Action OnUserCmdSpray(int client, int argc)
{
    if (client == 0)
    {
        ReplyToCommand(client, "This command can only be used in-game.");
        return Plugin_Handled;
    }

    if (!IsValidClient(client))
    {
        return Plugin_Handled;
    }

    DisplaySpray(client);
    return Plugin_Handled;
}

/* ============================================================================
 * TempEnt Hooks
 * ============================================================================ */

/**
 * Intercepts a player trying to spray a decal.
 *
 * @param te_name     TempEnt name ("Player Decal").
 * @param Players     Array of recipient client indices.
 * @param numClients  Number of clients in the recipient array.
 * @param delay       Delay in seconds before transmission.
 * @return            Plugin_Handled to block the spray, Plugin_Continue to allow it.
 */
public Action OnTempEntPlayerDecal(const char[] te_name, const int[] Players, int numClients, float delay)
{
    int client = TE_ReadNum("m_nPlayer");
    if (!IsValidClient(client))
    {
        LogMessage("Invalid client index in Player Decal TE");
        return Plugin_Continue;
    }

    if (g_Clients[client].IsBanned(g_Config.assumeBanned))
    {
        PrintHintText(client, "%t", "Cant Spray");
        return Plugin_Handled;
    }

    float location[3];
    TE_ReadVector("m_vecOrigin", location);

    if (g_Config.occlusionRadius > 0.0)
    {
        // Compare squared distances to avoid per-player SquareRoot() calls on every spray attempt.
        float maxDistSq = g_Config.occlusionRadius * g_Config.occlusionRadius;
        for (int other = 1; other <= MaxClients; other++)
        {
            if (other == client || !IsClientInGame(other) || !g_Clients[other].hasSprayed)
            {
                continue;
            }

            float distanceSq = GetVectorDistance(location, g_Clients[other].location, true);
            if (distanceSq <= maxDistSq)
            {
                PrintHintText(client, "%t", "Too Close");
                return Plugin_Handled;
            }
        }
    }

    g_Clients[client].hasSprayed  = true;
    g_Clients[client].location[0] = location[0];
    g_Clients[client].location[1] = location[1];
    g_Clients[client].location[2] = location[2];
    g_Clients[client].timestamp   = GetGameTime();
    return Plugin_Continue;
}

/* ============================================================================
 * Spray Actions & Targeting Helpers
 * ============================================================================ */

/**
 * Shows the owner and age of the spray that the client is currently looking at.
 *
 * @param client  Client index inspecting the spray.
 */
void DisplaySpray(int client)
{
    int target;
    if (GetTargetedSpray(client, target))
    {
        char name[MAX_NAME_LENGTH];
        if (!GetClientName(target, name, sizeof(name)))
        {
            strcopy(name, sizeof(name), "UNKNOWN");
        }

        g_Clients[target].CacheAuth(g_RegexSteam64);
        char steamid[STEAMID64_LENGTH];
        if (g_Clients[target].auth64[0] != '\0')
        {
            strcopy(steamid, sizeof(steamid), g_Clients[target].auth64);
        }
        else
        {
            strcopy(steamid, sizeof(steamid), "UNKNOWN");
        }

        float duration = GetGameTime() - g_Clients[target].timestamp;
        PrintHintText(client, "%t", "Sprayed By hint", name, steamid, duration);
    }
}

/**
 * Searches connected human players for a matching 64-bit SteamID.
 *
 * @param steamid  17-digit SteamID64 string to match.
 * @return         Matching client index, or -1 if not currently connected.
 */
int FindClientBySteamID64(const char[] steamid)
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientConnected(i) || IsFakeClient(i))
        {
            continue;
        }

        g_Clients[i].CacheAuth(g_RegexSteam64);
        if (StrEqual(g_Clients[i].auth64, steamid))
        {
            return i;
        }
    }

    return -1;
}

/**
 * Ensures that the client index is within valid bounds, connected, in-game,
 * and not a bot, replay, or SourceTV client.
 *
 * @param client  Client index to validate.
 * @return        True if the client is a valid human player in-game.
 */
bool IsValidClient(int client)
{
    return (0 < client && client <= MaxClients &&
        IsClientConnected(client) &&
        IsClientInGame(client) &&
        !IsClientReplay(client) &&
        !IsClientSourceTV(client) &&
        !IsFakeClient(client));
}

/**
 * Determines the owner of the nearest spray to the user's crosshair.
 *
 * @param client  Client index performing the lookup.
 * @param target  Output owner client index if found.
 * @return        True if a spray was found within targeting radius.
 */
bool GetTargetedSpray(int client, int &target)
{
    float maxDistSq = g_Config.targetingRadius * g_Config.targetingRadius;
    if (maxDistSq <= 0.0)
    {
        return false;
    }

    // Short-circuit before running an engine trace ray if no active sprays exist on the map.
    bool hasAnySpray = false;
    for (int other = 1; other <= MaxClients; other++)
    {
        if (IsValidClient(other) && g_Clients[other].hasSprayed)
        {
            hasAnySpray = true;
            break;
        }
    }

    if (!hasAnySpray)
    {
        return false;
    }

    float location[3];
    if (!GetPlayerAimPosition(client, location))
    {
        return false;
    }

    // Compare squared distances to avoid per-player SquareRoot() calls during spray lookup.
    float bestSq    = maxDistSq;
    for (int other = 1; other <= MaxClients; other++)
    {
        if (!IsValidClient(other) || !g_Clients[other].hasSprayed)
        {
            continue;
        }

        float distanceSq = GetVectorDistance(location, g_Clients[other].location, true);
        if (distanceSq < bestSq)
        {
            bestSq = distanceSq;
            target = other;
        }
    }

    return bestSq < maxDistSq;
}

/**
 * Performs a raycast to find the world position under a client's crosshair.
 *
 * @param client  Client index.
 * @param vecPos  Output 3D world coordinates of the trace hit.
 * @return        True if the raycast hit a valid surface.
 */
bool GetPlayerAimPosition(int client, float vecPos[3])
{
    if (!IsValidClient(client))
    {
        return false;
    }

    float vecAngles[3];
    float vecOrigin[3];

    GetClientEyePosition(client, vecOrigin);
    GetClientEyeAngles(client, vecAngles);

    Handle trace = TR_TraceRayFilterEx(vecOrigin, vecAngles, MASK_SHOT, RayType_Infinite, TraceEntityFilterPlayer);

    if (TR_DidHit(trace))
    {
        TR_GetEndPosition(vecPos, trace);
        delete trace;
        return true;
    }

    delete trace;
    return false;
}

/**
 * Filters out player entities during raycasts.
 *
 * @param entity        Entity index hit by the trace ray.
 * @param contentsMask  Contents mask flags used for the trace.
 * @return              True if the entity is a non-player world/brush entity, false otherwise.
 */
bool TraceEntityFilterPlayer(int entity, int contentsMask)
{
    return entity > MaxClients;
}

/* ============================================================================
 * User Settings & Admin Menus
 * ============================================================================ */

/**
 * Creates the !settings cookie menu entry for spray permission status.
 *
 * @param client  Client index opening the settings menu.
 * @param action  CookieMenuAction being performed.
 * @param info    Optional data passed when registering the cookie menu item.
 * @param buffer  Output display string buffer when action is DisplayOption.
 * @param maxlen  Maximum length of the output display buffer.
 */
void UserSettingsMenu(int client, CookieMenuAction action, any info, char[] buffer, int maxlen)
{
    switch (action)
    {
        case CookieMenuAction_DisplayOption:
        {
            FormatEx(buffer, maxlen, "%t", "Display");
        }

        case CookieMenuAction_SelectOption:
        {
            SetGlobalTransTarget(client);

            Menu menu = new Menu(OnUserSettingsMenuEvent);

            char msg[128];
            menu.SetTitle("%t", "Status");

            if (g_Clients[client].IsBanned(g_Config.assumeBanned))
            {
                FormatEx(msg, sizeof(msg), "%t", "You are banned");
                menu.AddItem("banned-spray", msg, ITEMDRAW_DISABLED);
            }
            else
            {
                FormatEx(msg, sizeof(msg), "%t", "You are not banned");
                menu.AddItem("banned-spray", msg, ITEMDRAW_DISABLED);
            }

            menu.ExitBackButton = true;
            menu.ExitButton     = true;
            menu.Display(client, 15);
        }
    }
}

/**
 * Handles events for the !settings spray permission submenu.
 *
 * @param menu    Menu handle triggering the event.
 * @param action  MenuAction being performed.
 * @param param1  Client index interacting with the menu.
 * @param param2  Selected item position or cancel reason.
 */
void OnUserSettingsMenuEvent(Menu menu, MenuAction action, int param1, int param2)
{
    switch (action)
    {
        case MenuAction_Cancel:
        {
            if (param2 == MenuCancel_ExitBack)
            {
                ShowCookieMenu(param1);
            }
        }

        case MenuAction_End:
        {
            delete menu;
        }
    }
}

/**
 * Removes any registered spray management items from the admin TopMenu and
 * resets their cached TopMenuObject handles.
 *
 * @param topmenu  Active admin TopMenu instance.
 */
void RemoveAdminMenuItems(TopMenu topmenu)
{
    if (g_TopMenuDelete != INVALID_TOPMENUOBJECT)
    {
        topmenu.Remove(g_TopMenuDelete);
        g_TopMenuDelete = INVALID_TOPMENUOBJECT;
    }

    if (g_TopMenuBan != INVALID_TOPMENUOBJECT)
    {
        topmenu.Remove(g_TopMenuBan);
        g_TopMenuBan = INVALID_TOPMENUOBJECT;
    }

    if (g_TopMenuUnban != INVALID_TOPMENUOBJECT)
    {
        topmenu.Remove(g_TopMenuUnban);
        g_TopMenuUnban = INVALID_TOPMENUOBJECT;
    }
}

/**
 * Registers or rebuilds the spray management items under Player Commands using
 * the latest parsed admin flags.
 *
 * @param topmenu  Active admin TopMenu instance.
 */
void RegisterAdminMenuItems(TopMenu topmenu)
{
    TopMenuObject playercmds = topmenu.FindCategory(ADMINMENU_PLAYERCOMMANDS);
    if (playercmds == INVALID_TOPMENUOBJECT)
    {
        return;
    }

    RemoveAdminMenuItems(topmenu);

    g_TopMenuDelete = topmenu.AddItem("ban-sprays-delete", OnAdminDeleteSprayMenu, playercmds, CMD_DELETESPRAY, g_Config.adminFlagDelete);
    if (g_TopMenuDelete == INVALID_TOPMENUOBJECT)
    {
        LogError("Failed to create admin menu item for %s", CMD_DELETESPRAY);
    }

    g_TopMenuBan = topmenu.AddItem("ban-sprays-ban", OnAdminBanSprayMenu, playercmds, CMD_BANSPRAY, g_Config.adminFlagBan);
    if (g_TopMenuBan == INVALID_TOPMENUOBJECT)
    {
        LogError("Failed to create admin menu item for %s", CMD_BANSPRAY);
    }

    g_TopMenuUnban = topmenu.AddItem("ban-sprays-unban", OnAdminUnbanSprayMenu, playercmds, CMD_UNBANSPRAY, g_Config.adminFlagBan);
    if (g_TopMenuUnban == INVALID_TOPMENUOBJECT)
    {
        LogError("Failed to create admin menu item for %s", CMD_UNBANSPRAY);
    }
}

/**
 * Adds the spray management items to the Player Commands admin menu category.
 *
 * @param topmenuHandle  Handle to the ready TopMenu instance.
 */
public void OnAdminMenuReady(Handle topmenuHandle)
{
    TopMenu topmenu = TopMenu.FromHandle(topmenuHandle);
    if (topmenu == null)
    {
        return;
    }

    g_Config.adminFlagBan    = g_Config.ParseAdminFlagConVar(g_cvAdminFlagBan);
    g_Config.adminFlagDelete = g_Config.ParseAdminFlagConVar(g_cvAdminFlagDelete);

    RegisterAdminMenuItems(topmenu);
}

/**
 * TopMenuHandler for deleting a spray under the admin's crosshair.
 *
 * @param topmenu  Active TopMenu instance.
 * @param action   TopMenuAction being performed.
 * @param topobj   TopMenuObject handle for this menu item.
 * @param admin    Admin client index interacting with the menu.
 * @param buffer   Output display string buffer when action is DisplayOption.
 * @param maxlen   Maximum length of the output display buffer.
 */
void OnAdminDeleteSprayMenu(TopMenu topmenu, TopMenuAction action, TopMenuObject topobj, int admin, char[] buffer, int maxlen)
{
    switch (action)
    {
        case TopMenuAction_DisplayOption:
        {
            SetGlobalTransTarget(admin);
            FormatEx(buffer, maxlen, "%t", "Menu Delete Spray");
        }

        case TopMenuAction_SelectOption:
        {
            if (!CanUseAdminSprayCommand(admin, CMD_DELETESPRAY, g_Config.adminFlagDelete))
            {
                return;
            }

            int target;
            if (GetTargetedSpray(admin, target))
            {
                // Enforce admin immunity on Admin Menu crosshair deletion to match GetMenuItemTarget().
                if (!CanUserTarget(admin, target))
                {
                    PrintToChat(admin, "[Banned Sprays] %t", "Unable to target");
                    return;
                }

                g_Clients[target].DeleteSpray(admin, g_Config.deleteLoc);
            }
        }
    }
}

/**
 * TopMenuHandler for opening the ban spray player menu.
 *
 * @param topmenu  Active TopMenu instance.
 * @param action   TopMenuAction being performed.
 * @param topobj   TopMenuObject handle for this menu item.
 * @param admin    Admin client index interacting with the menu.
 * @param buffer   Output display string buffer when action is DisplayOption.
 * @param maxlen   Maximum length of the output display buffer.
 */
void OnAdminBanSprayMenu(TopMenu topmenu, TopMenuAction action, TopMenuObject topobj, int admin, char[] buffer, int maxlen)
{
    switch (action)
    {
        case TopMenuAction_DisplayOption:
        {
            SetGlobalTransTarget(admin);
            FormatEx(buffer, maxlen, "%t", "Menu Ban Spray");
        }

        case TopMenuAction_SelectOption:
        {
            if (!CanUseAdminSprayCommand(admin, CMD_BANSPRAY, g_Config.adminFlagBan))
            {
                return;
            }

            CreateBanSprayMenu(admin);
        }
    }
}

/**
 * Creates a menu for selecting a player (or crosshair target) to spray-ban.
 *
 * @param admin  Admin client index viewing the menu.
 */
void CreateBanSprayMenu(int admin)
{
    SetGlobalTransTarget(admin);

    Menu menu = new Menu(OnBanSprayMenuEvent);
    menu.SetTitle("%t", "Menu Ban Spray");
    menu.ExitButton     = true;
    menu.ExitBackButton = true;

    char crosshairLabel[64];
    FormatEx(crosshairLabel, sizeof(crosshairLabel), "%t", "Menu Crosshair");
    menu.AddItem(":crosshair:", crosshairLabel, ITEMDRAW_DEFAULT);

    menu.AddItem("", "", ITEMDRAW_SPACER);
    AddMenuItemTargets(menu, admin, false);

    menu.Display(admin, MENU_TIME_FOREVER);
}

/**
 * MenuHandler for the ban spray player selection menu.
 *
 * @param menu    Menu handle triggering the event.
 * @param action  MenuAction being performed.
 * @param admin   Admin client index interacting with the menu.
 * @param param2  Selected item index or cancel reason.
 */
void OnBanSprayMenuEvent(Menu menu, MenuAction action, int admin, int param2)
{
    switch (action)
    {
        case MenuAction_Select:
        {
            int target;
            if (GetMenuItemTarget(menu, param2, admin, target))
            {
                g_Clients[target].Ban(admin, g_Config.autoRemove, g_Config.deleteLoc, g_Cookie, g_RegexSteam64);
            }
        }

        case MenuAction_Cancel:
        {
            if (param2 == MenuCancel_ExitBack)
            {
                TopMenu topmenu = GetAdminTopMenu();
                if (topmenu != null)
                {
                    topmenu.Display(admin, TopMenuPosition_LastCategory);
                }
            }
        }

        case MenuAction_End:
        {
            delete menu;
        }
    }
}

/**
 * TopMenuHandler for opening the unban spray player menu.
 *
 * @param topmenu  Active TopMenu instance.
 * @param action   TopMenuAction being performed.
 * @param topobj   TopMenuObject handle for this menu item.
 * @param admin    Admin client index interacting with the menu.
 * @param buffer   Output display string buffer when action is DisplayOption.
 * @param maxlen   Maximum length of the output display buffer.
 */
void OnAdminUnbanSprayMenu(TopMenu topmenu, TopMenuAction action, TopMenuObject topobj, int admin, char[] buffer, int maxlen)
{
    switch (action)
    {
        case TopMenuAction_DisplayOption:
        {
            SetGlobalTransTarget(admin);
            FormatEx(buffer, maxlen, "%t", "Menu Unban Spray");
        }

        case TopMenuAction_SelectOption:
        {
            if (!CanUseAdminSprayCommand(admin, CMD_UNBANSPRAY, g_Config.adminFlagBan))
            {
                return;
            }

            CreateUnbanSprayMenu(admin);
        }
    }
}

/**
 * Creates a menu for selecting a currently banned player to unban.
 *
 * @param admin  Admin client index viewing the menu.
 */
void CreateUnbanSprayMenu(int admin)
{
    SetGlobalTransTarget(admin);

    Menu menu = new Menu(OnUnbanSprayMenuEvent);
    menu.SetTitle("%t", "Menu Unban Spray");
    menu.ExitButton     = true;
    menu.ExitBackButton = true;

    AddMenuItemTargets(menu, admin, true);

    menu.Display(admin, MENU_TIME_FOREVER);
}

/**
 * MenuHandler for the unban spray player selection menu.
 *
 * @param menu    Menu handle triggering the event.
 * @param action  MenuAction being performed.
 * @param admin   Admin client index interacting with the menu.
 * @param param2  Selected item index or cancel reason.
 */
void OnUnbanSprayMenuEvent(Menu menu, MenuAction action, int admin, int param2)
{
    switch (action)
    {
        case MenuAction_Select:
        {
            int target;
            if (GetMenuItemTarget(menu, param2, admin, target))
            {
                // Re-verify self-unban permission at selection time in case flags changed while the menu was open.
                if (target == admin && !CanSelfUnbanSpray(admin))
                {
                    PrintToChat(admin, "[Banned Sprays] You cannot unban your own sprays.");
                    return;
                }

                g_Clients[target].Unban(admin, g_Cookie, g_RegexSteam64);
            }
        }

        case MenuAction_Cancel:
        {
            if (param2 == MenuCancel_ExitBack)
            {
                TopMenu topmenu = GetAdminTopMenu();
                if (topmenu != null)
                {
                    topmenu.Display(admin, TopMenuPosition_LastCategory);
                }
            }
        }

        case MenuAction_End:
        {
            delete menu;
        }
    }
}

/**
 * Populates a menu with players targetable by `admin` whose ban status matches `banned`.
 *
 * @param menu    Menu handle to populate.
 * @param admin   Admin client index performing the targeting check.
 * @param banned  True to list currently banned players, false to list allowed players.
 */
void AddMenuItemTargets(Menu menu, int admin, bool banned)
{
    for (int client = 1; client <= MaxClients; client++)
    {
        if (banned && client == admin && !CanSelfUnbanSpray(admin))
        {
            continue;
        }

        if (IsValidClient(client) &&
            CanUserTarget(admin, client) &&
            g_Clients[client].IsBanned(g_Config.assumeBanned) == banned)
        {
            char name[MAX_NAME_LENGTH];
            GetClientName(client, name, sizeof(name));

            char userid[STEAMID64_LENGTH];
            IntToString(GetClientUserId(client), userid, sizeof(userid));

            menu.AddItem(userid, name, ITEMDRAW_DEFAULT);
        }
    }
}

/**
 * Resolves a targeted player from a selected menu item.
 *
 * @param menu    Menu handle containing the selected item.
 * @param item    Selected menu item index.
 * @param admin   Admin client index making the selection.
 * @param target  Output resolved target client index.
 * @return        True if a valid targetable player was resolved, false otherwise.
 */
bool GetMenuItemTarget(Menu menu, int item, int admin, int &target)
{
    char info[STEAMID64_LENGTH];
    menu.GetItem(item, info, sizeof(info));

    if (StrEqual(info, ":crosshair:"))
    {
        if (!GetTargetedSpray(admin, target))
        {
            PrintHintText(admin, "%t", "No Targeted Spray");
            return false;
        }

        if (!CanUserTarget(admin, target))
        {
            PrintToChat(admin, "[Banned Sprays] %t", "Unable to target");
            return false;
        }
    }
    else
    {
        target = GetClientOfUserId(StringToInt(info));
        if (!IsValidClient(target))
        {
            PrintHintText(admin, "%t", "Invalid Client");
            return false;
        }

        if (!CanUserTarget(admin, target))
        {
            PrintToChat(admin, "[Banned Sprays] %t", "Unable to target");
            return false;
        }
    }

    return true;
}

/**
 * Checks whether the caller is permitted to lift their own spray ban
 * (restricted to server console or root 'z' admins).
 *
 * @param client  Client index executing the unban (0 for server console).
 * @return        True if self-unbanning is allowed, false otherwise.
 */
bool CanSelfUnbanSpray(int client)
{
    if (client == 0)
    {
        return true;
    }

    AdminId admin = GetUserAdmin(client);
    // Guard against INVALID_ADMIN_ID so non-admins never trigger a SourceMod handle exception.
    if (admin == INVALID_ADMIN_ID)
    {
        return false;
    }

    return admin.HasFlag(Admin_Root, Access_Effective);
}
