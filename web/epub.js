// Browser EPUB reader used only by the local preview.
// Navigation follows the native M0 probe: EPUB 3 nav (epub:type=toc) first,
// otherwise EPUB 2 NCX, otherwise spine order titled "第 N 节".
// This file does not change the Swift probe and is not a native milestone.

export const LIMIT_BYTES = 128 * 1024 * 1024;
const MAX_FILES = 10000;

const MESSAGES = {
  unsafePath: "这本书里有不安全的路径，已停止打开。",
  invalidContainer: "这不是有效的 EPUB 文件。",
  invalidPackage: "这本 EPUB 的目录或章节不完整，打不开。",
  tooLarge: "这本书超过网页试读的限制（文件或解压后 128 MB，或超过 10000 个文件）。",
  unsupported: "这本书用了网页试读还不能处理的格式或压缩方式。",
  encrypted: "这本书的内容加密了。网页试读不打开 DRM。",
  inflate: "这本书的压缩数据无法解压。",
  browser: "这个浏览器不能解压或解析 EPUB。请换用较新的 Safari、Chrome 或 Firefox。",
};

export class EpubError extends Error {
  constructor(code, message) {
    super(message || MESSAGES[code] || MESSAGES.invalidPackage);
    this.name = "EpubError";
    this.code = code;
  }
}

const KEEP = new Set([
  "p", "div", "span", "br", "hr", "wbr",
  "h1", "h2", "h3", "h4", "h5", "h6",
  "blockquote", "pre", "code",
  "ul", "ol", "li", "dl", "dt", "dd",
  "em", "strong", "i", "b", "u", "s", "small", "sub", "sup", "mark",
  "ruby", "rt", "rp",
  "table", "thead", "tbody", "tfoot", "tr", "th", "td", "caption", "colgroup", "col",
  "img", "figure", "figcaption", "picture",
  "a", "svg",
  "section", "article", "header", "footer", "nav", "aside", "main",
  "q", "cite", "abbr", "dfn",
]);

const DROP = new Set([
  "script", "style", "iframe", "object", "embed", "link", "meta", "base",
  "form", "input", "button", "textarea", "select", "option", "applet",
  "video", "audio", "source", "track", "canvas", "template", "slot",
  "frame", "frameset", "foreignobject",
]);

const IMAGE_TYPES = {
  png: "image/png",
  jpg: "image/jpeg",
  jpeg: "image/jpeg",
  gif: "image/gif",
  webp: "image/webp",
  svg: "image/svg+xml",
};

export async function openEpub(buffer) {
  if (typeof DOMParser !== "function") throw new EpubError("browser");
  const bytes = buffer instanceof Uint8Array ? buffer : new Uint8Array(buffer);
  if (bytes.byteLength > LIMIT_BYTES) throw new EpubError("tooLarge");
  const files = await unzip(bytes);
  assertReadable(files);
  const opfPath = packagePath(files);
  const pkg = parsePackage(parseXml(files.get(opfPath)));
  const opfBase = parentPath(opfPath);
  const documents = spineDocuments(pkg, opfBase, files);
  if (!documents.length) throw new EpubError("invalidPackage");
  const spineResources = new Set(documents.map((doc) => doc.resource));
  const navigation = loadNavigation(pkg, opfBase, files, spineResources);
  const chapters = documents.map((doc, index) => {
    const match = navigation.links.get(doc.resource);
    if (match) return { id: doc.id, title: match.title, resource: doc.resource, depth: match.depth };
    return { id: doc.id, title: `第 ${index + 1} 节`, resource: doc.resource, depth: 0 };
  });
  return {
    title: pkg.title,
    creator: pkg.creator,
    navigationSource: navigation.source,
    chapters,
    toc: navigation.toc,
    files,
    mediaTypes: mediaTypeMap(pkg, opfBase),
  };
}

export function renderChapter(book, resource) {
  const bytes = book.files.get(resource);
  if (!bytes) throw new EpubError("invalidPackage");
  const doc = parseMarkup(bytes);
  const blobs = [];
  const fragment = document.createDocumentFragment();
  const root = doc.body || doc.documentElement;
  appendSanitizedChildren(fragment, root, { book, resource, blobs });
  return { fragment, blobs };
}

