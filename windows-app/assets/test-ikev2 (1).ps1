# test-ikev2.ps1 - run in PowerShell AS ADMINISTRATOR.
#
# Before running: connect once from BardiaVpn to an IKEv2 profile.
# It will fail at CHILD_SA - that is expected, it only teaches us the
# virtual IP the server hands out.
#
#   powershell -ExecutionPolicy Bypass -File .\test-ikev2.ps1
#   powershell -ExecutionPolicy Bypass -File .\test-ikev2.ps1 -Cleanup
#
# Do NOT press Connect in the app while testing: it rewrites swanctl.conf.
param([switch]$Cleanup)

$ErrorActionPreference = 'Stop'
$cores = 'C:\ProgramData\BardiaVpn\cores'
$conf  = Join-Path $cores 'swanctl\swanctl.conf'
$log   = Join-Path $cores 'charon.log'
$state = Join-Path $cores 'vip-test.txt'
$swan  = Join-Path $cores 'swanctl.exe'
$utf8  = New-Object System.Text.UTF8Encoding($false)

function Swan($a) {
    Push-Location $cores
    try {
        $o = & $swan @a 2>&1 | Out-String
        [pscustomobject]@{ Code = $LASTEXITCODE; Out = $o }
    } finally {
        Pop-Location
    }
}

# charon-svc keeps the log open, so open it with sharing enabled
function ReadLog {
    $fs = [IO.File]::Open($log, 'Open', 'Read', 'ReadWrite')
    try {
        $sr = New-Object IO.StreamReader($fs)
        $sr.ReadToEnd()
    } finally {
        $fs.Dispose()
    }
}

if ($Cleanup) {
    $null = Swan @('--terminate', '--ike', 'bardia')
    if (Test-Path $state) {
        foreach ($v in (Get-Content $state)) {
            if ($v) {
                Remove-NetIPAddress -IPAddress $v -Confirm:$false -ErrorAction SilentlyContinue
            }
        }
        Remove-Item $state
    }
    Write-Host 'Cleaned up.'
    return
}

if (-not (Test-Path $log)) {
    throw "charon.log not found. Connect once from the app first."
}

# read the virtual IP BEFORE starting the service: charon truncates
# charon.log on start (append = no), which would erase it
$found = [regex]::Matches((ReadLog), 'installing new virtual IP (\d+\.\d+\.\d+\.\d+)')
if ($found.Count -eq 0) {
    throw 'No virtual IP found in charon.log. Connect once from the app first.'
}
$firstVip = $found[$found.Count - 1].Groups[1].Value

# make sure the IKE service is running
$svc = (sc.exe query BardiaVpnIKE | Out-String)
if ($svc -notmatch 'RUNNING') {
    sc.exe start BardiaVpnIKE | Out-Null
    Start-Sleep -Seconds 3
}

# the adapter that carries the default route
$route = Get-NetRoute -DestinationPrefix '0.0.0.0/0' |
    Where-Object { $_.NextHop -ne '0.0.0.0' } |
    Sort-Object RouteMetric |
    Select-Object -First 1
if (-not $route) { throw 'No default route found.' }
$idx = $route.InterfaceIndex

$ok = $false
$vip = $null
for ($i = 1; $i -le 3 -and -not $ok; $i++) {
    if ($i -eq 1) {
        $vip = $firstVip
    } else {
        $found = [regex]::Matches((ReadLog), 'installing new virtual IP (\d+\.\d+\.\d+\.\d+)')
        if ($found.Count -eq 0) {
            throw 'No virtual IP found in charon.log.'
        }
        $vip = $found[$found.Count - 1].Groups[1].Value
    }
    Write-Host "Attempt $i with virtual IP $vip"

    if (-not (Get-NetIPAddress -IPAddress $vip -ErrorAction SilentlyContinue)) {
        New-NetIPAddress -InterfaceIndex $idx -IPAddress $vip -PrefixLength 32 -SkipAsSource $false | Out-Null
    }
    Add-Content -Path $state -Value $vip

    # static local traffic selector = the virtual IP
    $text = [IO.File]::ReadAllText($conf)
    $text = [regex]::Replace($text, '(?m)^[ \t]*local_ts[ \t]*=.*\r?\n', '')
    $text = [regex]::Replace($text, '(?m)^([ \t]*)net \{',
        ('${1}net {' + "`n" + '${1}    local_ts = ' + $vip + '/32'))
    [IO.File]::WriteAllText($conf, $text, $utf8)

    $null = Swan @('--terminate', '--ike', 'bardia')
    Start-Sleep -Seconds 1
    $r = Swan @('--load-creds', '--noprompt')
    if ($r.Code -ne 0) { throw $r.Out }
    $r = Swan @('--load-conns')
    if ($r.Code -ne 0) { throw $r.Out }
    $r = Swan @('--initiate', '--child', 'net')
    Write-Host $r.Out
    $ok = ($r.Code -eq 0)
}

if (-not $ok) {
    Write-Host 'CHILD_SA failed. Send the last 80 lines of charon.log and the output above.'
    return
}

Write-Host "CHILD_SA established. Testing traffic from $vip ..."
curl.exe --interface $vip --max-time 20 https://ifconfig.me
Write-Host ''
Write-Host "If the line above is the SERVER's IP (not your own), IPsec works."
Write-Host 'When done run it again with -Cleanup.'
