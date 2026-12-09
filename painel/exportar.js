/* Exportação para Excel (.xlsx) e Word (.docx) – gerados no navegador, sem bibliotecas externas. */
(function () {
  'use strict';

  // ---------------------------------------------------------------- ZIP (sem compressão)
  const CRC = (() => { const t = new Uint32Array(256); for (let n = 0; n < 256; n++) { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1; t[n] = c >>> 0; } return t; })();
  function crc32(b) { let c = 0xFFFFFFFF; for (let i = 0; i < b.length; i++) c = CRC[(c ^ b[i]) & 0xFF] ^ (c >>> 8); return (c ^ 0xFFFFFFFF) >>> 0; }
  async function comprimir(dados) {
    if (typeof CompressionStream === 'undefined') return null;
    try {
      const s = new Blob([dados]).stream().pipeThrough(new CompressionStream('deflate-raw'));
      return new Uint8Array(await new Response(s).arrayBuffer());
    } catch (e) { return null; }
  }
  async function zip(arquivos) {
    const enc = new TextEncoder(); const partes = []; const central = []; let offset = 0;
    const d = new Date();
    const dosTime = (d.getHours() << 11) | (d.getMinutes() << 5) | (d.getSeconds() >> 1);
    const dosDate = ((d.getFullYear() - 1980) << 9) | ((d.getMonth() + 1) << 5) | d.getDate();
    for (const [nome, conteudo] of arquivos) {
      const nm = enc.encode(nome); const dados = enc.encode(conteudo); const crc = crc32(dados);
      const comp = await comprimir(dados);
      const metodo = comp ? 8 : 0; const corpo = comp || dados;
      const h = new DataView(new ArrayBuffer(30));
      h.setUint32(0, 0x04034b50, true); h.setUint16(4, 20, true); h.setUint16(6, 0x0800, true); h.setUint16(8, metodo, true);
      h.setUint16(10, dosTime, true); h.setUint16(12, dosDate, true); h.setUint32(14, crc, true);
      h.setUint32(18, corpo.length, true); h.setUint32(22, dados.length, true); h.setUint16(26, nm.length, true); h.setUint16(28, 0, true);
      partes.push(new Uint8Array(h.buffer), nm, corpo);
      const c = new DataView(new ArrayBuffer(46));
      c.setUint32(0, 0x02014b50, true); c.setUint16(4, 20, true); c.setUint16(6, 20, true); c.setUint16(8, 0x0800, true); c.setUint16(10, metodo, true);
      c.setUint16(12, dosTime, true); c.setUint16(14, dosDate, true); c.setUint32(16, crc, true);
      c.setUint32(20, corpo.length, true); c.setUint32(24, dados.length, true); c.setUint16(28, nm.length, true);
      c.setUint32(42, offset, true);
      central.push(new Uint8Array(c.buffer), nm);
      offset += 30 + nm.length + corpo.length;
    }
    const tamCentral = central.reduce((s, x) => s + x.length, 0);
    const e = new DataView(new ArrayBuffer(22));
    e.setUint32(0, 0x06054b50, true); e.setUint16(8, arquivos.length, true); e.setUint16(10, arquivos.length, true);
    e.setUint32(12, tamCentral, true); e.setUint32(16, offset, true);
    return new Blob([...partes, ...central, new Uint8Array(e.buffer)], { type: 'application/zip' });
  }
  function baixar(blob, nome, mime) {
    const b = new Blob([blob], { type: mime });
    const a = document.createElement('a'); a.href = URL.createObjectURL(b); a.download = nome;
    document.body.appendChild(a); a.click(); setTimeout(() => { URL.revokeObjectURL(a.href); a.remove(); }, 2000);
  }
  const x = (s) => String(s == null ? '' : s).replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F]/g, '')
    .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
  const hoje = () => { const d = new Date(); const p = (n) => String(n).padStart(2, '0'); return { iso: `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`, br: `${p(d.getDate())}/${p(d.getMonth() + 1)}/${d.getFullYear()} ${p(d.getHours())}:${p(d.getMinutes())}` }; };
  const motivoTxt = (m) => m.fonte === 'texto' ? `${m.motivo} – no texto de "${m.doc}": ${m.trecho}` : `${m.motivo} ("${m.termo}")`;
  const NIVEL = { alta: 'Alta (relação direta)', media: 'Média (relação indireta)', baixa: 'Baixa (relação remota)', nenhuma: 'Sem relação identificada' };

  // ---------------------------------------------------------------- EXCEL
  function colNome(i) { let s = ''; i++; while (i > 0) { const m = (i - 1) % 26; s = String.fromCharCode(65 + m) + s; i = Math.floor((i - 1) / 26); } return s; }
  function planilha(cabecalho, larguras, linhas) {
    // linhas: arrays de células {v, link, s}
    const links = []; let rows = '';
    const celula = (ref, c, estilo) => `<c r="${ref}" t="inlineStr" s="${estilo}"><is><t xml:space="preserve">${x(String(c == null ? '' : c).slice(0, 32000))}</t></is></c>`;
    rows += `<row r="1" ht="30" customHeight="1">${cabecalho.map((h, i) => celula(colNome(i) + '1', h, 1)).join('')}</row>`;
    linhas.forEach((l, li) => {
      const r = li + 2;
      rows += `<row r="${r}">${l.map((c, ci) => {
        const ref = colNome(ci) + r;
        if (c && typeof c === 'object' && typeof c.link === 'string' && c.link && links.length < 65000) { links.push({ ref, url: c.link }); return celula(ref, c.v, 3); }
        return celula(ref, c && typeof c === 'object' ? c.v : c, 2);
      }).join('')}</row>`;
    });
    const ultima = colNome(cabecalho.length - 1) + (linhas.length + 1);
    const xml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>
<sheetFormatPr defaultRowHeight="15"/>
<cols>${larguras.map((w, i) => `<col min="${i + 1}" max="${i + 1}" width="${w}" customWidth="1"/>`).join('')}</cols>
<sheetData>${rows}</sheetData>
<autoFilter ref="A1:${ultima}"/>
${links.length ? `<hyperlinks>${links.map((l, i) => `<hyperlink ref="${l.ref}" r:id="rId${i + 1}"/>`).join('')}</hyperlinks>` : ''}
<pageMargins left="0.4" right="0.4" top="0.5" bottom="0.5" header="0.3" footer="0.3"/>
<pageSetup orientation="landscape" paperSize="9"/>
</worksheet>`;
    const rels = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">${links.map((l, i) =>
      `<Relationship Id="rId${i + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink" Target="${x(l.url)}" TargetMode="External"/>`).join('')}</Relationships>`;
    return { xml, rels };
  }

  async function excel(ctx) {
    const { processos, classeEvento, fmtData } = ctx;
    const cab1 = ['Matéria', 'Processo', 'Espécie', 'Ementa (objeto)', 'Autoria', 'Situação', 'Resultado / desfecho', 'Norma (lei/resolução)', 'Localização atual', 'Abertura', 'Últ. tramitação', 'Relevância PGM', 'Motivos da relevância', 'Documentos de interesse da PGM', 'Temas', 'Natureza', 'Alterações no período', 'Novos documentos no período', 'Endereço do processo', 'Acompanhado'];
    const lar1 = [14, 11, 8, 70, 26, 20, 30, 22, 24, 11, 12, 22, 60, 60, 22, 24, 60, 50, 42, 12];
    const l1 = processos.map((p) => {
      const evs = p.evPeriodo || [];
      const docs = evs.filter((e) => e.tipo === 'novo_documento');
      return [
        { v: p.materia, link: p.url }, p.proc, p.tipo, p.ementaFmt || p.ementa, p.autores, p.situacao,
        p.cat === 'aprovado' || p.cat === 'arquivado' ? (p.desfecho || '') : 'Em tramitação',
        p.lei ? { v: p.lei.t, link: p.lei.u } : '', p.localizacao,
        fmtData(p.abertura), fmtData(p.ultTram), NIVEL[p.relev.nivel] || '', p.relev.motivos.map(motivoTxt).join('\n'),
        p.docs.filter((d) => d.pgm).map((d) => `${d.tipo ? d.tipo + ' – ' : ''}${d.t} [PGM ${d.pgm.n === 'alta' ? 'direta' : 'indireta'}: ${d.pgm.m.map((m) => m.motivo).join('; ')}]`).join('\n'),
        p.temas.join(', '), p.natureza || '',
        evs.map((e) => `${fmtData(e.data)} – ${classeEvento(e)[1]}: ${e.desc}`).join('\n'),
        docs.map((e) => e.desc).join('\n'), { v: p.url, link: p.url }, ctx.segue && ctx.segue(p) ? 'Sim' : '',
      ];
    });
    const cab2 = ['Data', 'Matéria', 'Processo', 'Tipo de alteração', 'Descrição (clique para abrir o documento)', 'Relevância PGM', 'Ementa'];
    const lar2 = [11, 14, 11, 22, 70, 22, 80];
    const l2 = [];
    processos.forEach((p) => (p.evPeriodo || []).forEach((e) => l2.push([
      fmtData(e.data), { v: p.materia, link: p.url }, p.proc, classeEvento(e)[1],
      e.url ? { v: e.desc, link: e.url } : e.desc, NIVEL[p.relev.nivel] || '', p.ementaFmt || p.ementa,
    ])));
    l2.sort((a, b) => b[0].split('/').reverse().join('').localeCompare(a[0].split('/').reverse().join('')));
    const s1 = planilha(cab1, lar1, l1); const s2 = planilha(cab2, lar2, l2);
    const h = hoje();
    const arquivos = [
      ['[Content_Types].xml', `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/><Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/></Types>`],
      ['_rels/.rels', `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/></Relationships>`],
      ['docProps/core.xml', `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><dc:title>Monitor Legislativo – ${x(ctx.filtros.titulo)}</dc:title><dc:creator>Monitor Legislativo</dc:creator></cp:coreProperties>`],
      ['xl/workbook.xml', `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Projetos" sheetId="1" r:id="rId1"/><sheet name="Alterações" sheetId="2" r:id="rId2"/></sheets><definedNames><definedName name="_xlnm._FilterDatabase" localSheetId="0" hidden="1">Projetos!$A$1:$T$${l1.length + 1}</definedName><definedName name="_xlnm._FilterDatabase" localSheetId="1" hidden="1">'Alterações'!$A$1:$G$${l2.length + 1}</definedName></definedNames></workbook>`],
      ['xl/_rels/workbook.xml.rels', `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet2.xml"/><Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>`],
      ['xl/styles.xml', `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
<fonts count="3"><font><sz val="10"/><name val="Calibri"/></font><font><b/><sz val="10"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font><font><u/><sz val="10"/><color rgb="FF1F4E9A"/><name val="Calibri"/></font></fonts>
<fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FF1D3557"/><bgColor indexed="64"/></patternFill></fill></fills>
<borders count="2"><border><left/><right/><top/><bottom/><diagonal/></border><border><left/><right/><top/><bottom style="thin"><color rgb="FFD9E2EC"/></bottom><diagonal/></border></borders>
<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
<cellXfs count="4"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1" applyAlignment="1"><alignment vertical="center" wrapText="1"/></xf><xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyBorder="1" applyAlignment="1"><alignment vertical="top" wrapText="1"/></xf><xf numFmtId="0" fontId="2" fillId="0" borderId="1" xfId="0" applyFont="1" applyBorder="1" applyAlignment="1"><alignment vertical="top" wrapText="1"/></xf></cellXfs>
<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
</styleSheet>`],
      ['xl/worksheets/sheet1.xml', s1.xml], ['xl/worksheets/_rels/sheet1.xml.rels', s1.rels],
      ['xl/worksheets/sheet2.xml', s2.xml], ['xl/worksheets/_rels/sheet2.xml.rels', s2.rels],
    ];
    baixar(await zip(arquivos), `Monitor-Legislativo-${ctx.casaArq || "CMPA"}-${h.iso}.xlsx`, 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
  }

  // ---------------------------------------------------------------- WORD
  async function word(ctx) {
    const { processos, classeEvento, fmtData, filtros } = ctx;
    const h = hoje(); const rels = []; let corpo = '';
    const link = (url) => { rels.push(url); return 'rIdL' + rels.length; };
    // atenção: a ordem dos elementos em rPr/pPr segue o schema OOXML
    const run = (t, o = {}) => `<w:r><w:rPr>${o.estilo ? `<w:rStyle w:val="${o.estilo}"/>` : ''}${o.b ? '<w:b/>' : ''}${o.i ? '<w:i/>' : ''}${o.cor ? `<w:color w:val="${o.cor}"/>` : ''}${o.sz ? `<w:sz w:val="${o.sz}"/>` : ''}</w:rPr><w:t xml:space="preserve">${x(t)}</w:t></w:r>`;
    const hl = (t, url, o = {}) => `<w:hyperlink r:id="${link(url)}" w:history="1">${run(t, Object.assign({ estilo: 'Hyperlink' }, o))}</w:hyperlink>`;
    const par = (conteudo, o = {}) => `<w:p><w:pPr>${o.estilo ? `<w:pStyle w:val="${o.estilo}"/>` : ''}${o.keep ? '<w:keepNext/>' : ''}${o.borda ? `<w:pBdr><w:left w:val="single" w:sz="24" w:space="6" w:color="${o.borda}"/></w:pBdr>` : ''}${o.antes != null || o.depois != null ? `<w:spacing w:before="${o.antes || 0}" w:after="${o.depois == null ? 60 : o.depois}"/>` : ''}${o.ind ? `<w:ind w:left="${o.ind}" w:hanging="${o.hang || 0}"/>` : ''}</w:pPr>${conteudo}</w:p>`;
    const COR = { alta: 'B42318', media: 'A15C07', baixa: '475467', nenhuma: '9AA5B1' };

    corpo += par(run('Relatório de Acompanhamento Legislativo'), { estilo: 'Title' });
    corpo += par(run((ctx.casaNome || 'Câmara Municipal de Porto Alegre') + ' — ' + filtros.titulo, { cor: '274B78', sz: 26 }), { depois: 120 });
    corpo += par(run(`Gerado em ${h.br}. Dados da coleta de ${fmtData(ctx.ultimaColeta)} ${String(ctx.ultimaColeta || '').slice(11, 16)}.`, { i: true, cor: '52606D', sz: 18 }));
    corpo += par(run('Critérios: ' + filtros.partes.join(' · '), { i: true, cor: '52606D', sz: 18 }), { depois: 200 });

    // quadro-resumo
    const cont = { alta: 0, media: 0, baixa: 0, nenhuma: 0 }; let nEv = 0; let nDocs = 0;
    processos.forEach((p) => { cont[p.relev.nivel] = (cont[p.relev.nivel] || 0) + 1; nEv += (p.evPeriodo || []).length; nDocs += (p.evPeriodo || []).filter((e) => e.tipo === 'novo_documento').length; });
    const cel = (t, o = {}) => `<w:tc><w:tcPr><w:tcW w:w="${o.w || 2400}" w:type="dxa"/>${o.fundo ? `<w:shd w:val="clear" w:color="auto" w:fill="${o.fundo}"/>` : ''}</w:tcPr>${par(run(t, { b: o.b, cor: o.cor, sz: 20 }), { depois: 0 })}</w:tc>`;
    const linhaT = (a, b, o = {}) => `<w:tr>${cel(a, { w: 5200, b: o.b, cor: o.cor, fundo: o.fundo })}${cel(b, { w: 1800, b: o.b, cor: o.cor, fundo: o.fundo })}</w:tr>`;
    corpo += par(run('Resumo'), { estilo: 'Heading1' });
    corpo += `<w:tbl><w:tblPr><w:tblW w:w="7000" w:type="dxa"/><w:tblBorders><w:top w:val="single" w:sz="4" w:color="D9E2EC"/><w:bottom w:val="single" w:sz="4" w:color="D9E2EC"/><w:insideH w:val="single" w:sz="4" w:color="D9E2EC"/></w:tblBorders><w:tblCellMar><w:top w:w="40" w:type="dxa"/><w:left w:w="100" w:type="dxa"/><w:bottom w:w="40" w:type="dxa"/><w:right w:w="100" w:type="dxa"/></w:tblCellMar></w:tblPr><w:tblGrid><w:gridCol w:w="5200"/><w:gridCol w:w="1800"/></w:tblGrid>
      ${linhaT('Projetos listados', String(processos.length), { b: true, cor: 'FFFFFF', fundo: '1D3557' })}
      ${linhaT('Relação direta com a PGM', String(cont.alta), { cor: COR.alta, b: true })}
      ${linhaT('Relação indireta com a PGM', String(cont.media), { cor: COR.media, b: true })}
      ${linhaT('Relação remota', String(cont.baixa))}
      ${linhaT('Sem relação identificada', String(cont.nenhuma))}
      ${linhaT('Alterações registradas no período', String(nEv))}
      ${linhaT('Novos documentos no período', String(nDocs))}
    </w:tbl>`;
    corpo += par('', { depois: 120 });

    const secoes = [
      ['alta', 'Matérias com relação direta com a PGM'],
      ['media', 'Matérias com relação indireta com a PGM'],
      ['baixa', 'Matérias com relação remota com a PGM'],
      ['nenhuma', 'Demais matérias'],
    ];
    let nSec = 0;
    for (const [nivel, tituloSec] of secoes) {
      const lista = processos.filter((p) => p.relev.nivel === nivel);
      if (!lista.length) continue;
      nSec++;
      corpo += par(run(`${nSec}. ${tituloSec} (${lista.length})`), { estilo: 'Heading1' });
      lista.forEach((p) => {
        corpo += par(hl(p.materia || 'Processo', p.url, { b: true, sz: 24 }) + (p.casa ? '' : run(`   Proc. ${p.proc}${p.sei ? ' · SEI ' + p.sei : ''}`, { cor: '52606D', sz: 18 })) + (p.ativo ? '' : run('   (fora de tramitação)', { i: true, cor: '9AA5B1', sz: 18 })),
          { estilo: 'Heading2', keep: true, borda: COR[nivel] });
        corpo += par(run('Objeto: ', { b: true }) + run(p.ementaFmt || p.ementa), { depois: 40 });
        if (p.cat === 'aprovado' || p.cat === 'arquivado') {
          corpo += par(run(p.cat === 'aprovado' ? 'Resultado: ' : 'Desfecho: ', { b: true, cor: p.cat === 'aprovado' ? '166534' : '374151' })
            + (p.lei ? run('Aprovado – ') + hl(p.lei.t, p.lei.u, { b: true }) : run(p.desfecho || '')), { depois: 40 });
        }
        corpo += par(run(`Autoria: ${p.autores || '—'}  |  Situação: ${p.situacao || '—'}  |  Localização: ${p.localizacao || '—'}  |  Últ. tramitação: ${fmtData(p.ultTram)}  |  Natureza: ${p.natureza || '—'}`, { cor: '52606D', sz: 18 }), { depois: 40 });
        if (p.relev.nivel !== 'nenhuma') {
          const doEmenta = p.relev.motivos.filter((m) => m.fonte !== 'texto');
          const doTexto = p.relev.motivos.filter((m) => m.fonte === 'texto');
          corpo += par(run('Relevância para a PGM – ' + NIVEL[p.relev.nivel] + ': ', { b: true, cor: COR[nivel], sz: 19 }) + run(doEmenta.map((m) => `${m.motivo} (“${m.termo}”)`).join('; '), { sz: 19 }), { depois: doTexto.length ? 0 : 40 });
          doTexto.forEach((m) => {
            corpo += par(run(`${m.motivo} – no texto de `, { sz: 19 }) + hl(m.doc || 'documento', m.url, { sz: 19 }) + run(':', { sz: 19 }), { ind: 360, depois: 0 });
            corpo += par(run(m.trecho || '', { i: true, sz: 18, cor: '52606D' }), { ind: 720, depois: 40 });
          });
        }
        const docsPgm = p.docs.filter((d) => d.pgm);
        if (docsPgm.length) {
          corpo += par(run(`Documentos de interesse da PGM (${docsPgm.length}):`, { b: true, sz: 19, cor: COR.alta }), { depois: 0, keep: true });
          docsPgm.slice(0, 20).forEach((d) => {
            corpo += par(run('• ' + (d.tipo ? d.tipo + ' – ' : ''), { sz: 19 }) + hl(d.t, d.u, { sz: 19 })
              + run(` (PGM ${d.pgm.n === 'alta' ? 'direta' : 'indireta'}: ${d.pgm.m.map((m) => m.motivo).join('; ')})`, { sz: 18, cor: COR[d.pgm.n] }), { ind: 360, depois: 20 });
          });
          if (docsPgm.length > 20) corpo += par(run(`… e mais ${docsPgm.length - 20} documentos.`, { i: true, sz: 18, cor: '52606D' }), { ind: 360, depois: 40 });
        }
        const evs = p.evPeriodo || [];
        if (evs.length) {
          corpo += par(run('Alterações no período:', { b: true, sz: 19 }), { depois: 0, keep: true });
          evs.slice(0, 15).forEach((e) => {
            const tipo = classeEvento(e)[1];
            corpo += par(run(`•  ${fmtData(e.data)} – ${tipo}: `, { sz: 19 }) + (e.url ? hl(e.desc, e.url, { sz: 19 }) : run(e.desc, { sz: 19 })), { ind: 360, hang: 200, depois: 0 });
          });
          if (evs.length > 15) corpo += par(run(`… e mais ${evs.length - 15} alterações.`, { i: true, sz: 18 }), { ind: 360, depois: 0 });
        }
        corpo += par('', { depois: 80 });
      });
    }

    const docXml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><w:body>${corpo}<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134" w:header="567" w:footer="567" w:gutter="0"/></w:sectPr></w:body></w:document>`;
    const estilos = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Calibri" w:eastAsia="Calibri"/><w:sz w:val="21"/><w:lang w:val="pt-BR"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after="60" w:line="264" w:lineRule="auto"/><w:jc w:val="both"/></w:pPr></w:pPrDefault></w:docDefaults>
<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style>
<w:style w:type="paragraph" w:styleId="Title"><w:name w:val="Title"/><w:basedOn w:val="Normal"/><w:pPr><w:jc w:val="left"/><w:spacing w:after="40"/></w:pPr><w:rPr><w:b/><w:color w:val="1D3557"/><w:sz w:val="40"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:pPr><w:keepNext/><w:pBdr><w:bottom w:val="single" w:sz="8" w:space="2" w:color="1D3557"/></w:pBdr><w:spacing w:before="280" w:after="120"/><w:jc w:val="left"/><w:outlineLvl w:val="0"/></w:pPr><w:rPr><w:b/><w:color w:val="1D3557"/><w:sz w:val="28"/></w:rPr></w:style>
<w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:pPr><w:keepNext/><w:spacing w:before="160" w:after="40"/><w:jc w:val="left"/><w:outlineLvl w:val="1"/></w:pPr><w:rPr><w:b/><w:sz w:val="23"/></w:rPr></w:style>
<w:style w:type="character" w:styleId="Hyperlink"><w:name w:val="Hyperlink"/><w:rPr><w:color w:val="1F4E9A"/><w:u w:val="single"/></w:rPr></w:style>
</w:styles>`;
    const docRels = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rIdS" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>${rels.map((u, i) =>
      `<Relationship Id="rIdL${i + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink" Target="${x(u)}" TargetMode="External"/>`).join('')}</Relationships>`;
    const arquivos = [
      ['[Content_Types].xml', `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/></Types>`],
      ['_rels/.rels', `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>`],
      ['word/document.xml', docXml], ['word/styles.xml', estilos], ['word/_rels/document.xml.rels', docRels],
    ];
    baixar(await zip(arquivos), `Relatorio-Legislativo-${ctx.casaArq || "CMPA"}-${h.iso}.docx`, 'application/vnd.openxmlformats-officedocument.wordprocessingml.document');
  }

  window.Exportar = { excel, word };
})();