function assertReadable(files) {
  const encrypted = files.get("META-INF/encryption.xml");
  if (encrypted) {
    let doc;
    try {
      doc = parseXml(encrypted, "encrypted");
    } catch (error) {
      if (error instanceof EpubError) throw new EpubError("encrypted");
      throw new EpubError("encrypted");
    }
    if (encryptionBlocks(doc)) throw new EpubError("encrypted");
  }
  const mime = files.get("mimetype");
  if (!mime) throw new EpubError("invalidContainer");
  const text = decodeText(mime).replace(/^\uFEFF/, "").trim();
  if (text !== "application/epub+zip") throw new EpubError("invalidContainer");
}

function packagePath(files) {
  const container = files.get("META-INF/container.xml");
  if (!container) throw new EpubError("invalidContainer");
  const fullPath = firstRootfile(parseXml(container, "invalidContainer"));
  if (!fullPath) throw new EpubError("invalidContainer");
  const opfPath = joinRelative(fullPath, "");
  if (!files.has(opfPath)) throw new EpubError("invalidContainer");
  return opfPath;
}

function spineDocuments(pkg, opfBase, files) {
  return pkg.spine.map((id) => {
    const item = pkg.manifest.get(id);
    if (!item || !isSpineDocument(item.mediaType, item.href)) throw new EpubError("unsupported");
    const resource = joinRelative(item.href, opfBase);
    if (!files.has(resource)) throw new EpubError("invalidPackage");
    return { id, resource };
  });
}

function isSpineDocument(mediaType, href) {
  const type = (mediaType || "").split(";")[0].trim().toLowerCase();
  if (type === "application/xhtml+xml" || type === "text/html") return true;
  if (type) return false;
  const ext = extname(splitHref(href).path || href);
  return ext === "xhtml" || ext === "html" || ext === "htm";
}

function loadNavigation(pkg, opfBase, files, spineResources) {
  const navItem = pkg.manifestOrder.find((item) => item.properties.split(/\s+/).includes("nav"));
  if (navItem) {
    const indexed = readNavigation(navItem, opfBase, files, spineResources, "nav");
    if (indexed) return indexed;
  }
  const ncx = ncxItem(pkg);
  if (ncx) {
    const indexed = readNavigation(ncx, opfBase, files, spineResources, "ncx");
    if (indexed) return indexed;
  }
  return { source: "spine", links: new Map(), toc: [] };
}

function ncxItem(pkg) {
  if (pkg.tocID && pkg.manifest.has(pkg.tocID)) return pkg.manifest.get(pkg.tocID);
  return pkg.manifestOrder.find((item) => mediaType(item) === "application/x-dtbncx+xml") || null;
}

function mediaType(item) {
  return (item.mediaType || "").split(";")[0].trim().toLowerCase();
}

function readNavigation(item, opfBase, files, spineResources, source) {
  const path = joinRelative(item.href, opfBase);
  const bytes = files.get(path);
  if (!bytes) throw new EpubError("invalidPackage");
  const entries = source === "nav" ? parseNavEntries(parseXml(bytes)) : parseNcxEntries(parseXml(bytes));
  const indexed = indexLinks(entries, path, spineResources);
  if ([...indexed.links.keys()].some((key) => spineResources.has(key))) {
    return { source, links: indexed.links, toc: indexed.toc };
  }
  return null;
}

function indexLinks(entries, baseFile, spineResources) {
  const links = new Map();
  const toc = [];
  for (const entry of entries) {
    if (!entry.title) continue;
    const resolved = resolveHref(entry.href, baseFile);
    if (!resolved || !spineResources.has(resolved.resource)) continue;
    toc.push({
      title: entry.title,
      resource: resolved.resource,
      fragment: resolved.fragment,
      depth: entry.depth,
    });
    if (!links.has(resolved.resource)) {
      links.set(resolved.resource, { title: entry.title, depth: entry.depth });
    }
  }
  return { links, toc };
}

