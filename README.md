# Azure DevOps Server 25H2 - PoC Environment Setup and Migration Prep

This repo documents the process of standing up an Azure DevOps Server 25H2 PoC environment, including critical bugs encountered with SQL Server 2025 Express on Windows 11 24H2, seed scripts to populate the instance with realistic migration test data, and a troubleshooting guide for every issue resolved.

**Purpose:** Prepare an on-prem ADO Server instance for evaluating migration to Azure DevOps Services.

## Environment

| Component | Version |
|-----------|---------|
| Windows | Windows 11 Pro build 26200 (24H2) |
| ADO Server | 25H2 (20.256.36719.1) |
| SQL Server | 2025 RTM Express (17.0.1000.7) |

## Quick Start

### 1. Install ADO Server 25H2

Download the ADO Server 25H2 installer from Microsoft. During installation, the bundled SQL Server 2025 Express will be installed automatically.

### 2. Fix SQL Server 2025 Bugs

The bundled SQL Express 2025 installer has three critical bugs that must be fixed before ADO Server will function:

1. **NVMe sector alignment crash** - Add trace flag `-T1800` to SQL startup parameters
2. **Database file paths point to Microsoft build server** - Start SQL in single-user mode and `ALTER DATABASE` to fix paths for model, msdb, and tempdb
3. **@@SERVERNAME returns NULL** - Run `sp_addserver` to register the server name

See [troubleshooting/sql-server-2025-nvme-fix.md](troubleshooting/sql-server-2025-nvme-fix.md) and the [wiki](../../wiki) for detailed walkthroughs with every command.

### 3. Configure SQL Networking

- Set static port 1433
- Enable TCP/IP and Named Pipes
- Disable ForceEncryption (SQL 2025 enforces encryption by default)
- Open firewall port 1433

See [troubleshooting/sql-server-2025-servername-fix.md](troubleshooting/sql-server-2025-servername-fix.md) for details.

### 4. Enable IIS Basic Auth for Git

PAT-based git operations require IIS Basic Authentication to be enabled:

```powershell
& "$env:windir\system32\inetsrv\appcmd.exe" unlock config -section:system.webServer/security/authentication/basicAuthentication
Import-Module WebAdministration
Set-WebConfigurationProperty -Filter /system.webServer/security/authentication/basicAuthentication -PSPath "IIS:\Sites\Azure DevOps Server" -Name enabled -Value True
iisreset
```

See [troubleshooting/iis-basic-auth-git-pat.md](troubleshooting/iis-basic-auth-git-pat.md).

### 5. Run Seed Scripts

```powershell
cd seed-scripts
.\Run-AllSeeds.ps1 -ServerUrl "http://localhost:8080" -PAT "your-pat-here"
```

> **Note:** 25H2 dropped the `/tfs` URL prefix. Use `http://localhost:8080` not `http://localhost:8080/tfs`.

## What the Seed Scripts Create

| Project | Process | Source Control | Contents |
|---------|---------|---------------|----------|
| Contoso-Web | Agile | Git | 3 repos with commits, branches, PRs |
| Legacy-App | CMMI | Git | Ghost repo (TFVC disabled in 25H2) |
| Platform-Tools | Scrum | Git | 2 repos with commits, branches, PRs |

**Total artifacts:**
- 5 git repos with realistic commit history, branches, and pull requests
- ~50 work items with full hierarchy (Epics > Features > Stories/PBIs/Requirements > Tasks + Bugs)
- Cross-project work item links
- 3 YAML pipeline definitions
- 2 variable groups (including one with a secret value)
- 3 test plans with suites and test cases
- 1 project wiki with 4 pages
- 1 large file attachment (5MB CSV for migration testing)

## Known Blockers

- **Migration tool not published:** Microsoft has not yet released the ADO Server-to-Services migration tool for 25H2. Migration testing is blocked until this is available.
- **TFVC disabled:** TFVC repository creation is completely disabled in 25H2. Projects that need TFVC must use an older ADO Server version or test with Git + CMMI process template.
- **Wiki pages API partially broken:** The wiki object creates successfully but individual page creation via REST API returns 404 on 25H2.

## Detailed Troubleshooting

See the [wiki](../../wiki) for detailed walkthroughs of every issue encountered, including:

- SQL Server 2025 Express installation bugs (NVMe crash, build server paths, NULL servername)
- SQL networking and authentication configuration
- ADO Server 25H2 API breaking changes vs 2022
- Git authentication with IIS Basic Auth and credential manager workarounds
- PowerShell execution gotchas

## Repo Structure

```
ado-server-25h2-poc/
├── README.md
├── seed-scripts/          # PowerShell scripts to populate the ADO instance
├── troubleshooting/       # Individual issue resolution guides
└── docs/                  # Environment setup and reference docs
```

## License

This project is provided as-is for migration testing and evaluation purposes.
