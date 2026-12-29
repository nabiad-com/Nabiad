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
    Check $value.InnerText '20260102' "$tag explicit date"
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
Check $diagnostic 'Voucher date validation rejected. REQUESTED=2026-01-02 TOTAL=2 MISSING_DATE=0 INVALID_DATE=0 OUTSIDE_DATE=2 DISTINCT_DATES=1 RETURNED_DATE_COUNTS=2026-01-03:2. No IDs or voucher contents emitted.' 'aggregate diagnostics only'
$mixed='<ENVELOPE><VOUCHER><DATE>20260103</DATE><GUID>private-id</GUID></VOUCHER><VOUCHER><DATE>20260104</DATE></VOUCHER></ENVELOPE>'
$diagnostic=''
try { Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes($mixed)) -Day $day | Out-Null } catch { $diagnostic=$_.Exception.Message }
Check $diagnostic 'Voucher date validation rejected. REQUESTED=2026-01-02 TOTAL=2 MISSING_DATE=0 INVALID_DATE=0 OUTSIDE_DATE=2 DISTINCT_DATES=2 RETURNED_DATE_COUNTS=2026-01-03:1,2026-01-04:1. No IDs or voucher contents emitted.' 'wrong dates summarized without IDs'
$metadataSample=$sample.Replace('<ENVELOPE>','<ENVELOPE><SVCURRENTCOMPANY>Synthetic Factory</SVCURRENTCOMPANY>')
$meta=Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes($metadataSample)) -Day $day -CompanyName 'Synthetic Factory'
Check $meta.IdSha256 $fp.IdSha256 'matching file company metadata'
Reject { Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes($metadataSample)) -Day $day -CompanyName 'Other Factory' } 'wrong file company metadata rejected'
$localPath=Join-Path $env:RUNNER_TEMP ('coo-synthetic-'+[guid]::NewGuid()+'.xml')
try {
    [IO.File]::WriteAllText($localPath,$metadataSample,[Text.Encoding]::UTF8)
    $local=Get-CooVoucherFingerprint -Bytes (Get-CooLocalExportBytes -Path $localPath -Root (Join-Path $env:RUNNER_TEMP 'Tally')) -Day $day -CompanyName 'Synthetic Factory'
    Check $local.IdSha256 $fp.IdSha256 'file-only fingerprint parity'
    Reject { Get-CooLocalExportBytes -Path $localPath -Root $env:RUNNER_TEMP } 'installation-tree file refused'
    Reject { Get-CooLocalExportBytes -Path '\\server\share\probe.xml' -Root $env:RUNNER_TEMP } 'network export path refused'
    Reject { Get-CooLocalExportBytes -Path ($localPath+':stream') -Root $env:RUNNER_TEMP } 'alternate data stream refused'
} finally { Remove-Item -LiteralPath $localPath -ErrorAction SilentlyContinue }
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
# Optional content evidence on synthetic documents.
$rich='<ENVELOPE><VOUCHER VCHTYPE="Sales"><DATE>20260102</DATE><GUID>alpha-1</GUID><VOUCHERTYPENAME>Sales</VOUCHERTYPENAME><VOUCHERNUMBER>101</VOUCHERNUMBER><ALLLEDGERENTRIES.LIST><LEDGERNAME>Example Debtor</LEDGERNAME><AMOUNT>-100.00</AMOUNT></ALLLEDGERENTRIES.LIST><ALLINVENTORYENTRIES.LIST><STOCKITEMNAME>Example Item</STOCKITEMNAME><ACTUALQTY>2 nos</ACTUALQTY><BILLEDQTY>2 nos</BILLEDQTY><ACCOUNTINGALLOCATIONS.LIST><LEDGERNAME>Example Revenue</LEDGERNAME><AMOUNT>100.00</AMOUNT></ACCOUNTINGALLOCATIONS.LIST></ALLINVENTORYENTRIES.LIST></VOUCHER><VOUCHER VCHTYPE="Stock Journal" REMOTEID="beta_2"><DATE>20260102</DATE><INVENTORYENTRIESOUT.LIST><STOCKITEMNAME>Example Material</STOCKITEMNAME><ACTUALQTY>1 kg</ACTUALQTY></INVENTORYENTRIESOUT.LIST></VOUCHER></ENVELOPE>'
function Evidence([string]$Xml) {
    Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes($Xml)) -Day $day -CompanyName 'Synthetic Factory' -IncludeContentEvidence
}
$ev=Evidence $rich
Check $ev.IdSha256 $fp.IdSha256 'content mode preserves identity digest'
Check $ev.ContentEvidence.TypeCount 2 'two types'
Check $ev.ContentEvidence.LedgerRows 1 'direct ledger count'
Check $ev.ContentEvidence.InventoryRows 2 'inventory count including manufacturing'
Check $ev.ContentEvidence.AllocationRows 1 'nested accounting allocation count'
Check $ev.ContentEvidence.NoEntryVouchers 0 'voucher entry coverage'
Check (Evidence $rich).ContentEvidence.ContentSha256 $ev.ContentEvidence.ContentSha256 'repeatable selected content'
$changed=Evidence ($rich.Replace('-100.00','-101.00'))
Check $changed.IdSha256 $ev.IdSha256 'identity unaffected by amount change'
Check ($changed.ContentEvidence.ContentSha256 -cne $ev.ContentEvidence.ContentSha256) $true 'amount change detected'
Check ((Evidence ($rich.Replace('2 nos','3 nos'))).ContentEvidence.ContentSha256 -cne $ev.ContentEvidence.ContentSha256) $true 'quantity change detected'
$x=[xml]$rich
$first=$x.DocumentElement.FirstChild
$null=$x.DocumentElement.RemoveChild($first)
$null=$x.DocumentElement.AppendChild($first)
Check (Evidence $x.OuterXml).ContentEvidence.ContentSha256 $ev.ContentEvidence.ContentSha256 'voucher order independent'
Reject { Evidence ($rich.Replace('<AMOUNT>-100.00</AMOUNT>','')) } 'missing ledger amount rejected'
Reject { Evidence ($rich.Replace('<ACTUALQTY>1 kg</ACTUALQTY>','')) } 'missing quantity rejected'
Reject { Evidence ($rich.Replace('VCHTYPE="Sales"','VCHTYPE="Purchase"')) } 'type mismatch rejected'
Reject { Evidence ($rich.Replace('<AMOUNT>-100.00</AMOUNT>','<AMOUNT>-100.00</AMOUNT><AMOUNT>1</AMOUNT>')) } 'duplicate amount rejected'
$unrequested=Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes($sample)) -Day $day
Check ($null -eq $unrequested.PSObject.Properties['ContentEvidence']) $true 'default output unchanged'
$serialized=$ev | ConvertTo-Json -Depth 4 -Compress
Check ($serialized -notmatch 'Example Debtor|Example Revenue|Example Item|alpha-1|100\.00|2 nos') $true 'no raw selected fields emitted'

