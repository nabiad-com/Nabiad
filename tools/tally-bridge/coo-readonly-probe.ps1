#Requires -Version 5.1
param([ValidateRange(1,65535)][int]$Port = 9000, [string]$InstallRoot, [string]$DataDirectory)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-CooCompanyExportXml {
    return '<ENVELOPE><HEADER><VERSION>1</VERSION><TALLYREQUEST>Export</TALLYREQUEST><TYPE>Collection</TYPE><ID>List of Companies</ID></HEADER><BODY><DESC><STATICVARIABLES><SVEXPORTFORMAT>$$SysName:XML</SVEXPORTFORMAT></STATICVARIABLES></DESC></BODY></ENVELOPE>'
}

function Get-CooCompanyNames {
    param([Parameter(Mandatory)][byte[]]$Bytes)
    if ($Bytes.Length -eq 0 -or $Bytes.Length -gt 2097152) { throw 'Empty or oversized Tally response.' }
    $settings = New-Object System.Xml.XmlReaderSettings
    $settings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver = $null
    $settings.MaxCharactersInDocument = 2097152
    $stream = [System.IO.MemoryStream]::new($Bytes)
    try {
        $reader = [System.Xml.XmlReader]::Create($stream, $settings)
        try {
            $doc = New-Object System.Xml.XmlDocument
            $doc.XmlResolver = $null
            $doc.Load($reader)
        } finally { $reader.Dispose() }
    } finally { $stream.Dispose() }
    if ($doc.SelectNodes("//*[local-name()='LINEERROR' or (local-name()='STATUS' and normalize-space(.)='0')]").Count -gt 0) {
        throw 'Tally rejected the export request; raw response withheld.'
    }
    $names = New-Object 'System.Collections.Generic.List[string]'
    foreach ($el in $doc.SelectNodes("//*[local-name()='COMPANY']")) {
        $name = $el.GetAttribute('NAME')
        if ([string]::IsNullOrWhiteSpace($name)) {
            $child = $el.SelectSingleNode("./*[local-name()='NAME' or local-name()='BASICCOMPANYNAME']")
            if ($null -ne $child) { $name = $child.InnerText }
        }
        if (-not [string]::IsNullOrWhiteSpace($name)) {
            $name = $name.Trim()
            if ($name.Length -gt 300 -or $name -match '[\x00-\x1F\x7F]') { throw 'Invalid company name returned.' }
            if (-not $names.Contains($name)) { $names.Add($name) }
        }
    }
    if ($names.Count -eq 0) { throw 'No loaded company returned. Open the independent companies in TallyPrime.' }
    return $names.ToArray()
}

function Invoke-CooCompanyExport {
    param([Parameter(Mandatory)][ValidateRange(1,65535)][int]$LocalPort)
    Add-Type -AssemblyName System.Net.Http
    $handler = New-Object System.Net.Http.HttpClientHandler
    $handler.UseProxy = $false
    $handler.AllowAutoRedirect = $false
    $handler.UseCookies = $false
    $client = [System.Net.Http.HttpClient]::new($handler)
    $client.Timeout = [TimeSpan]::FromSeconds(15)
    $client.MaxResponseContentBufferSize = 2097152
    try {
        $content = [System.Net.Http.StringContent]::new((Get-CooCompanyExportXml), [Text.Encoding]::UTF8, 'text/xml')
        try {
            $response = $client.PostAsync("http://127.0.0.1:$LocalPort/", $content).GetAwaiter().GetResult()
            try {
                if (-not $response.IsSuccessStatusCode) { throw "Local Tally export returned HTTP $([int]$response.StatusCode). No redirects followed." }
                $bytes = $response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
                return @(Get-CooCompanyNames -Bytes $bytes)
            } finally { $response.Dispose() }
        } finally { $content.Dispose() }
    } finally { $client.Dispose(); $handler.Dispose() }
}

