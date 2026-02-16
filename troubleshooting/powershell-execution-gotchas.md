# PowerShell Execution Gotchas

## $ErrorActionPreference = "Stop" Kills Scripts on Git Stderr Output

### Problem

Scripts with `$ErrorActionPreference = "Stop"` terminate unexpectedly when calling git commands, even when the git operation succeeds.

### Root Cause

Git writes progress and informational messages to stderr, not stdout. For example, `git push` outputs "To http://server/..." to stderr. PowerShell 5.1 treats any stderr output from native commands as a terminating error when `$ErrorActionPreference` is set to `Stop`.

### Fix

Use `$ErrorActionPreference = "Continue"` in scripts that call git:

```powershell
$ErrorActionPreference = "Continue"
```

Or redirect stderr on individual git commands:

```powershell
git push origin main 2>&1 | Out-Null
```

## OneDrive File Sync Racing with Git

### Problem

Scripts running from OneDrive-synced folders fail intermittently. `Set-Content` succeeds but `git add` fails with "pathspec did not match any files".

### Root Cause

OneDrive locks files during sync operations. When a script creates a file with `Set-Content`, OneDrive immediately starts syncing it. If `git add` runs before the sync completes, OneDrive's lock prevents git from reading the file.

### Fix

Copy scripts and working directories to a local path outside OneDrive:

```powershell
# Bad: running from OneDrive
C:\Users\koryt\OneDrive\Documents\ADOMigration\Run-AllSeeds.ps1

# Good: copy to local directory
Copy-Item "C:\Users\koryt\OneDrive\Documents\ADOMigration\*" "C:\ADOSeed\" -Recurse
C:\ADOSeed\Run-AllSeeds.ps1
```

## Relative Path Resolution After Push-Location

### Problem

Scripts using relative paths like `$WorkDir = ".\seed-repos"` then calling `Push-Location` create incorrect doubled paths.

### Root Cause

After `Push-Location $localPath`, the working directory changes. Any subsequent `Join-Path` calls that use relative paths resolve against the new location, not the original script directory.

### Fix

Resolve `$WorkDir` to an absolute path before any `Push-Location` calls:

```powershell
$WorkDir = [System.IO.Path]::GetFullPath((Join-Path (Get-Location) $WorkDir))
```

## sc.exe and PowerShell Variable Interpolation

### Problem

```powershell
sc.exe delete "MSSQL$SQLEXPRESS"
```

Becomes `sc.exe delete "MSSQL"` because PowerShell treats `$SQLEXPRESS` as an empty variable inside double quotes.

### Fix

Use single quotes to prevent variable interpolation:

```powershell
sc.exe delete 'MSSQL$SQLEXPRESS'
```

## Execution Policy Blocks Unsigned Scripts from OneDrive

### Problem

`Set-ExecutionPolicy RemoteSigned` is set, but scripts downloaded or synced via OneDrive still fail with:

```
File cannot be loaded. The file is not digitally signed.
```

### Root Cause

OneDrive marks downloaded/synced files with an Alternate Data Stream (ADS) zone identifier that Windows uses to flag files as "from the internet". `RemoteSigned` policy blocks these files.

### Fix

Remove the zone identifier from all script files:

```powershell
Get-ChildItem *.ps1 | Unblock-File
```

Or for a directory tree:

```powershell
Get-ChildItem -Path C:\ADOSeed -Filter *.ps1 -Recurse | Unblock-File
```
