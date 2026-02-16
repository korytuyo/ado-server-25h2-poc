# SQL Server 2025 Express - Database File Paths Point to Microsoft Build Server

## Symptom

After fixing the NVMe sector alignment crash (trace flag 1800), SQL Server starts briefly then crashes again. The ERRORLOG shows it cannot find database files at paths like:

```
F:\dbs\sh\5uj5\1021_112658\cmd\z\obj\x64retail\sql\mkmastr\databases\model.mdf
F:\dbs\sh\5uj5\1021_112658\cmd\z\obj\x64retail\sql\mkmastr\databases\msdb.mdf
```

These are paths from Microsoft's internal build machine.

## Root Cause

The SQL Express 2025 installer bundled with ADO Server 25H2 contains hardcoded file paths from Microsoft's internal build environment. During installation, the installer was supposed to replace these paths with the actual local installation directory (`C:\Program Files\Microsoft SQL Server\MSSQL17.SQLEXPRESS\MSSQL\DATA\`), but it never did.

The `master` database starts fine (its path was set correctly), but `model`, `msdb`, and `tempdb` all reference the build server paths.

## Fix

Start SQL Server in minimal single-user mode with trace flags to bypass loading model/msdb/tempdb, then use `ALTER DATABASE` to fix the file paths.

### Step 1: Start SQL in single-user mode

Open an elevated PowerShell terminal:

```powershell
$sqlPath = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\MSSQL17.SQLEXPRESS\Setup').SQLBinRoot
& "$sqlPath\sqlservr.exe" -sSQLEXPRESS -m -T1800 -T3608
```

- `-m` = single-user mode
- `-T1800` = NVMe sector alignment fix
- `-T3608` = skip recovery of all databases except master

Leave this terminal running.

### Step 2: Fix database paths

Open a second elevated PowerShell terminal:

```powershell
$sqlcmd = "C:\Program Files\Microsoft SQL Server\Client SDK\ODBC\180\Tools\Binn\SQLCMD.EXE"
$dataDir = "C:\Program Files\Microsoft SQL Server\MSSQL17.SQLEXPRESS\MSSQL\DATA"

# Fix model database
& $sqlcmd -S ".\SQLEXPRESS" -C -Q "ALTER DATABASE model MODIFY FILE (NAME = modeldev, FILENAME = '$dataDir\model.mdf')"
& $sqlcmd -S ".\SQLEXPRESS" -C -Q "ALTER DATABASE model MODIFY FILE (NAME = modellog, FILENAME = '$dataDir\modellog.ldf')"

# Fix msdb database
& $sqlcmd -S ".\SQLEXPRESS" -C -Q "ALTER DATABASE msdb MODIFY FILE (NAME = MSDBData, FILENAME = '$dataDir\MSDBData.mdf')"
& $sqlcmd -S ".\SQLEXPRESS" -C -Q "ALTER DATABASE msdb MODIFY FILE (NAME = MSDBLog, FILENAME = '$dataDir\MSDBLog.ldf')"

# Fix tempdb database
& $sqlcmd -S ".\SQLEXPRESS" -C -Q "ALTER DATABASE tempdb MODIFY FILE (NAME = tempdev, FILENAME = '$dataDir\tempdb.mdf')"
& $sqlcmd -S ".\SQLEXPRESS" -C -Q "ALTER DATABASE tempdb MODIFY FILE (NAME = templog, FILENAME = '$dataDir\templog.ldf')"
```

> **Note:** The `-C` flag is required because ODBC Driver 18 enforces encryption by default. `-C` trusts the self-signed certificate.

### Step 3: Stop the manual instance and restart the service

Go back to the first terminal and press `Ctrl+C` to stop the manual SQL instance. Then restart normally:

```powershell
Restart-Service 'MSSQL$SQLEXPRESS' -Force
```

## Verification

```powershell
$sqlcmd = "C:\Program Files\Microsoft SQL Server\Client SDK\ODBC\180\Tools\Binn\SQLCMD.EXE"
& $sqlcmd -S ".\SQLEXPRESS" -C -Q "SELECT name, physical_name FROM sys.master_files"
```

All paths should now point to the local `MSSQL\DATA` directory.

## Impact

This is a build/packaging defect in the ADO Server 25H2 bundled SQL installer. For production PoC environments, consider using a standalone SQL Server installation rather than the bundled installer.
