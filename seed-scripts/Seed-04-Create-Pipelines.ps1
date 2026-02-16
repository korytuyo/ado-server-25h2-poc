#Requires -Version 5.1
<#
.SYNOPSIS
    Creates pipeline definitions, service connections, and variable groups.

.DESCRIPTION
    Seeds the PoC environment with:
    - YAML pipeline definitions (committed to repos)
    - Classic pipeline definitions (via REST API)
    - Service connections (Generic and Azure Resource Manager placeholders)
    - Variable groups

    REAL-WORLD: Pipelines are the messiest part of any migration. The definitions
    migrate, but every external reference breaks. Service connections need new
    credentials. Agent pools point to the old server. Variable groups with
    secret values lose their secrets (by design, Microsoft will not migrate secrets).

    GOTCHA: You cannot create a YAML pipeline via REST API alone on ADO Server.
    You create the YAML file in the repo, then create a build definition that
    points to that YAML file. The API call needs the repo ID and the YAML path.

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
    param([string]$Uri, [string]$Method = "GET", [string]$Body = $null)
    $params = @{ Uri = $Uri; Headers = $headers; Method = $Method; TimeoutSec = 120 }
    if ($Body) { $params.Body = $Body }
    try { return Invoke-RestMethod @params }
    catch {
        Write-Warning "API $Method failed: $($_.Exception.Message)"
        if ($_.ErrorDetails.Message) { Write-Warning $_.ErrorDetails.Message }
        return $null
    }
}

function Get-GitCloneUrl {
    param([string]$ProjectName, [string]$RepoName)
    $serverNoProtocol = $ServerUrl -replace '^https?://', ''
    $protocol = if ($ServerUrl -match '^https://') { "https" } else { "http" }
    return "${protocol}://pat:$PAT@$serverNoProtocol/$CollectionName/$ProjectName/_git/$RepoName"
}

Write-Host "========================================" -ForegroundColor Cyan
Write-Host " ADO Server 2022 PoC - Pipeline Seeding" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan

# ===================================================================
# Step 1: Create Service Connections
# ===================================================================
Write-Host "`n[1/4] Creating service connections..." -ForegroundColor Yellow

# GOTCHA: After migration, every service connection needs to be recreated
# because credentials do not transfer. This is by design. Microsoft does not
# migrate secrets across trust boundaries.

$serviceConnections = @(
    @{
        Project = "Contoso-Web"
        Name    = "AzureRM-Dev"
        Type    = "azurerm"
        Desc    = "Azure Resource Manager connection for dev environment"
    },
    @{
        Project = "Contoso-Web"
        Name    = "Docker-Registry"
        Type    = "dockerregistry"
        Desc    = "Container registry for Contoso images"
    },
    @{
        Project = "Platform-Tools"
        Name    = "NuGet-Internal"
        Type    = "externalnugetfeed"
        Desc    = "Internal NuGet feed for shared packages"
    }
)

foreach ($sc in $serviceConnections) {
    Write-Host "  Creating '$($sc.Name)' in $($sc.Project)..." -ForegroundColor Cyan

    # Use a generic endpoint type for the PoC since we do not have real credentials
    # REAL-WORLD: In production, these would be properly configured ARM, Docker, etc.
    # For the PoC, we use Generic type to create the reference that pipelines can point to.
    $scBody = @{
        name          = $sc.Name
        type          = "generic"
        url           = "https://placeholder-$($sc.Type).contoso.com"
        description   = $sc.Desc
        authorization = @{
            scheme     = "UsernamePassword"
            parameters = @{
                username = "placeholder"
                password = "placeholder-for-poc"
            }
        }
    } | ConvertTo-Json -Depth 5

    $scUri = "$baseUrl/$($sc.Project)/_apis/serviceendpoint/endpoints?api-version=$apiVersion"
    $result = Invoke-AdoApi -Uri $scUri -Method POST -Body $scBody
    if ($result) {
        Write-Host "    Created: $($result.name) (ID: $($result.id))" -ForegroundColor Green
    }
}

