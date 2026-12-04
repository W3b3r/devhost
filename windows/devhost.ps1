#Requires -Version 5.1
<#
  devhost per Windows — ambiente di sviluppo locale.
  Apache (Scoop) + PHP multi-versione (Scoop, bucket "versions") + mkcert + MySQL + Mailpit + ngrok.

  Stessi comandi della versione macOS (Bash). Differenze principali:
  - PHP gira come php-cgi.exe (su Windows non esiste PHP-FPM): N processi per versione,
    Apache li distribuisce con mod_proxy_balancer.
  - Le porte 80/443 non richiedono l'amministratore; il file hosts sì (devhost chiede l'elevazione).
  - Avvio automatico con un'Operazione pianificata all'accesso.
  - Livello errori per singolo sito: file .user.ini nella root del sito (php-cgi non legge PHP_VALUE).

  Compatibile con Windows PowerShell 5.1 e PowerShell 7.
#>

# Niente blocco param(): tutti gli argomenti arrivano in $args, cosi --root, --on, -f ecc.
# non vengono interpretati da PowerShell come parametri dello script.
$Command = 'help'
if ($args.Count -gt 0) { $Command = [string]$args[0] }
$Rest = @($args | Select-Object -Skip 1 | ForEach-Object { [string]$_ })

# 'Continue': in PowerShell 5.1 con 'Stop' l'output su stderr dei programmi (httpd -t, mkcert, mysql)
# diventa un errore bloccante. Gli errori veri li gestisce devhost.
$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
$DevhostVersion = '0.2.0-win'

# ------------------------------------------------------------------ percorsi
$DevhostHome = if ($env:DEVHOST_HOME) { $env:DEVHOST_HOME } else { Join-Path $env:USERPROFILE '.devhost' }
$ScoopRoot   = if ($env:SCOOP) { $env:SCOOP } else { Join-Path $env:USERPROFILE 'scoop' }
$ConfigFile  = Join-Path $DevhostHome 'config.json'
$SitesDir    = Join-Path $DevhostHome 'sites'
$GenDir      = Join-Path $DevhostHome 'generated'
$VhostsDir   = Join-Path $GenDir 'vhosts'
$HttpdConf   = Join-Path $GenDir 'httpd.conf'
$PhpConfDir  = Join-Path $DevhostHome 'php'        # php\<X.Y>\php.ini e php\<X.Y>\conf.d\
$CertsDir    = Join-Path $DevhostHome 'certs'
$LogsDir     = Join-Path $DevhostHome 'logs'
$RunDir      = Join-Path $DevhostHome 'run'
$WwwDir      = Join-Path $DevhostHome 'www'
$CredDir     = Join-Path $DevhostHome 'mysql'
$HostsFile   = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
$HostsBegin  = '# >>> devhost >>>'
$HostsEnd    = '# <<< devhost <<<'
$ApacheDir   = Join-Path $ScoopRoot 'apps\apache\current'
$HttpdExe    = Join-Path $ApacheDir 'bin\httpd.exe'
$SelfPath    = $PSCommandPath

# ------------------------------------------------------------------ output
function Write-Ok($m)   { Write-Host '✓ ' -ForegroundColor Green -NoNewline; Write-Host $m }
function Write-Info($m) { Write-Host '› ' -ForegroundColor Blue -NoNewline; Write-Host $m }
function Write-Warn2($m){ Write-Host '! ' -ForegroundColor Yellow -NoNewline; Write-Host $m }
function Write-Err($m)  { Write-Host '✗ ' -ForegroundColor Red -NoNewline; Write-Host $m }
function Stop-Devhost($m) { Write-Err $m; exit 1 }
function Write-Section($color, $title) { Write-Host ('▌ ' + $title) -ForegroundColor $color }
function Write-Dim($m) { Write-Host $m -ForegroundColor DarkGray }
function Confirm-Ask($q) {
  $a = Read-Host "$q [s/N]"
  return ($a -match '^(s|si|y|yes)$')
}
# forward slash per Apache
function To-Fwd($p) { return ($p -replace '\\', '/') }

# ------------------------------------------------------------------ config
function New-DefaultConfig {
  return [ordered]@{
    DefaultTld      = 'local'
    DefaultPhp      = '8.3'
    DefaultDb       = 'mysql84'
    HttpPort        = 80
    HttpsPort       = 443
    SslRedirect     = $false
    PhpWorkers      = 3          # processi php-cgi per versione
    PhpBasePort     = 9000       # porta = base + major*100 + minor*10 + n (8.3 -> 9830..)
    RequestTimeout  = 600
    ManageHosts     = $true
    HostsIpv6       = $true
    WritePhpVersionFile = $true
    MailCatch       = $true
    MailSmtpPort    = 1025
    MailUiPort      = 8025
    NgrokDomain     = ''
    Editor          = 'notepad.exe'
    PhpLevels       = [ordered]@{}
    Db              = [ordered]@{
      mysql80 = [ordered]@{ Port = 3307; Bin = 'C:\Program Files\MySQL\MySQL Server 8.0\bin'; Service = 'MySQL80' }
      mysql84 = [ordered]@{ Port = 3308; Bin = 'C:\Program Files\MySQL\MySQL Server 8.4\bin'; Service = 'MySQL84' }
    }
  }
}

function Get-Config {
  $c = New-DefaultConfig
  if (Test-Path $ConfigFile) {
    $j = Get-Content $ConfigFile -Raw | ConvertFrom-Json
    foreach ($p in $j.PSObject.Properties) {
      if ($p.Name -in @('PhpLevels', 'Db')) {
        $h = [ordered]@{}
        foreach ($q in $p.Value.PSObject.Properties) {
          if ($p.Name -eq 'Db') {
            $h[$q.Name] = [ordered]@{ Port = [int]$q.Value.Port; Bin = [string]$q.Value.Bin; Service = [string]$q.Value.Service }
          } else { $h[$q.Name] = [string]$q.Value }
        }
        $c[$p.Name] = $h
      } else { $c[$p.Name] = $p.Value }
    }
  }
  return $c
}
function Save-Config($c) { $c | ConvertTo-Json -Depth 6 | Set-Content -Path $ConfigFile -Encoding UTF8 }

$Cfg = $null
function Require-Init { if (-not (Test-Path $ConfigFile)) { Stop-Devhost 'devhost non è inizializzato. Lancia: devhost init' } }

# ------------------------------------------------------------------ siti
function Test-Domain($d) { return ($d -match '^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$') }
function Test-PhpVer($v) { return ($v -match '^\d\.\d$') }
function Site-File($d) { return (Join-Path $SitesDir "$d.json") }

function Get-Site($d) {
  $f = Site-File $d
  if (-not (Test-Path $f)) { Stop-Devhost "Sito non trovato: $d" }
  $j = Get-Content $f -Raw | ConvertFrom-Json
  $s = [ordered]@{ Domain = ''; Aliases = @(); Root = ''; ProjectDir = ''; Php = ''; Db = ''; Ssl = $true; Enabled = $true; PhpLevel = ''; ExtraApache = '' }
  foreach ($p in $j.PSObject.Properties) { $s[$p.Name] = $p.Value }
  $s.Aliases = @($s.Aliases | Where-Object { $_ })
  return $s
}
function Save-Site($s) { [pscustomobject]$s | ConvertTo-Json -Depth 4 | Set-Content -Path (Site-File $s.Domain) -Encoding UTF8 }
function Get-AllSites {
  if (-not (Test-Path $SitesDir)) { return @() }
  return @(Get-ChildItem $SitesDir -Filter *.json | Sort-Object Name | ForEach-Object { $_.BaseName })
}

# ------------------------------------------------------------------ PHP
function Php-Id($v) { return ($v -replace '\.', '') }
function Php-Dir($v) {
  foreach ($n in @("php$(Php-Id $v)", "php$(Php-Id $v)-nts")) {
    $d = Join-Path $ScoopRoot "apps\$n\current"
    if (Test-Path (Join-Path $d 'php-cgi.exe')) { return $d }
  }
  if ($v -eq $Cfg.DefaultPhp) {
    $d = Join-Path $ScoopRoot 'apps\php\current'
    if ((Test-Path (Join-Path $d 'php-cgi.exe')) -and ((Php-Real $d) -eq $v)) { return $d }
  }
  return $null
}
function Php-Real($dir) {
  try { return (& (Join-Path $dir 'php.exe') -n -r 'echo PHP_MAJOR_VERSION.chr(46).PHP_MINOR_VERSION;' 2>$null) } catch { return '' }
}
function Php-Ports($v) {
  $maj = [int]$v.Split('.')[0]; $min = [int]$v.Split('.')[1]
  $base = $Cfg.PhpBasePort + $maj * 100 + $min * 10
  return @(0..([int]$Cfg.PhpWorkers - 1) | ForEach-Object { $base + $_ })
}
function Php-InstalledVersions {
  $out = @()
  if (Test-Path (Join-Path $ScoopRoot 'apps')) {
    foreach ($a in Get-ChildItem (Join-Path $ScoopRoot 'apps') -Directory) {
      if ($a.Name -match '^php(\d)(\d)(-nts)?$') {
        $v = "$($matches[1]).$($matches[2])"
        if ((Test-Path (Join-Path $a.FullName 'current\php-cgi.exe')) -and ($out -notcontains $v)) { $out += $v }
      }
    }
  }
  return @($out | Sort-Object { [version]$_ })
}
function Test-PhpUsable($v, [switch]$Quiet) {
  if (-not (Test-PhpVer $v)) { if (-not $Quiet) { Write-Err "Versione PHP non valida: $v (formato X.Y)" }; return $false }
  $d = Php-Dir $v
  if (-not $d) { if (-not $Quiet) { Write-Err "PHP $v non installato: devhost php install $v" }; return $false }
  $r = Php-Real $d
  if ($r -ne $v) { if (-not $Quiet) { Write-Err "PHP $v in $d non parte o è un'altra versione ($r)" }; return $false }
  return $true
}
function Php-VersionsInUse {
  $vs = @()
  foreach ($d in Get-AllSites) { $s = Get-Site $d; if ($s.Enabled -and ($vs -notcontains $s.Php)) { $vs += $s.Php } }
  return $vs
}

# Livelli di errore
$PhpLevelNames = @('all', 'dev', 'warn', 'error', 'none')
function Level-Value($l) {
  switch ($l) { 'all' { 32767 } 'dev' { 6143 } 'warn' { 5111 } 'error' { 4437 } 'none' { 0 } default { $null } }
}
function Level-Desc($l) {
  switch ($l) {
    'all' { 'tutto: errori, warning, notice, deprecated' } 'dev' { 'errori, warning e notice (senza deprecated)' }
    'warn' { 'errori e warning' } 'error' { 'solo errori fatali' } 'none' { 'niente' }
  }
}
function Php-VersionLevel($v) { if ($Cfg.PhpLevels.Contains($v)) { return $Cfg.PhpLevels[$v] } else { return 'dev' } }

