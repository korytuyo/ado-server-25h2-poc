#Requires -Version 5.1
<#
.SYNOPSIS
    Seeds work items across all 3 projects with hierarchy, attachments, and cross-project links.

.DESCRIPTION
    Creates realistic work item trees:
    - Contoso-Web (Agile): Epics > Features > User Stories > Tasks + Bugs
    - Legacy-App (CMMI): Requirements > Change Requests > Bugs
    - Platform-Tools (Scrum): Epics > Features > PBIs > Bugs

    Also creates:
    - Cross-project links (Contoso-Web items linked to Platform-Tools items)
    - A large attachment on a Legacy-App work item (tests the 60MB+ warning)
    - Work items in different states to test state mapping

    GOTCHA: Each process template has different work item type names.
    Agile uses "User Story". Scrum uses "Product Backlog Item". CMMI uses
    "Requirement". If you use the wrong type name for the wrong project,
    you get a 400 error with zero useful context about what went wrong.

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
    "Content-Type" = "application/json-patch+json"
}
$jsonHeaders = @{
    Authorization  = "Basic $base64Auth"
    "Content-Type" = "application/json"
}

function New-WorkItem {
    param(
        [string]$Project,
        [string]$Type,
        [string]$Title,
        [string]$State = $null,
        [string]$AreaPath = $null,
        [string]$IterationPath = $null,
        [string]$Description = $null,
        [string]$AssignedTo = $null,
        [int]$ParentId = 0,
        [hashtable]$ExtraFields = @{}
    )

    $ops = @(
        @{ op = "add"; path = "/fields/System.Title"; value = $Title }
    )

    if ($State) {
        $ops += @{ op = "add"; path = "/fields/System.State"; value = $State }
    }
    if ($AreaPath) {
        $ops += @{ op = "add"; path = "/fields/System.AreaPath"; value = $AreaPath }
    }
    if ($IterationPath) {
        $ops += @{ op = "add"; path = "/fields/System.IterationPath"; value = $IterationPath }
    }
    if ($Description) {
        $ops += @{ op = "add"; path = "/fields/System.Description"; value = $Description }
    }
    if ($AssignedTo) {
        $ops += @{ op = "add"; path = "/fields/System.AssignedTo"; value = $AssignedTo }
    }
    if ($ParentId -gt 0) {
        $ops += @{
            op    = "add"
            path  = "/relations/-"
            value = @{
                rel = "System.LinkTypes.Hierarchy-Reverse"
                url = "$baseUrl/_apis/wit/workItems/$ParentId"
            }
        }
    }

    foreach ($key in $ExtraFields.Keys) {
        $ops += @{ op = "add"; path = "/fields/$key"; value = $ExtraFields[$key] }
    }

    $body = $ops | ConvertTo-Json -Depth 5
    # GOTCHA: Work item type in the URL must be URL-encoded.
    # "User Story" becomes "User%20Story". "Product Backlog Item" becomes
    # "Product%20Backlog%20Item". Miss this and you get 404.
    $encodedType = [System.Uri]::EscapeDataString($Type)
    $uri = "$baseUrl/$Project/_apis/wit/workitems/`$$encodedType`?api-version=$apiVersion"

    try {
        $result = Invoke-RestMethod -Uri $uri -Headers $headers -Method POST -Body $body -TimeoutSec 60
        return $result
    }
    catch {
        Write-Warning "Failed to create $Type '$Title' in $Project : $($_.Exception.Message)"
        if ($_.ErrorDetails.Message) { Write-Warning $_.ErrorDetails.Message }
        return $null
    }
}

function Add-WorkItemLink {
    param([string]$Project, [int]$SourceId, [int]$TargetId, [string]$LinkType = "System.LinkTypes.Related")
    $ops = @(@{
        op    = "add"
        path  = "/relations/-"
        value = @{
            rel = $LinkType
            url = "$baseUrl/_apis/wit/workItems/$TargetId"
        }
    })
    $body = $ops | ConvertTo-Json -Depth 5
    $uri = "$baseUrl/$Project/_apis/wit/workitems/$SourceId`?api-version=$apiVersion"
    try {
        Invoke-RestMethod -Uri $uri -Headers $headers -Method PATCH -Body $body -TimeoutSec 60 | Out-Null
    }
    catch {
        Write-Warning "Failed to link $SourceId -> $TargetId"
    }
}

