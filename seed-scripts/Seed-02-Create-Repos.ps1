#Requires -Version 5.1
<#
.SYNOPSIS
    Seeds git repos with realistic commit history, branches, and pull requests.
    Also initializes TFVC content in Legacy-App.

.DESCRIPTION
    For each project, this script:
    - Creates the repos via REST API (if Git)
    - Clones locally, commits files, pushes history
    - Creates feature branches and pull requests
    - Creates an intentionally empty "ghost" repo in Legacy-App
    - Adds TFVC content to Legacy-App via tf.exe

    GOTCHA: When you create a project with Git source control, ADO Server
    auto-creates one repo with the same name as the project. You do not
    need to create the first repo manually. If you try, you get a 409
    conflict. The script checks for existing repos before creating.

    PREREQUISITE: git must be on your PATH. For TFVC seeding, tf.exe
    (from Visual Studio) must be available or skip the TFVC portion.

.PARAMETER ServerUrl
    ADO Server URL

.PARAMETER CollectionName
    Collection name

.PARAMETER PAT
    Personal Access Token
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ServerUrl,

    [Parameter(Mandatory = $false)]
    [string]$CollectionName = "DefaultCollection",

    [Parameter(Mandatory = $true)]
    [string]$PAT,

    [Parameter(Mandatory = $false)]
    [string]$WorkDir = ".\seed-repos"
)

$ErrorActionPreference = "Stop"
$ServerUrl = $ServerUrl.TrimEnd('/')
$baseUrl = "$ServerUrl/$CollectionName"
$apiVersion = "7.0"

$base64Auth = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes(":$PAT"))
$headers = @{
    Authorization  = "Basic $base64Auth"
    "Content-Type" = "application/json"
}

function Invoke-AdoApi {
    param([string]$Uri, [string]$Method = "GET", [string]$Body = $null)
    $params = @{ Uri = $Uri; Headers = $headers; Method = $Method; TimeoutSec = 120 }
    if ($Body) { $params.Body = $Body }
    try { return Invoke-RestMethod @params }
    catch {
        Write-Warning "API $Method failed: $($_.Exception.Message)"
        return $null
    }
}

# Git auth URL helper
# GOTCHA: When cloning from ADO Server with a PAT, the URL format is:
# http://anything:PAT@yourserver:8080/tfs/Collection/Project/_git/RepoName
# The username portion can be anything. Only the PAT matters.
function Get-GitCloneUrl {
    param([string]$ProjectName, [string]$RepoName)
    $serverNoProtocol = $ServerUrl -replace '^https?://', ''
    $protocol = if ($ServerUrl -match '^https://') { "https" } else { "http" }
    return "${protocol}://pat:$PAT@$serverNoProtocol/$CollectionName/$ProjectName/_git/$RepoName"
}

Write-Host "========================================" -ForegroundColor Cyan
Write-Host " ADO Server 2022 PoC - Repo Seeding" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan

# Clean and create working directory
if (Test-Path $WorkDir) { Remove-Item $WorkDir -Recurse -Force }
New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null

# ===================================================================
# CONTOSO-WEB: 3 Git repos with commits, branches, PRs
# ===================================================================
Write-Host "`n[1/3] Seeding Contoso-Web repositories..." -ForegroundColor Yellow

