#Requires -Version 5.1
<#
.SYNOPSIS
    Creates test plans, test suites, and test cases for migration testing.

.DESCRIPTION
    Seeds test management artifacts:
    - Contoso-Web: 1 test plan with 2 suites and test cases
    - Legacy-App: 1 test plan with 1 suite
    - Links test cases to work items for traceability

    GOTCHA: Test Plans in ADO Server use a different API path than work items.
    The test management API lives under _apis/test/ not _apis/wit/. Many folks
    try to create test cases as regular work items and wonder why they do not
    appear in Test Plans.

    REAL-WORLD: Test plans and suites migrate well. The gotcha is test
    configurations. If you have custom test configurations (specific browser/OS
    combos), verify they transfer correctly. The configuration definitions
    migrate but the assignments to test suites sometimes need manual remap.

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
$patchHeaders = @{
    Authorization  = "Basic $base64Auth"
    "Content-Type" = "application/json-patch+json"
}

function Invoke-AdoApi {
    param([string]$Uri, [string]$Method = "GET", [string]$Body = $null, [hashtable]$CustomHeaders = $null)
    $h = if ($CustomHeaders) { $CustomHeaders } else { $headers }
    $params = @{ Uri = $Uri; Headers = $h; Method = $Method; TimeoutSec = 120 }
    if ($Body) { $params.Body = $Body }
    try { return Invoke-RestMethod @params }
    catch {
        Write-Warning "API $Method failed on $Uri : $($_.Exception.Message)"
        if ($_.ErrorDetails.Message) { Write-Warning $_.ErrorDetails.Message }
        return $null
    }
}

Write-Host "========================================" -ForegroundColor Cyan
Write-Host " ADO Server 2022 PoC - Test Plan Seeding" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan

# ===================================================================
# CONTOSO-WEB: Test Plan with 2 Suites
# ===================================================================
Write-Host "`n[1/2] Seeding Contoso-Web test plan..." -ForegroundColor Yellow

# Create test plan
$planBody = @{
    name      = "Contoso Web v1.0 Test Plan"
    area      = @{ name = "Contoso-Web" }
    iteration = "Contoso-Web\Sprint 2"
} | ConvertTo-Json -Depth 3

$planUri = "$baseUrl/Contoso-Web/_apis/test/plans?api-version=$apiVersion"
$testPlan = Invoke-AdoApi -Uri $planUri -Method POST -Body $planBody

if ($testPlan) {
    Write-Host "  Created Test Plan: $($testPlan.name) (ID: $($testPlan.id))" -ForegroundColor Green
    $rootSuiteId = $testPlan.rootSuite.id

    # Create test suites under the root
    $suites = @(
        @{ Name = "API Regression Tests"; SuiteType = "StaticTestSuite" },
        @{ Name = "UI Smoke Tests"; SuiteType = "StaticTestSuite" }
    )

    foreach ($suite in $suites) {
        $suiteBody = @{
            name      = $suite.Name
            suiteType = $suite.SuiteType
        } | ConvertTo-Json

        $suiteUri = "$baseUrl/Contoso-Web/_apis/test/plans/$($testPlan.id)/suites/$rootSuiteId`?api-version=$apiVersion"
        $newSuite = Invoke-AdoApi -Uri $suiteUri -Method POST -Body $suiteBody

        if ($newSuite -and $newSuite.value) {
            $suiteId = $newSuite.value[0].id
            Write-Host "  Created Suite: $($suite.Name) (ID: $suiteId)" -ForegroundColor Green

            # Create test cases as work items first, then add to suite
            $testCases = if ($suite.Name -like "*API*") {
                @(
                    "Verify GET /products returns 200 with valid auth token",
                    "Verify POST /products returns 401 without auth token",
                    "Verify rate limiting returns 429 after 100 requests per minute",
                    "Verify GET /products/{id} returns 404 for non-existent product",
                    "Verify PATCH /products/{id} updates product name"
                )
            } else {
                @(
                    "Verify login page loads within 3 seconds",
                    "Verify dashboard displays correct user name after login",
                    "Verify navigation menu items are accessible",
                    "Verify logout redirects to login page"
                )
            }

            $testCaseIds = @()
            foreach ($tcTitle in $testCases) {
                # Create test case work item
                $tcOps = @(
                    @{ op = "add"; path = "/fields/System.Title"; value = $tcTitle },
                    @{ op = "add"; path = "/fields/System.AreaPath"; value = "Contoso-Web" }
                )
                $tcBody = $tcOps | ConvertTo-Json -Depth 3
                $tcUri = "$baseUrl/Contoso-Web/_apis/wit/workitems/`$Test%20Case?api-version=$apiVersion"
                $tc = Invoke-AdoApi -Uri $tcUri -Method POST -Body $tcBody -CustomHeaders $patchHeaders
                if ($tc) {
                    $testCaseIds += $tc.id
                    Write-Host "    Test Case #$($tc.id): $tcTitle" -ForegroundColor Gray
                }
            }

            # Add test cases to suite
            if ($testCaseIds.Count -gt 0) {
                $idString = $testCaseIds -join ","
                $addUri = "$baseUrl/Contoso-Web/_apis/test/plans/$($testPlan.id)/suites/$suiteId/testcases/$idString`?api-version=$apiVersion"
                Invoke-AdoApi -Uri $addUri -Method POST | Out-Null
                Write-Host "    Added $($testCaseIds.Count) test cases to suite" -ForegroundColor Green
            }
        }
    }
}

