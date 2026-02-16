# ADO Server 25H2 API Changes and Breaking Differences

Changes discovered in ADO Server 25H2 compared to ADO Server 2022.

## URL Structure

25H2 dropped the `/tfs` prefix from all URLs.

| Version | Base URL |
|---------|----------|
| ADO Server 2022 | `http://localhost:8080/tfs` |
| ADO Server 25H2 | `http://localhost:8080` |

Collection access:
- **Old:** `http://localhost:8080/tfs/DefaultCollection/`
- **New:** `http://localhost:8080/DefaultCollection/`

Any scripts, bookmarks, or configurations referencing `/tfs` must be updated.

## Test Plans API

The test plans API endpoint changed:

| Operation | Old (2022) | New (25H2) |
|-----------|-----------|------------|
| List/Create plans | `_apis/test/plans` | `_apis/testplan/plans` |
| Create suite | URL path parameter | `parentSuite` in request body |
| Add test cases | `POST .../testcases/{ids}` | `POST .../TestCase` with body |

The old `_apis/test/plans` endpoint returns 404 on 25H2.

### Adding test cases to suites

```json
POST _apis/testplan/Plans/{planId}/suites/{suiteId}/TestCase

[
  {
    "pointAssignments": [],
    "workItem": { "id": 42 }
  }
]
```

## Service Connections API

The service endpoint creation API now requires a `projectReference` in the request body. Without it, the API returns 400.

```json
{
  "name": "my-connection",
  "type": "generic",
  "url": "https://example.com",
  "authorization": { ... },
  "serviceEndpointProjectReferences": [
    {
      "projectReference": {
        "id": "project-guid",
        "name": "ProjectName"
      },
      "name": "my-connection"
    }
  ]
}
```

## Classic Pipelines API

`JobAuthorizationScope` enum values changed between 2022 and 25H2. Using the old enum values results in a 400 error. Check the API documentation for the current valid values.

## TFVC

TFVC repository creation is completely disabled in 25H2:

```
Error: "Creation of TFVC repositories is disabled in settings"
```

Projects that need TFVC-like testing must use Git with the CMMI process template instead. There is no setting to re-enable TFVC creation.

## PowerShell Invoke-RestMethod

PowerShell 5.1's `Invoke-RestMethod` with `-UseDefaultCredentials` fails with NTLM authentication on 25H2.

### Workaround

Use `System.Net.WebClient` instead:

```powershell
$wc = New-Object System.Net.WebClient
$wc.UseDefaultCredentials = $true
$result = $wc.DownloadString("http://localhost:8080/DefaultCollection/_apis/projects?api-version=7.0")
```

Or use PAT-based authentication:

```powershell
$base64Auth = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes(":$PAT"))
$headers = @{ Authorization = "Basic $base64Auth" }
Invoke-RestMethod -Uri $uri -Headers $headers
```

> **Note:** The `-Authentication` parameter on `Invoke-RestMethod` requires PowerShell 7, which is not installed by default on Windows 11.