$contosoRepos = @(
    @{ Name = "contoso-web-app"; Files = @(
        @{ Path = "src/index.html"; Content = "<!DOCTYPE html>`n<html>`n<head><title>Contoso Web</title></head>`n<body><h1>Contoso Web Application</h1></body>`n</html>" }
        @{ Path = "src/app.js"; Content = "// Contoso Web App Entry Point`nconst express = require('express');`nconst app = express();`napp.get('/', (req, res) => res.send('Hello Contoso'));`napp.listen(3000);" }
        @{ Path = "src/config.json"; Content = '{"env": "development", "port": 3000, "db": "contoso-db"}' }
        @{ Path = "package.json"; Content = '{"name": "contoso-web-app", "version": "1.0.0", "main": "src/app.js"}' }
        @{ Path = "README.md"; Content = "# Contoso Web App`n`nMain web application for Contoso. Built with Node.js and Express." }
        @{ Path = ".gitignore"; Content = "node_modules/`n.env`ndist/`n*.log" }
        @{ Path = "Dockerfile"; Content = "FROM node:18-alpine`nWORKDIR /app`nCOPY package*.json ./`nRUN npm install`nCOPY . .`nEXPOSE 3000`nCMD [""node"", ""src/app.js""]" }
    )},
    @{ Name = "contoso-api"; Files = @(
        @{ Path = "src/server.cs"; Content = "using Microsoft.AspNetCore.Builder;`nvar builder = WebApplication.CreateBuilder(args);`nvar app = builder.Build();`napp.MapGet(""/"", () => ""Contoso API v1"");`napp.Run();" }
        @{ Path = "src/Controllers/ProductController.cs"; Content = "namespace Contoso.Api.Controllers;`npublic class ProductController { }" }
        @{ Path = "contoso-api.csproj"; Content = "<Project Sdk=""Microsoft.NET.Sdk.Web""><PropertyGroup><TargetFramework>net8.0</TargetFramework></PropertyGroup></Project>" }
        @{ Path = "README.md"; Content = "# Contoso API`n`nREST API backend for Contoso platform." }
    )},
    @{ Name = "contoso-infra"; Files = @(
        @{ Path = "main.bicep"; Content = "targetScope = 'subscription'`n`nparam location string = 'eastus'`nparam environment string = 'dev'`n`nresource rg 'Microsoft.Resources/resourceGroups@2021-04-01' = {`n  name: 'rg-contoso-`${environment}'`n  location: location`n}" }
        @{ Path = "modules/webapp.bicep"; Content = "param appName string`nparam location string`n`nresource appServicePlan 'Microsoft.Web/serverfarms@2022-03-01' = {`n  name: 'asp-`${appName}'`n  location: location`n  sku: { name: 'B1' }`n}" }
        @{ Path = "README.md"; Content = "# Contoso Infrastructure`n`nBicep templates for Azure infrastructure." }
    )}
)

# Check for the auto-created default repo
$existingRepos = (Invoke-AdoApi -Uri "$baseUrl/Contoso-Web/_apis/git/repositories?api-version=$apiVersion").value
$defaultRepo = $existingRepos | Where-Object { $_.name -eq "Contoso-Web" }