# ===================================================================
# Step 2: Create Variable Groups
# ===================================================================
Write-Host "`n[2/4] Creating variable groups..." -ForegroundColor Yellow

$varGroups = @(
    @{
        Project = "Contoso-Web"
        Name    = "contoso-shared-vars"
        Vars    = @{
            APP_NAME        = @{ value = "contoso-web"; isSecret = $false }
            RESOURCE_GROUP  = @{ value = "rg-contoso-dev"; isSecret = $false }
            DB_CONNECTION   = @{ value = "Server=tcp:contoso-db.database.windows.net"; isSecret = $true }
        }
    },
    @{
        Project = "Contoso-Web"
        Name    = "contoso-deploy-vars"
        Vars    = @{
            DEPLOY_SLOT     = @{ value = "staging"; isSecret = $false }
            HEALTH_CHECK_URL = @{ value = "https://contoso.azurewebsites.net/health"; isSecret = $false }
        }
    }
)

foreach ($vg in $varGroups) {
    Write-Host "  Creating '$($vg.Name)' in $($vg.Project)..." -ForegroundColor Cyan

    # Get project ID first
    $project = Invoke-AdoApi -Uri "$baseUrl/_apis/projects/$($vg.Project)?api-version=$apiVersion"
    if (-not $project) { continue }

    $variables = @{}
    foreach ($key in $vg.Vars.Keys) {
        $variables[$key] = @{
            value    = $vg.Vars[$key].value
            isSecret = $vg.Vars[$key].isSecret
        }
    }

    $vgBody = @{
        name                  = $vg.Name
        description           = "Variable group for $($vg.Project) pipelines"
        type                  = "Vsts"
        variables             = $variables
        variableGroupProjectReferences = @(
            @{
                projectReference = @{
                    id   = $project.id
                    name = $vg.Project
                }
                name        = $vg.Name
                description = "Variable group for $($vg.Project) pipelines"
            }
        )
    } | ConvertTo-Json -Depth 5

    $vgUri = "$baseUrl/$($vg.Project)/_apis/distributedtask/variablegroups?api-version=$apiVersion"
    $result = Invoke-AdoApi -Uri $vgUri -Method POST -Body $vgBody
    if ($result) {
        Write-Host "    Created: $($result.name) (ID: $($result.id))" -ForegroundColor Green
    }
}

# ===================================================================
# Step 3: Push YAML pipeline files to repos
# ===================================================================
Write-Host "`n[3/4] Pushing YAML pipeline files to repos..." -ForegroundColor Yellow

