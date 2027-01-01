const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const JSZip = require('jszip');
const iconv = require('iconv-lite');
const { parseBookFile, splitPlainTextChapters } = require('../src/parsers');
const { toUnifiedManifest, mergeFromUnifiedManifest } = require('../src/manifest');
const { ChinesePolyphoneEngine, shared: sharedPolyphones } = require('../src/polyphones');

function buildMinimalMOBI({ title = '测试MOBI书', html = '<html><body><p>第一章 启程</p><p>这是无加密的 MOBI 电子书正文。</p></body></html>', encryption = 0 }) {
  const titleBuf = Buffer.from(title, 'utf8');
  const textBuf = Buffer.from(html, 'utf8');

  // Record 0: PalmDOC 16B + MOBI header 116B + full title
  const fullNameOffset = 132;
  const rec0 = Buffer.alloc(fullNameOffset + titleBuf.length);
  rec0.writeUInt16BE(1, 0); // compression = 1 (none)
  rec0.writeUInt32BE(textBuf.length, 4); // text length
  rec0.writeUInt16BE(1, 8); // text record count = 1
  rec0.writeUInt16BE(4096, 10); // record size
  rec0.writeUInt16BE(encryption, 12); // encryption
  rec0.write('MOBI', 16, 'ascii');
  rec0.writeUInt32BE(116, 20); // MOBI header length
  rec0.writeUInt32BE(2, 24); // MOBI type
  rec0.writeUInt32BE(65001, 28); // UTF-8
  rec0.writeUInt32BE(fullNameOffset, 84);
  rec0.writeUInt32BE(titleBuf.length, 88);
  titleBuf.copy(rec0, fullNameOffset);

  // PalmDB header (78 bytes) + 2 record entries (16 bytes) + 2 bytes gap = 96 bytes
  const numRecords = 2;
  const headerSize = 78 + numRecords * 8 + 2;
  const rec0Offset = headerSize;
  const rec1Offset = rec0Offset + rec0.length;
  const header = Buffer.alloc(headerSize);
  Buffer.from(title.slice(0, 31), 'utf8').copy(header, 0);
  header.write('BOOKMOBI', 60, 'ascii');
  header.writeUInt16BE(numRecords, 76);
  header.writeUInt32BE(rec0Offset, 78);
  header.writeUInt32BE(rec1Offset, 86);

  return Buffer.concat([header, rec0, textBuf]);
}

