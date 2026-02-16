# Known Issues and Limitations

## Migration Blocker

**ADO Server to Services migration tool for 25H2 is NOT YET PUBLISHED by Microsoft.** Migration testing is completely blocked until Microsoft releases the updated data migration tool that supports 25H2. The existing migration tool only supports ADO Server 2022 and earlier.

## SQL Server 2025 Express

- **NVMe sector alignment crash:** SQL Server 2025 fails to start on NVMe drives without trace flag 1800. See [sql-server-2025-nvme-fix.md](../troubleshooting/sql-server-2025-nvme-fix.md).
- **Build server path artifacts:** The bundled SQL Express 2025 installer contains hardcoded paths from Microsoft's internal build machine. See [sql-server-2025-database-paths.md](../troubleshooting/sql-server-2025-database-paths.md).
- **Recommendation:** Use SQL Express 2022 for production PoC environments until the SQL 2025 bugs are resolved.

## TFVC

TFVC repository creation is completely disabled in 25H2. The error message reads: "Creation of TFVC repositories is disabled in settings." There is no way to re-enable this.

Projects that need to test TFVC migration scenarios must use an older ADO Server version (2022 or earlier).

## Wiki Pages API

The wiki object creates successfully via REST API, but individual page creation returns 404 on 25H2. Wiki pages can be created manually through the web UI but not programmatically via the API.

The seed script (`Seed-06-Create-Wiki.ps1`) creates the wiki object but page population may fail.

## Service Connections API

The service endpoint creation API now requires a `projectReference` field in the request body. Scripts written for ADO Server 2022 will get a 400 error without this field.

## Classic Pipeline API

`JobAuthorizationScope` enum values changed between 2022 and 25H2. Classic pipeline definitions created with old enum values will fail with a 400 error.

## Test Case Visibility

Test Case work items do not appear in the Boards backlog view. This is by design - test cases are only visible through:
- The Test Plans hub
- Custom work item queries that explicitly include the "Test Case" work item type

This is not a bug, but it catches people off guard when they expect to see all work items on the backlog.

## PowerShell 5.1 NTLM Authentication

`Invoke-RestMethod` with `-UseDefaultCredentials` fails with NTLM on 25H2. Use `System.Net.WebClient` or PAT-based authentication as a workaround. See [api-changes-25h2.md](api-changes-25h2.md) for details.
