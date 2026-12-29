#Requires -Version 5.1
param([Parameter(Mandatory)][string]$FileSample,[Parameter(Mandatory)][string]$V6Path)
$ErrorActionPreference='Stop'
. $V6Path
. $FileSample
function Check($actual,$expected,[string]$name) {
    if ("$actual" -cne "$expected") { throw "FAIL $name" }
    Write-Host "PASS $name"
}
function Reject([scriptblock]$action,[string]$name) {
    $failed=$false
    try { & $action | Out-Null } catch { $failed=$true }
    if (-not $failed) { throw "FAIL $name" }
    Write-Host "PASS $name"
}
$day=[datetime]'2026-01-02'; $companyName='Synthetic Factory'
$a='<VOUCHER><DATE>20260102</DATE><GUID>alpha-1</GUID><VOUCHERTYPENAME>Journal</VOUCHERTYPENAME><LEDGERENTRIES.LIST><LEDGERNAME>Example A</LEDGERNAME><AMOUNT>100</AMOUNT></LEDGERENTRIES.LIST><LEDGERENTRIES.LIST/></VOUCHER>'
$b='<VOUCHER REMOTEID="beta-2"><DATE>20260102</DATE><VOUCHERTYPENAME>Journal</VOUCHERTYPENAME><LEDGERENTRIES.LIST><LEDGERNAME>Example B</LEDGERNAME><AMOUNT>-100</AMOUNT></LEDGERENTRIES.LIST></VOUCHER>'
$c='<VOUCHER><DATE>20260103</DATE><GUID>other-day</GUID><VOUCHERTYPENAME>Journal</VOUCHERTYPENAME></VOUCHER>'
$single='<ENVELOPE>'+$a+$b+'</ENVELOPE>'
$multi='<ENVELOPE><SVCURRENTCOMPANY>Synthetic Factory</SVCURRENTCOMPANY><TALLYMESSAGE>'+$a+$c+$b+'</TALLYMESSAGE></ENVELOPE>'
$api=Get-CooVoucherFingerprint -Bytes ([Text.Encoding]::UTF8.GetBytes($single)) -Day $day -CompanyName $companyName -IncludeContentEvidence
$sample=Get-CooSelectedFileSample -Text $multi -Day $day -CompanyName $companyName
Check $sample.Total 3 'multi-date total'
Check $sample.Target 2 'only requested date selected'
Check $sample.DateCount 2 'distinct dates'
Check $sample.First '2026-01-02' 'first date'
Check $sample.Last '2026-01-03' 'last date'
$fp=Get-CooVoucherFingerprint -Bytes $sample.Bytes -Day $day -CompanyName $companyName -IncludeContentEvidence
Check $fp.IdSha256 $api.IdSha256 'v6 ID digest preserved'
Check $fp.ContentEvidence.ContentSha256 $api.ContentEvidence.ContentSha256 'v6 selected content digest preserved'
Check $fp.ContentEvidence.EmptyLedgerLists 1 'empty ledger semantic preserved'
$baseline=Get-CooDigestOfIds -Ids @('alpha-1')
Check (Compare-CooHistoricalIds -Vouchers $sample.Vouchers -Count 1 -Digest $baseline) 'BASELINE_SUBSET_PLUS_ONE' 'historical subset proof'
Check (Compare-CooHistoricalIds -Vouchers $sample.Vouchers -Count 2 -Digest $api.IdSha256) 'EXACT' 'historical exact proof'
Check (Compare-CooHistoricalIds -Vouchers $sample.Vouchers -Count 1 -Digest (Get-CooDigestOfIds -Ids @('not-found'))) 'NOT_RECONCILED' 'historical mismatch refused'
Reject { Get-CooSelectedFileSample -Text ($multi.Replace('Synthetic Factory','Wrong')) -Day $day -CompanyName $companyName } 'wrong company rejected'
Reject { Get-CooSelectedFileSample -Text ($multi.Replace('20260103','bad-date')) -Day $day -CompanyName $companyName } 'invalid outside-date voucher rejected'
Reject { Get-CooSelectedFileSample -Text ($multi.Replace('</ENVELOPE>','<LINEERROR>private-value</LINEERROR></ENVELOPE>')) -Day $day -CompanyName $companyName } 'error status rejected'
Reject { Get-CooSelectedFileSample -Text ('<!DOCTYPE x [<!ENTITY e SYSTEM "file:///C:/Windows/win.ini">]>'+ $multi) -Day $day -CompanyName $companyName } 'DTD rejected'
Reject { Get-CooSelectedFileSample -Text '<ENVELOPE><VOUCHER><DATE>20260102</DATE><VOUCHER/></VOUCHER></ENVELOPE>' -Day $day -CompanyName $companyName } 'nested voucher rejected'
$dup=Get-CooSelectedFileSample -Text ('<ENVELOPE>'+$a+$a+'</ENVELOPE>') -Day $day -CompanyName $companyName
Reject { Get-CooVoucherFingerprint -Bytes $dup.Bytes -Day $day -CompanyName $companyName -IncludeContentEvidence } 'duplicate target identifier rejected by v6'
$no=Get-CooSelectedFileSample -Text ('<ENVELOPE>'+$c+'</ENVELOPE>') -Day $day -CompanyName $companyName
Check $no.Target 0 'no target date reported honestly'
$local=Join-Path $env:RUNNER_TEMP ('coo-large-'+[guid]::NewGuid()+'.xml')
try {
    # A genuine >32 MiB synthetic XML fixture; no accounting or other project content.
    $padding=' ' * (33MB)
    [IO.File]::WriteAllText($local,('<ENVELOPE>'+$padding+$a+$b+$c+'</ENVELOPE>'),[Text.Encoding]::UTF8)
    if ((Get-Item -LiteralPath $local).Length -le 33554432) { throw 'Large fixture not created' }
    $t=Read-CooBoundedFileText -Path $local -Root (Join-Path $env:RUNNER_TEMP 'Tally')
    $big=Get-CooSelectedFileSample -Text $t -Day $day -CompanyName $companyName
    Check $big.Target 2 'actual >32 MiB file accepted with bounded date sample'
    $bigFp=Get-CooVoucherFingerprint -Bytes $big.Bytes -Day $day -CompanyName $companyName -IncludeContentEvidence
    Check $bigFp.ContentEvidence.ContentSha256 $api.ContentEvidence.ContentSha256 'large file preserves content digest'
    Reject { Read-CooBoundedFileText -Path $local -Root $env:RUNNER_TEMP } 'installation tree denied'
    Reject { Read-CooBoundedFileText -Path '\\server\share\probe.xml' -Root $env:RUNNER_TEMP } 'UNC denied'
    Reject { Read-CooBoundedFileText -Path ($local+':data') -Root $env:RUNNER_TEMP } 'ADS denied'
    # Exercise the real standalone local-only command, including hash validation,
    # provenance prompt and expected values. No mock Tally or HTTP call is needed.
    # Checkout can translate CRLF; use exact vetted blob bytes for the executable
    # hash-check path, as delivered to the owner. No normalization or weaker check.
    $v6Exact=Join-Path $env:RUNNER_TEMP ('coo-v6-'+[guid]::NewGuid()+'.ps1')
    python -c "import subprocess,sys,pathlib; pathlib.Path(sys.argv[1]).write_bytes(subprocess.check_output(['git','show','HEAD:tools/tally-bridge/coo-readonly-reconcile.ps1']))" $v6Exact
    if ($LASTEXITCODE -ne 0) { throw 'Exact v6 fixture materialization failed' }
    Check (Get-FileHash -LiteralPath $v6Exact -Algorithm SHA256).Hash '9AD7B0E410234CC367BF709CB0BFC8041DC60C6C73DE564A6EFCA340FA1485E3' 'exact v6 fixture bytes'
    $out=@('EXPORT' | powershell.exe -NoProfile -ExecutionPolicy Bypass -File $FileSample -XmlPath $local -InstallRoot (Join-Path $env:RUNNER_TEMP 'Tally') -Company $companyName -Date '2026-01-02' -V6Script $v6Exact -ApiCount 2 -ApiIdSha256 $api.IdSha256 -ApiContentSha256 $api.ContentEvidence.ContentSha256 -HistoricalCount 1 -HistoricalIdSha256 $baseline 2>&1)
    $exitCode=$LASTEXITCODE
    if ($exitCode -ne 0) { Write-Host ('Synthetic standalone output: ' + ($out -join [char]10)) }
    Remove-Item -LiteralPath $v6Exact -ErrorAction SilentlyContinue
    Check $exitCode 0 'standalone command exits success'
    Check (($out -join "`n") -match 'API_ID_MATCH=True API_CONTENT_MATCH=True HISTORICAL_ID_MATCH=BASELINE_SUBSET_PLUS_ONE') $true 'standalone all comparisons'
    Check (($out -join "`n") -match 'Example A|Example B|alpha-1|beta-2|other-day') $false 'no raw contents emitted'
    # Verify file cap without writing any accounting data.
    $stream=[IO.File]::Open($local,[IO.FileMode]::Open,[IO.FileAccess]::Write)
    try { $stream.SetLength(67108865) } finally { $stream.Dispose() }
    Reject { Read-CooBoundedFileText -Path $local -Root (Join-Path $env:RUNNER_TEMP 'Tally') } '64 MiB cap enforced'
} finally { Remove-Item -LiteralPath $local -ErrorAction SilentlyContinue }
Write-Host 'All isolated file sampler checks passed. No actual Tally or Supabase.'