function mediaTypeMap(pkg, opfBase) {
  const map = new Map();
  for (const item of pkg.manifestOrder) {
    try {
      const type = mediaType(item);
      if (type) map.set(joinRelative(item.href, opfBase), type);
    } catch {
      // External or unsafe manifest entries are not readable resources.
    }
  }
  return map;
}

function encryptionBlocks(doc) {
  const blocks = [];
  walkElements(doc.documentElement, (el) => {
    if (localName(el) === "encrypteddata") blocks.push(el);
  });
  for (const block of blocks) {
    let algorithm = "";
    const uris = [];
    walkElements(block, (el) => {
      const name = localName(el);
      if (name === "encryptionmethod") algorithm = attr(el, "algorithm") || "";
      if (name === "cipherreference") uris.push(attr(el, "uri") || "");
    });
    for (const uri of uris) {
      let path = uri;
      try {
        path = joinRelative(uri, "");
      } catch {
        // Keep the raw URI. A non-font reference still counts as content encryption.
      }
      const font = ["ttf", "otf", "woff", "woff2"].includes(extname(path));
      const idpf = algorithm === "http://www.idpf.org/2008/embedding";
      if (!(font && idpf)) return true;
    }
  }
  return false;
}

function firstRootfile(doc) {
  let found = null;
  walkElements(doc.documentElement, (el) => {
    if (!found && localName(el) === "rootfile") found = attr(el, "full-path");
  });
  return found;
}

function parsePackage(doc) {
  let title = "";
  let creator = "";
  let titleDone = false;
  let creatorDone = false;
  const manifest = new Map();
  const manifestOrder = [];
  const spine = [];
  let tocID = null;

  function visit(el) {
    const name = localName(el);
    if (name === "title" && !titleDone) {
      title = el.textContent || "";
      titleDone = true;
      return;
    }
    if (name === "creator" && !creatorDone) {
      creator = el.textContent || "";
      creatorDone = true;
      return;
    }
    if (name === "manifest") {
      for (const child of el.children) {
        if (localName(child) !== "item") continue;
        const id = (attr(child, "id") || "").trim();
        if (!id) continue;
        const item = {
          id,
          href: attr(child, "href") || "",
          mediaType: attr(child, "media-type") || "",
          properties: attr(child, "properties") || "",
        };
        manifest.set(id, item);
        manifestOrder.push(item);
      }
      return;
    }
    if (name === "spine") {
      tocID = attr(el, "toc");
      for (const child of el.children) {
        if (localName(child) !== "itemref") continue;
        const id = (attr(child, "idref") || "").trim();
        if (id) spine.push(id);
      }
      return;
    }
    for (const child of el.children) visit(child);
  }

  visit(doc.documentElement);
  return { title: collapse(title), creator: collapse(creator), manifest, manifestOrder, spine, tocID };
}

function parseNavEntries(doc) {
  const navs = [];
  walkElements(doc.documentElement, (el) => {
    if (localName(el) === "nav") navs.push(el);
  });
  const blocks = navs.map((nav) => {
    const tokens = (attr(nav, "type") || "").split(/\s+/).filter(Boolean);
    const entries = [];
    function walk(el) {
      const name = localName(el);
      if (name === "script" || name === "style" || name === "nav") return;
      if (name === "a") {
        const href = attr(el, "href");
        if (href) entries.push({ title: collapse(el.textContent || ""), href, depth: listDepth(el, nav) });
      }
      for (const child of el.children) walk(child);
    }
    for (const child of nav.children) walk(child);
    return { tokens, entries };
  });
  const typed = blocks.filter((block) => block.tokens.includes("toc"));
  const chosen = typed.length ? typed : blocks.filter((block) => block.tokens.length === 0);
  return chosen.flatMap((block) => block.entries);
}

function listDepth(el, nav) {
  let count = 0;
  let parent = el.parentElement;
  while (parent && parent !== nav) {
    const name = localName(parent);
    if (name === "ol" || name === "ul") count += 1;
    parent = parent.parentElement;
  }
  return Math.max(0, count - 1);
}

