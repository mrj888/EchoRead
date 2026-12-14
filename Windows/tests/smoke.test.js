const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { parseBookFile, splitPlainTextChapters } = require('../src/parsers');

async function main() {
  // 1. TXT chapter splitting
  const sampleTxt = '序言\n这是序言内容。\n\n第一章 开始\n第一段内容。\n\n第二章 继续\n第二段内容。';
  const chaps = splitPlainTextChapters(sampleTxt, '测试书');
  assert.strictEqual(chaps.length, 3, 'Should split into 3 chapters');
  assert.strictEqual(chaps[1].title, '第一章 开始');

  // 2. Parse real EPUB fixture from repo if available
  const repoEpub = path.resolve(__dirname, '../../Tests/Fixtures/nav.epub');
  if (fs.existsSync(repoEpub)) {
    const parsed = await parseBookFile(repoEpub);
    assert.strictEqual(parsed.format, 'epub');
    assert.ok(parsed.chapters.length > 0, 'EPUB fixture should have chapters');
  }

  // 3. Parse temporary Markdown file
  const tmpMd = path.join(os.tmpdir(), 'echoread-win-test.md');
  fs.writeFileSync(tmpMd, '# 标题\n\n这是**加粗**测试段落。', 'utf8');
  const parsedMd = await parseBookFile(tmpMd);
  assert.strictEqual(parsedMd.chapters.length, 1);
  assert.ok(parsedMd.chapters[0].html.includes('<strong>加粗</strong>'));
  fs.unlinkSync(tmpMd);

  console.log('Windows parser smoke tests passed!');
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