foreach ($repoConfig in $contosoRepos) {
    $repoName = $repoConfig.Name
    Write-Host "  Creating repo: $repoName" -ForegroundColor Cyan

    # Check if this repo matches the auto-created default
    $existing = $existingRepos | Where-Object { $_.name -eq $repoName }

    if (-not $existing) {
        # Create the repo via API
        $repoBody = @{ name = $repoName } | ConvertTo-Json
        $createUri = "$baseUrl/Contoso-Web/_apis/git/repositories?api-version=$apiVersion"
        $newRepo = Invoke-AdoApi -Uri $createUri -Method POST -Body $repoBody
        if (-not $newRepo) {
            Write-Warning "  Failed to create repo $repoName. Skipping."
            continue
        }
    }

    # Clone and seed
    $localPath = Join-Path $WorkDir "contoso-web-$repoName"
    $cloneUrl = Get-GitCloneUrl -ProjectName "Contoso-Web" -RepoName $repoName

    # Init a local repo and push
    New-Item -ItemType Directory -Path $localPath -Force | Out-Null
    Push-Location $localPath

    git init 2>&1 | Out-Null
    git config user.email "adoadmin@contoso.com"
    git config user.name "ADO Admin"

    # Create files and commit in batches to build history
    $fileIndex = 0
    foreach ($file in $repoConfig.Files) {
        $filePath = Join-Path $localPath $file.Path
        $dir = Split-Path $filePath -Parent
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Set-Content -Path $filePath -Value $file.Content -Encoding UTF8

        git add $file.Path 2>&1 | Out-Null
        git commit -m "Add $($file.Path)" --date "$(Get-Date (Get-Date).AddDays(-30 + $fileIndex) -Format 'yyyy-MM-ddTHH:mm:ss')" 2>&1 | Out-Null
        $fileIndex++
    }

    # Make a few more commits for realistic history
    for ($i = 1; $i -le 5; $i++) {
        $readmePath = Join-Path $localPath "README.md"
        Add-Content -Path $readmePath -Value "`n## Update $i`nRelease notes for version 1.$i"
        git add README.md 2>&1 | Out-Null
        git commit -m "Update README for v1.$i release" --date "$(Get-Date (Get-Date).AddDays(-20 + $i) -Format 'yyyy-MM-ddTHH:mm:ss')" 2>&1 | Out-Null
    }

    # Rename default branch to main
    git branch -M main 2>&1 | Out-Null

    # Push to server
    git remote add origin $cloneUrl 2>&1 | Out-Null
    git push -u origin main 2>&1 | Out-Null

    # Create a feature branch
    git checkout -b feature/add-logging 2>&1 | Out-Null
    $logFile = Join-Path $localPath "src/logger.txt"
    New-Item -ItemType Directory -Path (Split-Path $logFile -Parent) -Force -ErrorAction SilentlyContinue | Out-Null
    Set-Content -Path $logFile -Value "Logging configuration placeholder" -Encoding UTF8
    git add . 2>&1 | Out-Null
    git commit -m "Add logging configuration" 2>&1 | Out-Null
    git push origin feature/add-logging 2>&1 | Out-Null

    # Switch back to main
    git checkout main 2>&1 | Out-Null

    Pop-Location
    Write-Host "    Pushed $(git -C $localPath log --oneline | Measure-Object | Select-Object -ExpandProperty Count) commits to $repoName" -ForegroundColor Green

    # Create a pull request via API
    $prBody = @{
        sourceRefName = "refs/heads/feature/add-logging"
        targetRefName = "refs/heads/main"
        title         = "Add logging configuration"
        description   = "Adds structured logging setup for the application."
    } | ConvertTo-Json

    $prUri = "$baseUrl/Contoso-Web/_apis/git/repositories/$repoName/pullrequests?api-version=$apiVersion"
    $pr = Invoke-AdoApi -Uri $prUri -Method POST -Body $prBody
    if ($pr) {
        Write-Host "    Created PR #$($pr.pullRequestId): $($pr.title)" -ForegroundColor Green
    }
}

# If the default "Contoso-Web" repo exists and we did not use it, delete it or leave it
# We will leave it as a potential "what is this repo" scenario

# ===================================================================
# LEGACY-APP: Ghost repo + TFVC content
# ===================================================================
Write-Host "`n[2/3] Seeding Legacy-App..." -ForegroundColor Yellow

# Legacy-App was created with TFVC, so it has a $/Legacy-App TFVC root.
# We also want to create an EMPTY git repo (ghost repo) for gotcha testing.
Write-Host "  Creating empty ghost git repo..." -ForegroundColor Cyan

$ghostBody = @{ name = "legacy-experiments" } | ConvertTo-Json
$ghostUri = "$baseUrl/Legacy-App/_apis/git/repositories?api-version=$apiVersion"
$ghostRepo = Invoke-AdoApi -Uri $ghostUri -Method POST -Body $ghostBody
if ($ghostRepo) {
    Write-Host "    Ghost repo 'legacy-experiments' created (intentionally empty)" -ForegroundColor Green
    Write-Host "    This tests how the migration tool handles repos with no commits." -ForegroundColor Gray
}

# TFVC seeding - check if tf.exe is available
# REAL-WORLD: Most environments use tf.exe from Visual Studio Developer Command Prompt.
# If you do not have VS installed on the server, you can use the TEE-CLC (Team Explorer
# Everywhere Command Line Client) as an alternative. Or seed TFVC content via the REST API.
Write-Host "  Checking for TFVC tooling..." -ForegroundColor Cyan

$tfExe = $null
$vsLocations = @(
    "${env:ProgramFiles}\Microsoft Visual Studio\2022\Enterprise\Common7\IDE\CommonExtensions\Microsoft\TeamFoundation\Team Explorer\tf.exe",
    "${env:ProgramFiles}\Microsoft Visual Studio\2022\Professional\Common7\IDE\CommonExtensions\Microsoft\TeamFoundation\Team Explorer\tf.exe",
    "${env:ProgramFiles(x86)}\Microsoft Visual Studio\2019\Enterprise\Common7\IDE\CommonExtensions\Microsoft\TeamFoundation\Team Explorer\tf.exe"
)