$yamlPipelines = @(
    @{
        Project  = "Contoso-Web"
        Repo     = "contoso-web-app"
        FileName = "azure-pipelines.yml"
        Content  = @"
# Contoso Web App CI/CD Pipeline
trigger:
  branches:
    include:
      - main
      - release/*

pool:
  vmImage: 'ubuntu-latest'

variables:
  - group: contoso-shared-vars

stages:
  - stage: Build
    displayName: 'Build and Test'
    jobs:
      - job: BuildJob
        displayName: 'Build Application'
        steps:
          - task: NodeTool@0
            inputs:
              versionSpec: '18.x'
            displayName: 'Install Node.js'

          - script: |
              npm install
              npm run build
              npm test
            displayName: 'Install, build, and test'

          - task: PublishBuildArtifacts@1
            inputs:
              pathToPublish: 'dist'
              artifactName: 'webapp'

  - stage: Deploy_Dev
    displayName: 'Deploy to Dev'
    dependsOn: Build
    condition: succeeded()
    jobs:
      - deployment: DeployDev
        displayName: 'Deploy to Dev Environment'
        environment: 'contoso-dev'
        strategy:
          runOnce:
            deploy:
              steps:
                - script: echo "Deploying to dev..."
                  displayName: 'Deploy step'
"@
    },
    @{
        Project  = "Contoso-Web"
        Repo     = "contoso-api"
        FileName = "azure-pipelines.yml"
        Content  = @"
# Contoso API CI Pipeline
trigger:
  branches:
    include:
      - main

pool:
  vmImage: 'ubuntu-latest'

steps:
  - task: DotNetCoreCLI@2
    inputs:
      command: 'restore'
    displayName: 'Restore NuGet packages'

  - task: DotNetCoreCLI@2
    inputs:
      command: 'build'
      arguments: '--configuration Release'
    displayName: 'Build solution'

  - task: DotNetCoreCLI@2
    inputs:
      command: 'test'
      arguments: '--configuration Release --no-build'
    displayName: 'Run tests'
"@
    },
    @{
        Project  = "Platform-Tools"
        Repo     = "platform-cli"
        FileName = "azure-pipelines.yml"
        Content  = @"
# Platform CLI CI Pipeline
trigger:
  branches:
    include:
      - main

pool:
  vmImage: 'windows-latest'

steps:
  - task: PowerShell@2
    inputs:
      targetType: 'inline'
      script: |
        Install-Module Pester -Force -Scope CurrentUser
        Invoke-Pester -Path './tests' -OutputFormat NUnitXml -OutputFile 'test-results.xml'
    displayName: 'Run Pester Tests'

  - task: PublishTestResults@2
    inputs:
      testResultsFormat: 'NUnit'
      testResultsFiles: 'test-results.xml'
    displayName: 'Publish Test Results'
"@
    }
)

foreach ($yaml in $yamlPipelines) {
    Write-Host "  Pushing $($yaml.FileName) to $($yaml.Project)/$($yaml.Repo)..." -ForegroundColor Cyan

    $cloneUrl = Get-GitCloneUrl -ProjectName $yaml.Project -RepoName $yaml.Repo
    $localPath = ".\seed-pipeline-$($yaml.Project)-$($yaml.Repo)"

    if (Test-Path $localPath) { Remove-Item $localPath -Recurse -Force }

    git clone $cloneUrl $localPath 2>&1 | Out-Null
    Push-Location $localPath
    git config user.email "adoadmin@contoso.com"
    git config user.name "ADO Admin"

    Set-Content -Path $yaml.FileName -Value $yaml.Content -Encoding UTF8
    git add $yaml.FileName 2>&1 | Out-Null
    git commit -m "Add CI/CD pipeline definition" 2>&1 | Out-Null
    git push origin main 2>&1 | Out-Null
    Pop-Location

    Write-Host "    Pushed $($yaml.FileName)" -ForegroundColor Green

    # Clean up local clone
    Remove-Item $localPath -Recurse -Force -ErrorAction SilentlyContinue

    # Create the build definition pointing to the YAML file
    $repos = (Invoke-AdoApi -Uri "$baseUrl/$($yaml.Project)/_apis/git/repositories?api-version=$apiVersion").value
    $targetRepo = $repos | Where-Object { $_.name -eq $yaml.Repo }

    if ($targetRepo) {
        $buildDefBody = @{
            name       = "$($yaml.Repo)-ci"
            repository = @{
                id            = $targetRepo.id
                name          = $targetRepo.name
                type          = "TfsGit"
                defaultBranch = "refs/heads/main"
            }
            process    = @{
                type         = 2  # YAML process type
                yamlFilename = $yaml.FileName
            }
            queue      = @{
                name = "Default"
            }
        } | ConvertTo-Json -Depth 5

        $buildDefUri = "$baseUrl/$($yaml.Project)/_apis/build/definitions?api-version=$apiVersion"
        $buildDef = Invoke-AdoApi -Uri $buildDefUri -Method POST -Body $buildDefBody
        if ($buildDef) {
            Write-Host "    Created pipeline definition: $($buildDef.name) (ID: $($buildDef.id))" -ForegroundColor Green
        }
    }
}

# ===================================================================
# Step 4: Create a Classic pipeline
# ===================================================================
Write-Host "`n[4/4] Creating Classic pipeline definition..." -ForegroundColor Yellow

# GOTCHA: Classic pipelines use a different process type (1 = designer/classic, 2 = YAML).
# Classic pipelines are the ones with the visual designer. They still work in Services
# but Microsoft is pushing everyone toward YAML. After migration, Classic pipelines
# function but their task references may need version updates.

$repos = (Invoke-AdoApi -Uri "$baseUrl/Contoso-Web/_apis/git/repositories?api-version=$apiVersion").value
$webAppRepo = $repos | Where-Object { $_.name -eq "contoso-web-app" }

if ($webAppRepo) {
    $classicBody = @{
        name       = "contoso-web-classic-build"
        repository = @{
            id            = $webAppRepo.id
            name          = $webAppRepo.name
            type          = "TfsGit"
            defaultBranch = "refs/heads/main"
        }
        process    = @{
            type   = 1  # Classic/Designer
            phases = @(
                @{
                    name = "Build Phase"
                    steps = @(
                        @{
                            displayName = "Use Node 18"
                            task        = @{ id = "FE47E961-9FA8-4106-8071-8C97076ED8EA"; versionSpec = "0.*" }
                            inputs      = @{ versionSpec = "18.x" }
                        }
                    )
                }
            )
        }
        queue      = @{ name = "Default" }
    } | ConvertTo-Json -Depth 10

    $classicUri = "$baseUrl/Contoso-Web/_apis/build/definitions?api-version=$apiVersion"
    $classicDef = Invoke-AdoApi -Uri $classicUri -Method POST -Body $classicBody
    if ($classicDef) {
        Write-Host "  Created Classic pipeline: $($classicDef.name) (ID: $($classicDef.id))" -ForegroundColor Green
    }
}

# Legacy-App Classic pipeline
$legacyRepos = (Invoke-AdoApi -Uri "$baseUrl/Legacy-App/_apis/git/repositories?api-version=$apiVersion").value
$legacyGhostRepo = $legacyRepos | Where-Object { $_.name -eq "legacy-experiments" }

# Create a Classic pipeline for Legacy-App (even though repo is empty, the definition exists)
if ($legacyGhostRepo) {
    $legacyBuildBody = @{
        name       = "legacy-app-build"
        repository = @{
            id            = $legacyGhostRepo.id
            name          = $legacyGhostRepo.name
            type          = "TfsGit"
            defaultBranch = "refs/heads/main"
        }
        process    = @{
            type   = 1
            phases = @(@{
                name  = "Build"
                steps = @(@{
                    displayName = "Build Legacy App"
                    task        = @{ id = "D9BAFED4-0B18-4F58-968D-86655B4D2CE9"; versionSpec = "2.*" }
                    inputs      = @{ script = "echo Building legacy app..." }
                })
            })
        }
        queue = @{ name = "Default" }
    } | ConvertTo-Json -Depth 10

    $legacyBuildUri = "$baseUrl/Legacy-App/_apis/build/definitions?api-version=$apiVersion"
    $legacyBuild = Invoke-AdoApi -Uri $legacyBuildUri -Method POST -Body $legacyBuildBody
    if ($legacyBuild) {
        Write-Host "  Created Classic pipeline: $($legacyBuild.name) for Legacy-App" -ForegroundColor Green
    }
}

Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host " Pipeline Seeding Complete" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "  Service Connections: 3 (will break post-migration)" -ForegroundColor Green
Write-Host "  Variable Groups:    2 (secrets will not migrate)" -ForegroundColor Green
Write-Host "  YAML Pipelines:     3 (definitions + YAML files in repos)" -ForegroundColor Green
Write-Host "  Classic Pipelines:  2 (designer-based builds)" -ForegroundColor Green
Write-Host "`n  Next step: Run Seed-05-Create-TestPlans.ps1" -ForegroundColor Yellow
