#Requires -Version 5.1
param(
    [string]$InstallRoot, [string]$DataDirectory, [string]$Company,
    [string]$Date1, [string]$Date2, [ValidateRange(1,65535)][int]$Port = 9000,
    [string]$ProbePath, [string]$ExportFile, [switch]$IncludeContentEvidence
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-CooDayExportXml {
    param([string]$CompanyName, [datetime]$Day)
    if ([string]::IsNullOrWhiteSpace($CompanyName) -or $CompanyName.Length -gt 300 -or $CompanyName.Contains('&')) { throw 'Company must have an unambiguous explicit XML name; no selected-company fallback.' }
    $name = [Security.SecurityElement]::Escape($CompanyName)
    $d = $Day.ToString('yyyyMMdd',[Globalization.CultureInfo]::InvariantCulture)
    return ('<ENVELOPE><HEADER><VERSION>1</VERSION><TALLYREQUEST>Export</TALLYREQUEST><TYPE>Data</TYPE><ID>DayBook</ID></HEADER><BODY><DESC><STATICVARIABLES><SVEXPORTFORMAT>$$SysName:XML</SVEXPORTFORMAT><SVCURRENTCOMPANY>' + $name + '</SVCURRENTCOMPANY><SVCURRENTDATE TYPE="Date">' + $d + '</SVCURRENTDATE><SVFROMDATE TYPE="Date">' + $d + '</SVFROMDATE><SVTODATE TYPE="Date">' + $d + '</SVTODATE></STATICVARIABLES></DESC></BODY></ENVELOPE>')
}

# Opt-in, selected-field content coverage only. No raw financial values leave memory.
function Get-CooEvidenceField {
    param([Xml.XmlElement]$Node,[ValidateSet('GUID','VOUCHERTYPENAME','VOUCHERNUMBER','ALTERID','ISCANCELLED','LEDGERNAME','AMOUNT','STOCKITEMNAME','ACTUALQTY','BILLEDQTY')][string]$Name,[switch]$Required)
    $scope=switch -Regex ($Node.LocalName) {
        '^VOUCHER$' { 'VOUCHER'; break }
        '^(ALLLEDGERENTRIES|LEDGERENTRIES)\.LIST$' { 'LEDGER'; break }
        '^(ALLINVENTORYENTRIES|INVENTORYENTRIES)(IN|OUT)?\.LIST$' { 'INVENTORY'; break }
        '^ACCOUNTINGALLOCATIONS\.LIST$' { 'ACCOUNTING_ALLOCATION'; break }
        default { 'UNKNOWN' }
    }
    $fields=$Node.SelectNodes("./*[local-name()='$Name']")
    $reason=''
    if ($fields.Count -gt 1) { $reason='DUPLICATE' }
    elseif ($fields.Count -eq 1 -and $fields[0].SelectNodes('./*').Count -ne 0) { $reason='NESTED' }
    else {
        $value=if ($fields.Count -eq 1) { $fields[0].InnerText.Trim() } else { '' }
        if ($value.Length -gt 4096) { $reason='OVERSIZE' }
        elseif ($value -match '[\x00-\x1F\x7F]') { $reason='UNSUPPORTED_CONTROL' }
        elseif ($Required -and -not $value) {
            $reason=if ($fields.Count -eq 0) { 'MISSING' } else { 'BLANK' }
        }
    }
    if ($reason) {
        if ($scope -eq 'LEDGER' -and $Name -eq 'LEDGERNAME' -and $reason -in @('MISSING','BLANK')) {
            $elements=$Node.SelectNodes('./*').Count
            $amounts=$Node.SelectNodes("./*[local-name()='AMOUNT']").Count
            $otherNodes=$Node.ChildNodes.Count-$elements
            throw ("Content field rejected. SCOPE=LEDGER FIELD=LEDGERNAME REASON={0} ELEMENT_CHILDREN={1} AMOUNT_ELEMENTS={2} OTHER_CHILD_NODES={3} ATTRIBUTES={4}. No raw data emitted." -f $reason,$elements,$amounts,$otherNodes,$Node.Attributes.Count)
        }
        throw ("Content field rejected. SCOPE={0} FIELD={1} REASON={2}. No raw data emitted." -f $scope,$Name,$reason)
    }
    return $value
}
function Add-CooEvidenceRecord {
    param([Collections.Generic.List[string]]$Records,[string[]]$Fields)
    $encoded=@(foreach ($f in $Fields) { [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($f)) })
    $Records.Add(($encoded -join ':'))
}
function Get-CooContentEvidence {
    param([Xml.XmlNodeList]$Vouchers,[string]$CompanyName,[datetime]$Day)
    $records=[Collections.Generic.List[string]]::new()
    $types=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $ledger=0; $inventory=0; $alloc=0; $empty=0; $emptyLedger=0
    Add-CooEvidenceRecord -Records $records -Fields @('COO-CONTENT-v1',$CompanyName,$Day.ToString('yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture))
    foreach ($v in $Vouchers) {
        $guid=Get-CooEvidenceField -Node $v -Name 'GUID'
        $id=if ($guid) { $guid.ToLowerInvariant() } else { $v.GetAttribute('REMOTEID').Trim().ToLowerInvariant() }
        $type=Get-CooEvidenceField -Node $v -Name 'VOUCHERTYPENAME'
        $attr=$v.GetAttribute('VCHTYPE').Trim()
        if ($type -and $attr -and $type -cne $attr) { throw 'Voucher type markers disagree; content evidence rejected.' }
        if (-not $type) { $type=$attr }
        if (-not $type -or $type.Length -gt 300 -or $type -match '[\x00-\x1F\x7F]') { throw 'Voucher type unavailable for content evidence.' }
        $null=$types.Add($type)
        Add-CooEvidenceRecord -Records $records -Fields @('voucher',$id,$type,(Get-CooEvidenceField -Node $v -Name 'VOUCHERNUMBER'),(Get-CooEvidenceField -Node $v -Name 'ALTERID'),(Get-CooEvidenceField -Node $v -Name 'ISCANCELLED'))
        $row=0; $entryCount=0
        foreach ($child in $v.SelectNodes('./*')) {
            if ($child.LocalName -match '^(ALLLEDGERENTRIES|LEDGERENTRIES)\.LIST$') {
                $row++
                # A literally empty list is structural evidence, not an accounting row.
                # Preserve its position and tag in the digest. Any populated or attributed
                # list must still contain a valid LEDGERNAME and AMOUNT.
                if (-not $child.HasChildNodes -and $child.Attributes.Count -eq 0) {
                    $emptyLedger++
                    Add-CooEvidenceRecord -Records $records -Fields @('empty-ledger-list',$id,[string]$row,$child.LocalName)
                    continue
                }
                $entryCount++; $ledger++
                Add-CooEvidenceRecord -Records $records -Fields @('ledger',$id,[string]$row,(Get-CooEvidenceField -Node $child -Name 'LEDGERNAME' -Required),(Get-CooEvidenceField -Node $child -Name 'AMOUNT' -Required))
            } elseif ($child.LocalName -match '^(ALLINVENTORYENTRIES|INVENTORYENTRIES)(IN|OUT)?\.LIST$') {
                $row++; $entryCount++; $inventory++
                $actual=Get-CooEvidenceField -Node $child -Name 'ACTUALQTY'
                $billed=Get-CooEvidenceField -Node $child -Name 'BILLEDQTY'
                if (-not $actual -and -not $billed) { throw 'Inventory quantity unavailable for content evidence.' }
                Add-CooEvidenceRecord -Records $records -Fields @('inventory',$id,[string]$row,$child.LocalName,(Get-CooEvidenceField -Node $child -Name 'STOCKITEMNAME' -Required),$actual,$billed,(Get-CooEvidenceField -Node $child -Name 'AMOUNT'))
                $sub=0
                foreach ($al in $child.SelectNodes("./*[local-name()='ACCOUNTINGALLOCATIONS.LIST']")) {
                    $sub++; $alloc++
                    Add-CooEvidenceRecord -Records $records -Fields @('allocation',$id,[string]$row,[string]$sub,(Get-CooEvidenceField -Node $al -Name 'LEDGERNAME' -Required),(Get-CooEvidenceField -Node $al -Name 'AMOUNT' -Required))
                }
            }
        }
        if ($entryCount -eq 0) { $empty++ }
    }
    [string[]]$sorted=$records.ToArray()
    [Array]::Sort($sorted,[StringComparer]::Ordinal)
    $sha=[Security.Cryptography.SHA256]::Create()
    try { $digest=([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes(($sorted -join [char]10))))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
    return [pscustomobject]@{ContentSha256=$digest; TypeCount=$types.Count; LedgerRows=$ledger; InventoryRows=$inventory; AllocationRows=$alloc; NoEntryVouchers=$empty; EmptyLedgerLists=$emptyLedger}
}
function Write-CooContentEvidence {
    param([string]$Source,$Result)
    $e=$Result.ContentEvidence
    Write-Host ("SOURCE={0} DATE={1} CONTENT_SHA256={2} DISTINCT_TYPES={3} LEDGER_ROWS={4} INVENTORY_ROWS={5} ACCOUNTING_ALLOCATION_ROWS={6} NO_ENTRY_VOUCHERS={7} EMPTY_LEDGER_LISTS={8}" -f $Source,$Result.Date,$e.ContentSha256,$e.TypeCount,$e.LedgerRows,$e.InventoryRows,$e.AllocationRows,$e.NoEntryVouchers,$e.EmptyLedgerLists)
}

function Get-CooVoucherFingerprint {
    param([Parameter(Mandatory)][byte[]]$Bytes, [datetime]$Day, [string]$CompanyName, [switch]$IncludeContentEvidence)
    if ($Bytes.Length -eq 0 -or $Bytes.Length -gt 33554432) { throw 'Empty or oversized response.' }
    $encoding = [Text.UTF8Encoding]::new($false,$true)
    if ($Bytes.Length -ge 2) {
        if (($Bytes[0] -eq 255 -and $Bytes[1] -eq 254) -or ($Bytes[0] -eq 60 -and $Bytes[1] -eq 0)) { $encoding = [Text.Encoding]::Unicode }
        elseif (($Bytes[0] -eq 254 -and $Bytes[1] -eq 255) -or ($Bytes[0] -eq 0 -and $Bytes[1] -eq 60)) { $encoding = [Text.Encoding]::BigEndianUnicode }
    }
    try { $content = $encoding.GetString($Bytes).TrimStart([char]0xFEFF) } catch { throw 'Tally response text encoding rejected; no raw data displayed.' }
    # Tally can emit non-XML C0 control references. Remove only those invalid characters.
    $content = [regex]::Replace($content,'&#(?:x[0-9a-fA-F]+|[0-9]+);',{
        param($m)
        $token=$m.Value.Substring(2,$m.Value.Length-3)
        try {
            $n=if ($token.StartsWith('x')) { [Convert]::ToInt32($token.Substring(1),16) } else { [Convert]::ToInt32($token,10) }
            if ($n -lt 32 -and $n -notin @(9,10,13)) { return '' }
        } catch { return $m.Value }
        return $m.Value
    })
    $content = [regex]::Replace($content,'[\x00-\x08\x0B\x0C\x0E-\x1F]','')
    $settings=[Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing=[Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver=$null
    $settings.MaxCharactersInDocument=33554432
    $sr=[IO.StringReader]::new($content)
    try {
        $reader=[Xml.XmlReader]::Create($sr,$settings)
        try {
            $doc=[Xml.XmlDocument]::new()
            $doc.XmlResolver=$null
            $doc.Load($reader)
        } finally { $reader.Dispose() }
    } catch { throw 'Malformed or prohibited Tally XML; no raw payload displayed.' } finally { $sr.Dispose() }
    if ($doc.DocumentElement.LocalName -ne 'ENVELOPE' -or $doc.SelectNodes("//*[local-name()='LINEERROR' or (local-name()='STATUS' and normalize-space(.)='0')]").Count -gt 0) { throw 'Invalid or rejected Tally export.' }
    if (-not [string]::IsNullOrWhiteSpace($CompanyName)) {
        foreach ($companyNode in $doc.SelectNodes("//*[local-name()='SVCURRENTCOMPANY']")) {
            if ($companyNode.InnerText.Trim() -cne $CompanyName) { throw 'Export company metadata mismatch; no data emitted.' }
        }
    }
    $ids=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    # Only an unambiguous full-year date is accepted; do not assume a date from
    # report headers, local culture or the requested period.
    $vouchers=$doc.SelectNodes("//*[local-name()='VOUCHER']")
    [string[]]$formats=@('yyyyMMdd','yyyy-MM-dd','d-MMM-yyyy','dd-MMM-yyyy')
    $culture=[Globalization.CultureInfo]::InvariantCulture
    $missing=0; $invalid=0; $outside=0; $observed=@{}
    foreach ($v in $vouchers) {
        $dates=$v.SelectNodes("./*[local-name()='DATE']")
        if ($dates.Count -eq 0) { $missing++; continue }
        if ($dates.Count -ne 1 -or $dates[0].SelectNodes('./*').Count -ne 0) { $invalid++; continue }
        $parsed=[datetime]::MinValue
        if (-not [datetime]::TryParseExact($dates[0].InnerText.Trim(),$formats,$culture,[Globalization.DateTimeStyles]::None,[ref]$parsed)) { $invalid++; continue }
        $key=$parsed.ToString('yyyy-MM-dd',$culture)
        if (-not $observed.ContainsKey($key)) { $observed[$key]=0 }
        $observed[$key]++
        if ($parsed.Date -ne $Day.Date) { $outside++ }
    }
    if (($missing+$invalid+$outside) -gt 0) {
        $dateCounts=@($observed.Keys | Sort-Object | Select-Object -First 12 | ForEach-Object { '{0}:{1}' -f $_,$observed[$_] })
        throw ('Voucher date validation rejected. REQUESTED={0} TOTAL={1} MISSING_DATE={2} INVALID_DATE={3} OUTSIDE_DATE={4} DISTINCT_DATES={5} RETURNED_DATE_COUNTS={6}. No IDs or voucher contents emitted.' -f $Day.ToString('yyyy-MM-dd'),$vouchers.Count,$missing,$invalid,$outside,$observed.Count,($dateCounts -join ','))
    }
    foreach ($v in $vouchers) {
        $g=$v.SelectSingleNode("./*[local-name()='GUID']")
        $id=if ($null -ne $g -and $g.InnerText.Trim()) { $g.InnerText } else { $v.GetAttribute('REMOTEID') }
        $id=$id.Trim().ToLowerInvariant()
        if ($id -notmatch '^[a-z0-9_-]+$' -or $id.Length -gt 512) { throw 'Unusable voucher identifier; result rejected.' }
        if (-not $ids.Add($id)) { throw 'Duplicate voucher identifier; result rejected.' }
    }
    [string[]]$sorted=@($ids)
    [Array]::Sort($sorted,[StringComparer]::Ordinal)
    $hash=[Security.Cryptography.SHA256]::Create()
    try {
        $digest=([BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes(($sorted -join "`n"))))).Replace('-','').ToLowerInvariant()
    } finally { $hash.Dispose() }
    $result=[pscustomobject]@{Date=$Day.ToString('yyyy-MM-dd'); Count=$ids.Count; IdSha256=$digest}
    if ($IncludeContentEvidence) { $result | Add-Member -NotePropertyName ContentEvidence -NotePropertyValue (Get-CooContentEvidence -Vouchers $vouchers -CompanyName $CompanyName -Day $Day) }
    return $result
}

function Invoke-CooDayFingerprint {
    param([int]$LocalPort,[string]$CompanyName,[datetime]$Day,[switch]$IncludeContentEvidence)
    Add-Type -AssemblyName System.Net.Http
    $handler=[Net.Http.HttpClientHandler]::new()
    $handler.UseProxy=$false; $handler.AllowAutoRedirect=$false; $handler.UseCookies=$false
    $client=[Net.Http.HttpClient]::new($handler)
    $client.Timeout=[TimeSpan]::FromSeconds(60); $client.MaxResponseContentBufferSize=33554432
    try {
        $body=[Net.Http.StringContent]::new((Get-CooDayExportXml -CompanyName $CompanyName -Day $Day),[Text.Encoding]::UTF8,'text/xml')
        try {
            $reply=$client.PostAsync("http://127.0.0.1:$LocalPort/",$body).GetAwaiter().GetResult()
            try {
                if (-not $reply.IsSuccessStatusCode) { throw "Local export HTTP $([int]$reply.StatusCode); no redirect followed." }
                return (Get-CooVoucherFingerprint -Bytes ($reply.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()) -Day $Day -CompanyName $CompanyName -IncludeContentEvidence:$IncludeContentEvidence)
            } finally { $reply.Dispose() }
        } finally { $body.Dispose() }
    } finally { $client.Dispose(); $handler.Dispose() }
}

# Explicit local report export supplied by the owner. Never read the Tally
# installation/data tree, network drives, links, or an unbounded file.
function Get-CooLocalExportBytes {
    param([string]$Path,[string]$Root)
    if ($Path -notmatch '^[A-Za-z]:\\[^:]+$' -or [IO.Path]::GetExtension($Path) -ine '.xml') { throw 'Use an absolute local .xml export path only.' }
    $full=[IO.Path]::GetFullPath($Path)
    $rootFull=[IO.Path]::GetFullPath($Root).TrimEnd('\')
    if ($full.StartsWith(($rootFull+'\'),[StringComparison]::OrdinalIgnoreCase)) { throw 'Keep the export outside the Tally installation and data tree.' }
    $drive=[IO.Path]::GetPathRoot($full).TrimEnd('\')
    $disk=Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='$drive'"
    if ($null -eq $disk -or $disk.DriveType -notin @(2,3)) { throw 'Export must be on a local disk.' }
    $item=Get-Item -LiteralPath $full -ErrorAction Stop
    if ($item -isnot [IO.FileInfo]) { throw 'Export must be a regular XML file.' }
    while ($null -ne $item) {
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Linked export paths are refused.' }
        if ($item -is [IO.FileInfo]) { $item=$item.Directory } else { $item=$item.Parent }
    }
    $stream=[IO.File]::Open($full,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    try {
        if ($stream.Length -le 0 -or $stream.Length -gt 33554432) { throw 'Empty or oversized export file.' }
        $reader=[IO.BinaryReader]::new($stream)
        try {
            $length=[int]$stream.Length
            [byte[]]$bytes=$reader.ReadBytes($length)
            if ($bytes.Length -ne $length) { throw 'Incomplete local export.' }
            return ,$bytes
        } finally { $reader.Dispose() }
    } finally { $stream.Dispose() }
}

function Invoke-CooReconciliation {
    param([string]$Root,[string]$Data,[string]$CompanyName,[string[]]$SampleDates,[int]$LocalPort,[string]$VerifiedProbe,[string]$LocalExport,[switch]$IncludeContentEvidence)
    if ($null -eq $SampleDates -or $SampleDates.Count -lt 1 -or $SampleDates.Count -gt 2) { throw 'Specify one or two historical ISO dates only.' }
    if ($LocalExport -and $SampleDates.Count -ne 1) { throw 'A local export must correspond to exactly one sample date.' }
    $days=@(foreach ($d in $SampleDates) {
        $parsed=[datetime]::ParseExact($d,'yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture)
        if ($parsed.Date -ge [datetime]::Today) { throw 'Only historical dates are accepted.' }
        $parsed
    })
    $null=Get-CooDayExportXml -CompanyName $CompanyName -Day $days[0]
    if ((Get-FileHash -LiteralPath $VerifiedProbe -Algorithm SHA256).Hash -ne 'EAE89607BFF0159C1CC6B5E4EE9FDEA9AB8A03D1A85249DAE91C4F7653631F55') { throw 'Original vetted read-only probe hash mismatch.' }
    . $VerifiedProbe -Port $LocalPort -InstallRoot $Root -DataDirectory $Data
    Invoke-CooPreflight -LocalPort $LocalPort -Install $Root -Data $Data
    $exe=Join-Path ([IO.Path]::GetFullPath($Root)) 'tally.exe'
    $pidVerified=Get-CooVerifiedListeners -Exe $exe -LocalPort $LocalPort
    foreach ($day in $days) {
        $companies=@(Invoke-CooCompanyExport -LocalPort $LocalPort)
        if ($companies.Count -ne 1 -or $companies[0] -cne $CompanyName) { throw 'Exactly the approved company must be loaded; no alternate company accepted.' }
        if ((Get-CooVerifiedListeners -Exe $exe -LocalPort $LocalPort) -ne $pidVerified) { throw 'Tally process changed.' }
        if ($LocalExport) {
            Write-Host 'Local file reconciliation: confirm the XML was exported from the approved copied company for the requested day only.'
            if ((Read-Host 'Type EXPORT to confirm the local file provenance') -cne 'EXPORT') { throw 'Local export provenance not confirmed.' }
            $localRow=Get-CooVoucherFingerprint -Bytes (Get-CooLocalExportBytes -Path $LocalExport -Root $Root) -Day $day -CompanyName $CompanyName -IncludeContentEvidence:$IncludeContentEvidence
            if ((Get-CooVerifiedListeners -Exe $exe -LocalPort $LocalPort) -ne $pidVerified) { throw 'Tally process changed; result discarded.' }
            $localAfter=@(Invoke-CooCompanyExport -LocalPort $LocalPort)
            if ($localAfter.Count -ne 1 -or $localAfter[0] -cne $CompanyName) { throw 'Loaded company changed; local result discarded.' }
            Write-Host ("SOURCE=LOCAL_FILE DATE={0} COUNT={1} ID_SHA256={2}" -f $localRow.Date,$localRow.Count,$localRow.IdSha256) -ForegroundColor Green
            if ($IncludeContentEvidence) { Write-CooContentEvidence -Source 'LOCAL_FILE' -Result $localRow }
        }
        Start-Sleep -Seconds 2
        $row=Invoke-CooDayFingerprint -LocalPort $LocalPort -CompanyName $CompanyName -Day $day -IncludeContentEvidence:$IncludeContentEvidence
        if ((Get-CooVerifiedListeners -Exe $exe -LocalPort $LocalPort) -ne $pidVerified) { throw 'Tally process changed; result discarded.' }
        $after=@(Invoke-CooCompanyExport -LocalPort $LocalPort)
        if ($after.Count -ne 1 -or $after[0] -cne $CompanyName) { throw 'Loaded company changed; result discarded.' }
        Write-Host ("SOURCE=API DATE={0} COUNT={1} ID_SHA256={2}" -f $row.Date,$row.Count,$row.IdSha256) -ForegroundColor Green
        if ($IncludeContentEvidence) { Write-CooContentEvidence -Source 'API' -Result $row }
        if ($LocalExport -and ($localRow.Count -ne $row.Count -or $localRow.IdSha256 -cne $row.IdSha256)) { throw 'API and local file differ; do not synchronize.' }
        if ($LocalExport -and $IncludeContentEvidence -and $localRow.ContentEvidence.ContentSha256 -cne $row.ContentEvidence.ContentSha256) { throw 'Selected voucher content differs; do not synchronize.' }
    }
    Write-Host 'Completed export-only reconciliation samples. No individual voucher data emitted, file writes, Supabase writes or Tally imports.'
}

if ($MyInvocation.InvocationName -ne '.') {
    try {
        if ([string]::IsNullOrWhiteSpace($ProbePath)) { $ProbePath=Join-Path $PSScriptRoot 'NABIAD-COO-Tally-ReadOnly-Check.ps1' }
        Invoke-CooReconciliation -Root $InstallRoot -Data $DataDirectory -CompanyName $Company -SampleDates @($Date1,$Date2 | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -LocalPort $Port -VerifiedProbe $ProbePath -LocalExport $ExportFile -IncludeContentEvidence:$IncludeContentEvidence
    } catch { Write-Host ("STOP: " + $_.Exception.Message) -ForegroundColor Red; exit 1 }
}