function parseNcxEntries(doc) {
  let map = null;
  walkElements(doc.documentElement, (el) => {
    if (!map && localName(el) === "navmap") map = el;
  });
  if (!map) return [];
  const entries = [];
  function labelText(point) {
    for (const child of point.children) {
      if (localName(child) !== "navlabel") continue;
      for (const text of child.children) {
        if (localName(text) === "text") return text.textContent || "";
      }
    }
    return "";
  }
  function walk(point, depth) {
    const title = collapse(labelText(point));
    for (const child of point.children) {
      const name = localName(child);
      if (name === "navpoint") walk(child, depth + 1);
      if (name === "content" && title) {
        const src = attr(child, "src");
        if (src) entries.push({ title, href: src, depth });
      }
    }
  }
  for (const child of map.children) {
    if (localName(child) === "navpoint") walk(child, 0);
  }
  return entries;
}

function resolveHref(href, baseFile) {
  const trimmed = String(href || "").trim();
  if (!trimmed || trimmed.startsWith("//") || /^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(trimmed)) return null;
  const { path, fragment } = splitHref(trimmed);
  if (!path) return { resource: baseFile, fragment };
  return { resource: joinRelative(path, parentPath(baseFile)), fragment };
}

function joinRelative(reference, base) {
  const { path } = splitHref(reference);
  let decoded;
  try {
    decoded = decodeURIComponent(path);
  } catch {
    throw new EpubError("unsafePath");
  }
  if (!decoded || decoded.startsWith("/") || decoded.includes("\\") || decoded.includes("\0") || decoded.includes(":")) {
    throw new EpubError("unsafePath");
  }
  const combined = !base || base === "." ? decoded : `${base}/${decoded}`;
  const parts = [];
  for (const part of combined.split("/")) {
    if (!part || part === ".") continue;
    if (part === "..") {
      if (!parts.length) throw new EpubError("unsafePath");
      parts.pop();
      continue;
    }
    parts.push(part);
  }
  if (!parts.length) throw new EpubError("unsafePath");
  return parts.join("/");
}

function splitHref(reference) {
  const value = String(reference || "");
  const hash = value.indexOf("#");
  const before = hash >= 0 ? value.slice(0, hash) : value;
  const rawFragment = hash >= 0 ? value.slice(hash + 1) : "";
  const query = before.indexOf("?");
  const path = query >= 0 ? before.slice(0, query) : before;
  let fragment = rawFragment;
  try {
    fragment = decodeURIComponent(rawFragment);
  } catch {
    fragment = rawFragment;
  }
  return { path, fragment };
}

