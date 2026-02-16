#Requires -Version 5.1
<#
.SYNOPSIS
    Creates 3 test projects on ADO Server 2022 with different process templates.

.DESCRIPTION
    Sets up the project structure for the migration PoC:
    - Contoso-Web (Agile) - Core migration testing
    - Legacy-App (CMMI) - Gotcha testing (TFVC, large attachments)
    - Platform-Tools (Scrum) - Edge case testing (wikis, branch policies)

    Each project uses a different process template so you can validate that
    all three Inherited process model mappings work after migration.

    GOTCHA: ADO Server 2022 uses api-version=7.0. If you copied scripts from
    a 2019 or 2020 environment, update the version or you get 400 errors on
    endpoints that changed between versions.

    PREREQUISITE: ADO Server 2022 installed with DefaultCollection configured.
    You need a PAT with Project and Team (Read, write, and manage) scope.

.PARAMETER ServerUrl
    Your ADO Server base URL (e.g., http://yourserver:8080/tfs)

.PARAMETER CollectionName
    Collection name (default: DefaultCollection)

.PARAMETER PAT
    Personal Access Token with project creation permissions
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
    param(
        [string]$Uri,
        [string]$Method = "GET",
        [string]$Body = $null
    )
    $params = @{
        Uri         = $Uri
        Headers     = $headers
        Method      = $Method
        TimeoutSec  = 120
    }
    if ($Body) { $params.Body = $Body }

    try {
        return Invoke-RestMethod @params
    }
    catch {
        $status = $_.Exception.Response.StatusCode.value__
        $detail = $_.ErrorDetails.Message
        Write-Warning "API $Method $Uri returned $status"
        if ($detail) { Write-Warning $detail }
        return $null
    }
}

function Wait-ForProject {
    param([string]$ProjectName, [int]$MaxWaitSeconds = 120)
    $elapsed = 0
    while ($elapsed -lt $MaxWaitSeconds) {
        $project = Invoke-AdoApi -Uri "$baseUrl/_apis/projects/$ProjectName`?api-version=$apiVersion"
        if ($project -and $project.state -eq "wellFormed") {
            return $true
        }
        Start-Sleep -Seconds 5
        $elapsed += 5
        Write-Host "    Waiting for project to provision... ($elapsed`s)" -ForegroundColor Gray
    }
    Write-Warning "Project $ProjectName did not reach wellFormed state in $MaxWaitSeconds seconds"
    return $false
}

Write-Host "========================================" -ForegroundColor Cyan
Write-Host " ADO Server 2022 PoC - Project Setup" -ForegroundColor Cyan
Write-Host " Target: $baseUrl" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan

# -------------------------------------------------------------------
# Step 1: Get available process templates
# -------------------------------------------------------------------
Write-Host "`n[1/4] Fetching process templates..." -ForegroundColor Yellow

$processesUri = "$baseUrl/_apis/process/processes?api-version=$apiVersion"
$processes = (Invoke-AdoApi -Uri $processesUri).value

if (-not $processes) {
    Write-Error "Cannot fetch process templates. Check your URL and PAT."
    exit 1
}

# REAL-WORLD: On a fresh ADO Server 2022 install, you get four templates:
# Agile, Scrum, CMMI, and Basic. If someone has created custom templates,
# you will see those too. We need to map by name.
$agileProcess = $processes | Where-Object { $_.name -eq "Agile" }
$cmmiProcess  = $processes | Where-Object { $_.name -eq "CMMI" }
$scrumProcess = $processes | Where-Object { $_.name -eq "Scrum" }

if (-not $agileProcess -or -not $cmmiProcess -or -not $scrumProcess) {
    Write-Error "Missing one or more required process templates (Agile, CMMI, Scrum)"
    Write-Host "Available templates:" -ForegroundColor Yellow
    $processes | ForEach-Object { Write-Host "  - $($_.name) ($($_.id))" }
    exit 1
}

Write-Host "  Agile:  $($agileProcess.id)" -ForegroundColor Green
Write-Host "  CMMI:   $($cmmiProcess.id)" -ForegroundColor Green
Write-Host "  Scrum:  $($scrumProcess.id)" -ForegroundColor Green

# -------------------------------------------------------------------
# Step 2: Create projects
# -------------------------------------------------------------------
$projects = @(
    @{
        Name        = "Contoso-Web"
        Description = "Core web application - Agile project for migration PoC testing"
        ProcessId   = $agileProcess.id
        SourceControl = "Git"
    },
    @{
        Name        = "Legacy-App"
        Description = "Legacy application - CMMI project with TFVC for gotcha testing"
        ProcessId   = $cmmiProcess.id
        SourceControl = "Tfvc"  # This is the key difference
    },
    @{
        Name        = "Platform-Tools"
        Description = "Platform tooling - Scrum project for edge case testing"
        ProcessId   = $scrumProcess.id
        SourceControl = "Git"
    }
)

