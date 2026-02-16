# SQL Server 2025 Express - NVMe Sector Alignment Crash

## Symptom

SQL Server 2025 Express crashes immediately on startup. The ERRORLOG shows:

```
256 misaligned log IOs
```

The service starts, writes a few lines to ERRORLOG, then terminates.

## Root Cause

Modern NVMe drives report 512-byte logical sectors but use 4K physical sectors. SQL Server 2025 detects misaligned I/O operations on the master database file (`master.mdf`) and hits an internal limit of 256 misaligned log I/Os, then shuts itself down.

This affects any machine with NVMe storage running Windows 11 24H2. The issue is specific to SQL Server 2025 - SQL Server 2022 and earlier handle this transparently.

## Fix

Add trace flag 1800 to SQL Server startup parameters. This forces SQL Server to use the physical sector size for I/O alignment.

```powershell
New-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\MSSQL17.SQLEXPRESS\MSSQLServer\Parameters' -Name 'SQLArg3' -Value '-T1800' -PropertyType String
```

Then restart the SQL Server service:

```powershell
Restart-Service 'MSSQL$SQLEXPRESS' -Force
```

## Verification

After restarting, check the ERRORLOG for successful startup:

```powershell
$logPath = "C:\Program Files\Microsoft SQL Server\MSSQL17.SQLEXPRESS\MSSQL\Log\ERRORLOG"
Get-Content $logPath -Tail 20
```

You should see "Recovery is complete" and "SQL Server is now ready for client connections" instead of the misaligned I/O errors.

## Impact

Without this fix, SQL Server will not start on any machine with NVMe storage running Windows 11 24H2. This is a prerequisite for all subsequent steps.

## References

- Trace flag 1800 forces SQL Server to use the physical sector size (4K) for log file I/O alignment
- This flag is safe for production use and is already recommended by Microsoft for certain NVMe configurations
