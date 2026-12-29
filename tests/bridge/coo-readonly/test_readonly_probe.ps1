#Requires -Version 5.1
param([Parameter(Mandatory)][string]$Probe, [Parameter(Mandatory)][int]$MockPort)
$ErrorActionPreference='Stop'
. $Probe
function Assert-Equal($Actual,$Expected,[string]$Name) {
    if ("$Actual" -cne "$Expected") { throw "FAIL $Name : <$Actual> not <$Expected>" }
    Write-Host "PASS $Name"
}
function Assert-Throws([scriptblock]$Action,[string]$Name) {
    $thrown = $false
    try { & $Action | Out-Null } catch { $thrown = $true }
    if (-not $thrown) { throw "FAIL $Name : expected stop" }
    Write-Host "PASS $Name"
}
$xml = Get-CooCompanyExportXml
Assert-Equal ([xml]$xml).ENVELOPE.HEADER.TALLYREQUEST 'Export' 'export only'
Assert-Equal ([xml]$xml).ENVELOPE.HEADER.ID 'List of Companies' 'company collection only'
$sample = '<ENVELOPE><BODY><COMPANY NAME="Synthetic A"/><COMPANY><NAME>Synthetic B</NAME></COMPANY><COMPANY NAME="Synthetic A"/></BODY></ENVELOPE>'
Assert-Equal (@(Get-CooCompanyNames -Bytes ([Text.Encoding]::UTF8.GetBytes($sample))) -join '|') 'Synthetic A|Synthetic B' 'UTF8 and dedup'
$utf16 = [Text.Encoding]::Unicode.GetPreamble() + [Text.Encoding]::Unicode.GetBytes($sample)
Assert-Equal (@(Get-CooCompanyNames -Bytes ([byte[]]$utf16)) -join '|') 'Synthetic A|Synthetic B' 'UTF16 BOM'
Assert-Throws { Get-CooCompanyNames -Bytes ([Text.Encoding]::UTF8.GetBytes('<ENVELOPE><LINEERROR>no</LINEERROR></ENVELOPE>')) } 'Tally error rejected'
Assert-Throws { Get-CooCompanyNames -Bytes ([Text.Encoding]::UTF8.GetBytes('<ENVELOPE><STATUS>0</STATUS><COMPANY NAME="Synthetic A"/></ENVELOPE>')) } 'zero status rejected'
Assert-Throws { Get-CooCompanyNames -Bytes ([Text.Encoding]::UTF8.GetBytes('<!DOCTYPE e [<!ENTITY x SYSTEM "file:///C:/Windows/win.ini">]><e><COMPANY NAME="&x;"/></e>')) } 'DTD blocked'
Assert-Throws { Get-CooCompanyNames -Bytes ([Text.Encoding]::UTF8.GetBytes('<ENVELOPE/>')) } 'empty company list rejected'
Assert-Throws { Get-CooCompanyNames -Bytes ([Text.Encoding]::UTF8.GetBytes('<ENVELOPE>')) } 'malformed XML rejected'
Assert-Throws { Invoke-CooPreflight -LocalPort 9000 -Install '\\remote\Tally' -Data '\\remote\Tally\Data' } 'network path denied before connection'

# Pure synthetic process and listener fixtures. No real Windows process is inspected.
function Get-CimInstance {
    param($ClassName,$Filter)
    [pscustomobject]@{ExecutablePath='C:\Synthetic\tally.exe'; ProcessId=1234}
}
function Get-NetTCPConnection {
    param($State,$ErrorAction)
    [pscustomobject]@{LocalAddress='0.0.0.0';LocalPort=9000;OwningProcess=1234}
}
Assert-Equal (Get-CooVerifiedListeners -Exe 'C:\Synthetic\tally.exe' -LocalPort 9000) 1234 'expected listener PID'
Assert-Throws { Get-CooVerifiedListeners -Exe 'C:\Wrong\tally.exe' -LocalPort 9000 } 'wrong executable denied'
Assert-Throws { Get-CooVerifiedListeners -Exe 'C:\Synthetic\tally.exe' -LocalPort 19000 } 'wrong port denied'
function Get-NetTCPConnection {
    param($State,$ErrorAction)
    [pscustomobject]@{LocalAddress='0.0.0.0';LocalPort=9000;OwningProcess=9999}
}
Assert-Throws { Get-CooVerifiedListeners -Exe 'C:\Synthetic\tally.exe' -LocalPort 9000 } 'unowned listener denied'

# Fixture server accepts exactly one export request then returns a redirect for the second.
Assert-Equal (@(Invoke-CooCompanyExport -LocalPort $MockPort) -join '|') 'Synthetic A|Synthetic B' 'real localhost XML transport'
Assert-Throws { Invoke-CooCompanyExport -LocalPort $MockPort } 'redirect refusal'
Write-Host 'All 16 probe checks passed. No Tally or Supabase service used.'
