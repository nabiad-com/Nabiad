#Requires -Version 5.1
param(
    [string]$XmlPath,[string]$InstallRoot,[string]$Company,[string]$Date,
    [string]$V6Script,
    [ValidateRange(1,500)][int]$ApiCount=38,[string]$ApiIdSha256,[string]$ApiContentSha256,
    [ValidateRange(0,500)][int]$HistoricalCount=0,[string]$HistoricalIdSha256
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

function Read-CooBoundedFileText {
    param([string]$Path,[string]$Root)
    if ($Path -notmatch '^[A-Za-z]:\\[^:]+$' -or [IO.Path]::GetExtension($Path) -ine '.xml') { throw 'Use an absolute local XML export path only.' }
    $full=[IO.Path]::GetFullPath($Path)
    $base=[IO.Path]::GetFullPath($Root).TrimEnd('\')
    if ($full.StartsWith(($base+'\'),[StringComparison]::OrdinalIgnoreCase)) { throw 'Export must be outside Tally installation and data tree.' }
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
        if ($stream.Length -le 0 -or $stream.Length -gt 67108864) { throw 'Empty export or file exceeds bounded 64 MiB local-only limit.' }
        $br=[IO.BinaryReader]::new($stream)
        try {
            $length=[int]$stream.Length
            $bytes=$br.ReadBytes($length)
            if ($bytes.Length -ne $length) { throw 'Incomplete export file.' }
        } finally { $br.Dispose() }
    } finally { $stream.Dispose() }
    $encoding=[Text.UTF8Encoding]::new($false,$true)
    if ($bytes.Length -ge 2) {
        if (($bytes[0] -eq 255 -and $bytes[1] -eq 254) -or ($bytes[0] -eq 60 -and $bytes[1] -eq 0)) { $encoding=[Text.UnicodeEncoding]::new($false,$true,$true) }
        elseif (($bytes[0] -eq 254 -and $bytes[1] -eq 255) -or ($bytes[0] -eq 0 -and $bytes[1] -eq 60)) { $encoding=[Text.UnicodeEncoding]::new($true,$true,$true) }
    }
    try { $content=$encoding.GetString($bytes).TrimStart([char]0xFEFF) } catch { throw 'Invalid Tally XML encoding; no raw data emitted.' }
    # Same narrow invalid C0 cleanup as v6; XML DTDs remain prohibited.
    $content=[regex]::Replace($content,'&#(?:x[0-9a-fA-F]+|[0-9]+);',{
        param($m)
        $token=$m.Value.Substring(2,$m.Value.Length-3)
        try {
            $n=if ($token.StartsWith('x')) { [Convert]::ToInt32($token.Substring(1),16) } else { [Convert]::ToInt32($token,10) }
            if ($n -lt 32 -and $n -notin @(9,10,13)) { return '' }
        } catch { return $m.Value }
        return $m.Value
    })
    return [regex]::Replace($content,'[\x00-\x08\x0B\x0C\x0E-\x1F]','')
}

function Read-CooXmlFragment {
    param([Xml.XmlReader]$Reader)
    $sub=$Reader.ReadSubtree()
    try {
        $doc=[Xml.XmlDocument]::new()
        $doc.XmlResolver=$null
        $doc.Load($sub)
        return ,$doc.DocumentElement
    } finally { $sub.Dispose() }
}

function Assert-CooFileMetadata {
    param([Xml.XmlElement]$Node,[string]$CompanyName)
    if ($Node.SelectNodes("descendant-or-self::*[local-name()='LINEERROR' or (local-name()='STATUS' and normalize-space(.)='0')]").Count -gt 0) { throw 'Export contains an error status.' }
    foreach ($c in $Node.SelectNodes("descendant-or-self::*[local-name()='SVCURRENTCOMPANY']")) {
        if ($c.SelectNodes('./*').Count -ne 0 -or $c.InnerText.Trim() -cne $CompanyName) { throw 'Export company metadata mismatch.' }
    }
}

function Get-CooSelectedFileSample {
    param([string]$Text,[datetime]$Day,[string]$CompanyName)
    if ($Text.Length -eq 0 -or $Text.Length -gt 67108864) { throw 'Empty or oversized local XML text.' }
    $settings=[Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing=[Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver=$null
    $settings.MaxCharactersInDocument=67108864
    $selected=[Xml.XmlDocument]::new(); $selected.XmlResolver=$null
    $root=$selected.CreateElement('ENVELOPE'); $null=$selected.AppendChild($root)
    $culture=[Globalization.CultureInfo]::InvariantCulture
    [string[]]$formats=@('yyyyMMdd','yyyy-MM-dd','d-MMM-yyyy','dd-MMM-yyyy')
    $total=0; $target=0; $dates=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $rootSeen=$false
    $sr=[IO.StringReader]::new($Text)
    try {
        $reader=[Xml.XmlReader]::Create($sr,$settings)
        try {
            while ($reader.Read()) {
                if ($reader.NodeType -ne [Xml.XmlNodeType]::Element) { continue }
                if ($reader.Depth -eq 0) {
                    if ($reader.LocalName -cne 'ENVELOPE') { throw 'Invalid export root.' }
                    $rootSeen=$true
                }
                if ($reader.LocalName -ceq 'VOUCHER') {
                    $v=Read-CooXmlFragment -Reader $reader
                    Assert-CooFileMetadata -Node $v -CompanyName $CompanyName
                    if ($v.SelectNodes(".//*[local-name()='VOUCHER']").Count -ne 0) { throw 'Nested voucher rejected.' }
                    $d=$v.SelectNodes("./*[local-name()='DATE']")
                    $parsed=[datetime]::MinValue
                    if ($d.Count -ne 1 -or $d[0].SelectNodes('./*').Count -ne 0 -or -not [datetime]::TryParseExact($d[0].InnerText.Trim(),$formats,$culture,[Globalization.DateTimeStyles]::None,[ref]$parsed)) { throw 'Missing or invalid voucher date in local export.' }
                    $total++
                    if ($total -gt 100000) { throw 'File voucher count exceeds bounded limit.' }
                    $null=$dates.Add($parsed.ToString('yyyy-MM-dd',$culture))
                    if ($parsed.Date -eq $Day.Date) {
                        $target++
                        if ($target -gt 500) { throw 'Selected date exceeds 500-voucher sample limit.' }
                        $null=$root.AppendChild($selected.ImportNode($v,$true))
                    }
                } elseif ($reader.LocalName -cin @('SVCURRENTCOMPANY','LINEERROR','STATUS')) {
                    $metadata=Read-CooXmlFragment -Reader $reader
                    Assert-CooFileMetadata -Node $metadata -CompanyName $CompanyName
                    if ($metadata.SelectNodes(".//*[local-name()='VOUCHER']").Count -gt 0) { throw 'Voucher in metadata rejected.' }
                }
            }
        } finally { $reader.Dispose() }
    } catch {
        # Never expose parser exceptions, element text or account values.
        throw 'Local export rejected: malformed XML, wrong company, error status, invalid date or sample limit. No raw data emitted.'
    } finally { $sr.Dispose() }
    if (-not $rootSeen) { throw 'XML export root missing.' }
    [string[]]$sortedDates=@($dates); [Array]::Sort($sortedDates,[StringComparer]::Ordinal)
    $first=if ($dates.Count -gt 0) { $sortedDates[0] } else { '-' }
    $last=if ($dates.Count -gt 0) { $sortedDates[$sortedDates.Length-1] } else { '-' }
    $docBytes=[Text.Encoding]::UTF8.GetBytes($selected.OuterXml)
    if ($docBytes.Length -gt 33554432) { throw 'Selected-day subset exceeds the original v6 32 MiB cap.' }
    return [pscustomobject]@{Total=$total;Target=$target;DateCount=$dates.Count;First=$first;Last=$last;Bytes=$docBytes;Vouchers=$root.SelectNodes('./VOUCHER|./*[local-name()="VOUCHER"]')}
}

function Get-CooDigestOfIds {
    param([AllowEmptyCollection()][string[]]$Ids)
    $sha=[Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes(($Ids -join [char]10))))).Replace('-','').ToLowerInvariant() } finally { $sha.Dispose() }
}
function Compare-CooHistoricalIds {
    param([Xml.XmlNodeList]$Vouchers,[int]$Count,[string]$Digest)
    if ($Count -lt 0 -or $Count -gt 500 -or $Digest -notmatch '^[a-fA-F0-9]{64}$') { throw 'Invalid historical fingerprint.' }
    [string[]]$ids=@(foreach ($v in $Vouchers) {
        $g=$v.SelectSingleNode("./*[local-name()='GUID']")
        $id=if ($null -ne $g -and $g.InnerText.Trim()) { $g.InnerText } else { $v.GetAttribute('REMOTEID') }
        $id.Trim().ToLowerInvariant()
    })
    [Array]::Sort($ids,[StringComparer]::Ordinal)
    if ($ids.Length -eq $Count) {
        if ((Get-CooDigestOfIds -Ids $ids) -ceq $Digest.ToLowerInvariant()) { return 'EXACT' }
        return 'NOT_RECONCILED'
    }
    if ($ids.Length -ne ($Count+1) -or $ids.Length -gt 500) { return 'NOT_RECONCILED' }
    $matches=0
    foreach ($id in $ids) {
        [string[]]$subset=@($ids | Where-Object { $_ -cne $id })
        if ((Get-CooDigestOfIds -Ids $subset) -ceq $Digest.ToLowerInvariant()) { $matches++ }
    }
    if ($matches -eq 1) { return 'BASELINE_SUBSET_PLUS_ONE' }
    return 'NOT_RECONCILED'
}

if ($MyInvocation.InvocationName -ne '.') {
    try {
        if ([string]::IsNullOrWhiteSpace($V6Script)) { $V6Script=Join-Path $PSScriptRoot 'NABIAD-COO-Tally-Company-Reconciliation-v6.ps1' }
        if ($V6Script -notmatch '^[A-Za-z]:\\[^:]+$' -or $InstallRoot -notmatch '^[A-Za-z]:\\[^:]+$') { throw 'Use explicit local paths for the vetted script and independent Tally installation.' }
        if ((Get-FileHash -LiteralPath $V6Script -Algorithm SHA256).Hash -cne '9AD7B0E410234CC367BF709CB0BFC8041DC60C6C73DE564A6EFCA340FA1485E3') { throw 'V6 fingerprint script hash mismatch.' }
        if ([string]::IsNullOrWhiteSpace($Company) -or $ApiIdSha256 -notmatch '^[a-fA-F0-9]{64}$' -or $ApiContentSha256 -notmatch '^[a-fA-F0-9]{64}$' -or $HistoricalIdSha256 -notmatch '^[a-fA-F0-9]{64}$') { throw 'Explicit company and verified digest inputs required.' }
        $sampleDay=[datetime]::ParseExact($Date,'yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture)
        if ($sampleDay.Date -ge [datetime]::Today) { throw 'Historical sample date required.' }
        Write-Host 'NABIAD COO local-only XML sample. No HTTP, Tally process, database, imports, uploads or file writes.'
        if ((Read-Host 'Confirm the file came from the approved copied company; type EXPORT') -cne 'EXPORT') { throw 'Export provenance not confirmed.' }
        # Dot-source vetted v6 functions only. Its main routine is guarded against dot-sourcing.
        # Preserve inputs whose names overlap v6 parameters.
        $approvedCompany=$Company; $approvedRoot=$InstallRoot
        . $V6Script
        $sample=Get-CooSelectedFileSample -Text (Read-CooBoundedFileText -Path $XmlPath -Root $approvedRoot) -Day $sampleDay -CompanyName $approvedCompany
        Write-Host ("FILE_TOTAL={0} FILE_DATE_COUNT={1} FIRST_DATE={2} LAST_DATE={3} TARGET_DATE={4} TARGET_COUNT={5}" -f $sample.Total,$sample.DateCount,$sample.First,$sample.Last,$sampleDay.ToString('yyyy-MM-dd'),$sample.Target)
        if ($sample.Target -eq 0) { throw 'No voucher for requested historical date.' }
        $row=Get-CooVoucherFingerprint -Bytes $sample.Bytes -Day $sampleDay -CompanyName $approvedCompany -IncludeContentEvidence
        Write-Host ("SOURCE=LOCAL_FILE_SUBSET DATE={0} COUNT={1} ID_SHA256={2}" -f $row.Date,$row.Count,$row.IdSha256)
        Write-CooContentEvidence -Source 'LOCAL_FILE_SUBSET' -Result $row
        $idMatch=($row.Count -eq $ApiCount -and $row.IdSha256 -ceq $ApiIdSha256.ToLowerInvariant())
        $contentMatch=($idMatch -and $row.ContentEvidence.ContentSha256 -ceq $ApiContentSha256.ToLowerInvariant())
        $historical=Compare-CooHistoricalIds -Vouchers $sample.Vouchers -Count $HistoricalCount -Digest $HistoricalIdSha256
        Write-Host ("API_ID_MATCH={0} API_CONTENT_MATCH={1} HISTORICAL_ID_MATCH={2}" -f $idMatch,$contentMatch,$historical)
        if (-not $idMatch -or -not $contentMatch) { throw 'Local file and earlier API evidence do not match; no synchronization.' }
        Write-Host 'PASS: selected-date file content matches earlier API evidence. Historical ID result is separate; no synchronization performed.'
    } catch { Write-Host ("STOP: " + $_.Exception.Message) -ForegroundColor Red; exit 1 }
}