async function unzip(bytes) {
  if (bytes.byteLength < 22) throw new EpubError("invalidContainer");
  const eocd = findEocd(bytes);
  let entryCount = u16(bytes, eocd + 10);
  let cdOffset = u32(bytes, eocd + 16);
  const disk = u16(bytes, eocd + 4);
  if (disk !== 0 && disk !== 0xffff) throw new EpubError("unsupported");
  if (cdOffset === 0xffffffff || entryCount === 0xffff) {
    const zip64 = readZip64(bytes, eocd);
    entryCount = zip64.count;
    cdOffset = zip64.offset;
  }
  if (!Number.isFinite(entryCount) || entryCount > MAX_FILES) throw new EpubError("tooLarge");
  const files = new Map();
  const seen = new Set();
  let total = 0;
  let offset = cdOffset;
  for (let index = 0; index < entryCount; index += 1) {
    need(bytes, offset, 46);
    if (u32(bytes, offset) !== 0x02014b50) throw new EpubError("invalidContainer");
    const flags = u16(bytes, offset + 8);
    const method = u16(bytes, offset + 10);
    let compressed = u32(bytes, offset + 20);
    let uncompressed = u32(bytes, offset + 24);
    const nameLen = u16(bytes, offset + 28);
    const extraLen = u16(bytes, offset + 30);
    const commentLen = u16(bytes, offset + 32);
    let localOffset = u32(bytes, offset + 42);
    const versionMade = u16(bytes, offset + 4);
    const external = u32(bytes, offset + 38);
    need(bytes, offset + 46, nameLen + extraLen + commentLen);
    const name = new TextDecoder("utf-8").decode(bytes.subarray(offset + 46, offset + 46 + nameLen));
    const extra = bytes.subarray(offset + 46 + nameLen, offset + 46 + nameLen + extraLen);
    if (uncompressed === 0xffffffff || compressed === 0xffffffff || localOffset === 0xffffffff) {
      const zip64 = zip64Extra(
        extra,
        uncompressed === 0xffffffff,
        compressed === 0xffffffff,
        localOffset === 0xffffffff,
      );
      if (uncompressed === 0xffffffff) uncompressed = zip64.uncompressed;
      if (compressed === 0xffffffff) compressed = zip64.compressed;
      if (localOffset === 0xffffffff) localOffset = zip64.offset;
    }
    offset += 46 + nameLen + extraLen + commentLen;
    const info = classifyZipName(name);
    if (info.dir || !info.path) continue;
    if ((versionMade >> 8) === 3 && ((external >>> 16) & 0xffff & 0o170000) === 0o120000) {
      throw new EpubError("unsafePath");
    }
    if (flags & 0x1) throw new EpubError("encrypted");
    const folded = info.path.normalize("NFC").toLowerCase();
    if (seen.has(folded)) throw new EpubError("unsafePath");
    seen.add(folded);
    if (!Number.isFinite(uncompressed) || !Number.isFinite(compressed) || !Number.isFinite(localOffset)) {
      throw new EpubError("invalidContainer");
    }
    if (uncompressed > LIMIT_BYTES - total || (method === 0 && compressed > LIMIT_BYTES - total)) {
      throw new EpubError("tooLarge");
    }
    const data = await readLocal(bytes, localOffset, method, compressed, uncompressed, LIMIT_BYTES - total);
    if (data.byteLength > LIMIT_BYTES - total) throw new EpubError("tooLarge");
    total += data.byteLength;
    files.set(info.path, data);
  }
  return files;
}

async function readLocal(bytes, localOffset, method, compressed, uncompressed, limit) {
  need(bytes, localOffset, 30);
  if (u32(bytes, localOffset) !== 0x04034b50) throw new EpubError("invalidContainer");
  if (u16(bytes, localOffset + 6) & 0x1) throw new EpubError("encrypted");
  const nameLen = u16(bytes, localOffset + 26);
  const extraLen = u16(bytes, localOffset + 28);
  const start = localOffset + 30 + nameLen + extraLen;
  need(bytes, start, compressed);
  const slice = bytes.subarray(start, start + compressed);
  if (method === 0) {
    if (slice.byteLength > limit) throw new EpubError("tooLarge");
    return slice;
  }
  if (method === 8) {
    const cap = uncompressed > 0 ? Math.min(uncompressed, limit) : limit;
    return inflateRaw(slice, cap);
  }
  throw new EpubError("unsupported");
}

async function inflateRaw(data, limit) {
  if (typeof DecompressionStream !== "function") throw new EpubError("browser");
  const payload = data.slice();
  let stream;
  try {
    const body = new Response(payload).body;
    if (!body) throw new Error("missing body");
    stream = body.pipeThrough(new DecompressionStream("deflate-raw"));
  } catch (error) {
    if (error instanceof EpubError) throw error;
    throw new EpubError("inflate");
  }
  const reader = stream.getReader();
  const chunks = [];
  let total = 0;
  try {
    while (true) {
      const step = await reader.read();
      if (step.done) break;
      total += step.value.byteLength;
      if (total > limit) {
        try { await reader.cancel(); } catch { /* already failed */ }
        throw new EpubError("tooLarge");
      }
      chunks.push(step.value);
    }
  } catch (error) {
    if (error instanceof EpubError) throw error;
    throw new EpubError("inflate");
  }
  if (chunks.length === 1) return chunks[0];
  const out = new Uint8Array(total);
  let written = 0;
  for (const chunk of chunks) {
    out.set(chunk, written);
    written += chunk.byteLength;
  }
  return out;
}

