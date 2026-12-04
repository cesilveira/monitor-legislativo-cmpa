# Coleta os dados da Câmara neste computador e envia o resultado ao GitHub,
# que republica o painel online (https://cesilveira.github.io/monitor-legislativo-cmpa/).
# O site da Câmara não aceita conexões dos servidores do GitHub, por isso a coleta é feita aqui.
# Uso: powershell -ExecutionPolicy Bypass -File coletar-e-publicar.ps1
param([switch]$SemEnviar, [switch]$SemTextos, [switch]$SoTextos)

$ErrorActionPreference = 'Continue'
Set-Location $PSScriptRoot
$dirLog = Join-Path $PSScriptRoot 'dados\logs'
if (-not (Test-Path $dirLog)) { New-Item -ItemType Directory -Path $dirLog -Force | Out-Null }
$log = Join-Path $dirLog ("publicacao-{0:yyyy-MM-dd}.log" -f (Get-Date))
function Registrar([string]$m) { $l = "[{0:HH:mm:ss}] {1}" -f (Get-Date), $m; Write-Host $l; Add-Content -Path $log -Value $l -Encoding UTF8 }

$git = Get-Command git -ErrorAction SilentlyContinue
if (-not $git) { Registrar 'git não encontrado: a coleta será feita, mas não enviada ao GitHub.'; $SemEnviar = $true }

if (-not $SemEnviar) {
  Registrar 'Atualizando cópia local (git pull)...'
  $o = git pull --rebase --autostash -q 2>&1; if ($LASTEXITCODE -ne 0) { Registrar "Aviso no git pull: $o" }
}

Registrar 'Coletando dados da Câmara...'
$args2 = @(); if ($SemTextos) { $args2 += '-SemTextos' }; if ($SoTextos) { $args2 += '-SoTextos' }
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'coletor\coletor.ps1') @args2
$codigo = $LASTEXITCODE
if ($codigo -ne 0) { Registrar "A coleta terminou com erro (código $codigo). Nada foi enviado."; exit $codigo }

if ($SemEnviar) { Registrar 'Coleta concluída (sem envio ao GitHub).'; exit 0 }

git add dados 2>&1 | Out-Null
git diff --cached --quiet
if ($LASTEXITCODE -eq 0) { Registrar 'Sem alterações a enviar.'; exit 0 }
$data = '{0:dd/MM/yyyy}' -f (Get-Date)
git commit -q -m "Coleta de $data" 2>&1 | Out-Null
$tent = 0
do {
  $tent++
  $o = git push -q 2>&1
  if ($LASTEXITCODE -eq 0) { Registrar 'Dados enviados ao GitHub; o painel online será republicado em alguns minutos.'; exit 0 }
  Registrar "Falha ao enviar (tentativa $tent): $o"
  git pull --rebase -q 2>&1 | Out-Null
  Start-Sleep -Seconds 20
} while ($tent -lt 3)
Registrar 'Não foi possível enviar ao GitHub. Os dados ficaram salvos localmente e serão enviados na próxima execução.'
exit 1