foreach ($loc in $vsLocations) {
    if (Test-Path $loc) {
        $tfExe = $loc
        break
    }
}

if ($tfExe) {
    Write-Host "    Found tf.exe at: $tfExe" -ForegroundColor Green
    Write-Host "    Seeding TFVC content..." -ForegroundColor Cyan

    $tfvcWorkdir = Join-Path $WorkDir "tfvc-legacy"
    New-Item -ItemType Directory -Path $tfvcWorkdir -Force | Out-Null

    # Create workspace and map
    & $tfExe workspace /new /collection:"$baseUrl" /login:",$PAT" "PoC-Workspace" /noprompt 2>&1 | Out-Null
    & $tfExe workfold /map "$/Legacy-App" $tfvcWorkdir /collection:"$baseUrl" /workspace:"PoC-Workspace" /login:",$PAT" 2>&1 | Out-Null

    # Create some files
    $tfvcFiles = @(
        @{ Path = "Main\LegacyApp.sln"; Content = "Microsoft Visual Studio Solution File" }
        @{ Path = "Main\src\Program.cs"; Content = "namespace LegacyApp { class Program { static void Main() { } } }" }
        @{ Path = "Main\src\DataAccess.cs"; Content = "namespace LegacyApp { class DataAccess { public void Query() { } } }" }
        @{ Path = "Main\README.txt"; Content = "Legacy Application - Do not modify without approval from Architecture Review Board" }
        @{ Path = "Main\docs\setup.txt"; Content = "Installation steps for the legacy application" }
    )

    foreach ($file in $tfvcFiles) {
        $fullPath = Join-Path $tfvcWorkdir $file.Path
        $dir = Split-Path $fullPath -Parent
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Set-Content -Path $fullPath -Value $file.Content -Encoding UTF8
    }

    & $tfExe add $tfvcWorkdir /recursive /login:",$PAT" /noprompt 2>&1 | Out-Null
    & $tfExe checkin /comment:"Initial commit - legacy application structure" /login:",$PAT" /noprompt 2>&1 | Out-Null

    Write-Host "    TFVC content committed to $/Legacy-App/Main" -ForegroundColor Green
}
else {
    Write-Host "    tf.exe not found. Skipping TFVC content seeding." -ForegroundColor Yellow
    Write-Host "    You can seed TFVC content manually or install Visual Studio." -ForegroundColor Gray
    Write-Host "    The empty ghost repo and work items will still test migration scenarios." -ForegroundColor Gray
}

# ===================================================================
# PLATFORM-TOOLS: 2 Git repos with branches and PRs
# ===================================================================
Write-Host "`n[3/3] Seeding Platform-Tools repositories..." -ForegroundColor Yellow

$platformRepos = @(
    @{ Name = "platform-cli"; Files = @(
        @{ Path = "src/main.ps1"; Content = "# Platform CLI Tool`nparam([string]`$Command)`nswitch (`$Command) {`n    'deploy' { Write-Host 'Deploying...' }`n    'test' { Write-Host 'Running tests...' }`n    default { Write-Host 'Usage: platform-cli.ps1 -Command [deploy|test]' }`n}" }
        @{ Path = "src/modules/Deploy.psm1"; Content = "function Invoke-Deploy { param([string]`$Environment) Write-Host ""Deploying to `$Environment"" }" }
        @{ Path = "tests/Deploy.Tests.ps1"; Content = "Describe 'Deploy Module' { It 'should deploy to dev' { Invoke-Deploy -Environment 'dev' | Should -Not -Throw } }" }
        @{ Path = "README.md"; Content = "# Platform CLI`n`nCommand-line tool for platform operations." }
        @{ Path = ".gitignore"; Content = "*.log`n.temp/`noutput/" }
    )},
    @{ Name = "platform-docs"; Files = @(
        @{ Path = "docs/getting-started.md"; Content = "# Getting Started`n`nFollow these steps to set up your development environment." }
        @{ Path = "docs/architecture.md"; Content = "# Architecture`n`nHigh-level architecture overview of the platform." }
        @{ Path = "docs/runbook.md"; Content = "# Runbook`n`nOperational procedures for common tasks." }
        @{ Path = "README.md"; Content = "# Platform Documentation`n`nCentral documentation repository." }
    )}
)

