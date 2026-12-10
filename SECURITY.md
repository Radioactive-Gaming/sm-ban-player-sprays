# Security Policy

## Supported Versions

Only the latest release of **Banned Sprays (`sm-ban-player-sprays`)** receives active security updates and bug fixes.

| Version | Supported          |
| ------- | ------------------ |
| 1.1.x   | :white_check_mark: |
| < 1.1.0 | :x:                |

---

## Reporting a Vulnerability

**Please do not report security vulnerabilities through public GitHub issues, discussions, or pull requests.**

If you discover a potential security issue (such as permission/override bypasses, self-unban or immunity bypasses, cookie persistence races, TempEnt spoofing, or denial-of-service vectors), please report it privately using one of the following methods:

1. **GitHub Private Vulnerability Reporting (Preferred):**
   * Navigate to the [**Security** tab of this repository](https://github.com/Radioactive-Gaming/sm-ban-player-sprays/).
   * Click **Report a vulnerability** to open a private security advisory with the maintainers.
2. **Direct Maintainer Contact:**
   * If private vulnerability reporting is unavailable, reach out directly to the repository maintainers via GitHub or AlliedModders before disclosing any details publicly.

### What to Include in Your Report
To help us investigate and resolve the issue quickly, please include:
* **Plugin Version & SourceMod Version** (e.g., `sm-ban-player-sprays v1.1.0` on SourceMod `1.12.X`).
* **Game / Server Environment** (e.g., Team Fortress 2 on Debian 13.8).
* **Description of the Vulnerability** and its potential impact.
* **Step-by-Step Reproduction Instructions** or proof-of-concept configuration/commands.
* **Suggested Mitigation or Patch** (if available).

---

## Response & Disclosure Timeline

* **Acknowledgment:** We aim to acknowledge receipt of your report within **48 hours**.
* **Investigation & Patching:** We will work to validate the issue, develop a fix, and test it on a live server environment.
* **Coordinated Disclosure:** Once a patched release is published, we will credit you in the security advisory and release notes (unless you prefer to remain anonymous).

---

## Security Scope & Design Assumptions

When evaluating potential issues, please keep the following server trust boundaries in mind:
* **Trusted Administrators:** Server operators with RCON access (`client == 0`) or `ADMFLAG_ROOT` (`z`) are considered trusted administrators.
* **Untrusted Players & Delegated Staff:** Connected game clients are treated as untrusted input sources (including chat/command arguments and pre-validation SteamIDs). Delegated admins with ban/delete flags (`sm_bannedsprays_adminflag_ban` / `sm_bannedsprays_adminflag_delete`) are constrained by SourceMod immunity (`CanUserTarget`), `admin_overrides.cfg` (`CheckCommandAccess`), and root-only self-unban restrictions.
* **Cookie & Config Integrity:** Spray ban state is stored in a protected `ClientPrefs` cookie (`CookieAccess_Protected`), and invalid admin flag ConVars fail closed to `Admin_Root` (`z`) rather than unloading the plugin.
