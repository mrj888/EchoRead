#!/usr/bin/env python3
"""Rebuild the hand-authored EPUB fixtures used by the M0 probe tests."""

import pathlib
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[1] / "Tests" / "Fixtures"
DATE = (2026, 12, 7, 0, 0, 0)

CHAPTER = """<html xmlns="http://www.w3.org/1999/xhtml"><head><title>{title}</title></head><body><h1>{title}</h1><p>{body}</p></body></html>"""


def epub(name, files):
    path = ROOT / name
    with zipfile.ZipFile(path, "w") as archive:
        for filename, data in files:
            info = zipfile.ZipInfo(filename, DATE)
            info.compress_type = zipfile.ZIP_STORED
            info.flag_bits = 0
            archive.writestr(info, data.encode() if isinstance(data, str) else data)
    print(path.name, path.stat().st_size)


def container(opf):
    return (
        '<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0">'
        f'<rootfiles><rootfile full-path="{opf}" media-type="application/oebps-package+xml"/></rootfiles></container>'
    )


epub(
    "nav.epub",
    [
        ("mimetype", "application/epub+zip\n"),
        ("META-INF/container.xml", container("OEBPS/content.opf")),
        (
            "OEBPS/content.opf",
            """<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:title>光的尺度</dc:title><dc:title>不应拼接</dc:title><dc:creator>阅声样本</dc:creator>
<dc:identifier id="id">nav-sample</dc:identifier><dc:language>zh-CN</dc:language>
</metadata>
<manifest>
<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
<item id="c1" href="Text/one.xhtml#start" media-type="application/xhtml+xml"/>
<item id="c2" href="Text/two.xhtml" media-type="text/html"/>
</manifest>
<spine toc="ncx"><itemref idref="c1"/><itemref idref="c2"/></spine>
</package>""",
        ),
        (
            "OEBPS/nav.xhtml",
            """<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><body>
<nav epub:type="landmarks"><ol><li><a href="Text/one.xhtml">地标</a></li></ol></nav>
<nav epub:type="toc"><h1>目录</h1><ol>
<li><a href="Text/one.xhtml">第一章 光线</a><ol><li><a href="Text/one.xhtml#part">不应单独成章</a></li></ol></li>
<li><a href="Text/two.xhtml">第二章 材料</a></li>
</ol></nav></body></html>""",
        ),
        (
            "OEBPS/toc.ncx",
            """<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><navMap>
<navPoint id="n1"><navLabel><text>NCX 标题</text></navLabel><content src="Text/one.xhtml"/></navPoint>
</navMap></ncx>""",
        ),
        ("OEBPS/Text/one.xhtml", CHAPTER.format(title="第一章 光线", body="光线塑造尺度。")),
        ("OEBPS/Text/two.xhtml", CHAPTER.format(title="第二章 材料", body="材料留下重量。")),
    ],
)

epub(
    "ncx.epub",
    [
        ("mimetype", "application/epub+zip"),
        ("META-INF/container.xml", container("OEBPS/content.opf")),
        (
            "OEBPS/content.opf",
            """<package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="id">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>旧目录</dc:title><dc:identifier id="id">ncx-sample</dc:identifier><dc:language>zh-CN</dc:language></metadata>
<manifest>
<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
<item id="c1" href="Text/intro.html" media-type="application/xhtml+xml"/>
<item id="c2" href="Text/body.html" media-type="application/xhtml+xml"/>
<item id="c3" href="Text/notes.html" media-type="application/xhtml+xml"/>
</manifest>
<spine toc="ncx"><itemref idref="c1"/><itemref idref="c2"/><itemref idref="c3"/></spine>
</package>""",
        ),
        (
            "OEBPS/toc.ncx",
            """<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><navMap>
<navPoint id="n1" playOrder="1"><navLabel><text>序言</text></navLabel><content src="Text/intro.html"/>
<navPoint id="n1a" playOrder="2"><navLabel><text>小节</text></navLabel><content src="Text/intro.html#s"/></navPoint>
</navPoint>
<navPoint id="n2" playOrder="3"><navLabel><text>正文</text></navLabel><content src="Text/body.html"/>
<navPoint id="n3" playOrder="4"><navLabel><text>注释</text></navLabel><content src="Text/notes.html"/></navPoint>
</navPoint>
</navMap><pageList><pageTarget type="normal" value="1"><content src="Text/body.html#page"/></pageTarget></pageList></ncx>""",
        ),
        ("OEBPS/Text/intro.html", CHAPTER.format(title="序言", body="从门口开始。")),
        ("OEBPS/Text/body.html", CHAPTER.format(title="正文", body="空间在这里展开。")),
        ("OEBPS/Text/notes.html", CHAPTER.format(title="注释", body="补充尺度。")),
    ],
)

epub(
    "encrypted.epub",
    [
        ("mimetype", "application/epub+zip"),
        ("META-INF/container.xml", container("OEBPS/content.opf")),
        (
            "META-INF/encryption.xml",
            """<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
<EncryptedData xmlns="http://www.w3.org/2001/04/xmlenc#"><EncryptionMethod Algorithm="http://ns.adobe.com/adept"/>
<CipherData><CipherReference URI="OEBPS/chapter.xhtml"/></CipherData></EncryptedData></encryption>""",
        ),
        (
            "OEBPS/content.opf",
            """<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>加密样本</dc:title><dc:identifier id="id">drm</dc:identifier><dc:language>zh-CN</dc:language></metadata>
<manifest><item id="c1" href="chapter.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="c1"/></spine></package>""",
        ),
        ("OEBPS/chapter.xhtml", CHAPTER.format(title="加密样本", body="不应被打开。")),
    ],
)

epub(
    "fontenc.epub",
    [
        ("mimetype", "application/epub+zip"),
        ("META-INF/container.xml", container("OEBPS/content.opf")),
        (
            "META-INF/encryption.xml",
            """<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
<EncryptedData xmlns="http://www.w3.org/2001/04/xmlenc#"><EncryptionMethod Algorithm="http://www.idpf.org/2008/embedding"/>
<CipherData><CipherReference URI="OEBPS/Fonts/Dummy.ttf"/></CipherData></EncryptedData></encryption>""",
        ),
        (
            "OEBPS/content.opf",
            """<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>字体混淆</dc:title><dc:identifier id="id">font</dc:identifier><dc:language>zh-CN</dc:language></metadata>
<manifest><item id="c1" href="chapter.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="c1"/></spine></package>""",
        ),
        ("OEBPS/chapter.xhtml", CHAPTER.format(title="字体混淆", body="正文仍可阅读。")),
        ("OEBPS/Fonts/Dummy.ttf", b"font"),
    ],
)

epub(
    "badnav.epub",
    [
        ("mimetype", "application/epub+zip"),
        ("META-INF/container.xml", container("OEBPS/content.opf")),
        (
            "OEBPS/content.opf",
            """<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>越界目录</dc:title><dc:identifier id="id">badnav</dc:identifier><dc:language>zh-CN</dc:language></metadata>
<manifest>
<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
<item id="c1" href="chapter.xhtml" media-type="application/xhtml+xml"/>
</manifest><spine><itemref idref="c1"/></spine></package>""",
        ),
        (
            "OEBPS/nav.xhtml",
            """<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><body>
<nav epub:type="toc"><ol><li><a href="../../outside.xhtml">越界</a></li></ol></nav></body></html>""",
        ),
        ("OEBPS/chapter.xhtml", CHAPTER.format(title="越界目录", body="目录不应离开容器。")),
    ],
)
