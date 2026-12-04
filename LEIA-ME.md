# Monitor Legislativo – Câmara Municipal de Porto Alegre

Acompanha diariamente os processos **em tramitação** no site da Câmara
(<https://www.camarapoa.rs.gov.br/processos>), registra o que mudou e destaca as matérias
de interesse da **Procuradoria-Geral do Município (PGM)**.

## Acesso online

**Painel:** <https://cesilveira.github.io/monitor-legislativo-cmpa/>

O sistema está hospedado no GitHub (repositório `cesilveira/monitor-legislativo-cmpa`).
Todos os dias às **07:00 (Brasília)** o GitHub Actions executa o coletor, guarda o estado
atualizado no repositório (pasta `dados/`) e republica o painel no GitHub Pages.
Não depende do computador ligado.

| O que fazer | Como |
|---|---|
| Ver o painel | Abrir o endereço acima (computador ou celular) |
| Atualizar agora | No GitHub: aba **Actions** → "Coleta diária e publicação do painel" → **Run workflow** (leva ~10–20 min) |
| Ver se a coleta deu certo | Aba **Actions**: cada execução mostra ✓ ou ✗ e o registro completo |
| Exportar | Botões **Excel** e **Word** no painel: exportam exatamente a lista filtrada na tela |
| Mudar o horário | Editar o `cron` em `.github/workflows/coleta-diaria.yml` (horário em UTC = Brasília + 3h) |

A lista de projetos "Acompanhando" fica guardada no navegador de cada pessoa
(use "Salvar lista"/"Carregar lista" para levá-la a outro navegador).

## Uso local (opcional)

Também funciona no computador, sem instalar nada (só PowerShell e navegador):
`Abrir-painel.bat` abre o painel local e `Atualizar-agora.bat` faz uma coleta.
Com o GitHub ativo, **não use o agendamento local** (geraria coletas duplicadas e conflito
com o estado do repositório). Para removê-lo:
`powershell -ExecutionPolicy Bypass -File instalar-agendamento.ps1 -Remover`.
Antes de coletar localmente, faça `git pull` para trazer o estado mais recente.

## O painel

- **Abas**: *Alterações no período* · *Relevantes à PGM* · *Todos em tramitação*.
- **Busca**: aceita palavras soltas (todas precisam aparecer), "frase exata" entre aspas, número
  do processo, autor ou título de documento; ignora acentos e maiúsculas.
- **Filtros**: período, tipo de alteração (novo documento, parecer prévio da Procuradoria da Câmara,
  pareceres de comissão, emendas, vetos, tramitação, situação, votação), espécie (PLL, PLE, PLCE…),
  relevância PGM e tema.
- **Links**: o número do projeto abre o processo no site da Câmara; o nome do documento abre o PDF.
- **Acompanhar projetos**: clique na estrela ☆ ao lado do número do projeto. Os marcados aparecem
  na aba **★ Acompanhando** e no quadro do topo (quantos tiveram alterações no período). A lista fica
  guardada no navegador; use **Salvar lista / Carregar lista** (na aba Acompanhando) para fazer
  cópia de segurança ou usar em outro computador/navegador.
- **Texto integral**: marque "buscar também no texto integral" para pesquisar dentro dos documentos.
- Os quadros numéricos do topo são clicáveis e aplicam o filtro correspondente.

## O que é detectado a cada coleta

Novos projetos, novos documentos (identificados pelo endereço do arquivo e classificados como
parecer prévio, parecer de comissão, emenda, substitutivo, veto, redação final etc.), novas
tramitações, mudança de situação, novas votações e processos que saíram de tramitação.

> **Primeira coleta (04/12/2026)**: é a linha de base. Como não havia histórico, as "alterações"
> desse dia são as tramitações dos últimos 30 dias informadas pelo próprio site (marcadas como
> "histórico"). Novos documentos passam a ser detectados a partir da segunda coleta.

## Relevância para a PGM

As regras ficam em **`config\regras-pgm.json`** e podem ser editadas (cada regra tem padrão, peso e
explicação). Após editar, reaplique sem baixar nada de novo:

```
Atualizar-agora.bat -SoReclassificar
```

- **Alta (relação direta)**: PGM, procuradores municipais, advocacia pública, LC 701/2012,
  Leis 11.979/2015, 13.474/2023, 9.877/2005 (FURPGM), 12.661/2020 (Residência Jurídica),
  honorários advocatícios, Central de Conciliação (Lei 12.003/2016).
- **Média/Baixa (relação indireta)**: dívida ativa, execução fiscal, protesto, precatórios/RPV,
  transação e conciliação, desapropriação, regularização fundiária, alienação de imóveis,
  anistia/remissão, matéria tributária, servidores e previdência, concessões e PPPs etc.

A análise usa a **ementa** e os **títulos dos documentos**. Além disso, o texto integral dos
documentos (projeto, emendas, subemendas, substitutivos, vetos, redação final, mensagens — pareceres
não) é extraído uma única vez e guardado em `dados\textos\`. As regras que têm `padrao_texto` são
aplicadas também a esse texto: hoje, a de **honorários advocatícios** (qualquer projeto cujo texto
trate do tema é marcado como relação direta, com o trecho e o link do documento). Para estender a
busca no texto a outra regra, acrescente `padrao_texto` a ela.

PDFs digitalizados (somente imagem) não têm texto legível e aparecem como "sem texto legível".
Trata-se de triagem automática: confira sempre o processo.

## Estrutura

```
Abrir-painel.bat / Atualizar-agora.bat / instalar-agendamento.ps1
coletor\coletor.ps1        coleta, comparação e classificação
coletor\pdf-texto.ps1      extração de texto de PDF/DOCX/ODT/DOC (sem programas externos)
dados\textos\              texto extraído de cada documento (cache)
config\regras-pgm.json     regras de relevância e temas (editável)
painel\                    painel (index.html, app.js, exportar.js, estilo.css, dados.js gerado)
dados\estado.json          base completa (processos + histórico de alterações de 1 ano)
dados\historico\           alterações detectadas em cada dia (JSON)
dados\logs\                registro de cada coleta
```