# php.ini per versione: devhost\php\X.Y\php.ini (base, modificabile) + conf.d\99-devhost.ini (rigenerato)
$PhpExtensions = @('bz2', 'curl', 'fileinfo', 'gd', 'gd2', 'gettext', 'intl', 'mbstring', 'exif', 'mysqli', 'openssl',
                   'pdo_mysql', 'soap', 'sockets', 'sodium', 'xsl', 'zip', 'ftp')
function Ensure-PhpIni($v) {
  $dir = Php-Dir $v; $cdir = Join-Path $PhpConfDir $v; $confd = Join-Path $cdir 'conf.d'
  New-Item -ItemType Directory -Force -Path $confd | Out-Null
  $ini = Join-Path $cdir 'php.ini'
  if (-not (Test-Path $ini)) {
    $src = @('php.ini-development', 'php.ini-production') | ForEach-Object { Join-Path $dir $_ } | Where-Object { Test-Path $_ } | Select-Object -First 1
    $lines = @()
    if ($src) { $lines = Get-Content $src }
    $ext = Join-Path $dir 'ext'
    $lines += ''
    $lines += '; ---- aggiunto da devhost'
    $lines += "extension_dir = `"$(To-Fwd $ext)`""
    foreach ($e in $PhpExtensions) {
      if (Test-Path (Join-Path $ext "php_$e.dll")) { $lines += "extension=$e" }
    }
    if (Test-Path (Join-Path $ext 'php_opcache.dll')) { $lines += 'zend_extension=opcache' }
    $lines | Set-Content -Path $ini -Encoding ASCII
  }
  $lvl = Php-VersionLevel $v
  $d = @(
    '; devhost — rigenerato a ogni avvio, non modificare (usa devhost php ini X.Y per php.ini)',
    'memory_limit = 2G', "max_execution_time = $($Cfg.RequestTimeout)", "max_input_time = $($Cfg.RequestTimeout)",
    'max_input_vars = 10000', 'upload_max_filesize = 256M', 'post_max_size = 256M', 'realpath_cache_size = 10M',
    'date.timezone = Europe/Rome', 'cgi.fix_pathinfo = 1', 'user_ini.filename = .user.ini',
    "; livello errori: $lvl", "error_reporting = $(Level-Value $lvl)", 'log_errors = On',
    "error_log = `"$(To-Fwd (Join-Path $LogsDir "php-$v-error.log"))`""
  )
  if ($Cfg.MailCatch) {
    $d += "; email catturate da Mailpit: http://localhost:$($Cfg.MailUiPort)"
    $d += 'SMTP = 127.0.0.1'; $d += "smtp_port = $($Cfg.MailSmtpPort)"; $d += 'sendmail_from = devhost@localhost'
  }
  $d | Set-Content -Path (Join-Path $confd '99-devhost.ini') -Encoding ASCII
  return $ini
}

function Pid-File($v) { return (Join-Path $RunDir "php-$v.pids") }
function Get-PhpPids($v) {
  $f = Pid-File $v
  if (-not (Test-Path $f)) { return @() }
  return @(Get-Content $f | Where-Object { $_ -match '^\d+$' } | Where-Object { Get-Process -Id ([int]$_) -ErrorAction SilentlyContinue })
}
function Test-PhpRunning($v) { return ((Get-PhpPids $v).Count -gt 0) }
function Php-RunningVersions {
  if (-not (Test-Path $RunDir)) { return @() }
  return @(Get-ChildItem $RunDir -Filter 'php-*.pids' | ForEach-Object { $_.BaseName -replace '^php-', '' } | Where-Object { Test-PhpRunning $_ })
}

