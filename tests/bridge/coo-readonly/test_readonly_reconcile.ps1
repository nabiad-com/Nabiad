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
Check $xml.ENVELOPE.HEADER.ID 'Day Book' 'day book only'
Check $xml.ENVELOPE.BODY.DESC.STATICVARIABLES.SVCURRENTCOMPANY 'Synthetic Factory' 'explicit company'
Check $xml.ENVELOPE.BODY.DESC.STATICVARIABLES.SVCURRENTDATE '02-Jan-2026' 'explicit date'
Reject { Get-CooDayExportXml -CompanyName 'A & B' -Day $day } 'ambiguous company denied'
$sample='<ENVELOPE><VOUCHER REMOTEID="beta_2"><DATE>20260102</DATE><NARRATION>&#4; Synthetic only</NARRATION></VOUCHER><VOUCHER><DATE>20260102</DATE><GUID>Alpha-1</GUID></VOUCHER></ENVELOPE>'
$fp=Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes($sample)) -Day $day
Check $fp.Count 2 'two voucher IDs'
Check $fp.IdSha256 '99db012182eedc1d01b8cc0a6da7b87a7a062f28e7362bc9c2b353ac3cb82451' 'canonical cross-platform checksum'
$fp2=Get-CooVoucherFingerprint -Bytes ([byte[]]([Text.Encoding]::Unicode.GetPreamble()+[Text.Encoding]::Unicode.GetBytes($sample))) -Day $day
Check $fp2.IdSha256 $fp.IdSha256 'UTF16 parity'
Reject { Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes($sample.Replace('20260102','20260103'))) -Day $day } 'wrong date rejected'
Reject { Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes($sample.Replace('beta_2','alpha-1'))) -Day $day } 'duplicate ID rejected'
Reject { Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes($sample.Replace('Alpha-1',''))) -Day $day } 'missing ID rejected'
Reject { Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes('<ENVELOPE><LINEERROR>denied</LINEERROR></ENVELOPE>')) -Day $day } 'Tally error rejected'
Reject { Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes('<!DOCTYPE e [<!ENTITY x SYSTEM "file:///C:/Windows/win.ini">]><ENVELOPE>&x;</ENVELOPE>')) -Day $day } 'external entity rejected'
$net=Invoke-CooDayFingerprint -LocalPort $MockPort -CompanyName 'Synthetic Factory' -Day $day
Check $net.IdSha256 $fp.IdSha256 'real localhost bounded day export'
Reject { Invoke-CooDayFingerprint -LocalPort $MockPort -CompanyName 'Synthetic Factory' -Day $day } 'redirect denied'
Write-Host 'All 15 reconciliation checks passed. No real Tally or Supabase.'
