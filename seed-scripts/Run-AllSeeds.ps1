#Requires -Version 5.1
<#
.SYNOPSIS
    Runs all seed scripts in order to populate the ADO Server 2022 PoC environment.

.DESCRIPTION
    This is the master runner. It executes each seed script sequentially
    and reports overall status. Run this after ADO Server 2022 is installed
    and DefaultCollection is configured.

    BEFORE YOU RUN THIS:
    1. ADO Server 2022 must be installed and accessible
    2. DefaultCollection must exist
    3. You need a PAT with full access
    4. git must be on your PATH
    5. (Optional) tf.exe for TFVC seeding

.PARAMETER ServerUrl
    ADO Server URL (e.g., http://yourserver:8080/tfs)

.PARAMETER PAT
    Personal Access Token

.EXAMPLE
    .\Run-AllSeeds.ps1 -ServerUrl "http://yourserver:8080/tfs" -PAT "your-pat-here"
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ServerUrl,

    [Parameter(Mandatory = $true)]
    [string]$PAT,

    [Parameter(Mandatory = $false)]
    [string]$CollectionName = "DefaultCollection"
)

$ErrorActionPreference = "Continue"
$scriptDir = $PSScriptRoot

# If not running from the seed directory, adjust path
if (-not (Test-Path "$scriptDir\Seed-01-Create-Projects.ps1")) {
    $scriptDir = Join-Path $PSScriptRoot "seed"
}

$scripts = @(
    @{ Name = "Seed-01-Create-Projects.ps1"; Desc = "Create 3 projects (Agile, CMMI, Scrum)" }
    @{ Name = "Seed-02-Create-Repos.ps1"; Desc = "Create repos with commits, branches, PRs" }
    @{ Name = "Seed-03-Create-WorkItems.ps1"; Desc = "Create work items with hierarchy and links" }
    @{ Name = "Seed-04-Create-Pipelines.ps1"; Desc = "Create pipelines, service connections, variable groups" }
    @{ Name = "Seed-05-Create-TestPlans.ps1"; Desc = "Create test plans, suites, and test cases" }
    @{ Name = "Seed-06-Create-Wiki.ps1"; Desc = "Create project wiki with pages" }
)

Write-Host "================================================" -ForegroundColor Cyan
Write-Host " ADO Server 2022 PoC - Full Environment Setup" -ForegroundColor Cyan
Write-Host " Target: $ServerUrl/$CollectionName" -ForegroundColor Cyan
Write-Host "================================================" -ForegroundColor Cyan

$results = @()
$overallStart = Get-Date

foreach ($script in $scripts) {
    $scriptPath = Join-Path $scriptDir $script.Name
    Write-Host "`n" -NoNewline
    Write-Host "================================================================" -ForegroundColor Magenta
    Write-Host " Running: $($script.Name)" -ForegroundColor Magenta
    Write-Host " Purpose: $($script.Desc)" -ForegroundColor Gray
    Write-Host "================================================================" -ForegroundColor Magenta

    if (-not (Test-Path $scriptPath)) {
        Write-Warning "Script not found: $scriptPath"
        $results += @{ Script = $script.Name; Status = "NOT FOUND"; Duration = "N/A" }
        continue
    }

    $start = Get-Date
    try {
        & $scriptPath -ServerUrl $ServerUrl -CollectionName $CollectionName -PAT $PAT
        $duration = [math]::Round(((Get-Date) - $start).TotalSeconds, 1)
        $results += @{ Script = $script.Name; Status = "SUCCESS"; Duration = "${duration}s" }
    }
    catch {
        $duration = [math]::Round(((Get-Date) - $start).TotalSeconds, 1)
        Write-Host "FAILED: $($_.Exception.Message)" -ForegroundColor Red
        $results += @{ Script = $script.Name; Status = "FAILED"; Duration = "${duration}s" }
    }
}

$totalDuration = [math]::Round(((Get-Date) - $overallStart).TotalMinutes, 1)

Write-Host "`n`n================================================" -ForegroundColor Cyan
Write-Host " Seed Execution Summary" -ForegroundColor Cyan
Write-Host "================================================" -ForegroundColor Cyan
Write-Host "  Total time: $totalDuration minutes`n" -ForegroundColor White

foreach ($r in $results) {
    $color = switch ($r.Status) {
        "SUCCESS"   { "Green" }
        "FAILED"    { "Red" }
        "NOT FOUND" { "Yellow" }
    }
    Write-Host "  [$($r.Status.PadRight(9))] $($r.Script) ($($r.Duration))" -ForegroundColor $color
}

$failed = ($results | Where-Object { $_.Status -ne "SUCCESS" }).Count
if ($failed -eq 0) {
    Write-Host "`n  All seed scripts completed. Your PoC environment is ready." -ForegroundColor Green
    Write-Host "  Run 01-Get-ServerInventory.ps1 to create your migration baseline." -ForegroundColor Yellow
}
else {
    Write-Host "`n  $failed script(s) had issues. Review the output above." -ForegroundColor Red
}
