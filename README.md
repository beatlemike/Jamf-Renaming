<img src="Name%20Computer%20Icon.png" alt="Name Computer" width="128">

# Rename Scripts
![platform][platform-Jamf-shield] ![language][language-zshell-shield] ![api][api-Jamf Pro-shield]

**macOS** scripts for use in **Jamf** that rename a Mac computer from its Jamf Pro inventory record (AD computer account or asset tag), then push the new name back to Jamf and run a recon.

---

## Overview

| Script | AD Computer Account | Asset Tag | ASI "A" Prefix | OAuth Client | Basic Auth |
|--------|---------------------|-----------|----------------|--------------|------------|
| [Rename via AD](Rename%20via%20AD.zsh) | ✅ | ❌ | ❌ | ✅ | ❌ |
| [Rename via Asset Tag](Rename%20via%20Asset%20Tag.zsh) | ❌ | ✅ | ✅ | ❌ | ✅ |

---

## Table of Contents

- [What It Does](#what-it-does)
- [Where It Looks](#where-it-looks)
- [How It Works](#how-it-works)
- [Usage](#usage)
- [Notes for Developers](#notes-for-developers)

---

## What It Does

**Rename via AD**
- Looks up the Mac computer in Jamf Pro by serial number
- Reads the "Active Directory Computer Account" EA from the User and Location section
- Renames the Mac computer to the uppercased AD computer account
- Pushes the new name to Jamf and runs a recon

**Rename via Asset Tag**
- Looks up the Mac computer in Jamf Pro by serial number
- Reads the asset tag and the `orgAvpDean` EA from the inventory record
- Renames the Mac computer to `S<assetTag>`, or `A<assetTag>` for Assoc. Students Inc.
- Pushes the new name to Jamf and runs a recon

---

## Where It Looks

**Jamf Pro API endpoints:**
```
/api/oauth/token                          (AD script)
/api/v1/auth/token                        (Asset Tag script)
/api/v1/computers-inventory
/api/v4/computers-inventory-detail/<id>
```

**System-level paths:**
- `/usr/local/bin/jamf`
- `/usr/sbin/scutil` (ComputerName / LocalHostName / HostName)
- `/usr/sbin/ioreg` (serial number)

**Log file:**
```
~/Library/Logs/ORG/Rename via AD <date>.log
~/Library/Logs/ORG/Rename via Asset Tag <date>.log
```
Falls back to `/Library/Logs/ORG/` when no user is logged in.

---

## How It Works

1. **Check Parameters**
   - Exits with an error if the Jamf URL or API credentials are missing

2. **Authenticate**
   - AD script trades the client ID/secret for an OAuth bearer token
   - Asset Tag script trades the API user/pass for a bearer token
   - Exits with an error if no token comes back

3. **Look Up the Computer**
   - Pulls the serial number with `ioreg` and finds the Jamf computer ID
   - Exits with an error if no record matches the serial

4. **Build the New Name**
   - AD: uses the "Active Directory Computer Account" EA, uppercased
   - Asset Tag: strips anything that isn't alphanumeric or a hyphen, then adds `A` for Assoc. Students Inc. or `S` for everyone else
   - Exits cleanly if the EA or asset tag is empty

5. **Compare**
   - Skips the rename if the name is already correct, unless `forceRun` is `true`
   - AD script compares case-insensitively

6. **Rename and Sync**
   - Sets ComputerName, LocalHostName, and HostName with `scutil`
   - Runs `jamf setComputerName` and `jamf recon`, logging any recon errors
   - AD script logs all three names at the end for verification

---

## Usage

Intended to be deployed as a Jamf policy:

- Must be run as root
- Scope to the Mac computers that should follow that naming source
- Requires `jq` (built into macOS 15 or later) and network access to the Jamf Pro API

**Parameters (Rename via AD):**

| Parameter | Variable | Description | Default |
|-----------|----------|-------------|---------|
| 4 | `jamf_url` | Jamf Pro base URL | `none` |
| 5 | `client_id` | API client ID (OAuth) | `none` |
| 6 | `client_secret` | API client secret (OAuth) | `none` |
| 7 | `force_run` | `true` to rename even if the name is already correct | `false` |

**Parameters (Rename via Asset Tag):**

| Parameter | Variable | Description | Default |
|-----------|----------|-------------|---------|
| 4 | `jamf_url` | Jamf Pro base URL | `none` |
| 5 | `api_user` | API username (Basic Auth) | `none` |
| 6 | `api_pass` | API password (Basic Auth) | `none` |
| 7 | `force_run` | `true` to rename even if the name is already correct | `false` |

---

## Notes for Developers

- The AD script uses OAuth client credentials (`/api/oauth/token`); the Asset Tag script still uses Basic Auth (`/api/v1/auth/token`), so the parameters aren't interchangeable
- `force_run` is for testing only; it bypasses the already-correct-name skip so the full rename/recon path runs on a Mac computer that's already named correctly
- The Asset Tag script checks `orgAvpDean` at the computer, General, and User and Location EA levels since its placement can vary by record, so the inventory call requests `GENERAL`, `EXTENSION_ATTRIBUTES`, and `USER_AND_LOCATION`
- `jamf recon` runs without a name flag since `jamf setComputerName` already pushes the new name
- An empty EA or asset tag exits `0` (nothing to do); missing parameters, token, or computer record exit `1`

[platform-Jamf-shield]: https://img.shields.io/badge/platform-Jamf-blue
[language-zshell-shield]: https://img.shields.io/badge/language-zshell-green
[api-Jamf Pro-shield]: https://img.shields.io/badge/api-Jamf_Pro-purple