Write-Host "========================================" -ForegroundColor Cyan
Write-Host " ADO Server 2022 PoC - Work Item Seeding" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan

# Track IDs for cross-linking
$contosoIds = @{}
$platformIds = @{}

# ===================================================================
# CONTOSO-WEB (Agile): Epics > Features > User Stories > Tasks + Bugs
# ===================================================================
Write-Host "`n[1/3] Seeding Contoso-Web work items (Agile)..." -ForegroundColor Yellow

# Epic 1
$epic1 = New-WorkItem -Project "Contoso-Web" -Type "Epic" -Title "Web Platform Modernization" `
    -Description "Modernize the Contoso web platform to improve performance and developer experience." `
    -State "Active" -AreaPath "Contoso-Web" -IterationPath "Contoso-Web\Sprint 1"
if ($epic1) { Write-Host "  Epic #$($epic1.id): $($epic1.fields.'System.Title')" -ForegroundColor Green }

# Feature 1 under Epic 1
$feat1 = New-WorkItem -Project "Contoso-Web" -Type "Feature" -Title "Implement REST API v2" `
    -Description "Build v2 of the REST API with improved authentication and rate limiting." `
    -State "Active" -ParentId $epic1.id -AreaPath "Contoso-Web\Backend" -IterationPath "Contoso-Web\Sprint 1"
if ($feat1) { Write-Host "  Feature #$($feat1.id): $($feat1.fields.'System.Title')" -ForegroundColor Green }

# User Stories under Feature 1
$stories = @(
    @{ Title = "As a developer, I want API key authentication so that I can secure my endpoints"; State = "Closed"; Sprint = "Sprint 1" }
    @{ Title = "As a user, I want rate limiting so that the API stays responsive under load"; State = "Active"; Sprint = "Sprint 2" }
    @{ Title = "As an admin, I want usage analytics so that I can monitor API consumption"; State = "New"; Sprint = "Sprint 3" }
    @{ Title = "As a developer, I want OpenAPI docs so that I can integrate faster"; State = "Active"; Sprint = "Sprint 2" }
)

$storyIds = @()
foreach ($story in $stories) {
    $wi = New-WorkItem -Project "Contoso-Web" -Type "User Story" -Title $story.Title `
        -State $story.State -ParentId $feat1.id `
        -AreaPath "Contoso-Web\Backend" -IterationPath "Contoso-Web\$($story.Sprint)" `
        -ExtraFields @{ "Microsoft.VSTS.Scheduling.StoryPoints" = 5 }
    if ($wi) {
        Write-Host "    Story #$($wi.id): $($story.State)" -ForegroundColor Gray
        $storyIds += $wi.id
    }
}

# Feature 2 under Epic 1
$feat2 = New-WorkItem -Project "Contoso-Web" -Type "Feature" -Title "Frontend Performance Optimization" `
    -Description "Reduce page load time by 40% through lazy loading and bundle optimization." `
    -State "Active" -ParentId $epic1.id -AreaPath "Contoso-Web\Frontend" -IterationPath "Contoso-Web\Sprint 2"
if ($feat2) { Write-Host "  Feature #$($feat2.id): $($feat2.fields.'System.Title')" -ForegroundColor Green }

$frontendStories = @(
    @{ Title = "Implement code splitting for route-based lazy loading"; State = "Active"; Sprint = "Sprint 2" }
    @{ Title = "Optimize image assets with WebP conversion"; State = "New"; Sprint = "Sprint 3" }
    @{ Title = "Add service worker for offline capability"; State = "New"; Sprint = "Sprint 3" }
)

foreach ($story in $frontendStories) {
    $wi = New-WorkItem -Project "Contoso-Web" -Type "User Story" -Title $story.Title `
        -State $story.State -ParentId $feat2.id `
        -AreaPath "Contoso-Web\Frontend" -IterationPath "Contoso-Web\$($story.Sprint)" `
        -ExtraFields @{ "Microsoft.VSTS.Scheduling.StoryPoints" = 3 }
    if ($wi) { Write-Host "    Story #$($wi.id)" -ForegroundColor Gray }
}