# Exact allowlisted diagnostics; never interpolate voucher values into failures.
function CheckEvidenceStop([string]$Xml,[string]$Scope,[string]$Field,[string]$Reason) {
    $message=''
    try { Evidence $Xml | Out-Null } catch { $message=$_.Exception.Message }
    Check $message ("Content field rejected. SCOPE={0} FIELD={1} REASON={2}. No raw data emitted." -f $Scope,$Field,$Reason) "sanitized $Scope $Field $Reason"
}
CheckEvidenceStop ($rich.Replace('<AMOUNT>-100.00</AMOUNT>','')) 'LEDGER' 'AMOUNT' 'MISSING'
CheckEvidenceStop ($rich.Replace('<AMOUNT>-100.00</AMOUNT>','<AMOUNT> </AMOUNT>')) 'LEDGER' 'AMOUNT' 'BLANK'
CheckEvidenceStop ($rich.Replace('<AMOUNT>-100.00</AMOUNT>','<AMOUNT>synthetic-private</AMOUNT><AMOUNT>1</AMOUNT>')) 'LEDGER' 'AMOUNT' 'DUPLICATE'
CheckEvidenceStop ($rich.Replace('<AMOUNT>-100.00</AMOUNT>','<AMOUNT><SECRET>synthetic-private</SECRET></AMOUNT>')) 'LEDGER' 'AMOUNT' 'NESTED'
CheckEvidenceStop ($rich.Replace('Example Debtor',('x'*4097))) 'LEDGER' 'LEDGERNAME' 'OVERSIZE'
CheckEvidenceStop ($rich.Replace('Example Debtor','synthetic&#9;private')) 'LEDGER' 'LEDGERNAME' 'UNSUPPORTED_CONTROL'
CheckEvidenceStop ($rich.Replace('<STOCKITEMNAME>Example Item</STOCKITEMNAME>','')) 'INVENTORY' 'STOCKITEMNAME' 'MISSING'
CheckEvidenceStop ($rich.Replace('<LEDGERNAME>Example Revenue</LEDGERNAME>','')) 'ACCOUNTING_ALLOCATION' 'LEDGERNAME' 'MISSING'
CheckEvidenceStop ($rich.Replace('<VOUCHERNUMBER>101</VOUCHERNUMBER>','<VOUCHERNUMBER><SECRET>synthetic-private</SECRET></VOUCHERNUMBER>')) 'VOUCHER' 'VOUCHERNUMBER' 'NESTED'