# Check existing repos
$existingPlatformRepos = (Invoke-AdoApi -Uri "$baseUrl/Platform-Tools/_apis/git/repositories?api-version=$apiVersion").value

foreach ($repoConfig in $platformRepos) {
    $repoName = $repoConfig.Name
    Write-Host "  Creating repo: $repoName" -ForegroundColor Cyan

    $existing = $existingPlatformRepos | Where-Object { $_.name -eq $repoName }
    if (-not $existing) {
        $repoBody = @{ name = $repoName } | ConvertTo-Json
        Invoke-AdoApi -Uri "$baseUrl/Platform-Tools/_apis/git/repositories?api-version=$apiVersion" -Method POST -Body $repoBody | Out-Null
    }

    $localPath = Join-Path $WorkDir "platform-tools-$repoName"
    $cloneUrl = Get-GitCloneUrl -ProjectName "Platform-Tools" -RepoName $repoName

    New-Item -ItemType Directory -Path $localPath -Force | Out-Null
    Push-Location $localPath

    git init 2>&1 | Out-Null
    git config user.email "adoadmin@contoso.com"
    git config user.name "ADO Admin"

    $fileIndex = 0
    foreach ($file in $repoConfig.Files) {
        $filePath = Join-Path $localPath $file.Path
        $dir = Split-Path $filePath -Parent
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Set-Content -Path $filePath -Value $file.Content -Encoding UTF8
        git add $file.Path 2>&1 | Out-Null
        git commit -m "Add $($file.Path)" --date "$(Get-Date (Get-Date).AddDays(-15 + $fileIndex) -Format 'yyyy-MM-ddTHH:mm:ss')" 2>&1 | Out-Null
        $fileIndex++
    }

    git branch -M main 2>&1 | Out-Null
    git remote add origin $cloneUrl 2>&1 | Out-Null
    git push -u origin main 2>&1 | Out-Null

    # Feature branch for PR
    git checkout -b feature/update-docs 2>&1 | Out-Null
    $readmePath = Join-Path $localPath "README.md"
    Add-Content -Path $readmePath -Value "`n## Contributing`nPlease read CONTRIBUTING.md before submitting PRs."
    git add . 2>&1 | Out-Null
    git commit -m "Add contributing guidelines" 2>&1 | Out-Null
    git push origin feature/update-docs 2>&1 | Out-Null

    git checkout main 2>&1 | Out-Null
    Pop-Location

    Write-Host "    Pushed commits to $repoName" -ForegroundColor Green

    # Create PR
    $prBody = @{
        sourceRefName = "refs/heads/feature/update-docs"
        targetRefName = "refs/heads/main"
        title         = "Add contributing guidelines"
        description   = "Documents contribution workflow for the team."
    } | ConvertTo-Json

    $prUri = "$baseUrl/Platform-Tools/_apis/git/repositories/$repoName/pullrequests?api-version=$apiVersion"
    $pr = Invoke-AdoApi -Uri $prUri -Method POST -Body $prBody
    if ($pr) {
        Write-Host "    Created PR #$($pr.pullRequestId)" -ForegroundColor Green
    }
}

# Delete the auto-created "Platform-Tools" default repo if it has no commits
$defaultPlatformRepo = $existingPlatformRepos | Where-Object { $_.name -eq "Platform-Tools" }
if ($defaultPlatformRepo -and $defaultPlatformRepo.size -eq 0) {
    Write-Host "  Cleaning up empty default repo 'Platform-Tools'..." -ForegroundColor Gray
    Invoke-AdoApi -Uri "$baseUrl/_apis/git/repositories/$($defaultPlatformRepo.id)?api-version=$apiVersion" -Method DELETE | Out-Null
}

Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host " Repo Seeding Complete" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "  Contoso-Web:    3 repos with commits, branches, PRs" -ForegroundColor Green
Write-Host "  Legacy-App:     1 ghost repo + TFVC content" -ForegroundColor Green
Write-Host "  Platform-Tools: 2 repos with commits, branches, PRs" -ForegroundColor Green
Write-Host "`n  Next step: Run Seed-03-Create-WorkItems.ps1" -ForegroundColor Yellow