# Bugs
$bug1 = New-WorkItem -Project "Contoso-Web" -Type "Bug" -Title "Login page returns 500 when email contains special characters" `
    -Description "Steps to reproduce: Enter an email with a + sign. Click login. Server returns 500." `
    -State "Active" -AreaPath "Contoso-Web\Backend" -IterationPath "Contoso-Web\Sprint 2" `
    -ExtraFields @{ "Microsoft.VSTS.Common.Priority" = 1; "Microsoft.VSTS.Common.Severity" = "2 - High" }
if ($bug1) { Write-Host "  Bug #$($bug1.id): Priority 1 bug" -ForegroundColor Red }

$bug2 = New-WorkItem -Project "Contoso-Web" -Type "Bug" -Title "CSS layout breaks on mobile Safari 16" `
    -State "Closed" -AreaPath "Contoso-Web\Frontend" -IterationPath "Contoso-Web\Sprint 1" `
    -ExtraFields @{ "Microsoft.VSTS.Common.Priority" = 2 }
if ($bug2) { Write-Host "  Bug #$($bug2.id): Closed bug" -ForegroundColor Gray }

# Epic 2 - DevOps
$epic2 = New-WorkItem -Project "Contoso-Web" -Type "Epic" -Title "CI/CD Pipeline Improvements" `
    -State "Active" -AreaPath "Contoso-Web\DevOps" -IterationPath "Contoso-Web\Sprint 1"
if ($epic2) { Write-Host "  Epic #$($epic2.id): DevOps epic" -ForegroundColor Green }

$devopsFeat = New-WorkItem -Project "Contoso-Web" -Type "Feature" -Title "Implement multi-stage YAML pipeline" `
    -State "Active" -ParentId $epic2.id -AreaPath "Contoso-Web\DevOps"
if ($devopsFeat) { Write-Host "  Feature #$($devopsFeat.id): Pipeline feature" -ForegroundColor Green }

$contosoIds["epic1"] = $epic1.id
$contosoIds["devopsFeat"] = $devopsFeat.id

# ===================================================================
# LEGACY-APP (CMMI): Requirements > Change Requests > Bugs
# ===================================================================
Write-Host "`n[2/3] Seeding Legacy-App work items (CMMI)..." -ForegroundColor Yellow

# GOTCHA: CMMI uses "Requirement" not "User Story", and "Change Request" not "Feature".
# The hierarchy is Requirement > Task, or you can use Change Request as a parent.
# If you try to create a "User Story" in a CMMI project, you get a 404 because
# that work item type does not exist in the CMMI process template.

$req1 = New-WorkItem -Project "Legacy-App" -Type "Requirement" -Title "System must support batch processing of CSV imports" `
    -Description "The legacy system must process CSV files up to 100MB in size within 30 minutes." `
    -State "Active" -IterationPath "Legacy-App\Sprint 1" `
    -ExtraFields @{ "Microsoft.VSTS.Common.Priority" = 1 }
if ($req1) { Write-Host "  Requirement #$($req1.id)" -ForegroundColor Green }

$req2 = New-WorkItem -Project "Legacy-App" -Type "Requirement" -Title "Data export must comply with SOX audit requirements" `
    -State "Proposed" -IterationPath "Legacy-App\Sprint 2"
if ($req2) { Write-Host "  Requirement #$($req2.id)" -ForegroundColor Green }

# Change Requests
$cr1 = New-WorkItem -Project "Legacy-App" -Type "Change Request" -Title "Upgrade database connection string encryption" `
    -Description "Current connection strings use outdated encryption. Must migrate to AES-256." `
    -State "Active" -IterationPath "Legacy-App\Sprint 1"
if ($cr1) { Write-Host "  Change Request #$($cr1.id)" -ForegroundColor Green }