Write-Host "`n[2/4] Creating projects..." -ForegroundColor Yellow

foreach ($proj in $projects) {
    Write-Host "`n  Creating '$($proj.Name)' ($($proj.SourceControl))..." -ForegroundColor Cyan

    # Check if project already exists
    $existing = Invoke-AdoApi -Uri "$baseUrl/_apis/projects/$($proj.Name)?api-version=$apiVersion"
    if ($existing -and $existing.id) {
        Write-Host "    Already exists. Skipping." -ForegroundColor Yellow
        continue
    }

    # GOTCHA: The sourceControlType in the capabilities block determines
    # whether the project gets initialized with a Git repo or TFVC.
    # Once set, you cannot change a project from TFVC to Git or vice versa.
    # For Legacy-App, we intentionally use Tfvc to test TFVC migration.
    $body = @{
        name         = $proj.Name
        description  = $proj.Description
        capabilities = @{
            versioncontrol  = @{ sourceControlType = $proj.SourceControl }
            processTemplate = @{ templateTypeId = $proj.ProcessId }
        }
    } | ConvertTo-Json -Depth 5

    $createUri = "$baseUrl/_apis/projects?api-version=$apiVersion"
    $result = Invoke-AdoApi -Uri $createUri -Method POST -Body $body

    if ($result) {
        Write-Host "    Project creation queued (operation: $($result.id))" -ForegroundColor Green

        # Wait for project provisioning
        $ready = Wait-ForProject -ProjectName $proj.Name
        if ($ready) {
            Write-Host "    Project '$($proj.Name)' is ready." -ForegroundColor Green
        }
    }
    else {
        Write-Warning "    Failed to create project '$($proj.Name)'"
    }
}

# -------------------------------------------------------------------
# Step 3: Configure iteration paths (sprints)
# -------------------------------------------------------------------
Write-Host "`n[3/4] Configuring iteration paths..." -ForegroundColor Yellow

foreach ($proj in $projects) {
    $projectName = $proj.Name
    Write-Host "  Setting up iterations for $projectName..." -ForegroundColor Gray

    # Create Sprint 1, Sprint 2, Sprint 3
    for ($i = 1; $i -le 3; $i++) {
        $iterBody = @{
            name       = "Sprint $i"
            attributes = @{
                startDate  = (Get-Date).AddDays(($i - 1) * 14).ToString("yyyy-MM-ddT00:00:00Z")
                finishDate = (Get-Date).AddDays(($i * 14) - 1).ToString("yyyy-MM-ddT00:00:00Z")
            }
        } | ConvertTo-Json -Depth 3

        $iterUri = "$baseUrl/$projectName/_apis/wit/classificationnodes/iterations?api-version=$apiVersion"
        $iterResult = Invoke-AdoApi -Uri $iterUri -Method POST -Body $iterBody
        if ($iterResult) {
            Write-Host "    Created Sprint $i" -ForegroundColor Gray
        }
    }
}

# -------------------------------------------------------------------
# Step 4: Configure area paths
# -------------------------------------------------------------------
Write-Host "`n[4/4] Configuring area paths..." -ForegroundColor Yellow

# Contoso-Web gets sub-areas for team structure testing
$contosoAreas = @("Frontend", "Backend", "DevOps")
foreach ($area in $contosoAreas) {
    $areaBody = @{ name = $area } | ConvertTo-Json
    $areaUri = "$baseUrl/Contoso-Web/_apis/wit/classificationnodes/areas?api-version=$apiVersion"
    $areaResult = Invoke-AdoApi -Uri $areaUri -Method POST -Body $areaBody
    if ($areaResult) {
        Write-Host "  Created area: Contoso-Web\$area" -ForegroundColor Gray
    }
}

# Platform-Tools gets sub-areas
$platformAreas = @("CLI", "Documentation")
foreach ($area in $platformAreas) {
    $areaBody = @{ name = $area } | ConvertTo-Json
    $areaUri = "$baseUrl/Platform-Tools/_apis/wit/classificationnodes/areas?api-version=$apiVersion"
    Invoke-AdoApi -Uri $areaUri -Method POST -Body $areaBody | Out-Null
}

Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host " Project Setup Complete" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "  Contoso-Web    (Agile, Git)   - ready" -ForegroundColor Green
Write-Host "  Legacy-App     (CMMI, TFVC)   - ready" -ForegroundColor Green
Write-Host "  Platform-Tools (Scrum, Git)   - ready" -ForegroundColor Green
Write-Host "`n  Next step: Run Seed-02-Create-Repos.ps1" -ForegroundColor Yellow
