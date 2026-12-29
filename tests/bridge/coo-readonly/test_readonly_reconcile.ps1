#Requires -Version 5.1
param([Parameter(Mandatory)][string]$Reconcile,[Parameter(Mandatory)][int]$MockPort)
$ErrorActionPreference='Stop'
. $Reconcile
function Check($Actual,$Expected,[string]$Name) {
    if ("$Actual" -cne "$Expected") { throw "FAIL $Name : <$Actual> not <$Expected>" }
    Write-Host "PASS $Name"
}
function Reject([scriptblock]$Action,[string]$Name) {
    $thrown=$false
    try { & $Action | Out-Null } catch { $thrown=$true }
    if (-not $thrown) { throw "FAIL $Name" }
    Write-Host "PASS $Name"
}
$day=[datetime]'2026-01-02'
$xml=[xml](Get-CooDayExportXml -CompanyName 'Synthetic Factory' -Day $day)
Check $xml.ENVELOPE.HEADER.TALLYREQUEST 'Export' 'export only'
Check $xml.ENVELOPE.HEADER.ID 'DayBook' 'day book only'
Check $xml.ENVELOPE.BODY.DESC.STATICVARIABLES.SVCURRENTCOMPANY 'Synthetic Factory' 'explicit company'
foreach ($tag in @('SVCURRENTDATE','SVFROMDATE','SVTODATE')) {
    $value=$xml.SelectSingleNode("/ENVELOPE/BODY/DESC/STATICVARIABLES/$tag")
    Check $value.InnerText '2-Jan-2026' "$tag explicit date"
    Check $value.GetAttribute('TYPE') 'Date' "$tag typed date"
}
Reject { Get-CooDayExportXml -CompanyName 'A & B' -Day $day } 'ambiguous company denied'
$sample='<ENVELOPE><VOUCHER REMOTEID="beta_2"><DATE>20260102</DATE><NARRATION>&#4; Synthetic only</NARRATION></VOUCHER><VOUCHER><DATE>20260102</DATE><GUID>Alpha-1</GUID></VOUCHER></ENVELOPE>'
$fp=Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes($sample)) -Day $day
Check $fp.Count 2 'two voucher IDs'
Check $fp.IdSha256 '99db012182eedc1d01b8cc0a6da7b87a7a062f28e7362bc9c2b353ac3cb82451' 'canonical cross-platform checksum'
$fp2=Get-CooVoucherFingerprint -Bytes ([byte[]]([Text.Encoding]::Unicode.GetPreamble()+[Text.Encoding]::Unicode.GetBytes($sample))) -Day $day
Check $fp2.IdSha256 $fp.IdSha256 'UTF16 parity'
foreach ($format in @('2026-01-02','2-Jan-2026','02-Jan-2026')) {
    $formatted=Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes($sample.Replace('20260102',$format))) -Day $day
    Check $formatted.IdSha256 $fp.IdSha256 "unambiguous date format $format"
}
Reject { Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes($sample.Replace('20260102','20260103'))) -Day $day } 'wrong date rejected'
Reject { Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes($sample.Replace('20260102','01/02/26'))) -Day $day } 'ambiguous date rejected'
Reject { Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes($sample.Replace('<DATE>20260102</DATE>',''))) -Day $day } 'missing date rejected'
Reject { Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes($sample.Replace('<DATE>20260102</DATE>','<DATE>20260102</DATE><DATE>20260102</DATE>'))) -Day $day } 'duplicate date rejected'
Reject { Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes($sample.Replace('<DATE>20260102</DATE>','<DATE><X>20260102</X></DATE>'))) -Day $day } 'nested date rejected'
$diagnostic=''
try { Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes($sample.Replace('20260102','20260103'))) -Day $day | Out-Null } catch { $diagnostic=$_.Exception.Message }
Check $diagnostic 'Voucher date validation rejected. REQUESTED=2026-01-02 TOTAL=2 MISSING_DATE=0 INVALID_DATE=0 OUTSIDE_DATE=2. No IDs or data emitted.' 'aggregate diagnostics only'
$diagnostic=''
try { Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes('<ENVELOPE><SECRET>synthetic-secret</SECRET></BROKEN>')) -Day $day | Out-Null } catch { $diagnostic=$_.Exception.Message }
Check $diagnostic 'Malformed or prohibited Tally XML; no raw payload displayed.' 'malformed XML error sanitized'
Reject { Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes($sample.Replace('beta_2','alpha-1'))) -Day $day } 'duplicate ID rejected'
Reject { Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes($sample.Replace('Alpha-1',''))) -Day $day } 'missing ID rejected'
Reject { Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes('<ENVELOPE><LINEERROR>denied</LINEERROR></ENVELOPE>')) -Day $day } 'Tally error rejected'
Reject { Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes('<!DOCTYPE e [<!ENTITY x SYSTEM "file:///C:/Windows/win.ini">]><ENVELOPE>&x;</ENVELOPE>')) -Day $day } 'external entity rejected'
$net=Invoke-CooDayFingerprint -LocalPort $MockPort -CompanyName 'Synthetic Factory' -Day $day
Check $net.IdSha256 $fp.IdSha256 'real localhost bounded day export'
Reject { Invoke-CooDayFingerprint -LocalPort $MockPort -CompanyName 'Synthetic Factory' -Day $day } 'redirect denied'
Write-Host 'All reconciliation checks passed. No real Tally or Supabase.'