# Bugs
$legacyBug = New-WorkItem -Project "Legacy-App" -Type "Bug" -Title "Memory leak in CSV parser after processing 10000 rows" `
    -State "Active" -IterationPath "Legacy-App\Sprint 1" `
    -ExtraFields @{ "Microsoft.VSTS.Common.Priority" = 1; "Microsoft.VSTS.Common.Severity" = "1 - Critical" }
if ($legacyBug) { Write-Host "  Bug #$($legacyBug.id): Critical bug" -ForegroundColor Red }

# More items for count
for ($i = 1; $i -le 10; $i++) {
    New-WorkItem -Project "Legacy-App" -Type "Requirement" -Title "Legacy requirement $i - data validation rule" `
        -State $(if ($i % 3 -eq 0) { "Closed" } elseif ($i % 2 -eq 0) { "Active" } else { "Proposed" }) `
        -IterationPath "Legacy-App\Sprint $([Math]::Min([Math]::Ceiling($i / 4), 3))" | Out-Null
}
Write-Host "  Created 10 additional requirements" -ForegroundColor Gray

# Attach a large file to test the attachment migration
# REAL-WORLD: We create a 5MB file. The migration tool flags attachments over 60MB,
# but even smaller ones can slow the import. This tests that attachments transfer intact.
Write-Host "  Creating large attachment..." -ForegroundColor Cyan

$attachmentDir = ".\seed-temp"
if (-not (Test-Path $attachmentDir)) { New-Item -ItemType Directory -Path $attachmentDir | Out-Null }
$largeFilePath = Join-Path $attachmentDir "test-data-export.csv"

# Generate a 5MB CSV file
$sb = [System.Text.StringBuilder]::new()
$sb.AppendLine("id,name,email,amount,date,status") | Out-Null
for ($i = 1; $i -le 50000; $i++) {
    $sb.AppendLine("$i,User_$i,user$i@contoso.com,$([math]::Round((Get-Random -Minimum 10 -Maximum 10000), 2)),2024-$(Get-Random -Minimum 1 -Maximum 12)-$(Get-Random -Minimum 1 -Maximum 28),Active") | Out-Null
}
[System.IO.File]::WriteAllText($largeFilePath, $sb.ToString())
$fileSizeMB = [math]::Round((Get-Item $largeFilePath).Length / 1MB, 2)
Write-Host "    Generated test file: $fileSizeMB MB" -ForegroundColor Gray

# Upload attachment
$uploadUri = "$baseUrl/Legacy-App/_apis/wit/attachments?fileName=test-data-export.csv&api-version=$apiVersion"
$uploadHeaders = @{
    Authorization  = "Basic $base64Auth"
    "Content-Type" = "application/octet-stream"
}

