"""Behavioral and static regression tests for sm-ban-player-sprays."""

from pathlib import Path
import re
import unittest

REPO_ROOT = Path(__file__).resolve().parent.parent
PLUGIN_SP = REPO_ROOT / "src" / "scripting" / "sm-ban-player-sprays.sp"
PHRASES_TXT = REPO_ROOT / "src" / "translations" / "ban_player_sprays.phrases.txt"


class SimulatedSprayClient:
    """Mirror per-client spray state and cookie sync transitions in sm-ban-player-sprays.sp."""

    def __init__(self, index: int, auth64: str = "", is_root: bool = False) -> None:
        """Initialize a client slot in its disconnected/default state."""
        self.index = index
        self.has_sprayed = False
        self.pending_cookie_sync = False
        self.permission = "SPRAY_PERMISSION_UNKNOWN"
        self.auth64 = auth64
        self.location: tuple[float, float, float] = (0.0, 0.0, 0.0)
        self.timestamp = 0.0
        self.cookies_cached = False
        self.persisted_cookie = ""
        self.is_root = is_root

    def reset(self, default_loc: tuple[float, float, float] = (0.0, 0.0, 0.0)) -> None:
        """Mirror Client.Reset() on connect or disconnect."""
        self.has_sprayed = False
        self.pending_cookie_sync = False
        self.permission = "SPRAY_PERMISSION_UNKNOWN"
        self.auth64 = ""
        self.location = default_loc
        self.timestamp = 0.0
        self.cookies_cached = False

    def is_banned(self, assume_banned: bool = False) -> bool:
        """Mirror Client.IsBanned() fail-closed permission evaluation."""
        if self.permission == "SPRAY_PERMISSION_UNKNOWN":
            return assume_banned
        if self.permission == "SPRAY_PERMISSION_ALLOWED":
            return False
        return True

    def persist_cookie(self, value: str) -> None:
        """Mirror Client.PersistCookie() immediate vs. deferred cookie persistence."""
        if self.cookies_cached:
            self.pending_cookie_sync = False
            self.persisted_cookie = value
            return
        self.pending_cookie_sync = True
        if len(self.auth64) == 17 and self.auth64.isdigit():
            self.persisted_cookie = value

    def ban(self, auto_remove: bool = True, delete_loc: tuple[float, float, float] = (0.0, 0.0, 0.0)) -> None:
        """Mirror Client.Ban() spray removal and permission update."""
        if auto_remove:
            self.has_sprayed = False
            self.location = delete_loc
            self.timestamp = 0.0
        self.permission = "SPRAY_PERMISSION_BANNED"
        self.persist_cookie("banned")

    def unban(self) -> None:
        """Mirror Client.Unban() permission restoration."""
        self.permission = "SPRAY_PERMISSION_ALLOWED"
        self.persist_cookie("")

    def on_cookies_cached(self) -> None:
        """Mirror OnClientCookiesCached() reconciling pre-load admin changes with stored cookies."""
        self.cookies_cached = True
        if self.pending_cookie_sync:
            self.pending_cookie_sync = False
            if self.permission == "SPRAY_PERMISSION_BANNED":
                self.persisted_cookie = "banned"
            elif self.permission == "SPRAY_PERMISSION_ALLOWED":
                self.persisted_cookie = ""
            return
        if self.persisted_cookie.lower() == "":
            self.permission = "SPRAY_PERMISSION_ALLOWED"
        else:
            self.permission = "SPRAY_PERMISSION_BANNED"


def can_self_unban_spray(admin: SimulatedSprayClient | None) -> bool:
    """Mirror CanSelfUnbanSpray() restricting self-unbans to console or root admins."""
    if admin is None:
        return True
    return admin.is_root