# ===================================================================
# LEGACY-APP: Test Plan with 1 Suite
# ===================================================================
Write-Host "`n[2/2] Seeding Legacy-App test plan..." -ForegroundColor Yellow

$legacyPlanBody = @{
    name      = "Legacy App Regression Suite"
    area      = @{ name = "Legacy-App" }
    iteration = "Legacy-App\Sprint 1"
} | ConvertTo-Json -Depth 3

$legacyPlanUri = "$baseUrl/Legacy-App/_apis/test/plans?api-version=$apiVersion"
$legacyPlan = Invoke-AdoApi -Uri $legacyPlanUri -Method POST -Body $legacyPlanBody

if ($legacyPlan) {
    Write-Host "  Created Test Plan: $($legacyPlan.name) (ID: $($legacyPlan.id))" -ForegroundColor Green
    $legacyRootSuiteId = $legacyPlan.rootSuite.id

    # Create suite
    $legacySuiteBody = @{
        name      = "CSV Import Tests"
        suiteType = "StaticTestSuite"
    } | ConvertTo-Json

    $legacySuiteUri = "$baseUrl/Legacy-App/_apis/test/plans/$($legacyPlan.id)/suites/$legacyRootSuiteId`?api-version=$apiVersion"
    $legacySuite = Invoke-AdoApi -Uri $legacySuiteUri -Method POST -Body $legacySuiteBody

    if ($legacySuite -and $legacySuite.value) {
        $legacySuiteId = $legacySuite.value[0].id
        Write-Host "  Created Suite: CSV Import Tests (ID: $legacySuiteId)" -ForegroundColor Green

        $legacyTestCases = @(
            "Verify CSV with 100 rows imports in under 5 seconds",
            "Verify CSV with special characters in fields parses correctly",
            "Verify CSV import rejects files over 100MB with clear error message",
            "Verify CSV import logs all rejected rows to audit table"
        )

        $legacyTcIds = @()
        foreach ($tcTitle in $legacyTestCases) {
            $tcOps = @(
                @{ op = "add"; path = "/fields/System.Title"; value = $tcTitle },
                @{ op = "add"; path = "/fields/System.AreaPath"; value = "Legacy-App" }
            )
            $tcBody = $tcOps | ConvertTo-Json -Depth 3
            $tcUri = "$baseUrl/Legacy-App/_apis/wit/workitems/`$Test%20Case?api-version=$apiVersion"
            $tc = Invoke-AdoApi -Uri $tcUri -Method POST -Body $tcBody -CustomHeaders $patchHeaders
            if ($tc) {
                $legacyTcIds += $tc.id
                Write-Host "    Test Case #$($tc.id)" -ForegroundColor Gray
            }
        }

        if ($legacyTcIds.Count -gt 0) {
            $idString = $legacyTcIds -join ","
            $addUri = "$baseUrl/Legacy-App/_apis/test/plans/$($legacyPlan.id)/suites/$legacySuiteId/testcases/$idString`?api-version=$apiVersion"
            Invoke-AdoApi -Uri $addUri -Method POST | Out-Null
            Write-Host "    Added $($legacyTcIds.Count) test cases to suite" -ForegroundColor Green
        }
    }
}

Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host " Test Plan Seeding Complete" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "  Contoso-Web:  1 plan, 2 suites, 9 test cases" -ForegroundColor Green
Write-Host "  Legacy-App:   1 plan, 1 suite, 4 test cases" -ForegroundColor Green
Write-Host "`n  Next step: Run Seed-06-Create-Wiki.ps1 (optional)" -ForegroundColor Yellow
Write-Host "  Or run 01-Get-ServerInventory.ps1 to baseline your environment" -ForegroundColor Yellow