function findEocd(bytes) {
  const start = Math.max(0, bytes.length - (22 + 0xffff));
  for (let pass = 0; pass < 2; pass += 1) {
    for (let index = bytes.length - 22; index >= start; index -= 1) {
      if (u32(bytes, index) !== 0x06054b50) continue;
      const end = index + 22 + u16(bytes, index + 20);
      if (pass === 0 ? end === bytes.length : end <= bytes.length) return index;
    }
  }
  throw new EpubError("invalidContainer");
}

function readZip64(bytes, eocd) {
  if (eocd < 20 || u32(bytes, eocd - 20) !== 0x07064b50) throw new EpubError("invalidContainer");
  const offset = u64(bytes, eocd - 20 + 8);
  need(bytes, offset, 56);
  if (u32(bytes, offset) !== 0x06064b50) throw new EpubError("invalidContainer");
  return { count: u64(bytes, offset + 32), offset: u64(bytes, offset + 48) };
}

function zip64Extra(extra, needSize, needCompressed, needOffset) {
  let cursor = 0;
  const found = {};
  while (cursor + 4 <= extra.length) {
    const id = u16(extra, cursor);
    const size = u16(extra, cursor + 2);
    const start = cursor + 4;
    if (start + size > extra.length) break;
    if (id === 1) {
      let field = start;
      const read = () => {
        if (field + 8 > start + size) throw new EpubError("invalidContainer");
        const value = u64(extra, field);
        field += 8;
        return value;
      };
      if (needSize) found.uncompressed = read();
      if (needCompressed) found.compressed = read();
      if (needOffset) found.offset = read();
    }
    cursor = start + size;
  }
  if ((needSize && found.uncompressed === undefined)
    || (needCompressed && found.compressed === undefined)
    || (needOffset && found.offset === undefined)) {
    throw new EpubError("invalidContainer");
  }
  return found;
}

function classifyZipName(name) {
  if (!name || name.includes("\\") || name.includes("\0") || name.startsWith("/") || name.includes(":")) {
    throw new EpubError("unsafePath");
  }
  const directory = name.endsWith("/");
  const parts = [];
  for (const part of name.split("/")) {
    if (!part || part === ".") continue;
    if (part === "..") throw new EpubError("unsafePath");
    parts.push(part);
  }
  if (!parts.length) return { dir: true, path: "" };
  return { dir: directory, path: parts.join("/") };
}

function need(bytes, offset, length) {
  if (offset < 0 || length < 0 || offset + length > bytes.length) throw new EpubError("invalidContainer");
}

function u16(bytes, offset) {
  return (bytes[offset] | (bytes[offset + 1] << 8)) & 0xffff;
}

function u32(bytes, offset) {
  return (bytes[offset] | (bytes[offset + 1] << 8) | (bytes[offset + 2] << 16) | (bytes[offset + 3] << 24)) >>> 0;
}

function u64(bytes, offset) {
  const low = u32(bytes, offset);
  const high = u32(bytes, offset + 4);
  if (high > 0x1fffff) throw new EpubError("tooLarge");
  return high * 4294967296 + low;
}

function parseXml(bytes, code = "invalidPackage") {
  if (typeof DOMParser !== "function") throw new EpubError("browser");
  const doc = new DOMParser().parseFromString(decodeText(bytes), "application/xml");
  if (hasParserError(doc)) throw new EpubError(code);
  return doc;
}

function parseMarkup(bytes) {
  if (typeof DOMParser !== "function") throw new EpubError("browser");
  const text = decodeText(bytes);
  const xml = new DOMParser().parseFromString(text, "application/xhtml+xml");
  if (!hasParserError(xml)) return xml;
  return new DOMParser().parseFromString(text, "text/html");
}

function hasParserError(doc) {
  if (!doc?.documentElement) return true;
  if (localName(doc.documentElement) === "parsererror") return true;
  const nodes = doc.getElementsByTagName("*");
  for (let index = 0; index < nodes.length; index += 1) {
    if (localName(nodes[index]) === "parsererror") return true;
  }
  return false;
}

