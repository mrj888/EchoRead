const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const JSZip = require('jszip');
const iconv = require('iconv-lite');

const SUPPORTED_EXTENSIONS = new Set([
  '.epub', '.pdf', '.mobi', '.prc', '.azw', '.azw3',
  '.fb2', '.cbz', '.txt', '.md', '.markdown',
  '.html', '.htm', '.rtf', '.docx', '.odt'
]);

function sha256Buffer(buf) {
  return crypto.createHash('sha256').update(buf).digest('hex');
}

function escapeHtml(str) {
  return String(str || '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

function stripTags(html) {
  return String(html || '')
    .replace(/<script[\s\S]*?<\/script>/gi, ' ')
    .replace(/<style[\s\S]*?<\/style>/gi, ' ')
    .replace(/<br\s*\/?>/gi, '\n')
    .replace(/<\/(p|div|h[1-6]|li|blockquote|tr)>/gi, '\n')
    .replace(/<[^>]+>/g, '')
    .replace(/&nbsp;/gi, ' ')
    .replace(/&amp;/gi, '&')
    .replace(/&lt;/gi, '<')
    .replace(/&gt;/gi, '>')
    .replace(/&quot;/gi, '"')
    .replace(/&#(\d+);/g, (_, n) => String.fromCharCode(Number(n)))
    .replace(/\r\n/g, '\n')
    .replace(/\n{3,}/g, '\n\n')
    .trim();
}

function decodeTextSmart(buf) {
  if (buf.length >= 3 && buf[0] === 0xef && buf[1] === 0xbb && buf[2] === 0xbf) {
    return buf.slice(3).toString('utf8');
  }
  if (buf.length >= 2 && buf[0] === 0xff && buf[1] === 0xfe) {
    return iconv.decode(buf.slice(2), 'utf16le');
  }
  if (buf.length >= 2 && buf[0] === 0xfe && buf[1] === 0xff) {
    return iconv.decode(buf.slice(2), 'utf16be');
  }
  const utf8 = buf.toString('utf8');
  const replacementCount = (utf8.match(/\uFFFD/g) || []).length;
  if (replacementCount === 0 || replacementCount < utf8.length * 0.005) {
    return utf8;
  }
  try {
    return iconv.decode(buf, 'gb18030');
  } catch {
    return utf8;
  }
}

function textToHtml(text) {
  const paras = String(text || '')
    .replace(/\r\n/g, '\n')
    .split(/\n+/)
    .map(p => p.trim())
    .filter(Boolean);
  return paras.map(p => `<p>${escapeHtml(p)}</p>`).join('\n');
}

function splitPlainTextChapters(text, fallbackTitle) {
  const lines = text.replace(/\r\n/g, '\n').split('\n');
  const headingRe = /^\s*(第[零一二三四五六七八九十百千万0-9]+[章节回卷部篇节集](?:$|\s+.*|[：:.、—\-].*)|Chapter\s+\d+.*|CHAPTER\s+\d+.*|序[言章幕]?|楔子|尾声|番外.*)$/;
  const chapters = [];
  let currentTitle = fallbackTitle || '正文';
  let currentLines = [];

  for (const line of lines) {
    if (line.trim().length > 0 && line.trim().length <= 60 && headingRe.test(line)) {
      if (currentLines.join('\n').trim().length > 0) {
        const body = currentLines.join('\n').trim();
        chapters.push({ title: currentTitle, html: `<h2>${escapeHtml(currentTitle)}</h2>\n${textToHtml(body)}`, text: body });
      }
      currentTitle = line.trim();
      currentLines = [];
    } else {
      currentLines.push(line);
    }
  }
  const tail = currentLines.join('\n').trim();
  if (tail.length > 0 || chapters.length === 0) {
    chapters.push({ title: currentTitle, html: `<h2>${escapeHtml(currentTitle)}</h2>\n${textToHtml(tail || text)}`, text: tail || text });
  }

  // If still 1 giant chapter (> 25000 chars), chunk into readable sections
  if (chapters.length === 1 && chapters[0].text.length > 25000) {
    const big = chapters[0].text;
    const chunked = [];
    const chunkSize = 12000;
    let pos = 0;
    let idx = 1;
    while (pos < big.length) {
      let end = Math.min(pos + chunkSize, big.length);
      if (end < big.length) {
        const nl = big.indexOf('\n', end);
        if (nl !== -1 && nl - end < 1200) end = nl;
      }
      const part = big.slice(pos, end).trim();
      if (part) {
        const t = `第 ${idx} 节`;
        chunked.push({ title: t, html: `<h2>${t}</h2>\n${textToHtml(part)}`, text: part });
        idx += 1;
      }
      pos = end;
    }
    if (chunked.length > 0) return chunked;
  }
  return chapters;
}

function markdownToHtml(md) {
  let html = escapeHtml(md).replace(/\r\n/g, '\n');
  html = html.replace(/^###\s+(.+)$/gm, '<h3>$1</h3>');
  html = html.replace(/^##\s+(.+)$/gm, '<h2>$1</h2>');
  html = html.replace(/^#\s+(.+)$/gm, '<h1>$1</h1>');
  html = html.replace(/\*\*(.+?)\*\*/g, '<strong>$1</strong>');
  html = html.replace(/\*(.+?)\*/g, '<em>$1</em>');
  html = html.replace(/`([^`]+)`/g, '<code>$1</code>');
  const blocks = html.split(/\n{2,}/).map(b => b.trim()).filter(Boolean);
  return blocks.map(b => (/^<h[1-6]>/.test(b) ? b : `<p>${b.replace(/\n/g, '<br/>')}</p>`)).join('\n');
}

function resolveZipPath(baseDir, relPath) {
  const cleanRel = decodeURIComponent(String(relPath || '').split('#')[0].split('?')[0]);
  const joined = baseDir ? `${baseDir}/${cleanRel}` : cleanRel;
  const parts = [];
  for (const seg of joined.split('/')) {
    if (!seg || seg === '.') continue;
    if (seg === '..') {
      if (parts.length > 0) parts.pop();
    } else {
      parts.push(seg);
    }
  }
  return parts.join('/');
}

function findZipEntry(zip, targetPath) {
  if (!targetPath) return null;
  if (zip.files[targetPath]) return zip.files[targetPath];
  const lower = targetPath.toLowerCase();
  const key = Object.keys(zip.files).find(k => k.toLowerCase() === lower);
  return key ? zip.files[key] : null;
}

function mimeForExt(filename) {
  const ext = path.extname(filename || '').toLowerCase();
  const map = {
    '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.png': 'image/png',
    '.gif': 'image/gif', '.webp': 'image/webp', '.svg': 'image/svg+xml'
  };
  return map[ext] || 'application/octet-stream';
}

async function parseEPUB(buf, fallbackTitle) {
  const zip = await JSZip.loadAsync(buf);
  const containerEntry = findZipEntry(zip, 'META-INF/container.xml');
  if (!containerEntry) {
    throw new Error('EPUB 缺少 META-INF/container.xml');
  }
  const containerXml = await containerEntry.async('string');
  const opfMatch = containerXml.match(/full-path\s*=\s*["']([^"']+)["']/i);
  if (!opfMatch) {
    throw new Error('无法定位 EPUB OPF 元数据文件');
  }
  const opfPath = opfMatch[1];
  const opfEntry = findZipEntry(zip, opfPath);
  if (!opfEntry) {
    throw new Error(`找不到 OPF 文件：${opfPath}`);
  }
  const opfXml = await opfEntry.async('string');
  const opfDir = path.posix.dirname(opfPath) === '.' ? '' : path.posix.dirname(opfPath);

  const titleMatch = opfXml.match(/<dc:title[^>]*>([\s\S]*?)<\/dc:title>/i);
  const authorMatch = opfXml.match(/<dc:creator[^>]*>([\s\S]*?)<\/dc:creator>/i);
  const title = titleMatch ? stripTags(titleMatch[1]) || fallbackTitle : fallbackTitle;
  const author = authorMatch ? stripTags(authorMatch[1]) : '未知作者';

  // Manifest items
  const manifest = new Map();
  let coverId = null;
  const coverMeta = opfXml.match(/<meta[^>]*name=["']cover["'][^>]*content=["']([^"']+)["']/i)
    || opfXml.match(/<meta[^>]*content=["']([^"']+)["'][^>]*name=["']cover["']/i);
  if (coverMeta) coverId = coverMeta[1];

  const itemRe = /<item\b([^>]+)\/?>/gi;
  let m;
  let navHref = null;
  let ncxHref = null;
  let coverHref = null;
  while ((m = itemRe.exec(opfXml)) !== null) {
    const attrs = m[1];
    const id = (attrs.match(/\bid\s*=\s*["']([^"']+)["']/i) || [])[1];
    const href = (attrs.match(/\bhref\s*=\s*["']([^"']+)["']/i) || [])[1];
    const mediaType = (attrs.match(/\bmedia-type\s*=\s*["']([^"']+)["']/i) || [])[1] || '';
    const props = (attrs.match(/\bproperties\s*=\s*["']([^"']+)["']/i) || [])[1] || '';
    if (id && href) {
      manifest.set(id, { href, mediaType, props });
      if (/\bnav\b/i.test(props)) navHref = href;
      if (mediaType.includes('dtbncx')) ncxHref = href;
      if (/\bcover-image\b/i.test(props) || (coverId && id === coverId)) {
        coverHref = href;
      }
    }
  }

  // Extract cover as base64 data URI
  let coverDataUrl = null;
  if (coverHref) {
    const coverEntry = findZipEntry(zip, resolveZipPath(opfDir, coverHref));
    if (coverEntry) {
      const cBuf = await coverEntry.async('nodebuffer');
      coverDataUrl = `data:${mimeForExt(coverHref)};base64,${cBuf.toString('base64')}`;
    }
  }

  // Parse TOC titles from nav or ncx
  const tocTitles = new Map();
  if (navHref) {
    const navPath = resolveZipPath(opfDir, navHref);
    const navEntry = findZipEntry(zip, navPath);
    if (navEntry) {
      const navHtml = await navEntry.async('string');
      const navDir = path.posix.dirname(navPath) === '.' ? '' : path.posix.dirname(navPath);
      const aRe = /<a[^>]*href\s*=\s*["']([^"']+)["'][^>]*>([\s\S]*?)<\/a>/gi;
      let am;
      while ((am = aRe.exec(navHtml)) !== null) {
        const target = resolveZipPath(navDir, am[1]);
        const label = stripTags(am[2]).trim();
        if (target && label && !tocTitles.has(target)) tocTitles.set(target, label);
      }
    }
  }
  if (tocTitles.size === 0 && ncxHref) {
    const ncxPath = resolveZipPath(opfDir, ncxHref);
    const ncxEntry = findZipEntry(zip, ncxPath);
    if (ncxEntry) {
      const ncxXml = await ncxEntry.async('string');
      const ncxDir = path.posix.dirname(ncxPath) === '.' ? '' : path.posix.dirname(ncxPath);
      const npRe = /<navPoint[\s\S]*?<text>([\s\S]*?)<\/text>[\s\S]*?<content[^>]*src\s*=\s*["']([^"']+)["']/gi;
      let nm;
      while ((nm = npRe.exec(ncxXml)) !== null) {
        const label = stripTags(nm[1]).trim();
        const target = resolveZipPath(ncxDir, nm[2]);
        if (target && label && !tocTitles.has(target)) tocTitles.set(target, label);
      }
    }
  }

  // Spine
  const spineRe = /<itemref\b[^>]*idref\s*=\s*["']([^"']+)["'][^>]*\/?>/gi;
  const chapters = [];
  let sm;
  while ((sm = spineRe.exec(opfXml)) !== null) {
    const item = manifest.get(sm[1]);
    if (!item) continue;
    const chapPath = resolveZipPath(opfDir, item.href);
    const chapEntry = findZipEntry(zip, chapPath);
    if (!chapEntry) continue;
    const rawHtml = await chapEntry.async('string');
    const bodyMatch = rawHtml.match(/<body[^>]*>([\s\S]*?)<\/body>/i);
    let bodyHtml = bodyMatch ? bodyMatch[1] : rawHtml;

    // Strip scripts and external URLs for 100% offline safety
    bodyHtml = bodyHtml.replace(/<script[\s\S]*?<\/script>/gi, '');
    bodyHtml = bodyHtml.replace(/<iframe[\s\S]*?<\/iframe>/gi, '');

    // Inline local images as data URIs
    const chapDir = path.posix.dirname(chapPath) === '.' ? '' : path.posix.dirname(chapPath);
    const imgMatches = [...bodyHtml.matchAll(/(?:src|xlink:href)\s*=\s*["']([^"']+)["']/gi)];
    for (const im of imgMatches) {
      const origSrc = im[1];
      if (/^(https?:|data:|mailto:|#)/i.test(origSrc)) continue;
      const imgPath = resolveZipPath(chapDir, origSrc);
      const imgEntry = findZipEntry(zip, imgPath);
      if (imgEntry) {
        const imgBuf = await imgEntry.async('nodebuffer');
        const dataUri = `data:${mimeForExt(imgPath)};base64,${imgBuf.toString('base64')}`;
        bodyHtml = bodyHtml.split(origSrc).join(dataUri);
      }
    }

    const plainText = stripTags(bodyHtml);
    const hMatch = bodyHtml.match(/<h[1-3][^>]*>([\s\S]*?)<\/h[1-3]>/i);
    const chapTitle = tocTitles.get(chapPath)
      || (hMatch ? stripTags(hMatch[1]).slice(0, 60) : '')
      || `第 ${chapters.length + 1} 节`;

    chapters.push({ title: chapTitle, html: bodyHtml, text: plainText });
  }

  if (chapters.length === 0) {
    throw new Error('EPUB 未包含可阅读的正文章节');
  }
  return { format: 'epub', title, author, coverDataUrl, chapters };
}

function decompressPalmDOC(data) {
  const out = [];
  let i = 0;
  while (i < data.length) {
    const c = data[i++];
    if (c === 0) {
      out.push(0);
    } else if (c >= 1 && c <= 8) {
      for (let j = 0; j < c && i < data.length; j++) out.push(data[i++]);
    } else if (c <= 0x7f) {
      out.push(c);
    } else if (c >= 0xc0) {
      out.push(0x20, c ^ 0x80);
    } else if (i < data.length) {
      const next = data[i++];
      const pair = (c << 8) | next;
      const dist = (pair >> 3) & 0x7ff;
      const len = (pair & 0x07) + 3;
      if (dist === 0 || dist > out.length) continue;
      for (let j = 0; j < len; j++) {
        out.push(out[out.length - dist]);
      }
    }
  }
  return Buffer.from(out);
}

function parseMOBI(buf, fallbackTitle) {
  if (buf.length < 86) throw new Error('无效的 MOBI/AZW 文件');
  const numRecords = buf.readUInt16BE(76);
  if (numRecords < 2 || 78 + numRecords * 8 > buf.length) {
    throw new Error('MOBI 记录表损坏');
  }
  const offsets = [];
  for (let i = 0; i < numRecords; i++) {
    offsets.push(buf.readUInt32BE(78 + i * 8));
  }
  const rec0 = buf.subarray(offsets[0], offsets[1] || buf.length);
  const compression = rec0.readUInt16BE(0);
  const textRecordCount = rec0.readUInt16BE(8);
  const encryption = rec0.readUInt16BE(12);
  if (encryption !== 0) {
    throw new Error('该 MOBI/AZW 文件受 DRM 加密保护，暂不支持直接解析');
  }

  let encoding = 'utf8';
  let title = fallbackTitle;
  if (rec0.length >= 100 && rec0.subarray(16, 20).toString('ascii') === 'MOBI') {
    const encCode = rec0.readUInt32BE(28);
    if (encCode === 1252) encoding = 'latin1';
    const fullNameOffset = rec0.readUInt32BE(84);
    const fullNameLen = rec0.readUInt32BE(88);
    if (fullNameLen > 0 && fullNameOffset >= 0 && fullNameOffset + fullNameLen <= rec0.length) {
      const parsedName = rec0.subarray(fullNameOffset, fullNameOffset + fullNameLen).toString('utf8').trim();
      if (parsedName) title = parsedName;
    }
  }

  const chunks = [];
  const limit = Math.min(textRecordCount, numRecords - 1);
  for (let i = 1; i <= limit; i++) {
    const start = offsets[i];
    const end = i + 1 < numRecords ? offsets[i + 1] : buf.length;
    if (start >= end || end > buf.length) continue;
    const rawRec = buf.subarray(start, end);
    if (compression === 1) {
      chunks.push(rawRec);
    } else if (compression === 2) {
      chunks.push(decompressPalmDOC(rawRec));
    } else {
      throw new Error(`暂不支持该 MOBI 压缩格式 (type=${compression})`);
    }
  }
  const fullBuf = Buffer.concat(chunks);
  const decoded = encoding === 'utf8' ? decodeTextSmart(fullBuf) : iconv.decode(fullBuf, encoding);
  const plain = stripTags(decoded);
  const chapters = splitPlainTextChapters(plain, title);
  return { format: 'epub', title, author: '未知作者', coverDataUrl: null, chapters };
}

function parseFB2(buf, fallbackTitle) {
  const xml = decodeTextSmart(buf);
  const titleMatch = xml.match(/<book-title[^>]*>([\s\S]*?)<\/book-title>/i);
  const title = titleMatch ? stripTags(titleMatch[1]) || fallbackTitle : fallbackTitle;
  const authorParts = [...new Set(
    [...xml.matchAll(/<(?:first-name|last-name)[^>]*>([\s\S]*?)<\/(?:first-name|last-name)>/gi)]
      .map(m => stripTags(m[1]).trim()).filter(Boolean)
  )];
  const author = authorParts.slice(0, 2).join(' ') || '未知作者';

  const sections = [...xml.matchAll(/<section\b[^>]*>([\s\S]*?)<\/section>/gi)];
  const chapters = [];
  for (const s of sections) {
    const secXml = s[1];
    const tMatch = secXml.match(/<title[^>]*>([\s\S]*?)<\/title>/i);
    let chapTitle = tMatch ? stripTags(tMatch[1]).trim() : '';
    const bodyText = stripTags(secXml.replace(/<title[\s\S]*?<\/title>/i, ''));
    if (!chapTitle && bodyText) {
      const firstLine = bodyText.split(/\r?\n/).map(l => l.trim()).find(Boolean) || '';
      if (firstLine && firstLine.length <= 36) chapTitle = firstLine;
    }
    if (!chapTitle) chapTitle = `第 ${chapters.length + 1} 节`;
    if (bodyText) {
      chapters.push({ title: chapTitle, html: `<h2>${escapeHtml(chapTitle)}</h2>\n${textToHtml(bodyText)}`, text: bodyText });
    }
  }
  if (chapters.length === 0) {
    const plain = stripTags(xml);
    return { format: 'epub', title, author, coverDataUrl: null, chapters: splitPlainTextChapters(plain, title) };
  }
  return { format: 'epub', title, author, coverDataUrl: null, chapters };
}

async function parseCBZ(buf, fallbackTitle) {
  const zip = await JSZip.loadAsync(buf);
  const imgNames = Object.keys(zip.files)
    .filter(k => !zip.files[k].dir && /\.(jpe?g|png|gif|webp)$/i.test(k) && !k.startsWith('__MACOSX'))
    .sort((a, b) => a.localeCompare(b, undefined, { numeric: true }));
  if (imgNames.length === 0) throw new Error('CBZ 压缩包内未找到图片页面');

  let coverDataUrl = null;
  const chapters = [];
  for (let i = 0; i < imgNames.length; i++) {
    const imgBuf = await zip.files[imgNames[i]].async('nodebuffer');
    const dataUri = `data:${mimeForExt(imgNames[i])};base64,${imgBuf.toString('base64')}`;
    if (i === 0) coverDataUrl = dataUri;
    chapters.push({
      title: `第 ${i + 1} 页`,
      html: `<div style="text-align:center"><img src="${dataUri}" alt="第 ${i + 1} 页" /></div>`,
      text: ''
    });
  }
  return { format: 'epub', title: fallbackTitle, author: '图集/漫画', coverDataUrl, chapters };
}

async function parseDOCX(buf, fallbackTitle) {
  const zip = await JSZip.loadAsync(buf);
  const docEntry = findZipEntry(zip, 'word/document.xml');
  if (!docEntry) throw new Error('无效的 DOCX 文件');
  const xml = await docEntry.async('string');
  const paras = [...xml.matchAll(/<w:p\b[\s\S]*?<\/w:p>/gi)]
    .map(m => [...m[0].matchAll(/<w:t[^>]*>([\s\S]*?)<\/w:t>/gi)].map(t => t[1]).join(''))
    .map(p => p.trim())
    .filter(Boolean);
  const plain = paras.join('\n');
  return { format: 'epub', title: fallbackTitle, author: '未知作者', coverDataUrl: null, chapters: splitPlainTextChapters(plain, fallbackTitle) };
}

async function parseODT(buf, fallbackTitle) {
  const zip = await JSZip.loadAsync(buf);
  const contentEntry = findZipEntry(zip, 'content.xml');
  if (!contentEntry) throw new Error('无效的 ODT 文件');
  const xml = await contentEntry.async('string');
  const plain = stripTags(xml);
  return { format: 'epub', title: fallbackTitle, author: '未知作者', coverDataUrl: null, chapters: splitPlainTextChapters(plain, fallbackTitle) };
}

function stripRtfIgnoredGroups(input) {
  const skipPrefixes = [
    '\\*', '\\fonttbl', '\\colortbl', '\\stylesheet', '\\info',
    '\\header', '\\footer', '\\pict', '\\object', '\\nonshppict',
    '\\listtable', '\\listoverridetable', '\\revtbl', '\\rsidtbl'
  ];
  const out = [];
  let i = 0;
  const n = input.length;
  while (i < n) {
    if (input[i] === '{') {
      let j = i + 1;
      while (j < n && (input[j] === ' ' || input[j] === '\r' || input[j] === '\n' || input[j] === '\t')) j++;
      const head = input.slice(j, j + 24).toLowerCase();
      const shouldSkip = skipPrefixes.some(kw => head.startsWith(kw));
      if (shouldSkip) {
        let depth = 1;
        i++;
        while (i < n && depth > 0) {
          if (input[i] === '\\' && i + 1 < n) {
            i += 2;
            continue;
          }
          if (input[i] === '{') depth++;
          else if (input[i] === '}') depth--;
          i++;
        }
        out.push(' ');
        continue;
      }
    }
    out.push(input[i]);
    i++;
  }
  return out.join('');
}

function parseRTF(buf, fallbackTitle) {
  const raw = stripRtfIgnoredGroups(buf.toString('latin1'));
  const plain = raw
    .replace(/\\par[d]?\b/g, '\n')
    .replace(/\\line\b/g, '\n')
    .replace(/\\u(-?\d+)(?:\\'[0-9a-fA-F]{2}|\?)?/g, (_, n) => {
      const code = Number(n);
      return String.fromCharCode(code < 0 ? code + 65536 : code);
    })
    .replace(/\\'([0-9a-fA-F]{2})/g, (_, hex) => String.fromCharCode(parseInt(hex, 16)))
    .replace(/\\[a-z]+-?\d*\s?/gi, '')
    .replace(/[{}]/g, '')
    .trim();
  return { format: 'epub', title: fallbackTitle, author: '未知作者', coverDataUrl: null, chapters: splitPlainTextChapters(plain, fallbackTitle) };
}

async function parseBookFile(filePath) {
  const ext = path.extname(filePath).toLowerCase();
  if (!SUPPORTED_EXTENSIONS.has(ext)) {
    throw new Error(`暂不支持该格式：${ext || '未知'}`);
  }
  const buf = fs.readFileSync(filePath);
  const hash = sha256Buffer(buf);
  const fallbackTitle = path.basename(filePath, ext);

  if (ext === '.pdf') {
    return {
      hash,
      format: 'pdf',
      title: fallbackTitle,
      author: 'PDF 文档',
      coverDataUrl: null,
      pdfBuffer: buf,
      chapters: []
    };
  }

  let parsed;
  if (ext === '.epub') {
    parsed = await parseEPUB(buf, fallbackTitle);
  } else if (ext === '.mobi' || ext === '.prc' || ext === '.azw' || ext === '.azw3') {
    parsed = parseMOBI(buf, fallbackTitle);
  } else if (ext === '.fb2') {
    parsed = parseFB2(buf, fallbackTitle);
  } else if (ext === '.cbz') {
    parsed = await parseCBZ(buf, fallbackTitle);
  } else if (ext === '.docx') {
    parsed = await parseDOCX(buf, fallbackTitle);
  } else if (ext === '.odt') {
    parsed = await parseODT(buf, fallbackTitle);
  } else if (ext === '.rtf') {
    parsed = parseRTF(buf, fallbackTitle);
  } else if (ext === '.md' || ext === '.markdown') {
    const text = decodeTextSmart(buf);
    parsed = {
      format: 'epub',
      title: fallbackTitle,
      author: '未知作者',
      coverDataUrl: null,
      chapters: [{ title: fallbackTitle, html: markdownToHtml(text), text }]
    };
  } else if (ext === '.html' || ext === '.htm') {
    const rawHtml = decodeTextSmart(buf);
    const bodyMatch = rawHtml.match(/<body[^>]*>([\s\S]*?)<\/body>/i);
    const bodyHtml = (bodyMatch ? bodyMatch[1] : rawHtml).replace(/<script[\s\S]*?<\/script>/gi, '');
    parsed = {
      format: 'epub',
      title: fallbackTitle,
      author: '未知作者',
      coverDataUrl: null,
      chapters: [{ title: fallbackTitle, html: bodyHtml, text: stripTags(bodyHtml) }]
    };
  } else {
    const text = decodeTextSmart(buf);
    parsed = {
      format: 'epub',
      title: fallbackTitle,
      author: '未知作者',
      coverDataUrl: null,
      chapters: splitPlainTextChapters(text, fallbackTitle)
    };
  }

  return { hash, ...parsed };
}

module.exports = {
  SUPPORTED_EXTENSIONS,
  parseBookFile,
  splitPlainTextChapters,
  decodeTextSmart,
  stripTags
};