# Empty direct-ledger containers are represented in the digest, never counted as rows.
$placeholder='<ALLLEDGERENTRIES.LIST/>'
$withPlaceholder=$rich.Replace('</ALLLEDGERENTRIES.LIST>','</ALLLEDGERENTRIES.LIST>'+$placeholder)
$pe=Evidence $withPlaceholder
Check $ev.ContentEvidence.EmptyLedgerLists 0 'no empty ledger lists in original fixture'
Check $pe.ContentEvidence.EmptyLedgerLists 1 'empty ledger container counted separately'
Check $pe.ContentEvidence.LedgerRows $ev.ContentEvidence.LedgerRows 'empty container is not a ledger row'
Check $pe.IdSha256 $ev.IdSha256 'empty container does not alter identity'
Check ($pe.ContentEvidence.ContentSha256 -cne $ev.ContentEvidence.ContentSha256) $true 'empty container included in content digest'
Check (Evidence $withPlaceholder).ContentEvidence.ContentSha256 $pe.ContentEvidence.ContentSha256 'empty container digest repeatable'
$emptyOnly='<ENVELOPE><VOUCHER VCHTYPE="Sales"><DATE>20260102</DATE><GUID>alpha-1</GUID><LEDGERENTRIES.LIST/></VOUCHER></ENVELOPE>'
$eo=Evidence $emptyOnly
Check $eo.ContentEvidence.NoEntryVouchers 1 'empty ledger list alone is not entry coverage'
Check $eo.ContentEvidence.LedgerRows 0 'empty ledger list alone produces zero ledger rows'
function CheckLedgerNameShape([string]$Xml,[string]$Expected,[string]$TestName) {
    $message=''
    try { Evidence $Xml | Out-Null } catch { $message=$_.Exception.Message }
    Check $message ("Content field rejected. SCOPE=LEDGER FIELD=LEDGERNAME "+$Expected+". No raw data emitted.") $TestName
}
CheckLedgerNameShape ($rich.Replace('<LEDGERNAME>Example Debtor</LEDGERNAME>','')) 'REASON=MISSING ELEMENT_CHILDREN=1 AMOUNT_ELEMENTS=1 OTHER_CHILD_NODES=0 ATTRIBUTES=0' 'populated ledger missing name rejected'
CheckLedgerNameShape ($rich.Replace('<LEDGERNAME>Example Debtor</LEDGERNAME>','<LEDGERNAME/>')) 'REASON=BLANK ELEMENT_CHILDREN=2 AMOUNT_ELEMENTS=1 OTHER_CHILD_NODES=0 ATTRIBUTES=0' 'blank ledger name rejected'
CheckLedgerNameShape ($withPlaceholder.Replace($placeholder,'<ALLLEDGERENTRIES.LIST PRIVATE="secret"/>')) 'REASON=MISSING ELEMENT_CHILDREN=0 AMOUNT_ELEMENTS=0 OTHER_CHILD_NODES=0 ATTRIBUTES=1' 'attributed ledger container rejected'
CheckLedgerNameShape ($withPlaceholder.Replace($placeholder,'<ALLLEDGERENTRIES.LIST>synthetic-private</ALLLEDGERENTRIES.LIST>')) 'REASON=MISSING ELEMENT_CHILDREN=0 AMOUNT_ELEMENTS=0 OTHER_CHILD_NODES=1 ATTRIBUTES=0' 'text ledger container rejected'
CheckLedgerNameShape ($withPlaceholder.Replace($placeholder,'<ALLLEDGERENTRIES.LIST><PRIVATE/></ALLLEDGERENTRIES.LIST>')) 'REASON=MISSING ELEMENT_CHILDREN=1 AMOUNT_ELEMENTS=0 OTHER_CHILD_NODES=0 ATTRIBUTES=0' 'unknown child ledger container rejected'

Write-Host 'All reconciliation checks passed. No real Tally or Supabase.'
