@echo off
chcp 65001 >nul
title Monitor Legislativo - Atualizando
echo Coletando dados da Camara Municipal de Porto Alegre, da Camara dos Deputados e do Senado e enviando ao painel online (leva alguns minutos)...
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0coletar-e-publicar.ps1"
echo.
echo Concluido. Abrindo o painel local...
start "" "%~dp0painel\index.html"
timeout /t 8 >nul
