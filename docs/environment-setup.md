# Environment Setup

## Prerequisites

- Windows 11 Pro (build 26200 / 24H2 or later)
- At least 8GB RAM (16GB recommended)
- 50GB free disk space
- Internet access for downloading installers

## Installation Order

1. Install ADO Server 25H2 (includes bundled SQL Server 2025 Express)
2. Fix SQL Server 2025 bugs (see troubleshooting guides)
3. Configure SQL networking
4. Run ADO Server configuration wizard
5. Create a Personal Access Token (PAT)
6. Enable IIS Basic Authentication
7. Run seed scripts

## Step 1: Install ADO Server 25H2

Download the ADO Server 25H2 installer from the Microsoft Visual Studio downloads page. Run the installer and accept the bundled SQL Server 2025 Express installation.

**Version installed:** 20.256.36719.1

> **Warning:** The bundled SQL Express 2025 installer has three critical bugs. Do not proceed to the configuration wizard until all three are fixed.

## Step 2: Fix SQL Server 2025 Bugs

Follow these guides in order:

1. [NVMe Sector Alignment Crash](../troubleshooting/sql-server-2025-nvme-fix.md) - Add trace flag 1800
2. [Database File Paths](../troubleshooting/sql-server-2025-database-paths.md) - Fix model/msdb/tempdb paths
3. [@@SERVERNAME Returns NULL](../troubleshooting/sql-server-2025-servername-fix.md) - Register server name

## Step 3: Configure SQL Networking

See the networking section in [sql-server-2025-servername-fix.md](../troubleshooting/sql-server-2025-servername-fix.md#additional-sql-configuration):

- Static port 1433
- TCP/IP enabled
- Named Pipes enabled
- ForceEncryption disabled
- Firewall port 1433 open

## Step 4: ADO Server Configuration Wizard

Run the ADO Server configuration wizard:

- **Database:** `localhost\SqlExpress` (use localhost, not the machine name)
- **Collection:** DefaultCollection
- **Site:** Default (port 8080)

> **25H2 change:** The base URL is `http://localhost:8080` without the `/tfs` prefix.

## Step 5: Create a PAT

1. Navigate to `http://localhost:8080/DefaultCollection`
2. Click your user icon > Security
3. Create a new Personal Access Token with **Full access**
4. Save the token - you'll need it for the seed scripts

## Step 6: Enable IIS Basic Auth

See [iis-basic-auth-git-pat.md](../troubleshooting/iis-basic-auth-git-pat.md) for the commands.

## Step 7: Run Seed Scripts

```powershell
# Copy scripts to a local directory (avoid OneDrive sync issues)
Copy-Item "path\to\seed-scripts\*" "C:\ADOSeed\" -Recurse
cd C:\ADOSeed

# Unblock scripts if downloaded from the internet
Get-ChildItem *.ps1 | Unblock-File

# Run all seeds
.\Run-AllSeeds.ps1 -ServerUrl "http://localhost:8080" -PAT "your-pat-here"
```

## Environment Specs Summary

| Component | Detail |
|-----------|--------|
| OS | Windows 11 Pro build 26200 (24H2) |
| ADO Server | 25H2 (20.256.36719.1) |
| SQL Server | 2025 RTM Express (17.0.1000.7) |
| PowerShell | 5.1 (built-in) |
| Git | 2.53+ |
| ODBC Driver | 18 (bundled with SQL 2025) |
