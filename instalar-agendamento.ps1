# Cria (ou atualiza) a tarefa agendada do Windows que roda a coleta todos os dias.
# Uso: clique com o botão direito > "Executar com o PowerShell"  (ou: powershell -ExecutionPolicy Bypass -File instalar-agendamento.ps1 -Hora 07:00)
param([string]$Hora = '07:00', [switch]$Remover)

$nome = 'Monitor Legislativo CMPA'
if ($Remover) {
  Unregister-ScheduledTask -TaskName $nome -Confirm:$false -ErrorAction SilentlyContinue
  Write-Host "Tarefa '$nome' removida."
  return
}
$script = Join-Path $PSScriptRoot 'coletar-e-publicar.ps1'
$acao = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$script`"" -WorkingDirectory $PSScriptRoot
$gatilho = New-ScheduledTaskTrigger -Daily -At $Hora
# StartWhenAvailable: se o computador estiver desligado no horário, roda assim que for ligado.
$config = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -RunOnlyIfNetworkAvailable -ExecutionTimeLimit (New-TimeSpan -Hours 2)
Register-ScheduledTask -TaskName $nome -Action $acao -Trigger $gatilho -Settings $config -Description 'Coleta diária dos processos da Câmara Municipal de Porto Alegre e envio ao painel online (Monitor Legislativo).' -Force | Out-Null
$t = Get-ScheduledTask -TaskName $nome
Write-Host "Tarefa '$nome' agendada para todos os dias às $Hora. Estado: $($t.State)"