async function run() {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'echoread-win-allformats-'));
  try {
    // 1. TXT UTF-8 with chapters
    const txtUtf8 = path.join(tmpDir, 'novel-utf8.txt');
    fs.writeFileSync(txtUtf8, '序言\n这是序言内容。\n\n第一章 开始\n第一段正文内容。\n\n第二章 深入\n第二段正文内容。', 'utf8');
    const rTxtUtf8 = await parseBookFile(txtUtf8);
    assert.strictEqual(rTxtUtf8.format, 'epub');
    assert.strictEqual(rTxtUtf8.chapters.length, 3, 'TXT UTF-8 should split into 3 chapters');
    assert.ok(rTxtUtf8.chapters[1].text.includes('第一段正文内容'));

    // 2. TXT GB18030
    const txtGb = path.join(tmpDir, 'novel-gb18030.txt');
    fs.writeFileSync(txtGb, iconv.encode('第一章 山河\n中文编码测试，绝不乱码。', 'gb18030'));
    const rTxtGb = await parseBookFile(txtGb);
    assert.ok(rTxtGb.chapters[0].text.includes('中文编码测试'), 'TXT GB18030 should decode Chinese cleanly');

    // 3. Markdown (.md) multi-chapter splitting, rich blocks & clean plain text (no # or ** leaked)
    const mdFile = path.join(tmpDir, 'notes.md');
    fs.writeFileSync(mdFile, '# 阅声笔记\n\n这是**加粗**和*斜体*与`代码`测试。\n\n> 引用段落\n\n## 第二节 排版\n\n- 列表项一\n- 列表项二', 'utf8');
    const rMd = await parseBookFile(mdFile);
    assert.strictEqual(rMd.chapters.length, 2, 'Markdown should split on #/## headings into 2 chapters');
    assert.ok(rMd.chapters[0].html.includes('<strong>加粗</strong>'));
    assert.ok(rMd.chapters[0].html.includes('<em>斜体</em>'));
    assert.ok(rMd.chapters[0].html.includes('<blockquote>引用段落</blockquote>'));
    assert.ok(!rMd.chapters[0].text.includes('**'), 'Markdown plain text must not leak raw ** symbols');
    assert.ok(rMd.chapters[1].html.includes('<ul>') && rMd.chapters[1].text.includes('列表项一'));

    // 4. HTML (.html & .htm)
    const htmlFile = path.join(tmpDir, 'article.html');
    fs.writeFileSync(htmlFile, '<html><head><title>网页文章</title><script>alert(1)</script></head><body><h1>建筑与光</h1><p>离线阅读测试。</p></body></html>', 'utf8');
    const rHtml = await parseBookFile(htmlFile);
    assert.ok(!rHtml.chapters[0].html.includes('<script>'), 'HTML should strip script tags');
    assert.ok(rHtml.chapters[0].text.includes('离线阅读测试'));

    // 5. RTF (.rtf) with Chinese Unicode escapes & header groups
    const rtfFile = path.join(tmpDir, 'doc.rtf');
    fs.writeFileSync(rtfFile, '{\\rtf1\\ansi{\\fonttbl{\\f0 SimSun;}}{\\colortbl;\\red0\\green0\\blue0;}\\u38405?\\u22768?\\par Hello RTF.}', 'latin1');
    const rRtf = await parseBookFile(rtfFile);
    assert.ok(rRtf.chapters[0].text.includes('阅声'), `RTF should decode Chinese Unicode, got: ${rRtf.chapters[0].text}`);
    assert.ok(rRtf.chapters[0].text.includes('Hello RTF'));

    // 6. DOCX (.docx)
    const docxZip = new JSZip();
    docxZip.file('word/document.xml', '<?xml version="1.0" encoding="UTF-8"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:r><w:t>第一章 现代排版</w:t></w:r></w:p><w:p><w:r><w:t>这是 DOCX 文档正文内容。</w:t></w:r></w:p></w:body></w:document>');
    const docxFile = path.join(tmpDir, 'book.docx');
    fs.writeFileSync(docxFile, await docxZip.generateAsync({ type: 'nodebuffer' }));
    const rDocx = await parseBookFile(docxFile);
    assert.ok(rDocx.chapters.some(c => c.text.includes('DOCX 文档正文内容')));

    // 7. ODT (.odt)
    const odtZip = new JSZip();
    odtZip.file('content.xml', '<?xml version="1.0" encoding="UTF-8"?><office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0"><office:body><office:text><text:p>开源文档 ODT 测试内容。</text:p></office:text></office:body></office:document-content>');
    const odtFile = path.join(tmpDir, 'book.odt');
    fs.writeFileSync(odtFile, await odtZip.generateAsync({ type: 'nodebuffer' }));
    const rOdt = await parseBookFile(odtFile);
    assert.ok(rOdt.chapters[0].text.includes('开源文档 ODT 测试内容'));

    // 8. FB2 (.fb2)
    const fb2File = path.join(tmpDir, 'story.fb2');
    fs.writeFileSync(fb2File, `<?xml version="1.0" encoding="UTF-8"?>
<FictionBook><description><title-info><book-title>星河漫步</book-title><author><first-name>林</first-name><last-name>澈</last-name></author></title-info></description>
<body><section><title><p>第一章 启航</p></title><p>夜晚的星光洒在甲板上。</p></section></body></FictionBook>`, 'utf8');
    const rFb2 = await parseBookFile(fb2File);
    assert.strictEqual(rFb2.title, '星河漫步');
    assert.ok(rFb2.chapters[0].text.includes('夜晚的星光洒在甲板上'));

    // 9. CBZ (.cbz) comic archive with 1x1 PNG image
    const tinyPng = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=', 'base64');
    const cbzZip = new JSZip();
    cbzZip.file('01.png', tinyPng);
    cbzZip.file('02.png', tinyPng);
    const cbzFile = path.join(tmpDir, 'comic.cbz');
    fs.writeFileSync(cbzFile, await cbzZip.generateAsync({ type: 'nodebuffer' }));
    const rCbz = await parseBookFile(cbzFile);
    assert.ok(rCbz.chapters.length >= 1 && rCbz.chapters[0].html.includes('data:image/png;base64,'));
    assert.ok(rCbz.coverDataUrl && rCbz.coverDataUrl.startsWith('data:image/png;base64,'));

    // 10. MOBI / PRC / AZW / AZW3 (unencrypted) + DRM rejection
    const mobiBuf = buildMinimalMOBI({});
    for (const ext of ['.mobi', '.prc', '.azw', '.azw3']) {
      const f = path.join(tmpDir, `kindle${ext}`);
      fs.writeFileSync(f, mobiBuf);
      const rMobi = await parseBookFile(f);
      assert.strictEqual(rMobi.title, '测试MOBI书');
      assert.ok(rMobi.chapters.some(c => c.text.includes('无加密的 MOBI 电子书正文')), `${ext} should extract Chinese text`);
    }
    const drmMobi = path.join(tmpDir, 'drm.mobi');
    fs.writeFileSync(drmMobi, buildMinimalMOBI({ encryption: 2 }));
    let drmRejected = false;
    try { await parseBookFile(drmMobi); } catch (e) { drmRejected = /DRM|加密/.test(e.message); }
    assert.ok(drmRejected, 'DRM MOBI should be rejected cleanly');

    // 11. PDF (.pdf)
    const pdfFile = path.join(tmpDir, 'sample.pdf');
    fs.writeFileSync(pdfFile, '%PDF-1.4\n%%EOF\n');
    const rPdf = await parseBookFile(pdfFile);
    assert.strictEqual(rPdf.format, 'pdf');
    assert.ok(Buffer.isBuffer(rPdf.pdfBuffer));

    // 12. Real EPUB fixture
    const repoEpub = path.join(__dirname, '..', '..', 'Sources', 'Resources', 'Samples', 'sample.epub');
    if (fs.existsSync(repoEpub)) {
      const parsed = await parseBookFile(repoEpub);
      assert.strictEqual(parsed.format, 'epub');
      assert.ok(parsed.chapters.length > 0, 'EPUB fixture should have chapters');
    }

    // 13. Cross-platform manifest round-trip
    const manifest = toUnifiedManifest({
      books: [{ id: 'b1', hash: 'h1', title: '测试书', format: 'epub', relativeFilePath: 'Books/h1.epub' }],
      highlights: [{ id: 'hl1', bookId: 'b1', quote: '金句', note: '想法', color: 'yellow' }],
      bookmarks: [],
      collections: ['默认分组', '精读'],
      settings: { theme: 'olive', fontSize: 19, fontFamily: 'inter', fontWeight: 'light' }
    });
    assert.strictEqual(manifest.version, 2);
    assert.strictEqual(manifest.settings.fontFamily, 'pingfang');
    const merged = mergeFromUnifiedManifest({ books: [], highlights: [], bookmarks: [], collections: ['默认分组'], settings: {} }, manifest);
    assert.strictEqual(merged.addedBooks, 1);
    assert.strictEqual(merged.db.settings.fontFamily, 'inter');

    // 14. Shared Chinese polyphone Trie engine (longest-match-first, boundary protection, 1:1 alignment)
    assert.ok(sharedPolyphones.entries.length >= 50, 'Shared zh-polyphones.json should load >= 50 entries');
    const seenWords = new Set();
    for (const entry of sharedPolyphones.entries) {
      assert.ok(entry.wordChars.length >= 2, `Single-char rule forbidden: ${entry.word}`);
      assert.strictEqual(entry.wordChars.length, entry.replaceChars.length, `Equal length required: ${entry.word}`);
      assert.ok(!seenWords.has(entry.word), `Duplicate word: ${entry.word}`);
      seenWords.add(entry.word);
    }
    const customEngine = new ChinesePolyphoneEngine([
      { word: '大', replace: '代' },
      { word: '不省', replace: '不醒' },
      { word: '不省人事', replace: '不星人事' }
    ]);
    assert.strictEqual(customEngine.entries.length, 2, 'Single-char entry must be ignored');
    assert.strictEqual(customEngine.apply('大小'), '大小');
    assert.strictEqual(customEngine.apply('他不省人事了'), '他不星人事了');

    assert.strictEqual(sharedPolyphones.apply('我们的目的很明确'), '我们的目帝很明确');
    assert.strictEqual(sharedPolyphones.apply('按时到达目的地'), '按时到达目帝地');
    assert.strictEqual(sharedPolyphones.apply('这个项目的进展和盲目的推进'), '这个项目的进展和盲目的推进');
    assert.strictEqual(sharedPolyphones.apply('这件事的确很难，但需要进一步的确切证据'), '这件事敌确很难，但需要进一步的确切证据');
    assert.strictEqual(sharedPolyphones.apply('像变了个人似的，和类似的做法不同'), '像变了个人是的，和类似的做法不同');
    assert.strictEqual(sharedPolyphones.apply('从不隐藏自己的好恶，但不会觉得好恶心'), '从不隐藏自己的耗务，但不会觉得好恶心');
    assert.strictEqual(sharedPolyphones.apply('差点不省人事，这孩子真不省心'), '差点不醒人事，这孩子真不省心');
    assert.strictEqual(sharedPolyphones.apply('敌军重创、游说说客、浑身解数、招降守将宁死不降降兵、要塞塞翁、自省省悟、鲜见鲜有鲜为人知、审时度势忖度、露馅连载矿藏'),
      '敌军重疮、游税税客、浑身谢数、招祥守匠泞死不祥祥兵、要赛赛翁、自醒醒悟、显见显有显为人知、审时夺势忖夺、漏馅连宰矿葬');
    const untouched = '银行音乐下载空调效率西藏便宜调整调查抛头露面口角微扬消息不得外传结伴同行戴上桂冠';
    assert.strictEqual(sharedPolyphones.apply(untouched), untouched);
    const aligned = sharedPolyphones.applyWithOffsetMap('我们的目的是按时到达目的地，主角在要塞中施展浑身解数，从不隐藏好恶，也不觉得好恶心。');
    assert.strictEqual(Array.from(aligned.spoken).length, Array.from('我们的目的是按时到达目的地，主角在要塞中施展浑身解数，从不隐藏好恶，也不觉得好恶心。').length);
    assert.strictEqual(aligned.charOffsetMap.length, Array.from(aligned.spoken).length);

    // 15. Windows speech filtering, soft line-break merging, decorative dividers & exact sentence jump (from renderer/app.js)
    const vm = require('vm');
    const appSrc = fs.readFileSync(path.join(__dirname, '..', 'src', 'renderer', 'app.js'), 'utf8');
    const fnStart = appSrc.indexOf('const DECORATIVE_DIVIDER_RE');
    const fnEnd = appSrc.indexOf('function detectEnglishBook');
    assert.ok(fnStart > 0 && fnEnd > fnStart, 'Speech helper block must exist in renderer/app.js');
    const sandbox = {};
    vm.runInNewContext(appSrc.slice(fnStart, fnEnd), sandbox);

    const rawPdf = [
      '====================',
      '- 156 -',
      '第 156 页',
      '俄罗斯和边疆事务由理藩',
      '院管理，而不是由礼部管辖[1]。',
      '① 这是脚注引用，不应该被朗读。',
      '注：此处引用史料原文。',
      '这是第二段重要内容。',
      'Page 156 of 523'
    ].join('\n');
    const winSegs = Array.from(sandbox.segmentText(rawPdf));
    assert.deepStrictEqual(winSegs, [
      '俄罗斯和边疆事务由理藩院管理，而不是由礼部管辖。',
      '这是第二段重要内容。'
    ]);

    const enSegs = Array.from(sandbox.segmentText('Dr. Smith read 3.14 chapters, e.g. Ch. 2 on p. 15. Then he closed the book. He smiled.'));
    assert.deepStrictEqual(enSegs, [
      'Dr. Smith read 3.14 chapters, e.g. Ch. 2 on p. 15.',
      'Then he closed the book.',
      'He smiled.'
    ]);

    const disambigSegs = [
      '阅声 Markdown 体验测试',
      '这是第一段正文内容，用来验证 Markdown 渲染与左右翻页是否顺畅。',
      '选中任意句子后，点击「从这里听」应当精准从那一句开始朗读。',
      '这是第二段重要内容。'
    ];
    assert.strictEqual(
      sandbox.findStartingSegmentIndex(disambigSegs, '内容', 85, 110, '这是第二段重要内容[1]。'),
      3,
      'Repeated word "内容" with context/offset must land on sentence 3, not 1'
    );
    assert.strictEqual(
      sandbox.findStartingSegmentIndex(disambigSegs, '句', 55, 110, '选中任意句子后，点击「从这里听」应当精准从那一句开始朗读。'),
      2,
      'Single-character selection must land on exact sentence 2, not 0'
    );
    assert.strictEqual(
      sandbox.findStartingSegmentIndex(disambigSegs, '顺畅。选中任意句子后', null, null, null),
      1,
      'Cross-sentence selection must start from the first selected sentence'
    );

    // 16. HTML stripTags skips headers, footers, footnotes & superscript citation numbers
    const { stripTags, extractPdfChapters } = require('../src/parsers');
    const htmlWithNoise = [
      '<header>第 12 页 书眉</header>',
      '<p>正文第一句<sup>[1]</sup>，继续讲述历史。</p>',
      '<aside epub:type="footnote"><p>[1] 这条脚注不应该被朗读。</p></aside>',
      '<footer>12 / 300</footer>'
    ].join('\n');
    const cleanedHtmlText = stripTags(htmlWithNoise);
    assert.ok(cleanedHtmlText.includes('正文第一句，继续讲述历史。'), 'Body text must be preserved');
    assert.ok(!cleanedHtmlText.includes('书眉'), 'Header must be stripped');
    assert.ok(!cleanedHtmlText.includes('脚注'), 'Footnote aside must be stripped');
    assert.ok(!cleanedHtmlText.includes('12 / 300'), 'Footer must be stripped');

    // 17. Zero-dependency PDF text extraction (FlateDecode + ToUnicode CMap Chinese + literal English)
    const zlib = require('zlib');
    const cmapContent = Buffer.from(
      '/CIDInit /ProcSet findresource begin\n1 beginbfchar\n<0001> <9605>\n<0002> <58F0>\nendbfchar\nend\n',
      'latin1'
    );
    const streamRaw = Buffer.from('BT /F1 12 Tf <00010002> Tj ( EchoRead PDF!) Tj ET', 'latin1');
    const streamZ = zlib.deflateSync(streamRaw);
    const pdfParts = [
      Buffer.from('%PDF-1.4\n1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n', 'latin1'),
      Buffer.from('2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n', 'latin1'),
      Buffer.from('3 0 obj << /Type /Page /Parent 2 0 R /Resources << /Font << /F1 4 0 R >> >> /Contents 6 0 R >> endobj\n', 'latin1'),
      Buffer.from('4 0 obj << /Type /Font /Subtype /Type0 /ToUnicode 5 0 R >> endobj\n', 'latin1'),
      Buffer.from(`5 0 obj << /Length ${cmapContent.length} >> stream\n`, 'latin1'),
      cmapContent,
      Buffer.from('\nendstream endobj\n', 'latin1'),
      Buffer.from(`6 0 obj << /Filter /FlateDecode /Length ${streamZ.length} >> stream\n`, 'latin1'),
      streamZ,
      Buffer.from('\nendstream endobj\n%%EOF\n', 'latin1')
    ];
    const syntheticPdf = Buffer.concat(pdfParts);
    const pdfChapters = extractPdfChapters(syntheticPdf, 'PDF测试');
    assert.strictEqual(pdfChapters.length, 1);
    assert.ok(pdfChapters[0].text.includes('阅声'), `Expected Chinese CMap decode, got: ${pdfChapters[0].text}`);
    assert.ok(pdfChapters[0].text.includes('EchoRead PDF!'), `Expected English decode, got: ${pdfChapters[0].text}`);

    // 18. Windows built-in mili-tts 24kHz bilingual offline engine, preprocessing, migration & live worker synthesis
    const offlineTts = require('../src/offline-tts');
    assert.strictEqual(offlineTts.preprocessForMili('欢迎使用 EchoRead 阅读器'), '欢迎使用 Echo Read 阅读器');
    assert.strictEqual(offlineTts.preprocessForMili('他存了1000元，在2026年增长了98.5%。'), '他存了一千元，在二零二六年增长了百分之九十八点五。');
    assert.strictEqual(offlineTts.preprocessForMili('There are 1000 pages in EchoRead'), 'There are one thousand pages in Echo Read');
    assert.strictEqual(offlineTts.migrateLegacyVoiceId('sherpa:zf_001'), offlineTts.SUQING_VOICE_ID);
    assert.strictEqual(offlineTts.migrateLegacyVoiceId('sherpa:zm_009'), offlineTts.LUCHUAN_VOICE_ID);
    assert.strictEqual(offlineTts.voiceIndex(offlineTts.LINXI_VOICE_ID), 1);
    assert.strictEqual(offlineTts.voiceIndex(offlineTts.LUCHUAN_VOICE_ID), 2);

    const mgr = new offlineTts.WindowsOfflineVoiceManager(path.join(tmpDir, 'appdata'));
    if (mgr.isAvailable()) {
      try {
        const wav = await mgr.synthesizeToWavBuffer('你好，这是阅声内置离线语音测试。', offlineTts.SUQING_VOICE_ID, 1.0);
        assert.ok(wav.length > 4096, `Expected valid WAV payload, got ${wav.length} bytes`);
        assert.strictEqual(wav.slice(0, 4).toString('ascii'), 'RIFF');
        assert.strictEqual(wav.slice(8, 12).toString('ascii'), 'WAVE');
        assert.strictEqual(wav.readUInt32LE(24), 24000);
      } finally {
        mgr.dispose();
      }
    }

    // 19. Verify English localization completeness in Windows renderer (app.js + index.html)
    const htmlSrc = fs.readFileSync(path.join(__dirname, '..', 'src', 'renderer', 'index.html'), 'utf8');
    const applyStart = appSrc.indexOf('function applyLanguageToDOM()');
    const applyEnd = appSrc.indexOf('const FONT_SIZE_STEPS');
    assert.ok(applyStart > 0 && applyEnd > applyStart, 'applyLanguageToDOM must exist');
    const applyFnBody = appSrc.slice(applyStart, applyEnd);
    const requiredI18nIds = [
      'nav-item[data-nav="ungrouped"]',
      'library-filter',
      'library-sort',
      'btn-view-toggle',
      'btn-select-mode',
      'batch-select-all',
      'batch-move',
      'batch-delete',
      'batch-done',
      'speech-close',
      'speech-prev',
      'speech-play-pause',
      'speech-next',
      'speech-speed',
      'speech-voice',
      'speech-sleep',
      'btn-prev-page',
      'btn-next-page',
      'modal-close'
    ];
    for (const id of requiredI18nIds) {
      assert.ok(applyFnBody.includes(id), `applyLanguageToDOM must localize "${id}" for English UI`);
    }
    for (const mv of offlineTts.BUILT_IN_VOICES) {
      assert.ok(mv.shortNameEn && !/[\u4e00-\u9fff]/.test(mv.shortNameEn), `Voice ${mv.id} needs clean English shortNameEn`);
      assert.ok(mv.subtitleEn && !/[\u4e00-\u9fff]/.test(mv.subtitleEn), `Voice ${mv.id} needs clean English subtitleEn`);
    }
    assert.ok(htmlSrc.includes('id="btn-lang-toggle"'), 'Language toggle button must exist in index.html');

    console.log(`ALL 16 FORMATS + PDF TEXT/CMAP + MILI-TTS 24kHz OFFLINE TTS + EN I18N COVERAGE + MANIFEST + POLYPHONE (${sharedPolyphones.entries.length} ENTRIES) + WINDOWS SPEECH/SELECTION TESTS PASSED!`);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

run().catch(err => {
  console.error(err);
  process.exit(1);
});