function Start-Php($v) {
  if (Test-PhpRunning $v) {
    if ((Get-PhpPids $v).Count -ge $Cfg.PhpWorkers) { Write-Ok "PHP $v già attivo"; return }
    Stop-Php $v -Quiet
  }
  if (-not (Test-PhpUsable $v)) { return }
  $ini = Ensure-PhpIni $v
  $exe = Join-Path (Php-Dir $v) 'php-cgi.exe'
  $env:PHP_FCGI_MAX_REQUESTS = '0'     # niente riavvio automatico dopo N richieste
  $env:PHP_INI_SCAN_DIR = Join-Path (Join-Path $PhpConfDir $v) 'conf.d'
  $pids = @()
  foreach ($port in Php-Ports $v) {
    $p = Start-Process -FilePath $exe -ArgumentList @('-b', "127.0.0.1:$port", '-c', "`"$ini`"") -WindowStyle Hidden -PassThru
    $pids += $p.Id
  }
  $pids | Set-Content (Pid-File $v)
  Start-Sleep -Milliseconds 500
  $alive = (Get-PhpPids $v).Count
  if ($alive -eq $pids.Count) { Write-Ok "PHP $v avviato ($alive processi, porte $((Php-Ports $v) -join ','))" }
  else { Write-Err "PHP ${v}: attivi $alive processi su $($pids.Count). Controlla $LogsDir\php-$v-error.log" }
}
function Stop-Php($v, [switch]$Quiet) {
  foreach ($id in Get-PhpPids $v) { Stop-Process -Id ([int]$id) -Force -ErrorAction SilentlyContinue }
  Remove-Item (Pid-File $v) -ErrorAction SilentlyContinue
  if (-not $Quiet) { Write-Ok "PHP $v fermato" }
}

# ------------------------------------------------------------------ Apache
function Apache-Pid {
  $f = Join-Path $RunDir 'httpd.pid'
  if (Test-Path $f) { return ((Get-Content $f -Raw).Trim()) } else { return $null }
}
function Test-ApacheRunning {
  $id = Apache-Pid
  if (-not $id) { return $false }
  return [bool](Get-Process -Id ([int]$id) -ErrorAction SilentlyContinue)
}

function Write-HttpdConf {
  $mods = @('authn_core', 'authz_core', 'authz_host', 'authz_user', 'access_compat', 'auth_basic', 'authn_file',
            'log_config', 'mime', 'dir', 'alias', 'rewrite', 'headers', 'setenvif', 'env', 'expires', 'deflate', 'filter',
            'version', 'autoindex', 'socache_shmcb', 'ssl', 'proxy', 'proxy_fcgi', 'proxy_balancer', 'slotmem_shm', 'lbmethod_byrequests')
  $L = New-Object System.Collections.Generic.List[string]
  $L.Add("# generato da devhost — non modificare a mano (vedi $ConfigFile)")
  $L.Add("Define SRVROOT `"$(To-Fwd $ApacheDir)`"")
  $L.Add("ServerRoot `"$(To-Fwd $ApacheDir)`"")
  $L.Add("Listen $($Cfg.HttpPort)")
  $L.Add("Listen $($Cfg.HttpsPort)")
  foreach ($m in $mods) { $L.Add("LoadModule ${m}_module modules/mod_$m.so") }
  $L.Add('ServerName localhost')
  $L.Add("DefaultRuntimeDir `"$(To-Fwd $RunDir)`"")
  $L.Add("PidFile `"$(To-Fwd (Join-Path $RunDir 'httpd.pid'))`"")
  $L.Add("ErrorLog `"$(To-Fwd (Join-Path $LogsDir 'apache-error.log'))`"")
  $L.Add('LogLevel warn')
  $L.Add('LogFormat "%h %l %u %t \"%r\" %>s %b \"%{Referer}i\" \"%{User-Agent}i\"" combined')
  $L.Add("TypesConfig `"$(To-Fwd (Join-Path $ApacheDir 'conf\mime.types'))`"")
  $L.Add('DirectoryIndex index.php index.html index.htm')
  $L.Add("Timeout $($Cfg.RequestTimeout)")
  $L.Add("ProxyTimeout $($Cfg.RequestTimeout)")
  $L.Add('ProxyFCGIBackendType GENERIC')
  $L.Add('ThreadsPerChild 150')
  $L.Add('AcceptFilter http none')
  $L.Add('AcceptFilter https none')
  $L.Add('EnableSendfile Off')
  $L.Add('EnableMMAP Off')
  $L.Add("SSLSessionCache `"shmcb:$(To-Fwd (Join-Path $RunDir 'ssl_scache'))(512000)`"")
  $L.Add('SSLProtocol all -SSLv3 -TLSv1 -TLSv1.1')
  $L.Add('<Directory />')
  $L.Add('    AllowOverride None')
  $L.Add('    Require all denied')
  $L.Add('</Directory>')
  $L.Add('<Files ".ht*">')
  $L.Add('    Require all denied')
  $L.Add('</Files>')
  # un balancer per ogni versione PHP in uso
  foreach ($v in Php-VersionsInUse) {
    $L.Add("<Proxy `"balancer://php$(Php-Id $v)`">")
    foreach ($port in Php-Ports $v) { $L.Add("    BalancerMember `"fcgi://127.0.0.1:$port`"") }
    $L.Add('</Proxy>')
  }
  $L.Add("<VirtualHost _default_:$($Cfg.HttpPort)>")
  $L.Add('    ServerName localhost')
  $L.Add("    DocumentRoot `"$(To-Fwd $WwwDir)`"")
  $L.Add("    <Directory `"$(To-Fwd $WwwDir)`">")
  $L.Add('        Require all granted')
  $L.Add('    </Directory>')
  $L.Add('</VirtualHost>')
  $L.Add("IncludeOptional `"$(To-Fwd $VhostsDir)/*.conf`"")
  $L | Set-Content -Path $HttpdConf -Encoding ASCII
}

function Share-Current {
  $f = Join-Path $RunDir 'share'
  if (Test-Path $f) { return ((Get-Content $f -Raw).Trim()) } else { return '' }
}

function Write-Vhost($domain) {
  $s = Get-Site $domain
  $out = Join-Path $VhostsDir "$domain.conf"
  if (-not $s.Enabled) { Remove-Item $out -ErrorAction SilentlyContinue; return }
  $root = To-Fwd $s.Root
  $alias = if ($s.Aliases.Count -gt 0) { '    ServerAlias ' + ($s.Aliases -join ' ') } else { $null }
  $body = @(
    "    DocumentRoot `"$root`"",
    "    <Directory `"$root`">",
    '        Options FollowSymLinks',
    '        AllowOverride All',
    '        Require all granted',
    '        CGIPassAuth On',
    '    </Directory>',
    '    <FilesMatch "\.php$">',
    "        SetHandler `"proxy:balancer://php$(Php-Id $s.Php)`"",
    '    </FilesMatch>',
    "    ErrorLog  `"$(To-Fwd (Join-Path $LogsDir "$domain-error.log"))`"",
    "    CustomLog `"$(To-Fwd (Join-Path $LogsDir "$domain-access.log"))`" combined"
  )
  if ($s.ExtraApache) { $body += "    $($s.ExtraApache)" }
  $shared = ($Cfg.NgrokDomain -and ((Share-Current) -eq $domain))
  $L = @("# generato da devhost per $domain (PHP $($s.Php)) — modifica $(Site-File $domain)")
  $L += "<VirtualHost *:$($Cfg.HttpPort)>"
  $L += "    ServerName $domain"
  if ($alias) { $L += $alias }
  if ($shared) {
    $L += '    # devhost share: tunnel ngrok attivo'
    $L += "    ServerAlias $($Cfg.NgrokDomain)"
    $L += '    SetEnvIf X-Forwarded-Proto "^https$" HTTPS=on'
  }
  if ((-not $shared) -and $s.Ssl -and $Cfg.SslRedirect) { $L += "    Redirect permanent / https://$domain/" } else { $L += $body }
  $L += '</VirtualHost>'
  if ($s.Ssl) {
    $L += ''
    $L += "<VirtualHost *:$($Cfg.HttpsPort)>"
    $L += "    ServerName $domain"
    if ($alias) { $L += $alias }
    $L += '    SSLEngine on'
    $L += "    SSLCertificateFile    `"$(To-Fwd (Join-Path $CertsDir "$domain.pem"))`""
    $L += "    SSLCertificateKeyFile `"$(To-Fwd (Join-Path $CertsDir "$domain-key.pem"))`""
    $L += '    RequestHeader set X-Forwarded-Proto "https"'
    $L += $body
    $L += '</VirtualHost>'
  }
  $L | Set-Content -Path $out -Encoding ASCII
}

# Livello errori per sito: .user.ini nella root (letto da php-cgi)
$UserIniMark = '; devhost: livello errori del sito'
function Write-SiteUserIni($s) {
  $f = Join-Path $s.Root '.user.ini'
  $exists = Test-Path $f
  if ($s.PhpLevel) {
    if ($exists -and -not ((Get-Content $f -Raw) -match [regex]::Escape($UserIniMark))) {
      Write-Warn2 "$f esiste già e non è di devhost: aggiungi a mano error_reporting = $(Level-Value $s.PhpLevel)"; return
    }
    @($UserIniMark, "error_reporting = $(Level-Value $s.PhpLevel)") | Set-Content -Path $f -Encoding ASCII
  } elseif ($exists -and ((Get-Content $f -Raw) -match [regex]::Escape($UserIniMark))) {
    Remove-Item $f
  }
}

function Write-IndexPage {
  $rows = ''
  foreach ($d in Get-AllSites) {
    $s = Get-Site $d
    $scheme = if ($s.Ssl) { 'https' } else { 'http' }
    $st = if ($s.Enabled) { 'attivo' } else { 'disattivato' }
    $rows += "<tr><td><a href=`"${scheme}://$d/`">$d</a></td><td>$($s.Php)</td><td>$($s.Db)</td><td>$st</td><td><code>$($s.Root)</code></td></tr>"
  }
  @"
<!doctype html><html lang="it"><meta charset="utf-8"><title>devhost</title>
<style>body{font:14px system-ui,sans-serif;margin:40px;color:#222}table{border-collapse:collapse}
td,th{padding:6px 14px;border-bottom:1px solid #ddd;text-align:left}th{color:#666;font-weight:500}code{color:#666}</style>
<h1>devhost</h1><table><tr><th>Sito</th><th>PHP</th><th>DB</th><th>Stato</th><th>Root</th></tr>$rows</table></html>
"@ | Set-Content -Path (Join-Path $WwwDir 'index.html') -Encoding UTF8
}

function Invoke-Rebuild {
  foreach ($d in @($SitesDir, $VhostsDir, $CertsDir, $LogsDir, $RunDir, $WwwDir, $PhpConfDir)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
  Get-ChildItem $VhostsDir -Filter *.conf | Remove-Item
  Write-HttpdConf
  foreach ($d in Get-AllSites) { Write-Vhost $d; Write-SiteUserIni (Get-Site $d) }
  Write-IndexPage
}

function Test-ApacheConf {
  if (-not (Test-Path $HttpdExe)) { return 'Apache non trovato: scoop install apache' }
  $o = & $HttpdExe -t -f $HttpdConf 2>&1 | Out-String
  if ($LASTEXITCODE -ne 0) { return $o.Trim() }
  return $null
}

function Start-Apache {
  if (Test-ApacheRunning) { Write-Ok 'Apache già attivo'; return }
  $e = Test-ApacheConf
  if ($e) { Write-Err "Configurazione Apache non valida:`n$e"; return }
  foreach ($port in @($Cfg.HttpPort, $Cfg.HttpsPort)) {
    $busy = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($busy) {
      $pn = (Get-Process -Id $busy.OwningProcess -ErrorAction SilentlyContinue).ProcessName
      Write-Err "Porta $port occupata da $pn (PID $($busy.OwningProcess)). Se è 'System', è IIS o un servizio http.sys"; return
    }
  }
  Start-Process -FilePath $HttpdExe -ArgumentList @('-f', "`"$HttpdConf`"") -WindowStyle Hidden | Out-Null
  Start-Sleep -Seconds 1
  if (Test-ApacheRunning) { Write-Ok "Apache avviato (porte $($Cfg.HttpPort)/$($Cfg.HttpsPort))" }
  else { Write-Err "Apache non partito: vedi $LogsDir\apache-error.log" }
}
function Stop-Apache {
  if (-not (Test-ApacheRunning)) { Write-Ok 'Apache già fermo'; return }
  # su Windows Apache in console non ha uno stop "pulito": si chiude il processo padre e i figli
  & taskkill.exe /PID (Apache-Pid) /T /F | Out-Null
  Remove-Item (Join-Path $RunDir 'httpd.pid') -ErrorAction SilentlyContinue
  Write-Ok 'Apache fermato'
}
function Restart-ApacheIfRunning {
  if (-not (Test-ApacheRunning)) { return }
  $e = Test-ApacheConf
  if ($e) { Write-Err "Configurazione Apache non valida, riavvio annullato:`n$e"; return }
  Stop-Apache | Out-Null; Start-Apache
}

# Dopo una modifica: rigenera, avvia le versioni PHP che servono, ferma quelle inutili, riavvia Apache, hosts
function Apply-Changes {
  Invoke-Rebuild
  if (Test-ApacheRunning) {
    $used = Php-VersionsInUse
    foreach ($v in $used) { if (-not (Test-PhpRunning $v)) { Start-Php $v } }
    foreach ($v in Php-RunningVersions) { if ($used -notcontains $v) { Stop-Php $v } }
    Restart-ApacheIfRunning
  }
  if ($Cfg.ManageHosts) { Sync-Hosts -Quiet }
}

# ------------------------------------------------------------------ SSL
function Get-Mkcert {
  $c = Get-Command mkcert -ErrorAction SilentlyContinue
  if (-not $c) { Stop-Devhost 'mkcert non trovato: scoop install mkcert' }
  return $c.Source
}
function New-SiteCert($domain) {
  $s = Get-Site $domain; $mk = Get-Mkcert
  New-Item -ItemType Directory -Force -Path $CertsDir | Out-Null
  $names = @($domain) + $s.Aliases
  & $mk -cert-file (Join-Path $CertsDir "$domain.pem") -key-file (Join-Path $CertsDir "$domain-key.pem") @names 2>&1 | Out-Null
  if ($LASTEXITCODE -ne 0) { Stop-Devhost "mkcert ha fallito per $domain" }
  Write-Ok "Certificato creato per $($names -join ' ')"
}
function Cert-Expiry($domain) {
  $f = Join-Path $CertsDir "$domain.pem"
  if (-not (Test-Path $f)) { return '-' }
  try { return ([System.Security.Cryptography.X509Certificates.X509Certificate2]::new($f)).NotAfter.ToString('dd/MM/yyyy') } catch { return '?' }
}
function Cmd-Ssl($a) {
  $sub = if ($a.Count -gt 0) { $a[0] } else { '' }
  switch ($sub) {
    'setup' {
      $mk = Get-Mkcert
      Write-Info 'Installo la CA locale di mkcert (Windows chiede conferma per il certificato)…'
      & $mk -install
      if ($LASTEXITCODE -eq 0) { Write-Ok 'CA locale installata: i certificati devhost sono fidati dai browser' }
    }
    'renew-all' { foreach ($d in Get-AllSites) { if ((Get-Site $d).Ssl) { New-SiteCert $d } }; Restart-ApacheIfRunning }
    '' { Write-Host 'Uso: devhost ssl setup | devhost ssl <dominio> | devhost ssl renew-all' }
    default { New-SiteCert $sub; Restart-ApacheIfRunning }
  }
}

# ------------------------------------------------------------------ hosts
function Test-Admin {
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
function Sync-Hosts([switch]$Quiet) {
  $block = New-Object System.Collections.Generic.List[string]
  $block.Add($HostsBegin)
  foreach ($d in Get-AllSites) {
    $s = Get-Site $d
    if (-not $s.Enabled) { continue }
    $names = (@($d) + $s.Aliases) -join ' '
    $block.Add("127.0.0.1 $names")
    if ($Cfg.HostsIpv6) { $block.Add("::1 $names") }
  }
  $block.Add($HostsEnd)
  $cur = @(Get-Content $HostsFile)
  $keep = New-Object System.Collections.Generic.List[string]
  $skip = $false
  foreach ($l in $cur) {
    if ($l -eq $HostsBegin) { $skip = $true; continue }
    if ($l -eq $HostsEnd) { $skip = $false; continue }
    if (-not $skip) { $keep.Add($l) }
  }
  $new = @($keep) + @($block)
  if ((($cur -join "`n").TrimEnd()) -eq (($new -join "`n").TrimEnd())) { if (-not $Quiet) { Write-Ok 'hosts già allineato' }; return }
  $tmp = Join-Path $RunDir 'hosts.new'
  $new | Set-Content -Path $tmp -Encoding ASCII
  if (Test-Admin) {
    Copy-Item $tmp $HostsFile -Force
  } else {
    Write-Info 'Aggiorno il file hosts: Windows chiede l''autorizzazione di amministratore'
    $cmd = "Copy-Item -LiteralPath '$tmp' -Destination '$HostsFile' -Force; ipconfig /flushdns | Out-Null"
    $p = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-Command', $cmd) -Verb RunAs -WindowStyle Hidden -Wait -PassThru
    if ($p.ExitCode -ne 0) { Stop-Devhost 'Impossibile aggiornare il file hosts' }
  }
  Remove-Item $tmp -ErrorAction SilentlyContinue
  Write-Ok 'File hosts aggiornato'
}

# ------------------------------------------------------------------ comandi: init / siti
function Cmd-Init {
  foreach ($d in @($SitesDir, $VhostsDir, $CertsDir, $LogsDir, $RunDir, $WwwDir, $PhpConfDir, $CredDir)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
  if (Test-Path $ConfigFile) { Write-Ok "Configurazione esistente mantenuta: $ConfigFile" }
  else { Save-Config (New-DefaultConfig); Write-Ok "Creato $ConfigFile (controlla i percorsi di MySQL in Db)" }
  $script:Cfg = Get-Config
  Invoke-Rebuild
  Write-Ok "devhost pronto in $DevhostHome"
  Write-Host ''
  Write-Host 'Prossimi passi:'
  Write-Host '  devhost doctor               # controlla cosa manca'
  Write-Host '  devhost ssl setup            # una volta: rende fidati i certificati'
  Write-Host '  devhost php install 8.3'
  Write-Host '  devhost add sito.local -root C:\progetti\sito -php 8.3'
  Write-Host '  devhost start'
}

# argomenti in stile "--opzione valore" o "-opzione valore"
function Parse-Opts($a) {
  $o = @{ _pos = @() }
  $i = 0
  while ($i -lt $a.Count) {
    $x = $a[$i]
    if ($x -match '^--?([a-z-]+)$') {
      $k = $matches[1]
      if (($i + 1) -lt $a.Count -and -not ($a[$i + 1] -match '^--?[a-z]')) { $o[$k] = $a[$i + 1]; $i += 2 } else { $o[$k] = $true; $i++ }
    } else { $o._pos += $x; $i++ }
  }
  return $o
}

function Cmd-Add($a) {
  $o = Parse-Opts $a
  if ($o._pos.Count -lt 1) { Stop-Devhost 'Uso: devhost add <dominio> --root <dir> [--php X.Y] [--db istanza] [--alias a,b] [--project dir] [--no-ssl]' }
  $domain = $o._pos[0]
  if ($domain -notmatch '\.') { $domain = "$domain.$($Cfg.DefaultTld)" }
  if (-not (Test-Domain $domain)) { Stop-Devhost "Dominio non valido: $domain" }
  if (Test-Path (Site-File $domain)) { Stop-Devhost "Il sito $domain esiste già (devhost edit o devhost remove)" }
  if (-not $o.root) { Stop-Devhost 'Manca --root <cartella pubblica del sito>' }
  if (-not (Test-Path $o.root -PathType Container)) { Stop-Devhost "Cartella non trovata: $($o.root)" }
  $root = (Resolve-Path $o.root).Path
  $php = if ($o.php) { $o.php } else { $Cfg.DefaultPhp }
  $db = if ($o.db) { $o.db } else { $Cfg.DefaultDb }
  $aliases = @()
  if ($o.alias) { $aliases = @($o.alias -split ',' | Where-Object { $_ }) }
  foreach ($al in $aliases) { if (-not (Test-Domain $al) -or $al -match '^[\d.]+$') { Stop-Devhost "Alias non valido: $al (forse volevi --php $al?)" } }
  $project = $o.project
  if (-not $project) {
    $leaf = Split-Path $root -Leaf
    $project = if ($leaf -in @('pub', 'public', 'web', 'htdocs', 'public_html', 'www')) { Split-Path $root -Parent } else { $root }
  }
  if (-not (Test-PhpUsable $php)) { exit 1 }
  $s = [ordered]@{ Domain = $domain; Aliases = $aliases; Root = $root; ProjectDir = $project; Php = $php; Db = $db
                   Ssl = (-not $o.ContainsKey('no-ssl')); Enabled = $true; PhpLevel = ''; ExtraApache = '' }
  Save-Site $s
  Write-Ok "Sito $domain creato (PHP $php)"
  if ($s.Ssl) { New-SiteCert $domain }
  if ($Cfg.WritePhpVersionFile) { Set-Content -Path (Join-Path $project '.php-version') -Value $php -Encoding ASCII; Write-Ok "Scritto $project\.php-version" }
  Apply-Changes
  $url = if ($s.Ssl) { "https://$domain" } else { "http://$domain" }
  Write-Host "  → $url/"
}

function Cmd-Remove($a) {
  if ($a.Count -lt 1) { Stop-Devhost 'Uso: devhost remove <dominio> [--keep-cert]' }
  $d = $a[0]
  if (-not (Test-Path (Site-File $d))) { Stop-Devhost "Sito non trovato: $d" }
  Remove-Item (Site-File $d), (Join-Path $VhostsDir "$d.conf") -ErrorAction SilentlyContinue
  if ($a -notcontains '--keep-cert') { Remove-Item (Join-Path $CertsDir "$d.pem"), (Join-Path $CertsDir "$d-key.pem") -ErrorAction SilentlyContinue }
  Write-Ok "Sito $d rimosso (file del progetto e database non toccati)"
  Apply-Changes
}

function Cmd-List {
  $all = Get-AllSites
  Write-Section Blue "Siti ($($all.Count))"
  Write-Dim ('{0,-34} {1,-5} {2,-8} {3,-4} {4,-6} {5}' -f 'DOMINIO', 'PHP', 'DB', 'SSL', 'STATO', 'ROOT')
  foreach ($d in $all) {
    $s = Get-Site $d
    $st = if ($s.Enabled) { 'on' } else { 'off' }
    $ssl = if ($s.Ssl) { 'yes' } else { 'no' }
    $c = if ($s.Enabled) { 'Gray' } else { 'DarkGray' }
    Write-Host ('{0,-34} ' -f $d) -NoNewline -ForegroundColor $c
    Write-Host ('{0,-5} ' -f $s.Php) -NoNewline -ForegroundColor Magenta
    Write-Host ('{0,-8} {1,-4} {2,-6} ' -f $s.Db, $ssl, $st) -NoNewline -ForegroundColor $c
    Write-Host ($s.Root -replace [regex]::Escape($env:USERPROFILE), '~') -ForegroundColor DarkGray
  }
}

function Cmd-Info($a) {
  if ($a.Count -lt 1) { Stop-Devhost 'Uso: devhost info <dominio>' }
  $s = Get-Site $a[0]; $d = $s.Domain
  $lvl = if ($s.PhpLevel) { "$($s.PhpLevel) (personalizzato)" } else { "$(Php-VersionLevel $s.Php) (della versione PHP)" }
  $phpSt = if (Test-PhpRunning $s.Php) { 'attivo' } else { 'fermo' }
  $dbPort = if ($Cfg.Db.Contains($s.Db)) { $Cfg.Db[$s.Db].Port } else { '?' }
  Write-Section Blue $d
  $rows = [ordered]@{
    'alias:' = $(if ($s.Aliases.Count) { $s.Aliases -join ' ' } else { '-' }); 'root:' = $s.Root; 'progetto:' = $s.ProjectDir
    'php:' = "$($s.Php) (porte $((Php-Ports $s.Php) -join ','), $phpSt)"; 'errori:' = $lvl
    'database:' = "$($s.Db) (porta $dbPort)"; 'ssl:' = "$(if ($s.Ssl) {'yes'} else {'no'}) (scadenza $(Cert-Expiry $d))"
    'stato:' = $(if ($s.Enabled) { 'attivo' } else { 'disattivato' }); 'config:' = (Site-File $d)
    'vhost:' = (Join-Path $VhostsDir "$d.conf"); 'log:' = (Join-Path $LogsDir "$d-error.log")
  }
  foreach ($k in $rows.Keys) { Write-Host ('  {0,-10} ' -f $k) -NoNewline -ForegroundColor Cyan; Write-Host $rows[$k] }
}

function Cmd-Edit($a) {
  if ($a.Count -lt 1) { Stop-Devhost 'Uso: devhost edit <dominio>' }
  $f = Site-File $a[0]
  if (-not (Test-Path $f)) { Stop-Devhost "Sito non trovato: $($a[0])" }
  Start-Process $Cfg.Editor -ArgumentList "`"$f`""
  Write-Info 'Dopo aver salvato lancia: devhost rebuild'
}

function Cmd-Toggle($what, $a) {
  if ($a.Count -lt 1) { Stop-Devhost "Uso: devhost $what <dominio>" }
  $s = Get-Site $a[0]; $s.Enabled = ($what -eq 'enable'); Save-Site $s
  Write-Ok "Sito $($s.Domain) $(if ($s.Enabled) {'attivato'} else {'disattivato'})"
  Apply-Changes
}

# ------------------------------------------------------------------ comandi: php
function Cmd-Php($a) {
  $sub = if ($a.Count -gt 0) { $a[0] } else { 'list' }
  $rest = @($a | Select-Object -Skip 1)
  switch ($sub) {
    'list' {
      Write-Section Magenta 'Versioni PHP'
      Write-Dim ('{0,-6} {1,-9} {2,-16} {3,-8} {4}' -f 'VERS', 'REALE', 'PORTE', 'STATO', 'SITI')
      foreach ($v in Php-InstalledVersions) {
        $d = Php-Dir $v; $r = if ($d) { Php-Real $d } else { '' }
        if (-not $r) { $r = 'rotta' }
        $st = if (Test-PhpRunning $v) { 'attivo' } else { 'fermo' }
        $n = @(Get-AllSites | Where-Object { (Get-Site $_).Php -eq $v }).Count
        $ports = @(Php-Ports $v)
        Write-Host ('{0,-6} {1,-9} {2,-16} {3,-8} {4}' -f $v, $r, "$($ports[0])-$($ports[-1])", $st, $n)
      }
    }
    'install' {
      $v = if ($rest.Count) { $rest[0] } else { '' }
      if (-not (Test-PhpVer $v)) { Stop-Devhost 'Uso: devhost php install <X.Y>' }
      if (-not (Get-Command scoop -ErrorAction SilentlyContinue)) { Stop-Devhost 'Scoop non trovato: vedi README (installazione di Scoop)' }
      & scoop bucket add versions 2>&1 | Out-Null
      Write-Info "Installo PHP $v (scoop install versions/php$(Php-Id $v))…"
      & scoop install "versions/php$(Php-Id $v)"
      if (Test-PhpUsable $v) { Ensure-PhpIni $v | Out-Null; Write-Ok "PHP $v pronto" }
    }
    'which' {
      $c = Get-Command php -ErrorAction SilentlyContinue
      Write-Host "php nel terminale: $(if ($c) { $c.Source } else { 'nessuno' })"
      $dir = (Get-Location).Path
      while ($dir) {
        $f = Join-Path $dir '.php-version'
        if (Test-Path $f) { Write-Host ".php-version:      $f → $((Get-Content $f -Raw).Trim())"; return }
        $parent = Split-Path $dir -Parent
        if ($parent -eq $dir) { break }; $dir = $parent
      }
      Write-Host '.php-version:      nessuno'
    }
    'ini' {
      $v = if ($rest.Count) { $rest[0] } else { '' }
      if (-not (Test-PhpUsable $v)) { exit 1 }
      $ini = Ensure-PhpIni $v
      Start-Process $Cfg.Editor -ArgumentList "`"$ini`""
      Write-Info "Dopo aver salvato: devhost restart php@$v"
    }
    'level'  { Cmd-PhpLevel $rest }
    'xdebug' { Cmd-PhpXdebug $rest }
    default {
      # devhost php <dominio> <X.Y>
      $d = $sub; $v = if ($rest.Count) { $rest[0] } else { '' }
      if (-not $v) { Stop-Devhost 'Uso: devhost php <dominio> <X.Y>' }
      if (-not (Test-Path (Site-File $d))) { Stop-Devhost "Sito non trovato: $d" }
      if (-not (Test-PhpUsable $v)) { exit 1 }
      $s = Get-Site $d; $s.Php = $v; Save-Site $s
      if ($Cfg.WritePhpVersionFile -and (Test-Path $s.ProjectDir)) { Set-Content (Join-Path $s.ProjectDir '.php-version') $v -Encoding ASCII }
      Write-Ok "$d ora usa PHP $v"
      Apply-Changes
    }
  }
}

function Cmd-PhpLevel($a) {
  if ($a.Count -eq 0) {
    Write-Section Magenta 'Livello errori per versione PHP'
    foreach ($v in Php-InstalledVersions) {
      $l = Php-VersionLevel $v
      Write-Host ('  {0,-6} ' -f $v) -NoNewline; Write-Host ('{0,-6} ' -f $l) -NoNewline -ForegroundColor Magenta; Write-Dim (Level-Desc $l)
    }
    Write-Section Blue 'Siti con livello personalizzato'
    $any = $false
    foreach ($d in Get-AllSites) { $s = Get-Site $d; if ($s.PhpLevel) { $any = $true; Write-Host ('  {0,-34} {1,-6} (PHP {2})' -f $d, $s.PhpLevel, $s.Php) } }
    if (-not $any) { Write-Dim '  nessuno: tutti usano il livello della loro versione' }
    Write-Host ''
    Write-Dim 'Livelli: all, dev, warn, error, none. Uso: devhost php level <X.Y|dominio> <livello|default>'
    return
  }
  if ($a.Count -lt 2) { Stop-Devhost 'Uso: devhost php level [<X.Y>|<dominio>] [all|dev|warn|error|none|default]' }
  $t = $a[0]; $l = $a[1]
  if (Test-PhpVer $t) {
    if ($l -eq 'default') { $l = 'dev' }
    if ($PhpLevelNames -notcontains $l) { Stop-Devhost "Livello non valido: $l" }
    $Cfg.PhpLevels[$t] = $l; Save-Config $Cfg
    Write-Ok "PHP ${t}: livello $l ($(Level-Desc $l))"
    if (Test-PhpRunning $t) { Stop-Php $t -Quiet; Start-Php $t } else { if (Php-Dir $t) { Ensure-PhpIni $t | Out-Null } }
  } else {
    if (-not (Test-Path (Site-File $t))) { Stop-Devhost "Non è né una versione PHP né un sito: $t" }
    $s = Get-Site $t
    if ($l -eq 'default') { $s.PhpLevel = ''; Write-Ok "${t}: torna al livello di PHP $($s.Php)" }
    else {
      if ($PhpLevelNames -notcontains $l) { Stop-Devhost "Livello non valido: $l" }
      $s.PhpLevel = $l; Write-Ok "${t}: livello $l ($(Level-Desc $l)) tramite $($s.Root)\.user.ini"
    }
    Save-Site $s; Write-SiteUserIni $s
    Write-Dim '  php-cgi rilegge .user.ini entro 5 minuti (user_ini.cache_ttl); per subito: devhost restart php'
  }
}

function Cmd-PhpXdebug($a) {
  if ($a.Count -eq 0) {
    Write-Section Magenta 'Xdebug per versione PHP'
    foreach ($v in Php-InstalledVersions) {
      $dll = Join-Path (Php-Dir $v) 'ext\php_xdebug.dll'
      $ini = Join-Path $PhpConfDir "$v\conf.d\20-xdebug.ini"
      if (Test-Path $ini) { Write-Host ('  {0,-6} ' -f $v) -NoNewline; Write-Host 'acceso' -ForegroundColor Green }
      elseif (Test-Path $dll) { Write-Host ('  {0,-6} spento' -f $v) }
      else { Write-Host ('  {0,-6} ' -f $v) -NoNewline; Write-Dim 'non installato' }
    }
    Write-Host ''; Write-Dim 'Uso: devhost php xdebug <X.Y> on|off. Porta del debugger: 9003'
    return
  }
  $v = $a[0]; $act = if ($a.Count -gt 1) { $a[1] } else { '' }
  if (-not (Test-PhpUsable $v)) { exit 1 }
  $dir = Php-Dir $v; $dll = Join-Path $dir 'ext\php_xdebug.dll'
  $ini = Join-Path $PhpConfDir "$v\conf.d\20-xdebug.ini"
  New-Item -ItemType Directory -Force -Path (Split-Path $ini) | Out-Null
  switch ($act) {
    'on' {
      if (-not (Test-Path $dll)) {
        $ts = if ((& (Join-Path $dir 'php.exe') -n -r 'echo PHP_ZTS;') -eq '1') { 'TS (Thread Safe)' } else { 'NTS (Non Thread Safe)' }
        Write-Err "Xdebug non trovato: $dll"
        Write-Host "  Scaricalo da https://xdebug.org/download (PHP $v, $ts, x64) e salvalo come:"
        Write-Host "  $dll"
        Write-Host '  Poi rilancia: devhost php xdebug ' -NoNewline; Write-Host "$v on"
        exit 1
      }
      $maj = [int]$v.Split('.')[0]; $min = [int]$v.Split('.')[1]
      $x3 = ($maj -gt 7) -or ($maj -eq 7 -and $min -ge 2)
      $L = @("zend_extension = `"$(To-Fwd $dll)`"")
      if ($x3) { $L += @('xdebug.mode = debug,develop', 'xdebug.start_with_request = trigger', 'xdebug.client_host = 127.0.0.1', 'xdebug.client_port = 9003') }
      else { $L += @('xdebug.remote_enable = 1', 'xdebug.remote_autostart = 0', 'xdebug.remote_host = 127.0.0.1', 'xdebug.remote_port = 9003') }
      $L | Set-Content $ini -Encoding ASCII
      Write-Ok "Xdebug acceso per PHP $v (porta 9003, si attiva con il trigger)"
    }
    'off' { Remove-Item $ini -ErrorAction SilentlyContinue; Write-Ok "Xdebug spento per PHP $v" }
    default { Stop-Devhost 'Uso: devhost php xdebug <X.Y> on|off' }
  }
  if (Test-PhpRunning $v) { Stop-Php $v -Quiet; Start-Php $v }
}

# ------------------------------------------------------------------ mail (Mailpit)
function Mailpit-Exe { $c = Get-Command mailpit -ErrorAction SilentlyContinue; if ($c) { return $c.Source } else { return $null } }
function Test-Port($port) {
  try { $t = New-Object Net.Sockets.TcpClient; $r = $t.BeginConnect('127.0.0.1', [int]$port, $null, $null); $ok = $r.AsyncWaitHandle.WaitOne(500); if ($ok) { $t.EndConnect($r) }; $t.Close(); return $ok } catch { return $false }
}
function Test-MailRunning { return (Test-Port $Cfg.MailSmtpPort) }
function Start-Mail {
  if (-not $Cfg.MailCatch) { return }
  $exe = Mailpit-Exe
  if (-not $exe) { Write-Err 'Mailpit non installato: scoop install mailpit'; return }
  if (Test-MailRunning) { Write-Ok "Mailpit già attivo (http://localhost:$($Cfg.MailUiPort))"; return }
  $p = Start-Process -FilePath $exe -ArgumentList @('--smtp', "127.0.0.1:$($Cfg.MailSmtpPort)", '--listen', "127.0.0.1:$($Cfg.MailUiPort)") -WindowStyle Hidden -PassThru
  $p.Id | Set-Content (Join-Path $RunDir 'mailpit.pid')
  Start-Sleep -Milliseconds 800
  if (Test-MailRunning) { Write-Ok "Mailpit avviato (http://localhost:$($Cfg.MailUiPort))" } else { Write-Err "Mailpit non risponde sulla porta $($Cfg.MailSmtpPort)" }
}
function Stop-Mail {
  $f = Join-Path $RunDir 'mailpit.pid'
  if (Test-Path $f) { Stop-Process -Id ([int](Get-Content $f -Raw).Trim()) -Force -ErrorAction SilentlyContinue; Remove-Item $f }
  Get-Process mailpit -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  Write-Ok 'Mailpit fermato (le email PHP ora falliscono, non escono)'
}

# ------------------------------------------------------------------ MySQL
function Db-Inst($name) {
  if (-not $Cfg.Db.Contains($name)) { Stop-Devhost "Istanza database sconosciuta: $name (configurate: $($Cfg.Db.Keys -join ', '))" }
  return $Cfg.Db[$name]
}
function Db-Args($name) {
  $i = Db-Inst $name; $cred = Join-Path $CredDir "$name.cnf"
  $a = @()
  if (Test-Path $cred) { $a += "--defaults-extra-file=$cred" } else { $a += @('-uroot', '-p') }
  $a += @('-h127.0.0.1', "-P$($i.Port)")
  return $a
}
function Start-DbService($name) {
  $i = Db-Inst $name
  if (Test-Port $i.Port) { Write-Ok "$name già attivo (porta $($i.Port))"; return }
  if (-not $i.Service) { Write-Warn2 "${name}: nessun servizio configurato"; return }
  if (Test-Admin) { Start-Service $i.Service } else { Start-Process powershell.exe -ArgumentList @('-NoProfile', '-Command', "Start-Service '$($i.Service)'") -Verb RunAs -Wait -WindowStyle Hidden }
  if (Test-Port $i.Port) { Write-Ok "$name avviato" } else { Write-Err "$name non risponde sulla porta $($i.Port)" }
}
function Stop-DbService($name) {
  $i = Db-Inst $name
  if (-not (Test-Port $i.Port)) { Write-Ok "$name già fermo"; return }
  if (Test-Admin) { Stop-Service $i.Service } else { Start-Process powershell.exe -ArgumentList @('-NoProfile', '-Command', "Stop-Service '$($i.Service)'") -Verb RunAs -Wait -WindowStyle Hidden }
  Write-Ok "$name fermato"
}

function Cmd-Db($a) {
  $o = Parse-Opts $a
  $sub = if ($o._pos.Count) { $o._pos[0] } else { '' }
  $name = if ($o._pos.Count -gt 1) { $o._pos[1] } else { '' }
  $file = if ($o._pos.Count -gt 2) { $o._pos[2] } else { '' }
  $on = if ($o.on) { $o.on } else { $Cfg.DefaultDb }
  $inst = Db-Inst $on
  $mysql = Join-Path $inst.Bin 'mysql.exe'; $dump = Join-Path $inst.Bin 'mysqldump.exe'
  if ($sub -and -not (Test-Path $mysql)) { Stop-Devhost "mysql.exe non trovato in $($inst.Bin): correggi Db.$on.Bin in $ConfigFile" }
  $args0 = Db-Args $on
  switch ($sub) {
    'list' {
      & $mysql @args0 -N -e "SELECT schema_name FROM information_schema.schemata WHERE schema_name NOT IN ('mysql','sys','information_schema','performance_schema') ORDER BY 1"
    }
    'create' {
      if (-not $name) { Stop-Devhost 'Uso: devhost db create <nome> [--on istanza]' }
      & $mysql @args0 -e "CREATE DATABASE ``$name`` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci"
      if ($LASTEXITCODE -eq 0) { Write-Ok "Database $name creato su $on" }
    }
    'drop' {
      if (-not $name) { Stop-Devhost 'Uso: devhost db drop <nome> [--on istanza]' }
      if (-not $o.yes -and -not (Confirm-Ask "Eliminare DEFINITIVAMENTE il database $name su $on?")) { exit 1 }
      & $mysql @args0 -e "DROP DATABASE ``$name``"
      if ($LASTEXITCODE -eq 0) { Write-Ok "Database $name eliminato" }
    }
    'import' {
      if (-not $name -or -not (Test-Path $file)) { Stop-Devhost 'Uso: devhost db import <nome> <file.sql|file.sql.gz> [--on istanza]' }
      & $mysql @args0 -e "CREATE DATABASE IF NOT EXISTS ``$name`` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci"
      $src = (Resolve-Path $file).Path; $tmp = $null
      if ($src -like '*.gz') {
        $tmp = Join-Path $env:TEMP ("devhost-import-" + [guid]::NewGuid() + '.sql')
        Write-Info 'Decomprimo il dump…'
        $in = [IO.File]::OpenRead($src); $gz = New-Object IO.Compression.GZipStream($in, [IO.Compression.CompressionMode]::Decompress)
        $outS = [IO.File]::Create($tmp); $gz.CopyTo($outS); $outS.Close(); $gz.Close(); $in.Close()
        $src = $tmp
      }
      Write-Info "Importo in $name ($on)…"
      # redirezione binaria con cmd: PowerShell 5.1 altererebbe la codifica del dump
      $argLine = ($args0 | ForEach-Object { "`"$_`"" }) -join ' '
      & cmd.exe /c "`"`"$mysql`" $argLine `"$name`" < `"$src`"`""
      $rc = $LASTEXITCODE
      if ($tmp) { Remove-Item $tmp -ErrorAction SilentlyContinue }
      if ($rc -eq 0) { Write-Ok 'Import completato' } else { Write-Err "Import fallito (codice $rc)" }
    }
    'export' {
      if (-not $name) { Stop-Devhost 'Uso: devhost db export <nome> [file.sql.gz] [--on istanza]' }
      if (-not $file) { $file = "$name-$(Get-Date -Format 'yyyyMMdd-HHmm').sql.gz" }
      $plain = if ($file -like '*.gz') { $file.Substring(0, $file.Length - 3) } else { $file }
      $argLine = ($args0 | ForEach-Object { "`"$_`"" }) -join ' '
      & cmd.exe /c "`"`"$dump`" $argLine --single-transaction --routines --triggers --no-tablespaces `"$name`" > `"$plain`"`""
      if ($LASTEXITCODE -ne 0) { Stop-Devhost 'Export fallito' }
      if ($file -like '*.gz') {
        $in = [IO.File]::OpenRead((Resolve-Path $plain).Path); $outS = [IO.File]::Create((Join-Path (Get-Location) $file))
        $gz = New-Object IO.Compression.GZipStream($outS, [IO.Compression.CompressionMode]::Compress)
        $in.CopyTo($gz); $gz.Close(); $outS.Close(); $in.Close(); Remove-Item $plain
      }
      Write-Ok "Esportato in $file"
    }
    'shell' { if ($name) { & $mysql @args0 $name } else { & $mysql @args0 } }
    'login' {
      New-Item -ItemType Directory -Force -Path $CredDir | Out-Null
      $u = Read-Host "Utente MySQL per $on [root]"; if (-not $u) { $u = 'root' }
      $sec = Read-Host 'Password' -AsSecureString
      $pw = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))
      $pw = $pw.Replace('\', '\\').Replace('"', '\"')
      $tmp = Join-Path $CredDir ".tmp-$on.cnf"
      @('[client]', "user=`"$u`"", "password=`"$pw`"") | Set-Content $tmp -Encoding ASCII
      & $mysql "--defaults-extra-file=$tmp" -h127.0.0.1 "-P$($inst.Port)" -N -e 'SELECT 1' 2>$null | Out-Null
      if ($LASTEXITCODE -eq 0) {
        Move-Item $tmp (Join-Path $CredDir "$on.cnf") -Force
        Write-Ok "Credenziali salvate per $on ($CredDir\$on.cnf)"
      } else { Remove-Item $tmp; Stop-Devhost "Accesso a $on non riuscito con l'utente ${u}: credenziali non salvate" }
    }
    'logout' { Remove-Item (Join-Path $CredDir "$on.cnf") -ErrorAction SilentlyContinue; Write-Ok "Credenziali di $on rimosse" }
    default {
      Write-Host "Uso: devhost db <comando> [--on istanza]   (istanze: $($Cfg.Db.Keys -join ', '); default $($Cfg.DefaultDb))"
      Write-Host '  list | create <nome> | drop <nome> [--yes] | import <nome> <file[.gz]> | export <nome> [file] | shell [nome] | login | logout'
    }
  }
}

# ------------------------------------------------------------------ servizi
function Cmd-Start($a) {
  Require-Init; Invoke-Rebuild
  $t = if ($a.Count) { $a[0] } else { 'all' }
  switch -Regex ($t) {
    '^all$'    { Start-Mail; foreach ($v in Php-VersionsInUse) { Start-Php $v }; Start-Apache }
    '^apache$' { Start-Apache }
    '^php$'    { foreach ($v in Php-VersionsInUse) { Start-Php $v } }
    '^php@'    { Start-Php ($t -replace '^php@', '') }
    '^mail$'   { Start-Mail }
    '^db$'     { foreach ($k in $Cfg.Db.Keys) { Start-DbService $k } }
    default    { Start-DbService $t }
  }
}
function Cmd-Stop($a) {
  $t = if ($a.Count) { $a[0] } else { 'all' }
  switch -Regex ($t) {
    '^all$'    { Stop-Apache; foreach ($v in Php-RunningVersions) { Stop-Php $v } }
    '^apache$' { Stop-Apache }
    '^php$'    { foreach ($v in Php-RunningVersions) { Stop-Php $v } }
    '^php@'    { Stop-Php ($t -replace '^php@', '') }
    '^mail$'   { Stop-Mail }
    '^db$'     { foreach ($k in $Cfg.Db.Keys) { Stop-DbService $k } }
    default    { Stop-DbService $t }
  }
}

function Cmd-Status {
  Write-Section Green 'Web'
  if (Test-ApacheRunning) { Write-Host '  ● ' -ForegroundColor Green -NoNewline; Write-Host "apache      porte $($Cfg.HttpPort)/$($Cfg.HttpsPort)  pid $(Apache-Pid)" }
  else { Write-Dim '  ○ apache      fermo' }
  $used = Php-VersionsInUse
  foreach ($v in Php-InstalledVersions) {
    $n = (Get-PhpPids $v).Count
    if ($n -gt 0) {
      $c = if ($n -ge $Cfg.PhpWorkers) { 'Green' } else { 'Yellow' }
      Write-Host '  ● ' -ForegroundColor $c -NoNewline; Write-Host "php@$v     $n/$($Cfg.PhpWorkers) processi  porte $((Php-Ports $v) -join ',')"
    } elseif ($used -contains $v) { Write-Host '  ○ ' -ForegroundColor Yellow -NoNewline; Write-Host "php@$v     fermo (usato da almeno un sito)" }
  }
  Write-Section Cyan 'Database'
  foreach ($k in $Cfg.Db.Keys) {
    if (Test-Port $Cfg.Db[$k].Port) { Write-Host '  ● ' -ForegroundColor Green -NoNewline; Write-Host "$k     porta $($Cfg.Db[$k].Port)" }
    else { Write-Dim "  ○ $k     fermo" }
  }
  if ($Cfg.MailCatch) {
    Write-Section Yellow 'Email'
    if (Test-MailRunning) { Write-Host '  ● ' -ForegroundColor Green -NoNewline; Write-Host "mailpit     porta $($Cfg.MailSmtpPort)  → http://localhost:$($Cfg.MailUiPort)" }
    else { Write-Host '  ○ ' -ForegroundColor Red -NoNewline; Write-Host 'mailpit     fermo: le email PHP falliscono (devhost start mail)' }
  }
}

function Cmd-Stats {
  Write-Section DarkYellow 'Memoria'
  Write-Dim ('{0,-14} {1,8}  {2}' -f 'SERVIZIO', 'RAM', 'PROCESSI')
  $tot = 0
  $rows = @()
  if (Test-ApacheRunning) { $rows += ,@('apache', @(Get-Process httpd -ErrorAction SilentlyContinue)) }
  foreach ($v in Php-RunningVersions) { $rows += ,@("php@$v", @(Get-PhpPids $v | ForEach-Object { Get-Process -Id ([int]$_) -ErrorAction SilentlyContinue })) }
  $mp = @(Get-Process mailpit -ErrorAction SilentlyContinue); if ($mp.Count) { $rows += ,@('mailpit', $mp) }
  $my = @(Get-Process mysqld -ErrorAction SilentlyContinue); if ($my.Count) { $rows += ,@('mysql', $my) }
  foreach ($r in $rows) {
    $mb = [int](($r[1] | Measure-Object WorkingSet64 -Sum).Sum / 1MB); $tot += $mb
    Write-Host ('{0,-14} {1,5} MB  {2}' -f $r[0], $mb, $r[1].Count)
  }
  Write-Host ('{0,-14} {1,5} MB' -f 'totale', $tot)
}

# ------------------------------------------------------------------ log
function Log-Files($t) {
  if (-not (Test-Path $LogsDir)) { return @() }
  $all = @(Get-ChildItem $LogsDir -Filter *.log)
  switch -Regex ($t) {
    '^all$'    { return $all }
    '^apache$' { return @($all | Where-Object { $_.Name -notlike 'php-*' }) }
    '^php$'    { return @($all | Where-Object { $_.Name -like 'php-*' }) }
    '^php@'    { $v = $t -replace '^php@', ''; return @($all | Where-Object { $_.Name -eq "php-$v-error.log" }) }
    default    { return @($all | Where-Object { $_.Name -in @("$t-error.log", "$t-access.log") }) }
  }
}
function Format-Size($b) { if ($b -ge 1GB) { '{0:N1} GB' -f ($b / 1GB) } elseif ($b -ge 1MB) { '{0:N1} MB' -f ($b / 1MB) } elseif ($b -ge 1KB) { '{0:N1} KB' -f ($b / 1KB) } else { "$b B" } }
function Cmd-Logs($a) {
  $sub = if ($a.Count) { $a[0] } else { 'apache' }
  switch ($sub) {
    'size' {
      Write-Section DarkMagenta 'Log'
      $fs = Log-Files 'all'
      $fs | Sort-Object Length -Descending | Select-Object -First 20 | Where-Object { $_.Length -gt 0 } | ForEach-Object { Write-Host ('{0,10}  {1}' -f (Format-Size $_.Length), $_.Name) }
      Write-Host ('{0,10}  totale' -f (Format-Size (($fs | Measure-Object Length -Sum).Sum)))
    }
    'clear' {
      $t = if ($a.Count -gt 1) { $a[1] } else { 'all' }
      $fs = Log-Files $t
      if (-not $fs.Count) { Stop-Devhost "Nessun log trovato per: $t" }
      $tot = ($fs | Measure-Object Length -Sum).Sum; $busy = 0
      foreach ($f in $fs) { try { [IO.File]::WriteAllText($f.FullName, '') } catch { $busy++ } }
      Write-Ok "Svuotati $($fs.Count - $busy) file di log ($t), liberati $(Format-Size $tot)"
      if ($busy) { Write-Warn2 "$busy file in uso da Apache: per svuotarli fermalo (devhost stop apache), svuota e riavvia" }
    }
    default {
      $f = switch -Regex ($sub) { '^apache$' { Join-Path $LogsDir 'apache-error.log' } '^php@' { Join-Path $LogsDir "php-$($sub -replace '^php@','')-error.log" } default { Join-Path $LogsDir "$sub-error.log" } }
      if (-not (Test-Path $f)) { Stop-Devhost "Nessun log: $f" }
      if ($a -contains '-f') { Get-Content $f -Tail 50 -Wait } else { Get-Content $f -Tail 50 }
    }
  }
}

# ------------------------------------------------------------------ share (ngrok)
function Share-AppType($p) {
  if ((Test-Path "$p\bin\magento") -and (Test-Path "$p\app\etc\env.php")) { return 'magento' }
  if (Test-Path "$p\wp-config.php") { return 'wordpress' }
  foreach ($f in @("$p\config.php", "$p\public\config.php")) { if ((Test-Path $f) -and ((Get-Content $f -Raw) -match 'CFG->wwwroot')) { return 'moodle' } }
  return ''
}
function Share-Hints($s) {
  $url = "https://$($Cfg.NgrokDomain)"
  $app = Share-AppType $s.ProjectDir
  $php = Join-Path (Php-Dir $s.Php) 'php.exe'
  $L = @()
  switch ($app) {
    'magento' {
      $m = "cd `"$($s.ProjectDir)`"; & `"$php`" bin/magento"
      $L += '▌ Magento: base URL (nel database, va cambiato per la durata del tunnel)'
      $L += '  Prima:'
      $L += "    $m config:set web/unsecure/base_url $url/"
      $L += "    $m config:set web/secure/base_url $url/"
      $L += "    $m cache:flush"
      $L += '  Dopo (ripristino):'
      $L += "    $m config:set web/unsecure/base_url http://$($s.Domain)/"
      $L += "    $m config:set web/secure/base_url https://$($s.Domain)/"
      $L += "    $m cache:flush"
    }
    'wordpress' {
      $L += '▌ WordPress: aggiungi a wp-config.php (vale solo per il tunnel, puoi lasciarlo):'
      $L += "    if ((`$_SERVER['HTTP_HOST'] ?? '') === '$($Cfg.NgrokDomain)') {"
      $L += "        define('WP_HOME', '$url');"
      $L += "        define('WP_SITEURL', '$url');"
      $L += '    }'
    }
    'moodle' {
      $L += '▌ Moodle: in config.php, dopo la riga $CFG->wwwroot = ...:'
      $L += "    if ((`$_SERVER['HTTP_HOST'] ?? '') === '$($Cfg.NgrokDomain)') { `$CFG->wwwroot = '$url'; }"
    }
    default { $L += "  Applicazione non riconosciuta: se usa un indirizzo assoluto, impostalo su $url" }
  }
  return $L
}
function Cmd-Share($a) {
  $sub = if ($a.Count) { $a[0] } else { '' }
  switch ($sub) {
    '' {
      Write-Section DarkYellow 'Condivisione con ngrok'
      Write-Host "  dominio ngrok: $(if ($Cfg.NgrokDomain) { $Cfg.NgrokDomain } else { 'non impostato (devhost share url <indirizzo>)' })"
      $cur = Share-Current
      if ($cur) {
        Write-Host "  condiviso ora: $cur"
        $h = Join-Path $RunDir 'share-hints.txt'; if (Test-Path $h) { Write-Host ''; Get-Content $h | Write-Host }
      } else { Write-Dim '  condiviso ora: nessun sito' }
    }
    'url' {
      $u = if ($a.Count -gt 1) { $a[1] } else { '' }
      $u = ($u -replace '^https?://', '') -replace '/.*$', ''
      if (-not (Test-Domain $u)) { Stop-Devhost 'Uso: devhost share url https://nome.ngrok-free.dev' }
      $Cfg.NgrokDomain = $u; Save-Config $Cfg; Write-Ok "Dominio ngrok salvato: https://$u"
    }
    'stop' {
      Remove-Item (Join-Path $RunDir 'share') -ErrorAction SilentlyContinue
      Get-Process ngrok -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
      Invoke-Rebuild; Restart-ApacheIfRunning; Write-Ok 'Tunnel chiuso'
    }
    default {
      $d = $sub
      if (-not (Test-Path (Site-File $d))) { Stop-Devhost "Sito non trovato: $d" }
      if (-not $Cfg.NgrokDomain) { Stop-Devhost 'Dominio ngrok non impostato: devhost share url <indirizzo>' }
      $ng = Get-Command ngrok -ErrorAction SilentlyContinue
      if (-not $ng) { Stop-Devhost 'ngrok non trovato: scoop install ngrok' }
      if (-not (Test-ApacheRunning)) { Stop-Devhost 'Apache non è attivo: devhost start' }
      $cur = Share-Current
      if ($cur -and $cur -ne $d) { Stop-Devhost "Stai già condividendo ${cur}: chiudi prima con devhost share stop" }
      $s = Get-Site $d
      Set-Content (Join-Path $RunDir 'share') $d
      Invoke-Rebuild; Restart-ApacheIfRunning
      try {
        Write-Host ''
        Write-Section Green "Tunnel per $d"
        Write-Host "  indirizzo pubblico: https://$($Cfg.NgrokDomain)"
        Write-Host "  sito locale:        http://$d (PHP $($s.Php))"
        Write-Host ''
        $h = Share-Hints $s
        $h | Set-Content (Join-Path $RunDir 'share-hints.txt') -Encoding UTF8
        $h | ForEach-Object { Write-Host $_ }
        Write-Host ''
        Write-Dim 'Questi comandi restano visibili con: devhost share'
        Write-Dim 'Ctrl-C per chiudere il tunnel: devhost ripristina da solo la configurazione di Apache.'
        Read-Host 'Premi Invio per avviare ngrok (Ctrl-C per annullare)' | Out-Null
        & $ng.Source http $Cfg.HttpPort --url "https://$($Cfg.NgrokDomain)"
      } finally {
        Remove-Item (Join-Path $RunDir 'share') -ErrorAction SilentlyContinue
        Invoke-Rebuild; Restart-ApacheIfRunning
        Write-Ok "Tunnel chiuso: $d non è più pubblico"
      }
    }
  }
}

# ------------------------------------------------------------------ autostart (Operazione pianificata)
$TaskName = 'devhost'
function Cmd-Autostart($a) {
  $sub = if ($a.Count) { $a[0] } else { 'status' }
  switch ($sub) {
    'on' {
      $ps = (Get-Process -Id $PID).Path
      $act = New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$SelfPath`" start"
      $trg = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
      $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
      Register-ScheduledTask -TaskName $TaskName -Action $act -Trigger $trg -Settings $set -Description 'devhost: avvia Apache, PHP e Mailpit all''accesso' -Force | Out-Null
      Write-Ok 'Avvio automatico attivo: Apache, PHP e Mailpit partono quando accedi a Windows'
      Write-Info 'I servizi MySQL di Windows hanno già il loro avvio automatico'
    }
    'off' { Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue; Write-Ok 'Avvio automatico disattivato' }
    default {
      Write-Section DarkYellow 'Avvio automatico'
      $t = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
      if ($t) { Write-Host '  ● ' -ForegroundColor Green -NoNewline; Write-Host "attivo (Operazione pianificata '$TaskName', all'accesso)" }
      else { Write-Dim '  ○ disattivato: devhost autostart on' }
    }
  }
}

# ------------------------------------------------------------------ doctor
function Cmd-Doctor {
  $n = 0
  Write-Section DarkYellow 'Controllo ambiente'
  if (Get-Command scoop -ErrorAction SilentlyContinue) { Write-Ok 'Scoop presente' } else { Write-Err 'Scoop mancante (vedi README)'; $n++ }
  if (Test-Path $HttpdExe) { Write-Ok "Apache: $((& $HttpdExe -v | Select-Object -First 1) -replace 'Server version: ', '')" } else { Write-Err 'Apache mancante: scoop install apache'; $n++ }
  foreach ($m in @('proxy_fcgi', 'proxy_balancer', 'lbmethod_byrequests', 'slotmem_shm', 'ssl')) {
    if (-not (Test-Path (Join-Path $ApacheDir "modules\mod_$m.so"))) { Write-Err "Modulo Apache mancante: mod_$m.so"; $n++ }
  }
  if (Get-Command mkcert -ErrorAction SilentlyContinue) { Write-Ok 'mkcert presente' } else { Write-Err 'mkcert mancante: scoop install mkcert'; $n++ }
  $e = Test-ApacheConf; if (-not $e) { Write-Ok 'Configurazione Apache valida' } else { Write-Err "Configurazione Apache: $e"; $n++ }
  $vs = Php-InstalledVersions
  if ($vs.Count) { Write-Ok "PHP installati: $($vs -join ', ')" } else { Write-Warn2 'Nessun PHP installato: devhost php install 8.3'; $n++ }
  foreach ($v in Php-VersionsInUse) { if (-not (Test-PhpUsable $v -Quiet)) { Write-Err "PHP $v usato da almeno un sito ma non utilizzabile: devhost php install $v"; $n++ } }
  if (-not (Test-ApacheRunning)) {
    foreach ($port in @($Cfg.HttpPort, $Cfg.HttpsPort)) {
      $busy = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($busy) { Write-Err "Porta $port occupata (PID $($busy.OwningProcess))"; $n++ }
    }
  }
  foreach ($k in $Cfg.Db.Keys) { if (-not (Test-Path (Join-Path $Cfg.Db[$k].Bin 'mysql.exe'))) { Write-Warn2 "${k}: mysql.exe non trovato in $($Cfg.Db[$k].Bin) (correggi config.json)" } }
  if ($Cfg.MailCatch) {
    if (-not (Mailpit-Exe)) { Write-Err 'Mailpit mancante: scoop install mailpit'; $n++ }
    elseif (Test-MailRunning) { Write-Ok 'Mailpit attivo: le email restano sul PC' } else { Write-Warn2 'Mailpit fermo: devhost start mail'; $n++ }
  }
  if ($Cfg.ManageHosts) {
    $h = Get-Content $HostsFile -Raw
    foreach ($d in Get-AllSites) { if ((Get-Site $d).Enabled -and ($h -notmatch "(?m)^127\.0\.0\.1\s.*\b$([regex]::Escape($d))\b")) { Write-Warn2 "$d non è nel file hosts: devhost hosts sync"; $n++ } }
  }
  if ($n -eq 0) { Write-Ok 'Nessun problema' } else { Write-Warn2 "$n problemi trovati" }
}

# ------------------------------------------------------------------ shell-init (PowerShell profile)
function Cmd-ShellInit {
  @"
# devhost: PHP per cartella in base al file .php-version
# aggiungi al profilo:  devhost shell-init | Out-String | Invoke-Expression
function global:Get-DevhostPhpDir {
  `$d = (Get-Location).Path
  while (`$d) {
    `$f = Join-Path `$d '.php-version'
    if (Test-Path `$f) {
      `$v = ((Get-Content `$f -Raw).Trim()) -replace '\.', ''
      foreach (`$n in @("php`$v", "php`$v-nts")) { `$p = Join-Path '$ScoopRoot' "apps\`$n\current"; if (Test-Path "`$p\php.exe") { return `$p } }
    }
    `$parent = Split-Path `$d -Parent; if (`$parent -eq `$d) { break }; `$d = `$parent
  }
  return `$null
}
function global:php {
  `$p = Get-DevhostPhpDir
  if (`$p) { & "`$p\php.exe" @args } else { & (Get-Command php -CommandType Application | Select-Object -First 1).Source @args }
}
function global:composer {
  `$c = (Get-Command composer -CommandType Application,ExternalScript -ErrorAction SilentlyContinue | Select-Object -First 1).Source
  `$phar = Join-Path (Split-Path `$c) 'composer.phar'
  if (-not (Test-Path `$phar)) { `$phar = Join-Path '$ScoopRoot' 'apps\composer\current\composer.phar' }
  php `$phar @args
}
"@
}

# ------------------------------------------------------------------ help
function H($cmd, $desc) {
  Write-Host '  ' -NoNewline
  Write-Host ('{0,-34}' -f $cmd) -NoNewline -ForegroundColor White
  Write-Host " $desc"
}
function Cmd-Help {
  Write-Host 'devhost' -ForegroundColor Cyan -NoNewline; Write-Host " $DevhostVersion" -ForegroundColor DarkGray -NoNewline
  Write-Host ' — Apache + PHP (Scoop) + mkcert + MySQL + Mailpit, per Windows'
  Write-Host ''
  Write-Section Green 'Servizi'
  H 'start [servizio]' 'avvia (default: mail, PHP usati, apache)'
  H 'stop [servizio]' 'ferma (default: apache e PHP)'
  H 'restart [servizio]' 'riavvia'
  Write-Dim '  servizi: apache, php, php@X.Y, mail, db, mysql80, mysql84'
  H 'status' 'stato dei servizi'
  H 'stats' 'RAM usata da ogni servizio'
  H 'autostart [on|off]' "avvio automatico all'accesso (senza argomenti: stato)"
  Write-Host ''
  Write-Section Blue 'Siti'
  H 'list' 'elenco dei siti'
  H 'info <dominio>' 'dettagli del sito'
  H 'add <dominio> --root <dir>' 'crea un sito con certificato SSL'
  Write-Dim '  opzioni: --php X.Y  --db istanza  --alias a,b  --project dir  --no-ssl'
  H 'remove <dominio> [--keep-cert]' 'rimuove il sito (file e database restano)'
  H 'edit <dominio>' 'apre la configurazione del sito'
  H 'open <dominio>' 'apre il sito nel browser'
  H 'enable|disable <dominio>' 'attiva o disattiva il sito'
  Write-Host ''
  Write-Section Magenta 'PHP'
  H 'php <dominio> <X.Y>' 'cambia versione PHP del sito'
  H 'php install <X.Y>' 'installa una versione PHP con Scoop'
  H 'php list' 'versioni installate, porte, stato'
  H 'php which' 'quale php usa il terminale e perché'
  H 'php ini <X.Y>' 'apre il php.ini della versione'
  H 'shell-init' 'PHP per cartella nel terminale (file .php-version)'
  Write-Dim '  nel profilo PowerShell: devhost shell-init | Out-String | Invoke-Expression'
  Write-Host ''
  Write-Section Magenta 'PHP: debug ed errori'
  H 'php xdebug' 'stato di Xdebug per ogni versione'
  H 'php xdebug <X.Y> on|off' 'accende o spegne Xdebug (porta 9003, con trigger)'
  H 'php level' 'livelli di errore attuali'
  H 'php level <X.Y> <livello>' 'livello di una versione PHP'
  H 'php level <dominio> <livello>' 'livello di un solo sito (.user.ini)'
  Write-Dim '  livelli: all, dev, warn, error, none; default = torna al livello della versione'
  Write-Host ''
  Write-Section Yellow 'Email'
  H 'mail' 'apre Mailpit con le email inviate dai siti'
  Write-Dim "  le email di PHP restano sul PC: http://localhost:$($Cfg.MailUiPort)"
  Write-Host ''
  Write-Section Yellow 'SSL / DNS'
  H 'ssl setup' 'installa la CA locale (una volta)'
  H 'ssl <dominio>' 'rigenera il certificato del sito'
  H 'ssl renew-all' 'rigenera tutti i certificati'
  H 'hosts sync' 'riallinea il file hosts di Windows ai siti'
  Write-Host ''
  Write-Section Cyan 'Database'
  H 'db list' 'elenca i database'
  H 'db create <nome>' 'crea un database utf8mb4'
  H 'db drop <nome> [--yes]' 'elimina un database (chiede conferma)'
  H 'db import <nome> <file>' 'importa un dump (.sql o .sql.gz)'
  H 'db export <nome> [file]' 'esporta un dump'
  H 'db shell [nome]' 'apre il client mysql'
  H 'db login' 'salva le credenziali (niente più password)'
  H 'db logout' 'rimuove le credenziali salvate'
  Write-Dim "  tutti accettano --on mysql80|mysql84 (default: $($Cfg.DefaultDb))"
  Write-Host ''
  Write-Section DarkYellow 'Condivisione (ngrok)'
  H 'share <dominio>' 'rende pubblico il sito con ngrok'
  H 'share' 'cosa è condiviso e comandi per il base URL'
  H 'share stop' 'chiude il tunnel e ripristina Apache'
  H 'share url <indirizzo>' 'salva il dominio statico di ngrok'
  Write-Host ''
  Write-Section DarkMagenta 'Log'
  H 'logs <sito|apache|php@X.Y> [-f]' 'ultime righe del log (-f per seguirlo)'
  H 'logs size' 'i log più grandi e il totale'
  H 'logs clear [cosa]' 'svuota i log: all, apache, php, php@X.Y o un sito'
  Write-Host ''
  Write-Section DarkYellow 'Manutenzione'
  H 'doctor' "controlla l'ambiente"
  H 'rebuild' 'rigenera vhost e configurazioni'
  H 'init' 'crea la configurazione iniziale'
  H 'version' 'versione di devhost'
  Write-Host ''
  Write-Dim "Configurazione: $DevhostHome"
}

# ------------------------------------------------------------------ main
$Cfg = Get-Config
$cmd = $Command.ToLower()
switch ($cmd) {
  { $_ -in @('help', '-h', '--help') } { Cmd-Help; break }
  { $_ -in @('version', '--version', '-v') } { Write-Host "devhost $DevhostVersion"; break }
  'init' { Cmd-Init; break }
  default {
    Require-Init
    switch ($cmd) {
      'add'        { Cmd-Add $Rest }
      { $_ -in @('remove', 'rm') } { Cmd-Remove $Rest }
      { $_ -in @('list', 'ls') }   { Cmd-List }
      'info'       { Cmd-Info $Rest }
      'edit'       { Cmd-Edit $Rest }
      'open'       { $s = Get-Site $Rest[0]; Start-Process ("$(if ($s.Ssl) {'https'} else {'http'})://$($s.Domain)/") }
      { $_ -in @('enable', 'disable') } { Cmd-Toggle $cmd $Rest }
      'php'        { Cmd-Php $Rest }
      'start'      { Cmd-Start $Rest }
      'stop'       { Cmd-Stop $Rest }
      'restart'    { Cmd-Stop $Rest; Cmd-Start $Rest }
      'status'     { Cmd-Status }
      'stats'      { Cmd-Stats }
      'logs'       { Cmd-Logs $Rest }
      'ssl'        { Cmd-Ssl $Rest }
      'hosts'      { if ($Rest.Count -and $Rest[0] -eq 'sync') { Sync-Hosts } else { Stop-Devhost 'Uso: devhost hosts sync' } }
      'db'         { Cmd-Db $Rest }
      'mail'       { if (-not (Test-MailRunning)) { Start-Mail }; Start-Process "http://localhost:$($Cfg.MailUiPort)" }
      'share'      { Cmd-Share $Rest }
      'autostart'  { Cmd-Autostart $Rest }
      'rebuild'    { Invoke-Rebuild; Write-Ok 'Configurazioni rigenerate'; Restart-ApacheIfRunning }
      'doctor'     { Cmd-Doctor }
      'shell-init' { Cmd-ShellInit }
      default      { Write-Err "Comando sconosciuto: $cmd"; Write-Host ''; Cmd-Help; exit 1 }
    }
  }
}
