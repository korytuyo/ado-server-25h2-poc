#Requires -Version 5.1
<#
.SYNOPSIS
    Creates a project wiki in Platform-Tools to test wiki migration.

.DESCRIPTION
    ADO Server supports two types of wikis:
    1. Project Wiki - stored as a hidden git repo managed by ADO
    2. Code Wiki - published from an existing git repo

    This script creates a Project Wiki with a few pages in Platform-Tools.

    GOTCHA: Project wikis are stored as a special git repo that you cannot
    see in the normal repos list. The migration tool handles these, but
    you should verify page content and structure after migration. Embedded
    images in wiki pages sometimes lose their references.

    REAL-WORLD: The wiki API on ADO Server has version-specific behavior.
    On Server 2022, you create the wiki first, then push pages to it.
    On older versions, the API might not support all page operations.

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
    [string]$PAT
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
    param([string]$Uri, [string]$Method = "GET", [string]$Body = $null, [hashtable]$CustomHeaders = $null)
    $h = if ($CustomHeaders) { $CustomHeaders } else { $headers }
    $params = @{ Uri = $Uri; Headers = $h; Method = $Method; TimeoutSec = 60 }
    if ($Body) { $params.Body = $Body }
    try { return Invoke-RestMethod @params }
    catch {
        Write-Warning "API $Method failed: $($_.Exception.Message)"
        return $null
    }
}

Write-Host "========================================" -ForegroundColor Cyan
Write-Host " ADO Server 2022 PoC - Wiki Seeding" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan

# Get project ID
$project = Invoke-AdoApi -Uri "$baseUrl/_apis/projects/Platform-Tools?api-version=$apiVersion"
if (-not $project) {
    Write-Error "Platform-Tools project not found."
    exit 1
}

# ===================================================================
# Create Project Wiki
# ===================================================================
Write-Host "`n[1/2] Creating project wiki..." -ForegroundColor Yellow

$wikiBody = @{
    name       = "Platform-Tools.wiki"
    projectId  = $project.id
    type       = "projectWiki"
} | ConvertTo-Json

$wikiUri = "$baseUrl/_apis/wiki/wikis?api-version=$apiVersion"
$wiki = Invoke-AdoApi -Uri $wikiUri -Method POST -Body $wikiBody

if ($wiki) {
    Write-Host "  Created wiki: $($wiki.name) (ID: $($wiki.id))" -ForegroundColor Green
}
else {
    # Wiki might already exist
    $wikis = (Invoke-AdoApi -Uri "$baseUrl/_apis/wiki/wikis?api-version=$apiVersion").value
    $wiki = $wikis | Where-Object { $_.name -like "*Platform-Tools*" -and $_.type -eq "projectWiki" }
    if ($wiki) {
        Write-Host "  Wiki already exists: $($wiki.name)" -ForegroundColor Yellow
    }
    else {
        Write-Warning "Could not create or find wiki. Exiting."
        exit 1
    }
}

# ===================================================================
# Add Wiki Pages
# ===================================================================
Write-Host "`n[2/2] Adding wiki pages..." -ForegroundColor Yellow

$wikiPages = @(
    @{
        Path    = "Home"
        Content = @"
# Platform Tools Wiki

Welcome to the Platform Tools documentation.

## Quick Links

- [Getting Started](/Getting-Started)
- [Architecture](/Architecture)
- [Runbook](/Runbook)

## Team

Contact the Platform Engineering team for questions.
"@
    },
    @{
        Path    = "Getting-Started"
        Content = @"
# Getting Started

## Prerequisites

- PowerShell 7.x
- Git 2.40+
- Azure CLI 2.50+

## Installation

1. Clone the platform-cli repo
2. Run the install script
3. Verify with `platform-cli --version`

## First Steps

Run the deploy command to verify your setup:

```powershell
.\src\main.ps1 -Command deploy
```
"@
    },
    @{
        Path    = "Architecture"
        Content = @"
# Architecture Overview

## Components

The platform consists of three main components:

- **CLI Tool** - Command-line interface for operations
- **API Gateway** - Centralized routing and auth
- **Worker Service** - Background job processing

## Deployment Model

All components deploy to Azure App Service with slot-based deployments.
The staging slot receives the build first. After health checks pass,
the swap to production happens automatically.

## Data Flow

Requests enter through the API Gateway, which handles authentication
and rate limiting before routing to backend services.
"@
    },
    @{
        Path    = "Runbook"
        Content = @"
# Operational Runbook

## Common Tasks

### Restart the API Gateway

```powershell
az webapp restart --name contoso-api-gateway --resource-group rg-platform
```

### Check deployment status

```powershell
az webapp deployment list-publishing-profiles --name contoso-api-gateway
```

### Roll back to previous version

Use the swap operation to move the current production back to staging
and restore the previous slot.

## Incident Response

1. Check Application Insights for error spikes
2. Review deployment history for recent changes
3. If caused by a deployment, roll back immediately
4. Open an incident in the Platform-Tools project board
"@
    }
)

foreach ($page in $wikiPages) {
    Write-Host "  Creating page: $($page.Path)..." -ForegroundColor Cyan

    $pageHeaders = @{
        Authorization  = "Basic $base64Auth"
        "Content-Type" = "application/json"
    }

    $pageBody = @{
        content = $page.Content
    } | ConvertTo-Json

    $encodedPath = [System.Uri]::EscapeDataString($page.Path)
    $pageUri = "$baseUrl/_apis/wiki/wikis/$($wiki.id)/pages?path=/$($page.Path)&api-version=$apiVersion"

    $result = Invoke-AdoApi -Uri $pageUri -Method PUT -Body $pageBody
    if ($result) {
        Write-Host "    Created: /$($page.Path)" -ForegroundColor Green
    }
}

Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host " Wiki Seeding Complete" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "  Platform-Tools wiki: 4 pages (Home, Getting Started, Architecture, Runbook)" -ForegroundColor Green
Write-Host "`n  All seed scripts complete." -ForegroundColor Green
Write-Host "  Run 01-Get-ServerInventory.ps1 to create your baseline JSON." -ForegroundColor Yellow
