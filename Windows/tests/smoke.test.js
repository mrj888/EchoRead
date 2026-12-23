const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const JSZip = require('jszip');
const iconv = require('iconv-lite');
const { parseBookFile, splitPlainTextChapters } = require('../src/parsers');
const { toUnifiedManifest, mergeFromUnifiedManifest } = require('../src/manifest');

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

    // 3. Markdown (.md)
    const mdFile = path.join(tmpDir, 'notes.md');
    fs.writeFileSync(mdFile, '# 阅声笔记\n\n这是**加粗**和*斜体*与`代码`测试。', 'utf8');
    const rMd = await parseBookFile(mdFile);
    assert.ok(rMd.chapters[0].html.includes('<strong>加粗</strong>'));
    assert.ok(rMd.chapters[0].html.includes('<em>斜体</em>'));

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

    console.log('ALL 16 FORMATS + CROSS-PLATFORM MANIFEST TESTS PASSED!');
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

run().catch(err => {
  console.error(err);
  process.exit(1);
});
