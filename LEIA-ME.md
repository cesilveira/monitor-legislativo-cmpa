# Monitor Legislativo – Municipal e Federal

Acompanha diariamente os processos **em tramitação** na Câmara Municipal de Porto Alegre
(<https://www.camarapoa.rs.gov.br/processos>) e as proposições federais de interesse (Câmara dos
Deputados e Senado Federal), registra o que mudou e destaca as matérias de interesse da
**Procuradoria-Geral do Município (PGM)**.

## Acesso online

**Painel:** <https://cesilveira.github.io/monitor-legislativo-cmpa/>

O painel fica hospedado no GitHub Pages (repositório `cesilveira/monitor-legislativo-cmpa`)
e pode ser aberto de qualquer lugar (computador ou celular).

**Como a atualização funciona:** o site da Câmara recusa conexões vindas dos servidores do
GitHub (testado em 04/12/2026). Por isso a **coleta roda neste computador**: de segunda a sexta, às
**09:00** a tarefa do Windows "Monitor Legislativo CMPA" executa `coletar-e-publicar.ps1`, que
coleta os dados, extrai os textos e envia a pasta `dados/` ao GitHub; o GitHub então monta e
republica o painel em ~3 minutos. Se a internet ainda não estiver disponível, a rotina espera até 1 hora, e cada etapa que falhar é tentada até 3 vezes. Se o computador estiver desligado às 09:00, a coleta roda
assim que ele for ligado (o painel online continua acessível, só não atualiza nesse intervalo).

| O que fazer | Como |
|---|---|
| Ver o painel | Abrir o endereço acima |
| Atualizar agora | Duplo clique em **`Atualizar-agora.bat`** (coleta + envio; ~10 min) |
| Ver se a publicação deu certo | Aba **Actions** do repositório (✓ ou ✗) e `dados\logs\publicacao-AAAA-MM-DD.log` |
| Exportar | Botões **Excel** e **Word** no painel: exportam exatamente a lista filtrada na tela |
| Mudar o horário | `powershell -ExecutionPolicy Bypass -File instalar-agendamento.ps1 -Hora 08:30` |
| Remover o agendamento | `powershell -ExecutionPolicy Bypass -File instalar-agendamento.ps1 -Remover` |

A lista de projetos "Acompanhando" fica guardada no navegador de cada pessoa
(use "Salvar lista"/"Carregar lista" para levá-la a outro navegador).
`Abrir-painel.bat` abre a cópia local do painel (funciona sem internet).

## O painel

- **Casas**: *Projetos da Câmara Municipal* · *Câmara dos Deputados* · *Senado Federal* (abas no alto).
- **Abas**: *Alterações no período* · *Relevantes à PGM* · *Todos em tramitação* · *Aprovados* · *Arquivados* · *★ Acompanhando*.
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

## Monitoramento federal (Câmara dos Deputados e Senado Federal)

No alto do painel há três abas: **Projetos da Câmara Municipal**, **Câmara dos Deputados** e
**Senado Federal**. As federais vêm dos serviços oficiais de dados abertos
(`dadosabertos.camara.leg.br` e `legis.senado.leg.br/dadosabertos`), na mesma tarefa diária, logo
após a coleta municipal, em duas camadas:

1. **Catálogo completo** (`coletor\coletor-catalogo.ps1`, ~5 min): todas as proposições em
   tramitação nas duas casas (cerca de 53 mil na Câmara e 8 mil no Senado) e as encerradas desde
   01/01/2024, com ementa, autoria, situação, último andamento e link para o inteiro teor. As
   espécies e a data ficam em `catalogo_*` no `config\federal.json`. Dados em `dados\catalogo\`.
   Os arquivos da Câmara são atualizados por ela toda madrugada; o que ocorre durante o dia aparece
   na coleta seguinte.
2. **Leitura detalhada** (`coletor\coletor-federal.ps1`): documentos, tramitação completa e texto
   integral das proposições da **lista de acompanhamento** e das que atendem às regras federais
   (relação direta: procuradores municipais, advocacia pública – inclusive AGU, PGEs e PGFN –,
   honorários; indireta: teto/verbas indenizatórias, sindicalização de servidores, dívida ativa,
   precatórios, transação). Dados em `dados\estado-federal.json`.
Para acompanhar outra proposição federal, acrescente uma linha em `"acompanhar"` no
`config\federal.json` (ex.: `{ "casa": "cd", "sigla": "PL", "numero": 1234, "ano": 2026, "nota": "…" }`;
`cd` = Câmara dos Deputados, `sf` = Senado).

O texto integral (PDF) de todos os documentos das proposições com leitura detalhada é extraído
uma única vez (`dados\textos-federal\`). As regras de relação direta são procuradas nele, e os
documentos encontrados aparecem destacados em cada projeto ("Documentos de interesse da PGM").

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

## Registro de acessos (estatística, só para o responsável)

O painel pode registrar cada acesso de forma anônima (código aleatório do navegador, sistema, navegador, aba aberta; sem nome, e-mail ou IP) em uma planilha do Google. O script da planilha está em `apps-script\registro-acessos.gs`. Depois de publicá-lo como App da Web, o endereço `.../exec` vai em `window.REGISTRO_ACESSOS`, no início de `painel\index.html`. Com o campo vazio, nada é enviado. A planilha mostra acessos e computadores distintos por dia, por mês, por aba e por computador. O código do navegador aparece em "Como funciona", para identificar o próprio computador.

## Congresso Nacional

A aba "Congresso Nacional" (`?casa=cn`) reúne as matérias das sessões conjuntas: medidas provisórias (MPV), projetos de lei, de decreto legislativo e de resolução do Congresso (PLN, PDN, PRN) e vetos (VET). Elas vêm da mesma lista de dados abertos do Senado, marcadas com a casa identificadora CN. As espécies ficam em `catalogo_tipos_cn`, em `config\federal.json`. Até 11/12/2026 essas matérias apareciam na aba do Senado. As medidas provisórias também aparecem na aba da Câmara dos Deputados, onde tramitam depois da comissão mista.
