const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const zlib = require('zlib');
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
    .replace(/<(header|footer|nav|aside)\b[^>]*>[\s\S]*?<\/\1>/gi, ' ')
    .replace(/<(p|li)\b[^>]*(?:epub:type|role|class)=["'][^"']*(?:\bfoot\b|footnote|endnote|rearnote|pagebreak|pagenum|running-head|running-foot|page-header|page-footer)[^"']*["'][^>]*>[\s\S]*?<\/\1>/gi, ' ')
    .replace(/<(div|section|ol|ul)\b[^>]*(?:epub:type|role|class)=["'][^"']*(?:\bfoot\b|footnote|endnote|rearnote|pagebreak|pagenum|running-head|running-foot|page-header|page-footer)[^"']*["'][^>]*>(?:(?!<\/?\1\b)[\s\S])*?<\/\1>/gi, ' ')
    .replace(/<a\b[^>]*(?:epub:type|role)=["'][^"']*(?:noteref|doc-noteref)[^"']*["'][^>]*>[\s\S]*?<\/a>/gi, '')
    .replace(/<sup\b[^>]*>\s*(?:\[\d{1,3}\]|〔\d{1,3}〕|\(\d{1,3}\)|\d{1,3}|[\u2460-\u2473†‡*＊])\s*<\/sup>/gi, '')
    .replace(/<br\s*\/?>/gi, '\n')
    .replace(/<\/(p|div|h[1-6]|li|blockquote|tr)>/gi, '\n\n')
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
  const lines = String(md || '').replace(/\r\n/g, '\n').replace(/\r/g, '\n').split('\n');
  const out = [];
  let inCode = false;
  let inUl = false;
  let inOl = false;
  const codeBuf = [];

  const closeLists = () => {
    if (inUl) { out.push('</ul>'); inUl = false; }
    if (inOl) { out.push('</ol>'); inOl = false; }
  };
  const inlineFmt = (s) => {
    let r = escapeHtml(s);
    r = r.replace(/!\[([^\]]*)\]\(([^)]+)\)/g, '<img src="$2" alt="$1" />');
    r = r.replace(/\[([^\]]+)\]\(([^)]+)\)/g, '<a href="$2">$1</a>');
    r = r.replace(/\*\*(.+?)\*\*/g, '<strong>$1</strong>');
    r = r.replace(/\*(.+?)\*/g, '<em>$1</em>');
    r = r.replace(/`([^`]+)`/g, '<code>$1</code>');
    return r;
  };

  for (const rawLine of lines) {
    const trimmed = rawLine.trim();
    if (trimmed.startsWith('```')) {
      closeLists();
      if (!inCode) {
        inCode = true;
        codeBuf.length = 0;
      } else {
        out.push(`<pre><code>${escapeHtml(codeBuf.join('\n'))}</code></pre>`);
        inCode = false;
      }
      continue;
    }
    if (inCode) {
      codeBuf.push(rawLine);
      continue;
    }
    if (!trimmed) {
      closeLists();
      continue;
    }
    if (trimmed === '---' || trimmed === '***' || trimmed === '___') {
      closeLists();
      out.push('<hr />');
      continue;
    }
    const hm = trimmed.match(/^(#{1,4})\s+(.+)$/);
    if (hm) {
      closeLists();
      const lvl = hm[1].length;
      out.push(`<h${lvl}>${inlineFmt(hm[2])}</h${lvl}>`);
      continue;
    }
    if (trimmed.startsWith('> ')) {
      closeLists();
      out.push(`<blockquote>${inlineFmt(trimmed.slice(2))}</blockquote>`);
      continue;
    }
    const ulm = trimmed.match(/^[-*+]\s+(.+)$/);
    if (ulm) {
      if (inOl) { out.push('</ol>'); inOl = false; }
      if (!inUl) { out.push('<ul>'); inUl = true; }
      out.push(`<li>${inlineFmt(ulm[1])}</li>`);
      continue;
    }
    const olm = trimmed.match(/^\d+\.\s+(.+)$/);
    if (olm) {
      if (inUl) { out.push('</ul>'); inUl = false; }
      if (!inOl) { out.push('<ol>'); inOl = true; }
      out.push(`<li>${inlineFmt(olm[1])}</li>`);
      continue;
    }
    closeLists();
    out.push(`<p>${inlineFmt(trimmed)}</p>`);
  }
  if (inCode) {
    out.push(`<pre><code>${escapeHtml(codeBuf.join('\n'))}</code></pre>`);
  }
  closeLists();
  return out.join('\n');
}

function parseMarkdownChapters(md, fallbackTitle) {
  const lines = String(md || '').replace(/\r\n/g, '\n').replace(/\r/g, '\n').split('\n');
  const chapters = [];
  let currentTitle = fallbackTitle || '正文';
  let buffer = [];

  const flush = () => {
    const rawBlock = buffer.join('\n').trim();
    if (rawBlock) {
      const html = `<h2>${escapeHtml(currentTitle)}</h2>\n${markdownToHtml(rawBlock)}`;
      chapters.push({ title: currentTitle, html, text: stripTags(html) });
    }
    buffer = [];
  };

  for (const line of lines) {
    const hm = line.trim().match(/^(#{1,2})\s+(.+)$/);
    if (hm && buffer.length > 0) {
      flush();
      currentTitle = hm[2].trim();
    } else if (hm && chapters.length === 0 && buffer.length === 0) {
      currentTitle = hm[2].trim();
    } else {
      buffer.push(line);
    }
  }
  flush();
  if (chapters.length === 0) {
    const html = markdownToHtml(md);
    chapters.push({ title: fallbackTitle || '正文', html, text: stripTags(html) });
  }
  return chapters;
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

    chapters.push({ title: chapTitle, href: chapPath, html: bodyHtml, text: plainText });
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

function decodePdfHexUnicode(hex) {
  const clean = hex.replace(/\s+/g, '');
  if (!clean || clean.length % 2 !== 0) return '';
  let out = '';
  for (let i = 0; i + 3 < clean.length; i += 4) {
    out += String.fromCharCode(parseInt(clean.slice(i, i + 4), 16));
  }
  return out;
}

function parseToUnicodeCMap(cmapText) {
  const map = new Map();
  if (!cmapText) return map;
  const bfcharRe = /beginbfchar([\s\S]*?)endbfchar/g;
  let m;
  while ((m = bfcharRe.exec(cmapText)) !== null) {
    const pairRe = /<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>/g;
    let p;
    while ((p = pairRe.exec(m[1])) !== null) {
      map.set(p[1].toUpperCase(), decodePdfHexUnicode(p[2]));
    }
  }
  const bfrangeRe = /beginbfrange([\s\S]*?)endbfrange/g;
  while ((m = bfrangeRe.exec(cmapText)) !== null) {
    const lineRe = /<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>\s*(?:<([0-9A-Fa-f]+)>|\[([^\]]+)\])/g;
    let r;
    while ((r = lineRe.exec(m[1])) !== null) {
      const start = parseInt(r[1], 16);
      const end = parseInt(r[2], 16);
      const width = r[1].length;
      if (end < start || end - start > 4096) continue;
      if (r[3]) {
        const baseDst = parseInt(r[3], 16);
        for (let c = start; c <= end; c++) {
          const key = c.toString(16).toUpperCase().padStart(width, '0');
          map.set(key, String.fromCharCode(baseDst + (c - start)));
        }
      } else if (r[4]) {
        const dsts = [...r[4].matchAll(/<([0-9A-Fa-f]+)>/g)].map(x => decodePdfHexUnicode(x[1]));
        for (let i = 0; i < dsts.length && start + i <= end; i++) {
          const key = (start + i).toString(16).toUpperCase().padStart(width, '0');
          map.set(key, dsts[i]);
        }
      }
    }
  }
  return map;
}

function decodePdfLiteralString(raw) {
  let out = '';
  for (let i = 0; i < raw.length; i++) {
    const ch = raw[i];
    if (ch !== '\\') {
      out += ch;
      continue;
    }
    i++;
    if (i >= raw.length) break;
    const esc = raw[i];
    if (esc === 'n') out += '\n';
    else if (esc === 'r') out += '\r';
    else if (esc === 't') out += '\t';
    else if (esc === 'b') out += '\b';
    else if (esc === 'f') out += '\f';
    else if (esc === '\r' && raw[i + 1] === '\n') { i++; }
    else if (esc === '\n' || esc === '\r') { /* line continuation */ }
    else if (/[0-7]/.test(esc)) {
      let oct = esc;
      if (/[0-7]/.test(raw[i + 1] || '')) { oct += raw[++i]; }
      if (/[0-7]/.test(raw[i + 1] || '')) { oct += raw[++i]; }
      out += String.fromCharCode(parseInt(oct, 8));
    } else {
      out += esc;
    }
  }
  return out;
}

function decodePdfHexString(hexRaw, fontCMap, fallbackCMap) {
  const hex = hexRaw.replace(/\s+/g, '').toUpperCase();
  if (!hex) return '';
  if (hex.startsWith('FEFF') && hex.length >= 8) {
    return decodePdfHexUnicode(hex.slice(4));
  }
  const activeMap = (fontCMap && fontCMap.size > 0) ? fontCMap : fallbackCMap;
  if (activeMap && activeMap.size > 0) {
    // Try 4-hex-digit (2-byte CID) then 2-hex-digit (1-byte) lookup
    if (hex.length % 4 === 0) {
      let mapped = '';
      let hits = 0;
      for (let i = 0; i < hex.length; i += 4) {
        const k = hex.slice(i, i + 4);
        if (activeMap.has(k)) { mapped += activeMap.get(k); hits++; }
      }
      if (hits > 0 && hits * 2 >= (hex.length / 4)) return mapped;
    }
    if (hex.length % 2 === 0) {
      let mapped = '';
      let hits = 0;
      for (let i = 0; i < hex.length; i += 2) {
        const k = hex.slice(i, i + 2);
        if (activeMap.has(k)) { mapped += activeMap.get(k); hits++; }
      }
      if (hits > 0 && hits * 2 >= (hex.length / 2)) return mapped;
    }
  }
  if (hex.length % 2 === 0) {
    let ascii = '';
    let printable = 0;
    for (let i = 0; i < hex.length; i += 2) {
      const code = parseInt(hex.slice(i, i + 2), 16);
      if (code >= 32 && code <= 126) printable++;
      ascii += String.fromCharCode(code);
    }
    if (printable > 0 && printable >= ascii.length * 0.7) return ascii;
  }
  return '';
}

function extractTextFromPdfContentStream(contentStr, fontMaps, fallbackCMap) {
  if (!contentStr) return '';
  const chunks = [];
  let activeFont = null;
  let inText = false;
  let i = 0;
  const n = contentStr.length;

  const readLiteral = () => {
    let depth = 1;
    let buf = '';
    i++; // skip '('
    while (i < n && depth > 0) {
      const c = contentStr[i];
      if (c === '\\') {
        buf += c + (contentStr[i + 1] || '');
        i += 2;
        continue;
      }
      if (c === '(') depth++;
      else if (c === ')') {
        depth--;
        if (depth === 0) { i++; break; }
      }
      buf += c;
      i++;
    }
    return decodePdfLiteralString(buf);
  };

  const readHex = () => {
    const end = contentStr.indexOf('>', i + 1);
    if (end === -1) { i = n; return ''; }
    const raw = contentStr.slice(i + 1, end);
    i = end + 1;
    const cmap = activeFont ? fontMaps.get(activeFont) : null;
    return decodePdfHexString(raw, cmap, fallbackCMap);
  };

  let pendingStrings = [];
  let pendingFontName = null;

  while (i < n) {
    const ch = contentStr[i];
    if (/\s/.test(ch)) { i++; continue; }
    if (ch === '%') {
      const nl = contentStr.indexOf('\n', i);
      i = nl === -1 ? n : nl + 1;
      continue;
    }
    if (ch === '(') {
      const s = readLiteral();
      if (inText) pendingStrings.push(s);
      continue;
    }
    if (ch === '<' && contentStr[i + 1] !== '<') {
      const s = readHex();
      if (inText) pendingStrings.push(s);
      continue;
    }
    if (ch === '[') {
      i++;
      const arrParts = [];
      while (i < n && contentStr[i] !== ']') {
        if (contentStr[i] === '(') arrParts.push(readLiteral());
        else if (contentStr[i] === '<' && contentStr[i + 1] !== '<') arrParts.push(readHex());
        else if (contentStr[i] === '-' || /[0-9.]/.test(contentStr[i])) {
          let numStr = '';
          while (i < n && /[-0-9.]/.test(contentStr[i])) { numStr += contentStr[i++]; }
          const kerning = parseFloat(numStr);
          if (!Number.isNaN(kerning) && kerning < -180 && arrParts.length > 0) arrParts.push(' ');
        } else {
          i++;
        }
      }
      if (contentStr[i] === ']') i++;
      if (inText && arrParts.length) pendingStrings.push(arrParts.join(''));
      continue;
    }
    if (ch === '/') {
      let name = '';
      i++;
      while (i < n && !/[\s<>\[\]()/%]/.test(contentStr[i])) name += contentStr[i++];
      pendingFontName = name;
      continue;
    }
    if (/[A-Za-z*'"]/.test(ch)) {
      let op = '';
      while (i < n && /[A-Za-z0-9*'"]/.test(contentStr[i])) op += contentStr[i++];
      if (op === 'BT') {
        inText = true;
        pendingStrings = [];
      } else if (op === 'ET') {
        inText = false;
        if (chunks.length && chunks[chunks.length - 1] !== '\n') chunks.push('\n');
        pendingStrings = [];
      } else if (op === 'Tf' && pendingFontName) {
        activeFont = pendingFontName;
      } else if (op === 'Tj' || op === 'TJ') {
        if (pendingStrings.length) {
          chunks.push(pendingStrings.join(''));
          pendingStrings = [];
        }
      } else if (op === "'" || op === '"') {
        chunks.push('\n');
        if (pendingStrings.length) {
          chunks.push(pendingStrings.join(''));
          pendingStrings = [];
        }
      } else if (op === 'T*' || op === 'Td' || op === 'TD' || op === 'Tm') {
        if (chunks.length && chunks[chunks.length - 1] !== '\n') chunks.push('\n');
      }
      continue;
    }
    i++;
  }

  return chunks
    .join('')
    .replace(/\u0000/g, '')
    .replace(/[ \t]+\n/g, '\n')
    .replace(/\n{3,}/g, '\n\n')
    .trim();
}

function inflatePdfStream(rawBuf, dict) {
  if (!rawBuf || !rawBuf.length) return Buffer.alloc(0);
  if (/\/FlateDecode\b/.test(dict)) {
    try { return zlib.inflateSync(rawBuf); } catch { /* retry raw */ }
    try { return zlib.inflateRawSync(rawBuf); } catch { return Buffer.alloc(0); }
  }
  return rawBuf;
}

function extractPdfChapters(buf, fallbackTitle) {
  if (!buf || !buf.length) return [];
  const latin = buf.toString('latin1');
  const objects = new Map();
  const objRe = /(\d+)\s+(\d+)\s+obj\b/g;
  let m;
  while ((m = objRe.exec(latin)) !== null) {
    const num = Number(m[1]);
    const bodyStart = m.index + m[0].length;
    const endObjIdx = latin.indexOf('endobj', bodyStart);
    if (endObjIdx === -1) break;
    const bodyStr = latin.slice(bodyStart, endObjIdx);
    const streamKwIdx = bodyStr.indexOf('stream');
    let dict = bodyStr;
    let streamBuf = null;
    if (streamKwIdx !== -1) {
      dict = bodyStr.slice(0, streamKwIdx);
      let dataStart = bodyStart + streamKwIdx + 6;
      if (buf[dataStart] === 0x0d && buf[dataStart + 1] === 0x0a) dataStart += 2;
      else if (buf[dataStart] === 0x0a || buf[dataStart] === 0x0d) dataStart += 1;
      const endStreamLocal = bodyStr.lastIndexOf('endstream');
      if (endStreamLocal > streamKwIdx) {
        let dataEnd = bodyStart + endStreamLocal;
        while (dataEnd > dataStart && (buf[dataEnd - 1] === 0x0a || buf[dataEnd - 1] === 0x0d)) dataEnd--;
        streamBuf = buf.subarray(dataStart, dataEnd);
      }
    }
    objects.set(num, { num, dict, streamBuf });
    objRe.lastIndex = endObjIdx + 6;
  }

  // Parse all ToUnicode CMaps (by object number + merged fallback)
  const cmapByObj = new Map();
  const fallbackCMap = new Map();
  for (const [num, obj] of objects.entries()) {
    if (!obj.streamBuf) continue;
    const decoded = inflatePdfStream(obj.streamBuf, obj.dict).toString('latin1');
    if (decoded.includes('beginbfchar') || decoded.includes('beginbfrange')) {
      const cmap = parseToUnicodeCMap(decoded);
      if (cmap.size > 0) {
        cmapByObj.set(num, cmap);
        for (const [k, v] of cmap.entries()) {
          if (!fallbackCMap.has(k)) fallbackCMap.set(k, v);
        }
      }
    }
  }

  // Map font object -> ToUnicode CMap
  const fontObjToCMap = new Map();
  for (const [num, obj] of objects.entries()) {
    const tu = obj.dict.match(/\/ToUnicode\s+(\d+)\s+\d+\s+R/);
    if (tu) {
      const cmap = cmapByObj.get(Number(tu[1]));
      if (cmap) fontObjToCMap.set(num, cmap);
    }
  }

  // Collect pages in document order via /Type /Pages Kids tree (fallback: object order)
  const pageNums = [];
  const visitedPages = new Set();
  const walkPages = (nodeNum) => {
    if (visitedPages.has(nodeNum)) return;
    visitedPages.add(nodeNum);
    const obj = objects.get(nodeNum);
    if (!obj) return;
    if (/\/Type\s*\/Pages\b/.test(obj.dict)) {
      const kidsMatch = obj.dict.match(/\/Kids\s*\[([\s\S]*?)\]/);
      if (kidsMatch) {
        for (const km of kidsMatch[1].matchAll(/(\d+)\s+\d+\s+R/g)) {
          walkPages(Number(km[1]));
        }
      }
    } else if (/\/Type\s*\/Page\b/.test(obj.dict)) {
      pageNums.push(nodeNum);
    }
  };
  for (const [num, obj] of objects.entries()) {
    if (/\/Type\s*\/Catalog\b/.test(obj.dict)) {
      const pRef = obj.dict.match(/\/Pages\s+(\d+)\s+\d+\s+R/);
      if (pRef) walkPages(Number(pRef[1]));
    }
  }
  if (!pageNums.length) {
    for (const [num, obj] of objects.entries()) {
      if (/\/Type\s*\/Page\b(?!s)/.test(obj.dict)) pageNums.push(num);
    }
  }

  const chapters = [];
  pageNums.forEach((pNum, idx) => {
    const pageObj = objects.get(pNum);
    if (!pageObj) return;
    const fontMaps = new Map();
    const collectFontsFromDict = (dictStr) => {
      if (!dictStr) return;
      const resRef = dictStr.match(/\/Resources\s+(\d+)\s+\d+\s+R/);
      const resDict = resRef && objects.get(Number(resRef[1])) ? objects.get(Number(resRef[1])).dict : dictStr;
      const fontRef = resDict.match(/\/Font\s+(\d+)\s+\d+\s+R/);
      const fontDict = fontRef && objects.get(Number(fontRef[1])) ? objects.get(Number(fontRef[1])).dict : resDict;
      for (const fm of fontDict.matchAll(/\/([A-Za-z0-9_+-]+)\s+(\d+)\s+\d+\s+R/g)) {
        const cmap = fontObjToCMap.get(Number(fm[2]));
        if (cmap) fontMaps.set(fm[1], cmap);
      }
    };
    collectFontsFromDict(pageObj.dict);

    const contentIds = [];
    const arrMatch = pageObj.dict.match(/\/Contents\s*\[([\s\S]*?)\]/);
    if (arrMatch) {
      for (const cm of arrMatch[1].matchAll(/(\d+)\s+\d+\s+R/g)) contentIds.push(Number(cm[1]));
    } else {
      const singleMatch = pageObj.dict.match(/\/Contents\s+(\d+)\s+\d+\s+R/);
      if (singleMatch) contentIds.push(Number(singleMatch[1]));
    }

    const parts = [];
    for (const cid of contentIds) {
      const cObj = objects.get(cid);
      if (!cObj || !cObj.streamBuf) continue;
      const decoded = inflatePdfStream(cObj.streamBuf, cObj.dict).toString('latin1');
      const extracted = extractTextFromPdfContentStream(decoded, fontMaps, fallbackCMap);
      if (extracted) parts.push(extracted);
    }
    const pageText = parts.join('\n').trim();
    chapters.push({
      title: `第 ${idx + 1} 页`,
      html: '',
      text: pageText
    });
  });

  return chapters;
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
    let chapters = [];
    try {
      chapters = extractPdfChapters(buf, fallbackTitle);
    } catch {
      chapters = [];
    }
    return {
      hash,
      format: 'pdf',
      title: fallbackTitle,
      author: 'PDF 文档',
      coverDataUrl: null,
      pdfBuffer: buf,
      chapters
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
      chapters: parseMarkdownChapters(text, fallbackTitle)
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
  extractPdfChapters,
  decodeTextSmart,
  stripTags
};