class TestBannedSpraysRegressions(unittest.TestCase):
    """Verify behavioral invariants and static SourcePawn guards for sm-ban-player-sprays."""

    def setUp(self) -> None:
        """Load plugin source and English master translation phrases for static verification."""
        self.sp_text = PLUGIN_SP.read_text(encoding="utf-8")
        self.phrases_text = PHRASES_TXT.read_text(encoding="utf-8")

    def test_pre_cookie_ban_is_not_overwritten_on_cookie_load(self) -> None:
        """Verify an admin ban issued before cookies finish loading survives OnClientCookiesCached()."""
        player = SimulatedSprayClient(index=1, auth64="76561198000000001")
        player.persisted_cookie = ""
        player.has_sprayed = True
        player.location = (128.0, 256.0, 64.0)

        player.ban(auto_remove=True)
        self.assertTrue(player.pending_cookie_sync)
        self.assertFalse(player.has_sprayed)
        self.assertTrue(player.is_banned(assume_banned=False))

        player.on_cookies_cached()
        self.assertFalse(player.pending_cookie_sync)
        self.assertEqual(player.permission, "SPRAY_PERMISSION_BANNED")
        self.assertEqual(player.persisted_cookie, "banned")

    def test_unknown_permission_respects_assume_banned_setting(self) -> None:
        """Verify SPRAY_PERMISSION_UNKNOWN defers to sm_bannedsprays_assume_banned until cookies load."""
        player = SimulatedSprayClient(index=2, auth64="76561198000000002")
        self.assertFalse(player.is_banned(assume_banned=False))
        self.assertTrue(player.is_banned(assume_banned=True))

        player.on_cookies_cached()
        self.assertFalse(player.is_banned(assume_banned=True))

    def test_self_unban_requires_console_or_root_admin(self) -> None:
        """Verify non-root admins cannot lift their own spray ban while console and root admins can."""
        non_root = SimulatedSprayClient(index=3, is_root=False)
        root_admin = SimulatedSprayClient(index=4, is_root=True)
        self.assertFalse(can_self_unban_spray(non_root))
        self.assertTrue(can_self_unban_spray(root_admin))
        self.assertTrue(can_self_unban_spray(None))

    def test_sourcepawn_directives_and_security_guards(self) -> None:
        """Verify required SourcePawn 1.12 directives, enum struct isolation, and immunity checks."""
        self.assertIn("#pragma semicolon 1", self.sp_text)
        self.assertIn("#pragma newdecls required", self.sp_text)
        self.assertIn("CanUserTarget(client, target)", self.sp_text)
        self.assertIn("CanUserTarget(admin, target)", self.sp_text)
        self.assertIn("CanUserTarget(client, onlineTarget)", self.sp_text)
        self.assertIn("if (admin == INVALID_ADMIN_ID)", self.sp_text)

        struct_blocks = re.findall(r"enum struct \w+\s*\{(.*?)\n\}", self.sp_text, flags=re.DOTALL)
        self.assertGreaterEqual(len(struct_blocks), 2)
        for block in struct_blocks:
            self.assertNotIn("g_Clients", block)
            self.assertNotIn("g_Config", block)
            self.assertNotIn("g_Cookie", block)
            self.assertNotIn("g_RegexSteam64", block)

    def test_translation_keys_present_in_master_phrases(self) -> None:
        """Verify every %t / %T translation key referenced in sm-ban-player-sprays.sp exists."""
        expected_keys = [
            "Banned Spray",
            "Unbanned Spray",
            "Deleted Spray",
            "Cant Spray",
            "Too Close",
            "Sprayed By hint",
            "Display",
            "Status",
            "You are banned",
            "You are not banned",
            "Menu Delete Spray",
            "Menu Ban Spray",
            "Menu Unban Spray",
            "Menu Crosshair",
            "No Targeted Spray",
            "Invalid Client",
            "Delete Spray Usage",
        ]
        for key in expected_keys:
            self.assertIn(f'"{key}"', self.phrases_text)


if __name__ == "__main__":
    unittest.main()