function decodeText(bytes) {
  const head = new TextDecoder("utf-8", { fatal: false }).decode(bytes.subarray(0, Math.min(bytes.length, 400)));
  const match = /encoding\s*=\s*["']([^"']+)["']/i.exec(head.replace(/^\uFEFF/, ""));
  const encoding = match ? match[1].trim() : "utf-8";
  try {
    return new TextDecoder(encoding).decode(bytes).replace(/^\uFEFF/, "");
  } catch {
    return new TextDecoder("utf-8").decode(bytes).replace(/^\uFEFF/, "");
  }
}

function appendSanitizedChildren(parent, source, ctx) {
  for (const child of [...source.childNodes]) {
    const next = sanitizeNode(child, ctx);
    if (next) parent.append(next);
  }
}

function sanitizeNode(node, ctx) {
  if (node.nodeType === Node.TEXT_NODE) return document.createTextNode(node.nodeValue);
  if (node.nodeType !== Node.ELEMENT_NODE) return null;
  if (node.getAttribute?.("aria-hidden") === "true" || node.hasAttribute?.("hidden")) return null;
  const name = localName(node);
  if (DROP.has(name)) return null;
  if (name === "svg") return adoptSvg(node, ctx);
  if (!KEEP.has(name)) {
    const unwrapped = document.createDocumentFragment();
    appendSanitizedChildren(unwrapped, node, ctx);
    return unwrapped;
  }
  if (name === "img") return sanitizeImage(node, ctx);
  if (name === "a") return sanitizeAnchor(node, ctx);
  const element = document.createElement(name);
  copyPlainAttributes(node, element);
  if (name !== "br" && name !== "hr" && name !== "wbr" && name !== "col") {
    appendSanitizedChildren(element, node, ctx);
  }
  return element;
}

function sanitizeImage(node, ctx) {
  const url = localImageUrl(ctx, attr(node, "src"));
  if (!url) {
    const alt = attr(node, "alt");
    if (!alt) return null;
    const span = document.createElement("span");
    span.className = "missing-img";
    span.textContent = alt;
    return span;
  }
  const image = document.createElement("img");
  image.src = url;
  image.alt = attr(node, "alt") || "";
  const title = attr(node, "title");
  if (title) image.title = title;
  return image;
}

function sanitizeAnchor(node, ctx) {
  const href = attr(node, "href") || "";
  let resolved = null;
  try {
    resolved = resolveHref(href, ctx.resource);
  } catch {
    resolved = null;
  }
  const internal = resolved && ctx.book.chapters.some((chapter) => chapter.resource === resolved.resource);
  if (!internal) {
    const span = document.createElement("span");
    if (href.trim().startsWith("//") || /^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(href.trim())) {
      span.className = "external";
      span.title = "外部链接已停用";
    }
    appendSanitizedChildren(span, node, ctx);
    return span;
  }
  const anchor = document.createElement("a");
  anchor.href = "#";
  anchor.dataset.resource = resolved.resource;
  anchor.dataset.fragment = resolved.fragment;
  appendSanitizedChildren(anchor, node, ctx);
  return anchor;
}

function adoptSvg(svg, ctx) {
  const clone = document.importNode(svg, true);
  const remove = [];
  for (const el of [clone, ...clone.querySelectorAll("*")]) {
    const name = localName(el);
    if (["script", "foreignobject", "iframe", "object", "embed", "audio", "video", "link", "style", "set", "animate", "animatetransform", "animatemotion"].includes(name)) {
      remove.push(el);
      continue;
    }
    for (const attribute of [...el.attributes]) {
      const attributeName = (attribute.localName || "").toLowerCase();
      if (attributeName.startsWith("on") || attributeName === "style") el.removeAttribute(attribute.name);
    }
    if (name === "image") rewriteSvgImage(el, ctx, remove);
    else if (name === "use") rewriteSvgUse(el);
    else if (name === "a") rewriteSvgAnchor(el, ctx);
  }
  for (const el of remove) el.remove();
  return clone;
}

