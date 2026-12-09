# Grava o número da publicação no painel (usado só pelo GitHub Actions, antes de publicar).
# Cada publicação usa endereços novos (arquivo.js?v=N), e versao.txt permite à página perceber que está desatualizada.
param([Parameter(Mandatory)][int]$Versao, [string]$Pasta)
$ErrorActionPreference = 'Stop'
if (-not $Pasta) { $Pasta = Join-Path (Split-Path -Parent $PSScriptRoot) 'painel' }
$utf8 = New-Object Text.UTF8Encoding($false)
$f = Join-Path $Pasta 'index.html'
$t = [IO.File]::ReadAllText($f, $utf8)
$t = $t.Replace("window.VERSAO = '';", "window.VERSAO = '$Versao';")
$t = [regex]::Replace($t, '(src|href)="([\w-]+\.(?:js|css))"', ('$1="$2?v=' + $Versao + '"'))
if (-not $t.Contains("window.VERSAO = '$Versao';")) { throw 'index.html sem o campo VERSAO' }
[IO.File]::WriteAllText($f, $t, $utf8)
[IO.File]::WriteAllText((Join-Path $Pasta 'versao.txt'), "$Versao", $utf8)