function Get-CooVerifiedListeners {
    param([string]$Exe, [int]$LocalPort)
    $processes = @(Get-CimInstance -ClassName Win32_Process -Filter "Name='tally.exe'" | Where-Object {
        $_.ExecutablePath -and [string]::Equals([IO.Path]::GetFullPath($_.ExecutablePath), $Exe, [StringComparison]::OrdinalIgnoreCase)
    })
    if ($processes.Count -ne 1) { throw 'Expected exactly one running Tally process from the approved installation path.' }
    $expectedPid = [uint32]$processes[0].ProcessId
    $listeners = @(Get-NetTCPConnection -State Listen -ErrorAction Stop | Where-Object {
        $_.LocalAddress -in @('127.0.0.1','0.0.0.0','::')
    })
    $matching = @($listeners | Where-Object { $_.LocalPort -eq $LocalPort })
    if ($matching.Count -eq 0 -or @($matching | Where-Object { $_.OwningProcess -ne $expectedPid }).Count -gt 0) {
        $ports = @($listeners | Where-Object { $_.OwningProcess -eq $expectedPid } | Select-Object -ExpandProperty LocalPort -Unique | Sort-Object)
        if ($ports.Count -gt 0) { Write-Host ('Verified Tally process listening ports: ' + ($ports -join ', ')) }
        throw "Port $LocalPort is not exclusively owned by the approved Tally process. No HTTP request sent."
    }
    return $expectedPid
}

function Invoke-CooPreflight {
    param([int]$LocalPort, [string]$Install, [string]$Data)
    if ([string]::IsNullOrWhiteSpace($Install) -or [string]::IsNullOrWhiteSpace($Data)) { throw 'Provide the approved independent -InstallRoot and -DataDirectory.' }
    if ($Install -notmatch '^[A-Za-z]:\\' -or $Data -notmatch '^[A-Za-z]:\\') { throw 'Only fully qualified local paths are accepted.' }
    $install = [IO.Path]::GetFullPath($Install).TrimEnd('\')
    $data = [IO.Path]::GetFullPath($Data).TrimEnd('\')
    $exe = Join-Path $install 'tally.exe'
    if (-not $data.StartsWith(($install + '\'), [StringComparison]::OrdinalIgnoreCase)) { throw 'The approved data folder must be inside the approved independent installation.' }
    Write-Host 'NABIAD COO - read-only Tally connection acceptance' -ForegroundColor Cyan
    Write-Host 'No Tally import, no SQL, no Supabase, no scheduler, no file modifications.'
    $drive = [IO.Path]::GetPathRoot($install).TrimEnd('\')
    $disk = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='$drive'"
    if ($null -eq $disk -or $disk.DriveType -notin @(2,3)) { throw 'Approved drive is not a local disk.' }
    foreach ($p in @($install,$data,$exe)) {
        $item = Get-Item -LiteralPath $p -ErrorAction Stop
        while ($null -ne $item) {
            if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'The approved path contains a junction or symbolic link; stop.' }
            if ($item -is [IO.FileInfo]) { $item = $item.Directory } else { $item = $item.Parent }
        }
    }
    if (-not (Test-Path -LiteralPath $data -PathType Container) -or -not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw 'Approved executable or directory missing.' }
    $verifiedPid = Get-CooVerifiedListeners -Exe $exe -LocalPort $LocalPort
    Write-Host "Verified independent installation: $exe"
    Write-Host "Approved data directory: $data"
    Write-Host "Verified local Tally listener: 127.0.0.1:$LocalPort (PID $verifiedPid)"
    Write-Host 'Before continuing, verify in TallyPrime that every loaded company belongs to this independent data directory.'
    if ((Read-Host 'Type COO to confirm only the independent copied companies are loaded') -cne 'COO') { throw 'Confirmation not received; no XML sent.' }
    if ((Get-CooVerifiedListeners -Exe $exe -LocalPort $LocalPort) -ne $verifiedPid) { throw 'Listener changed; stop.' }
    $companies = @(Invoke-CooCompanyExport -LocalPort $LocalPort)
    if ((Get-CooVerifiedListeners -Exe $exe -LocalPort $LocalPort) -ne $verifiedPid) { throw 'Listener changed; discard results.' }
    Write-Host ("PASS: local Tally read-only company export; loaded companies = " + $companies.Count) -ForegroundColor Green
    foreach ($company in $companies) { Write-Host ("  - " + $company) }
    Write-Host 'PASS: No accounting rows, voucher imports, Supabase operations or scheduling performed.'
    Write-Host 'Send the displayed company list (or a redacted screenshot) to continue. Do not send passwords or raw XML.'
}

if ($MyInvocation.InvocationName -ne '.') {
    try { Invoke-CooPreflight -LocalPort $Port -Install $InstallRoot -Data $DataDirectory }
    catch { Write-Host ("STOP: " + $_.Exception.Message) -ForegroundColor Red; exit 1 }
}
