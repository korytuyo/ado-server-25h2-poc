# SQL Server 2025 Express - @@SERVERNAME Returns NULL

## Symptom

ADO Server 25H2 configuration wizard fails at the Data Tier validation step with error:

```
TF255513: The SQL Server instance could not be validated.
```

Running `SELECT @@SERVERNAME` in sqlcmd returns NULL.

## Root Cause

The botched SQL Express 2025 installation (see database paths bug) never registered the server name via `sp_addserver`. SQL Server uses this registration to identify itself for replication, linked servers, and client connections. Without it, ADO Server's configuration wizard cannot validate the SQL instance.

## Fix

```powershell
$sqlcmd = "C:\Program Files\Microsoft SQL Server\Client SDK\ODBC\180\Tools\Binn\SQLCMD.EXE"
& $sqlcmd -S "localhost\SqlExpress" -C -Q "EXEC sp_addserver 'KoryPC\SQLEXPRESS', 'local'"
Restart-Service 'MSSQL$SQLEXPRESS' -Force
```

Replace `KoryPC` with your actual machine name. You can find it with:

```powershell
$env:COMPUTERNAME
```

## Verification

```powershell
& $sqlcmd -S "localhost\SqlExpress" -C -Q "SELECT @@SERVERNAME"
```

Should return `YOURPC\SQLEXPRESS`.

After this fix, re-run the ADO Server configuration wizard. The Data Tier validation should pass.

## Additional SQL Configuration

After fixing the server name, additional SQL configuration is needed for ADO Server:

### Microsoft Account Authentication

Windows 11 machines using Microsoft Account login create a mismatch:
- Local profile: `KORYPC\koryt`
- Network auth: `MicrosoftAccount\korytuyo@live.com`

The SQL installer's `/AddCurrentUserAsSqlAdmin` flag may have added the wrong identity. Fix by adding all identities as sysadmin:

```powershell
& $sqlcmd -S "localhost\SqlExpress" -C -Q "
    CREATE LOGIN [BUILTIN\Administrators] FROM WINDOWS;
    EXEC sp_addsrvrolemember 'BUILTIN\Administrators', 'sysadmin';
"
```

### Network Configuration

```powershell
# Set static port 1433 (instead of dynamic)
$regPath = 'HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\MSSQL17.SQLEXPRESS\MSSQLServer\SuperSocketNetLib\Tcp\IPAll'
Set-ItemProperty -Path $regPath -Name 'TcpPort' -Value '1433'
Set-ItemProperty -Path $regPath -Name 'TcpDynamicPorts' -Value ''

# Enable TCP/IP
$tcpPath = 'HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\MSSQL17.SQLEXPRESS\MSSQLServer\SuperSocketNetLib\Tcp'
Set-ItemProperty -Path $tcpPath -Name 'Enabled' -Value 1

# Enable Named Pipes
$npPath = 'HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\MSSQL17.SQLEXPRESS\MSSQLServer\SuperSocketNetLib\Np'
Set-ItemProperty -Path $npPath -Name 'Enabled' -Value 1

# Disable ForceEncryption (SQL 2025 enforces encryption by default, breaks .NET SqlClient)
$superSocketPath = 'HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\MSSQL17.SQLEXPRESS\MSSQLServer\SuperSocketNetLib'
Set-ItemProperty -Path $superSocketPath -Name 'ForceEncryption' -Value 0

# Open firewall
New-NetFirewallRule -DisplayName "SQL Server 1433" -Direction Inbound -Protocol TCP -LocalPort 1433 -Action Allow

# Restart SQL
Restart-Service 'MSSQL$SQLEXPRESS' -Force
```

### ADO Server Connection String

When configuring ADO Server, use `localhost\SqlExpress` not `KoryPC\SqlExpress`. Localhost connects via the `BUILTIN\Administrators` group, which bypasses Microsoft Account identity issues.
