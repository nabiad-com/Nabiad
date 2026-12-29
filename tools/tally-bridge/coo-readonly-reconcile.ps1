#Requires -Version 5.1
param(
    [string]$InstallRoot, [string]$DataDirectory, [string]$Company,
    [string]$Date1, [string]$Date2, [ValidateRange(1,65535)][int]$Port = 9000,
    [string]$ProbePath
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-CooDayExportXml {
    param([string]$CompanyName, [datetime]$Day)
    if ([string]::IsNullOrWhiteSpace($CompanyName) -or $CompanyName.Length -gt 300 -or $CompanyName.Contains('&')) { throw 'Company must have an unambiguous explicit XML name; no selected-company fallback.' }
    $name = [Security.SecurityElement]::Escape($CompanyName)
    $d = $Day.ToString('d-MMM-yyyy',[Globalization.CultureInfo]::InvariantCulture)
    return ('<ENVELOPE><HEADER><VERSION>1</VERSION><TALLYREQUEST>Export</TALLYREQUEST><TYPE>Data</TYPE><ID>DayBook</ID></HEADER><BODY><DESC><STATICVARIABLES><SVEXPORTFORMAT>$$SysName:XML</SVEXPORTFORMAT><SVCURRENTCOMPANY>' + $name + '</SVCURRENTCOMPANY><SVCURRENTDATE TYPE="Date">' + $d + '</SVCURRENTDATE><SVFROMDATE TYPE="Date">' + $d + '</SVFROMDATE><SVTODATE TYPE="Date">' + $d + '</SVTODATE></STATICVARIABLES></DESC></BODY></ENVELOPE>')
}

function Get-CooVoucherFingerprint {
    param([Parameter(Mandatory)][byte[]]$Bytes, [datetime]$Day)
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
    $ids=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    # Only an unambiguous full-year date is accepted; do not assume a date from
    # report headers, local culture or the requested period.
    $vouchers=$doc.SelectNodes("//*[local-name()='VOUCHER']")
    [string[]]$formats=@('yyyyMMdd','yyyy-MM-dd','d-MMM-yyyy','dd-MMM-yyyy')
    $culture=[Globalization.CultureInfo]::InvariantCulture
    $missing=0; $invalid=0; $outside=0
    foreach ($v in $vouchers) {
        $dates=$v.SelectNodes("./*[local-name()='DATE']")
        if ($dates.Count -eq 0) { $missing++; continue }
        if ($dates.Count -ne 1 -or $dates[0].SelectNodes('./*').Count -ne 0) { $invalid++; continue }
        $parsed=[datetime]::MinValue
        if (-not [datetime]::TryParseExact($dates[0].InnerText.Trim(),$formats,$culture,[Globalization.DateTimeStyles]::None,[ref]$parsed)) { $invalid++; continue }
        if ($parsed.Date -ne $Day.Date) { $outside++ }
    }
    if (($missing+$invalid+$outside) -gt 0) {
        throw ('Voucher date validation rejected. REQUESTED={0} TOTAL={1} MISSING_DATE={2} INVALID_DATE={3} OUTSIDE_DATE={4}. No IDs or data emitted.' -f $Day.ToString('yyyy-MM-dd'),$vouchers.Count,$missing,$invalid,$outside)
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
    return [pscustomobject]@{Date=$Day.ToString('yyyy-MM-dd'); Count=$ids.Count; IdSha256=$digest}
}

function Invoke-CooDayFingerprint {
    param([int]$LocalPort,[string]$CompanyName,[datetime]$Day)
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
                return (Get-CooVoucherFingerprint -Bytes ($reply.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()) -Day $Day)
            } finally { $reply.Dispose() }
        } finally { $body.Dispose() }
    } finally { $client.Dispose(); $handler.Dispose() }
}

function Invoke-CooReconciliation {
    param([string]$Root,[string]$Data,[string]$CompanyName,[string[]]$SampleDates,[int]$LocalPort,[string]$VerifiedProbe)
    if ($null -eq $SampleDates -or $SampleDates.Count -lt 1 -or $SampleDates.Count -gt 2) { throw 'Specify one or two historical ISO dates only.' }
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
        $row=Invoke-CooDayFingerprint -LocalPort $LocalPort -CompanyName $CompanyName -Day $day
        if ((Get-CooVerifiedListeners -Exe $exe -LocalPort $LocalPort) -ne $pidVerified) { throw 'Tally process changed; result discarded.' }
        $after=@(Invoke-CooCompanyExport -LocalPort $LocalPort)
        if ($after.Count -ne 1 -or $after[0] -cne $CompanyName) { throw 'Loaded company changed; result discarded.' }
        Write-Host ("DATE={0} COUNT={1} ID_SHA256={2}" -f $row.Date,$row.Count,$row.IdSha256) -ForegroundColor Green
    }
    Write-Host 'Completed export-only reconciliation samples. No individual voucher data, files, Supabase writes or Tally imports.'
}

if ($MyInvocation.InvocationName -ne '.') {
    try {
        if ([string]::IsNullOrWhiteSpace($ProbePath)) { $ProbePath=Join-Path $PSScriptRoot 'NABIAD-COO-Tally-ReadOnly-Check.ps1' }
        Invoke-CooReconciliation -Root $InstallRoot -Data $DataDirectory -CompanyName $Company -SampleDates @($Date1,$Date2 | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -LocalPort $Port -VerifiedProbe $ProbePath
    } catch { Write-Host ("STOP: " + $_.Exception.Message) -ForegroundColor Red; exit 1 }
}