try {
    $fileBytes = [System.IO.File]::ReadAllBytes($largeFilePath)
    $attachment = Invoke-RestMethod -Uri $uploadUri -Headers $uploadHeaders -Method POST -Body $fileBytes -TimeoutSec 120

    if ($attachment -and $attachment.url) {
        # Link attachment to the bug
        $attachOps = @(@{
            op    = "add"
            path  = "/relations/-"
            value = @{
                rel        = "AttachedFile"
                url        = $attachment.url
                attributes = @{ comment = "Test data export for CSV parser debugging" }
            }
        })
        $attachBody = $attachOps | ConvertTo-Json -Depth 5
        Invoke-RestMethod -Uri "$baseUrl/Legacy-App/_apis/wit/workitems/$($legacyBug.id)?api-version=$apiVersion" `
            -Headers $headers -Method PATCH -Body $attachBody -TimeoutSec 60 | Out-Null
        Write-Host "    Attached $fileSizeMB MB file to Bug #$($legacyBug.id)" -ForegroundColor Green
    }
}
catch {
    Write-Warning "  Attachment upload failed: $($_.Exception.Message)"
}

# Cleanup temp
Remove-Item $attachmentDir -Recurse -Force -ErrorAction SilentlyContinue

# ===================================================================
# PLATFORM-TOOLS (Scrum): Epics > Features > PBIs > Bugs
# ===================================================================
Write-Host "`n[3/3] Seeding Platform-Tools work items (Scrum)..." -ForegroundColor Yellow

# GOTCHA: Scrum uses "Product Backlog Item" not "User Story".
# This is the #1 mistake when scripting across multiple process templates.

$ptEpic = New-WorkItem -Project "Platform-Tools" -Type "Epic" -Title "Developer Experience Improvements" `
    -State "Active" -AreaPath "Platform-Tools" -IterationPath "Platform-Tools\Sprint 1"
if ($ptEpic) { Write-Host "  Epic #$($ptEpic.id)" -ForegroundColor Green }

$ptFeat = New-WorkItem -Project "Platform-Tools" -Type "Feature" -Title "CLI Tool for Automated Deployments" `
    -State "Active" -ParentId $ptEpic.id -AreaPath "Platform-Tools\CLI"
if ($ptFeat) { Write-Host "  Feature #$($ptFeat.id)" -ForegroundColor Green }

$pbis = @(
    @{ Title = "Implement deploy command with environment targeting"; State = "Done"; Sprint = "Sprint 1" }
    @{ Title = "Add rollback support for failed deployments"; State = "Committed"; Sprint = "Sprint 2" }
    @{ Title = "Create test command for running integration tests"; State = "New"; Sprint = "Sprint 3" }
    @{ Title = "Add progress bar and verbose logging"; State = "New"; Sprint = "Sprint 3" }
)

foreach ($pbi in $pbis) {
    $wi = New-WorkItem -Project "Platform-Tools" -Type "Product Backlog Item" -Title $pbi.Title `
        -State $pbi.State -ParentId $ptFeat.id `
        -AreaPath "Platform-Tools\CLI" -IterationPath "Platform-Tools\$($pbi.Sprint)" `
        -ExtraFields @{ "Microsoft.VSTS.Scheduling.Effort" = 5 }
    if ($wi) {
        Write-Host "    PBI #$($wi.id): $($pbi.State)" -ForegroundColor Gray
        $platformIds["pbi_$($pbi.Title.Substring(0,10))"] = $wi.id
    }
}

$ptBug = New-WorkItem -Project "Platform-Tools" -Type "Bug" -Title "Deploy command fails when target environment name contains spaces" `
    -State "Committed" -AreaPath "Platform-Tools\CLI" -IterationPath "Platform-Tools\Sprint 2"
if ($ptBug) { Write-Host "  Bug #$($ptBug.id)" -ForegroundColor Green }

# More items
for ($i = 1; $i -le 8; $i++) {
    New-WorkItem -Project "Platform-Tools" -Type "Product Backlog Item" `
        -Title "Platform improvement $i - developer workflow enhancement" `
        -State $(if ($i -le 3) { "Done" } elseif ($i -le 5) { "Committed" } else { "New" }) `
        -AreaPath "Platform-Tools" -IterationPath "Platform-Tools\Sprint $([Math]::Min([Math]::Ceiling($i / 3), 3))" | Out-Null
}
Write-Host "  Created 8 additional PBIs" -ForegroundColor Gray

# ===================================================================
# Cross-project links
# ===================================================================
Write-Host "`n  Creating cross-project links..." -ForegroundColor Yellow

# Link Contoso-Web DevOps feature to Platform-Tools PBIs
if ($contosoIds["devopsFeat"] -and $ptFeat) {
    Add-WorkItemLink -Project "Contoso-Web" -SourceId $contosoIds["devopsFeat"] -TargetId $ptFeat.id
    Write-Host "  Linked Contoso-Web Feature #$($contosoIds["devopsFeat"]) -> Platform-Tools Feature #$($ptFeat.id)" -ForegroundColor Green
}

Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host " Work Item Seeding Complete" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "  Contoso-Web:    ~20 items (Epics, Features, Stories, Bugs)" -ForegroundColor Green
Write-Host "  Legacy-App:     ~16 items (Requirements, CRs, Bugs + attachment)" -ForegroundColor Green
Write-Host "  Platform-Tools: ~15 items (Epic, Feature, PBIs, Bugs)" -ForegroundColor Green
Write-Host "  Cross-links:    1 cross-project link" -ForegroundColor Green
Write-Host "`n  Next step: Run Seed-04-Create-Pipelines.ps1" -ForegroundColor Yellow
