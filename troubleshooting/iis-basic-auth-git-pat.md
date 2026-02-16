# Git Authentication - IIS Basic Auth and Credential Manager

## Problem

PAT-embedded URLs (`http://pat:TOKEN@server/...`) fail for git clone/push operations, even though the same PAT works for REST API calls via `Invoke-RestMethod`.

```
fatal: Authentication failed for 'http://localhost:8080/DefaultCollection/Project/_git/Repo/'
```

## Root Cause 1: IIS Basic Authentication Disabled

IIS Basic Authentication is disabled by default on ADO Server 25H2. PATs for git operations are transmitted as Basic Auth credentials, so without Basic Auth enabled in IIS, the credentials are never processed.

### Fix

```powershell
# Unlock the Basic Auth config section
& "$env:windir\system32\inetsrv\appcmd.exe" unlock config -section:system.webServer/security/authentication/basicAuthentication

# Enable Basic Auth on the ADO Server site
Import-Module WebAdministration
Set-WebConfigurationProperty -Filter /system.webServer/security/authentication/basicAuthentication -PSPath "IIS:\Sites\Azure DevOps Server" -Name enabled -Value True

# Restart IIS
iisreset
```

## Root Cause 2: Git Credential Manager Intercepts Credentials

Even after enabling Basic Auth, PAT-embedded URLs may still fail. Git Credential Manager (wincred) on Windows 11 intercepts and strips embedded credentials from URLs before they reach the server.

```powershell
git config --global credential.helper
# Returns: wincred
```

Even overriding with `-c credential.helper=` doesn't reliably work because the credential manager intercepts at a lower level.

## Solution: Use http.extraheader

Bypass the credential manager entirely by injecting the Authorization header directly:

```powershell
$pat = "your-pat-here"
$b64 = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes(":$pat"))

# Clone
git -c http.extraheader="Authorization: Basic $b64" clone "http://localhost:8080/DefaultCollection/Project/_git/Repo" localpath

# Push
git -c http.extraheader="Authorization: Basic $b64" push origin main
```

This is the approach used by all the seed scripts in this repo.

## Verification

After enabling Basic Auth and using http.extraheader:

```powershell
$pat = "your-pat-here"
$b64 = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes(":$pat"))
git -c http.extraheader="Authorization: Basic $b64" ls-remote "http://localhost:8080/DefaultCollection/Contoso-Web/_git/contoso-web-app"
```

Should list remote refs without authentication errors.
