# 阅声 EchoRead — 产品与架构 V1.0

来源：用户提供方案的工程化整理；没有收到原始 DevKit ZIP。

## 产品
以微信读书操作习惯为参考的原生离线阅读器，支持 iPhone、iPad、Mac；本地 EPUB/PDF、连续朗读、书库分组、笔记与搜索，后续通过用户 iCloud 同步文件与结构化数据。无第三方后端、商业功能、专有品牌素材。Mobi、Kindle 与漫画包是 2026-12-07 记录的后续格式，当前里程碑不实现。

## 界面
书架：网格封面、最近阅读、分组、本地导入。阅读：全屏、中央点击菜单、侧边点击及滑动翻页、上下滚动、目录和章节进度。听书：位置、播放/暂停、倍速、音色、睡眠定时。设置：移动端底部弹出，字体12–36pt，默认19pt；阅读蓝#3984ED、暖白、深灰和纯黑主题，中文宋体/苹方，英文Georgia/系统衬线。Mac侧栏与中央阅读区，工具栏可隐藏。

## 技术与数据
SwiftUI + WKWebView + EPUB XML/ZIPFoundation + PDFKit + AVFoundation/MediaPlayer + SwiftData + SQLite FTS5/NaturalLanguage。CloudKit 用于结构化数据，iCloud Documents 用于文件，M6才启用。
共享模型：Book、BookCollection、Chapter、ReadingLocator、ReadingProgress、SpeechSegment、SpeechProgress、Highlight、Note、Bookmark、ReaderSettings、SpeechSettings、SyncRecord。
EPUB 定位：spine资源路径、元素标识、UTF-16范围、引用与前后文。PDF定位：原始零基页索引、可选文本范围、未旋转crop box的归一化矩形。后续定位外层增加内容哈希、规范化版本、模型迁移，防止不同版本书籍错位。

## 朗读
原文提取→顺序重建→清洗与映射→断句→有限队列→语音→回调高亮→进度。状态：idle/preparing/playing/paused/interrupted/finished/failed。必须处理取消、跳转、重复及过期回调、跨章、中断、恢复。不可整书一次入队。已下载系统音色离线可用。

## 目标与边界
普通书打开<2秒；翻页<100ms（不含动画）；连续朗读30分钟；断网阅读；字号变化不导致定位错位；大书分章节加载。以上均待实测。
建筑类PDF后续增加双栏顺序、页眉页脚过滤、英文断词修复、跨页朗读、原版/纯文字切换。扫描OCR、本地AI音色、翻译、术语解释、知识图谱、AI问答、外部笔记平台导出、NAS不进入首版。
