@echo off
chcp 65001 >nul
title Monitor Legislativo - Atualizando
echo Coletando dados da Camara Municipal de Porto Alegre (leva alguns minutos)...
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0coletor\coletor.ps1" %*
echo.
echo Concluido. Abrindo o painel...
start "" "%~dp0painel\index.html"
timeout /t 8 >nul