function rewriteSvgImage(el, ctx, remove) {
  const href = attr(el, "href");
  clearHref(el);
  const url = href && localImageUrl(ctx, href);
  if (url) el.setAttribute("href", url);
  else remove.push(el);
}

function rewriteSvgUse(el) {
  const href = attr(el, "href") || "";
  clearHref(el);
  if (/^#[A-Za-z_][\w:.-]*$/.test(href)) el.setAttribute("href", href);
}

function rewriteSvgAnchor(el, ctx) {
  const href = attr(el, "href") || "";
  clearHref(el);
  let resolved = null;
  try {
    resolved = resolveHref(href, ctx.resource);
  } catch {
    resolved = null;
  }
  if (!resolved || !ctx.book.chapters.some((chapter) => chapter.resource === resolved.resource)) return;
  el.dataset.resource = resolved.resource;
  el.dataset.fragment = resolved.fragment;
  el.setAttribute("href", "#");
}

function clearHref(el) {
  el.removeAttribute("href");
  el.removeAttribute("xlink:href");
  try { el.removeAttributeNS("http://www.w3.org/1999/xlink", "href"); } catch { /* ignore */ }
}

function localImageUrl(ctx, raw) {
  if (!raw) return null;
  const href = raw.trim();
  if (/^data:image\/(?:png|jpe?g|gif|webp|svg\+xml)[;,]/i.test(href)) return href;
  if (href.startsWith("//") || /^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(href)) return null;
  const path = splitHref(href).path;
  if (!path) return null;
  let resource;
  try {
    resource = joinRelative(path, parentPath(ctx.resource));
  } catch {
    return null;
  }
  const data = ctx.book.files.get(resource);
  if (!data) return null;
  let type = ctx.book.mediaTypes.get(resource) || "";
  if (!type.startsWith("image/")) type = IMAGE_TYPES[extname(resource)] || "";
  if (!type.startsWith("image/")) return null;
  const url = URL.createObjectURL(new Blob([data], { type }));
  ctx.blobs.push(url);
  return url;
}

function copyPlainAttributes(source, target) {
  const id = attr(source, "id");
  if (safeId(id)) target.id = id;
  const name = attr(source, "name");
  if (safeId(name)) target.setAttribute("name", name);
  for (const key of ["colspan", "rowspan", "span"]) {
    const value = attr(source, key);
    if (value && /^\d{1,3}$/.test(value)) target.setAttribute(key, value);
  }
  const scope = attr(source, "scope");
  if (scope && /^(row|col|rowgroup|colgroup)$/i.test(scope)) target.setAttribute("scope", scope.toLowerCase());
}

function safeId(value) {
  return typeof value === "string" && value.length > 0 && value.length <= 240 && !/[\s"'<>&]/.test(value);
}

function walkElements(el, visit) {
  if (!el || el.nodeType !== 1) return;
  visit(el);
  for (const child of el.children) walkElements(child, visit);
}

function attr(el, name) {
  if (!el?.getAttribute) return null;
  if (el.hasAttribute(name)) return el.getAttribute(name);
  const wanted = name.toLowerCase();
  for (const attribute of el.attributes) {
    const attributeName = String(attribute.localName || attribute.name || "").split(":").pop().toLowerCase();
    if (attributeName === wanted) return attribute.value;
  }
  return null;
}

function localName(el) {
  const raw = el.localName || el.nodeName || "";
  const bare = raw.includes(":") ? raw.split(":").pop() : raw;
  return bare.toLowerCase();
}

function parentPath(path) {
  const index = path.lastIndexOf("/");
  return index < 0 ? "" : path.slice(0, index);
}

function extname(path) {
  const base = String(path || "").split("/").pop() || "";
  const dot = base.lastIndexOf(".");
  if (dot <= 0) return "";
  return base.slice(dot + 1).toLowerCase();
}

function collapse(raw) {
  return String(raw || "").split(/\s+/).filter(Boolean).join(" ");
}
